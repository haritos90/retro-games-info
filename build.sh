#!/usr/bin/env bash
# Writes the tables, their hashes and index.tsv from libretro's public lists: build.sh [FOLDER]
# FOLDER holds the lists as fetch.sh leaves them; without it the lists are fetched into a temporary folder.
# What RetroAchievements gave is kept as rows only, in RA_STATE/<key>.tsv, and the hacks tables are made from libretro's
# lists and those rows; a run with no list from RetroAchievements leaves them as they are.
# For each system of systems.tsv: <key>.tsv, <key>.tsv.gz (what a console fetches) and <key>.sha256 (the SHA-256 of the
# table); for systems with hacks, <key>-hacks.* the same way; and index.tsv, one line per table. A table whose hash did not
# change is left as it is, so nothing changes in the repository when nothing changed upstream.
# Settings, all optional:
#   SYSTEMS="gba nds"       build only these keys
#   COLUMNS="code crc ..."  the columns of the games tables, default below
#   MD5_DIGITS=12           how many digits the md5 column of a table keeps, when a table has one
#   HACK_DIGITS=12          how many digits of the file's MD5 a hacks table keeps
#   GAMETDB=on|off          on (the default): DS year, publisher, genre and players from libretro's file made from GameTDB
#   ALLOW_SHRINK=true       accept a table that lost more than a tenth of its rows
#   DROP_RA=true            accept a hacks table that loses its RetroAchievements rows
#   RA_API_KEY              the RetroAchievements web key; without it no call is made (fetch.sh reads it)
#   RA_STATE=DIR            where the rows built from RetroAchievements are kept between runs, default ra-state next to the tables
#   OUT=DIR                 where the tables go, default the tables folder
set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "$0")" && pwd)
out=${OUT:-$here/tables}
cols=${COLUMNS:-code crc size name region rev tags year publisher genres players kinds}
digits=${MD5_DIGITS:-12}
hack_digits=${HACK_DIGITS:-12}
gametdb=${GAMETDB:-on}
state=${RA_STATE:-$(dirname "$out")/ra-state}
limit_unpacked=2097152
limit_packed=262144
[ "$hack_digits" -le 12 ] || { echo "error: HACK_DIGITS cannot be more than 12" >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/build.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$out" "$work/stage" "$work/stage-state" "$work/stage-ranks-state"

in=${1:-}
if [ -z "$in" ]; then
  in=$work/in
  mkdir -p "$in"
  GAMETDB=$gametdb RA_STATE=$state "$here/fetch.sh" "$in" > /dev/null
fi
list=$here/systems.tsv
# The columns of a system come from where its main list is from: arcade sets are keyed by romset, Redump optical discs by
# serial, and cartridge dumps by CRC32. COLUMNS, when set, replaces all three.
columns_of() {
  case $1 in
    mame-split/* | fbneo-split/*) echo "${COLUMNS:-romset name year publisher kinds}" ;;
    redump/*) echo "${COLUMNS:-serial disc name region rev tags year publisher genres players kinds}" ;;
    *) echo "$cols" ;;
  esac
}
# The column that identifies a row: the CRC32, else the MD5, else the set name, else the disc serial or rank key.
key_column() {
  echo "$1" | tr ' ' '\n' | grep -n -x -e crc -e md5 -e romset -e serial -e key | head -n 1 | cut -d: -f1
}
systems=${SYSTEMS:-$(tail -n +2 "$list" | cut -f 1)}
echo '{"games": null, "hashes": {}, "extended": {}}' > "$work/none.json"
printf 'game\tmodified\thashes\tmd5\tcode\tkind\tname\n' > "$work/no-state.tsv"
printf 'game\tmodified\tplayers\tachievements\tpoints\ttrue_ratio\thardcore_players\n' > "$work/no-ranks-state.tsv"
unlisted=""
echo '{"truncated":false,"tree":[]}' > "$work/empty-tree.json"

# Stages the table $1 (key) from the lines in $2: its rows come sorted on stdin; $3 is the header line.
stage() {
  local key=$1 header=$2 label=$3 keycol=$4 new=$work/stage/$1.tsv
  printf '%s\n' "$header" > "$new"
  sort -u >> "$new"
  local rows before=0
  rows=$(($(wc -l < "$new") - 1))
  if [ -f "$out/$key.tsv" ]; then before=$(($(wc -l < "$out/$key.tsv") - 1)); fi
  # An empty table, or one a tenth shorter, means the lists were read wrong.
  if [ "$rows" -lt 1 ] || { [ "${ALLOW_SHRINK:-}" != true ] && [ $((rows * 10)) -lt $((before * 9)) ]; }; then
    echo "error: the $label table would go from $before to $rows rows" >&2
    exit 1
  fi
  # Two rows with one key mean the lists disagree.
  if [ -n "$(tail -n +2 "$new" | cut -f "$keycol" | sort | uniq -d)" ]; then
    echo "error: two rows of the $label table share a key" >&2
    exit 1
  fi
  local raw_bytes packed_bytes
  raw_bytes=$(wc -c < "$new" | tr -d ' ')
  if [ "$raw_bytes" -gt "$limit_unpacked" ]; then
    echo "error: the $label table is $raw_bytes bytes unpacked, over the $limit_unpacked byte limit" >&2
    exit 1
  fi
  gzip -9n -c "$new" > "$work/stage/$key.tsv.gz"
  packed_bytes=$(wc -c < "$work/stage/$key.tsv.gz" | tr -d ' ')
  if [ "$packed_bytes" -gt "$limit_packed" ]; then
    echo "error: the $label table is $packed_bytes bytes packed, over the $limit_packed byte limit" >&2
    exit 1
  fi
  echo "$key: $rows rows"
}

for key in $systems; do
  row=$(awk -F '\t' -v key="$key" '$1 == key' "$list")
  [ -n "$row" ] || { echo "error: unknown system $key" >&2; exit 1; }
  IFS=$'\t' read -r _ name thumbs _ ra lists only from _ _ <<< "$row"
  syscols=$(columns_of "$name")
  keycol=$(key_column "$syscols")
  keycol_name=$(echo "$syscols" | tr ' ' '\n' | sed -n "${keycol}p")
  folder=$in/$key
  if [ "$from" != - ]; then folder=$in/$from; fi
  [ -s "$folder/list.dat" ] || { echo "error: no list for $key in $in" >&2; exit 1; }
  [ "$only" = - ] && only=""

  dats=("$folder"/*.dat)
  if [ "$key" = nds ] && [ "$gametdb" = on ]; then dats+=("$in/gametdb.dat"); fi
  awk -f "$here/dat.awk" "${dats[@]}" > "$work/$key.lines"

  tree=$work/empty-tree.json
  if [ "$thumbs" != - ]; then tree=$folder/tree.json; fi
  jq -n -r --arg cols "$syscols" --argjson digits "$digits" --arg only "$only" --rawfile dats "$work/$key.lines" \
    --slurpfile tree "$tree" -f "$here/table.jq" |
    stage "$key" "$(echo "$syscols" | tr ' ' '\t')" "$key" "$keycol"

  # Load RetroAchievements responses once for systems with an RA console ID.
  rafile=$work/none.json
  has_ra_list=false
  if [ "$from" = - ] && [ "$ra" != - ]; then
    if [ -f "$in/ra/$key.json" ]; then
      has_ra_list=true
      rafile=$work/ra-$key.json
      singles_file=$work/ra-hashes-$key.json
      if compgen -G "$in/ra/$key/*.json" > /dev/null; then
        jq -n 'reduce inputs as $r ({}; .[(input_filename | capture("(?<id>[0-9]+)\\.json$").id)] = $r)' \
          "$in/ra/$key"/*.json > "$singles_file"
      else
        echo '{}' > "$singles_file"
      fi
      extended_file=$work/ra-ext-$key.json
      if compgen -G "$in/ra/$key/ext/*.json" > /dev/null; then
        jq -n 'reduce inputs as $r ({}; .[(input_filename | capture("(?<id>[0-9]+)\\.json$").id)] = $r)' \
          "$in/ra/$key/ext"/*.json > "$extended_file"
      else
        echo '{}' > "$extended_file"
      fi
      jq -n --slurpfile games "$in/ra/$key.json" --slurpfile hashes "$singles_file" --slurpfile extended "$extended_file" \
        '{games: $games[0], hashes: $hashes[0], extended: $extended[0]}' > "$rafile"
    else
      unlisted="$unlisted $key"
    fi
  fi

  # The hacks table: libretro's lists and RetroAchievements' rows, for systems that carry hacks or homebrew lists.
  if [ "$from" = - ] && { [[ ",$lists," == *,hacks,* ]] || [[ ",$lists," == *,homebrew,* ]]; }; then
    kept=$state/$key.tsv
    [ -f "$kept" ] || kept=$work/no-state.tsv
    jq -n -r --argjson digits "$hack_digits" --rawfile dats "$work/$key.lines" --slurpfile ra "$rafile" --rawfile state "$kept" \
      -f "$here/hacks.jq" > "$work/$key.hacks"
    hack_rows=$(awk -F '\t' '$1 == "R"' "$work/$key.hacks" | wc -l | tr -d ' ')
    if [ "$hack_rows" -gt 0 ] || [ -f "$out/$key-hacks.tsv" ]; then
      awk -F '\t' '$1 == "R"' "$work/$key.hacks" | cut -f 2- |
        stage "$key-hacks" "$(printf 'md5\tcode\tkind\tname\tsrc')" "$key hacks" 1
    fi
    # What RetroAchievements gave is kept as rows: the state file of the system, written with the tables.
    if [ "$ra" != - ]; then
      { printf 'game\tmodified\thashes\tmd5\tcode\tkind\tname\n'; awk -F '\t' '$1 == "S"' "$work/$key.hacks" | cut -f 2-; } \
        > "$work/stage-state/$key.tsv"
    fi
    # Rows from RetroAchievements do not vanish because this run had no key.
    if [ -f "$out/$key-hacks.tsv" ] && [ "${DROP_RA:-}" != true ] \
      && [ -n "$(awk -F '\t' '$5 == "ra"' "$out/$key-hacks.tsv" | head -n 1)" ] \
      && [ -z "$(awk -F '\t' '$5 == "ra"' "$work/stage/$key-hacks.tsv" | head -n 1)" ]; then
      echo "error: the $key hacks table would lose its RetroAchievements rows; DROP_RA=true accepts that" >&2
      exit 1
    fi
  fi

  # Per-system RetroAchievements ranking metrics (<key>.ranks.tsv / .tsv.gz) and incremental ranks state.
  if [ "$from" = - ] && [ "$ra" != - ]; then
    kept_ranks=$state/ranks/$key.tsv
    [ -f "$kept_ranks" ] || kept_ranks=$work/no-ranks-state.tsv
    jq -n -r --arg keycol_name "$keycol_name" --argjson console_id "$ra" \
      --rawfile dats "$work/$key.lines" --rawfile table "$work/stage/$key.tsv" \
      --slurpfile ra "$rafile" --rawfile state "$kept_ranks" \
      -f "$here/ranks.jq" > "$work/$key.ranks"
    if $has_ra_list; then
      rank_rows=$(awk -F '\t' '$1 == "R"' "$work/$key.ranks" | wc -l | tr -d ' ')
      if [ "$rank_rows" -gt 0 ] || { [ -f "$out/$key.ranks.tsv" ] && [ "${DROP_RA:-}" != true ]; }; then
        awk -F '\t' '$1 == "R"' "$work/$key.ranks" | cut -f 2- |
          stage "$key.ranks" "$(printf 'key\tra_game_id\tplayers\tachievements\tpoints\ttrue_ratio\thardcore_players')" "$key ranks" 1
      fi
      state_rows=$(awk -F '\t' '$1 == "S"' "$work/$key.ranks" | wc -l | tr -d ' ')
      if [ "$state_rows" -gt 0 ] || [ -f "$state/ranks/$key.tsv" ]; then
        { printf 'game\tmodified\tplayers\tachievements\tpoints\ttrue_ratio\thardcore_players\n'; awk -F '\t' '$1 == "S"' "$work/$key.ranks" | cut -f 2-; } \
          > "$work/stage-ranks-state/$key.tsv"
      fi
    fi
  fi
done

# Every staged table is whole, so the files can go in place now. A table whose hash is unchanged stays as it is.
for table in "$work"/stage/*.tsv; do
  key=$(basename "$table" .tsv)
  sum=$(openssl dgst -sha256 -r "$table" | cut -d ' ' -f 1)
  if [ -f "$out/$key.sha256" ] && [ "$(cat "$out/$key.sha256")" = "$sum" ] && [ -f "$out/$key.tsv.gz" ]; then continue; fi
  cp "$table" "$out/$key.tsv"
  cp "$work/stage/$key.tsv.gz" "$out/$key.tsv.gz"
  echo "$sum" > "$out/$key.sha256"
done

# The state files of RetroAchievements' rows and ranks metrics, where they changed.
for kept in "$work"/stage-state/*.tsv; do
  [ -f "$kept" ] || continue
  mkdir -p "$state"
  if ! cmp -s "$kept" "$state/$(basename "$kept")" 2> /dev/null; then cp "$kept" "$state/$(basename "$kept")"; fi
done
for kept in "$work"/stage-ranks-state/*.tsv; do
  [ -f "$kept" ] || continue
  mkdir -p "$state/ranks"
  if ! cmp -s "$kept" "$state/ranks/$(basename "$kept")" 2> /dev/null; then cp "$kept" "$state/ranks/$(basename "$kept")"; fi
done
if [ -n "$unlisted" ]; then
  echo "RetroAchievements: no list in this run for$unlisted, so its rows stay as the last run left them"
fi

# The index: each game and hacks table with its rows, hash and sizes, kept backward-compatible with existing clients.
index=$work/index.tsv
printf 'table\trows\tsha256\tbytes\tpacked\n' > "$index"
for hash in "$out"/*.sha256; do
  [ -f "$hash" ] || continue
  key=$(basename "$hash" .sha256)
  case $key in *.ranks) continue ;; esac
  [ -f "$out/$key.tsv" ] || continue
  printf '%s\t%s\t%s\t%s\t%s\n' "$key" "$(($(wc -l < "$out/$key.tsv") - 1))" "$(cat "$hash")" \
    "$(wc -c < "$out/$key.tsv" | tr -d ' ')" "$(wc -c < "$out/$key.tsv.gz" | tr -d ' ')"
done | sort >> "$index"
if ! cmp -s "$index" "$out/index.tsv" 2> /dev/null; then cp "$index" "$out/index.tsv"; fi
echo "index: $(($(wc -l < "$index") - 1)) tables"

# The ranks index: each per-system RetroAchievements ranks table, when any is present.
if compgen -G "$out"/*.ranks.sha256 > /dev/null; then
  rindex=$work/ranks.index.tsv
  printf 'table\trows\tsha256\tbytes\tpacked\n' > "$rindex"
  for hash in "$out"/*.ranks.sha256; do
    key=$(basename "$hash" .sha256)
    [ -f "$out/$key.tsv" ] || continue
    printf '%s\t%s\t%s\t%s\t%s\n' "$key" "$(($(wc -l < "$out/$key.tsv") - 1))" "$(cat "$hash")" \
      "$(wc -c < "$out/$key.tsv" | tr -d ' ')" "$(wc -c < "$out/$key.tsv.gz" | tr -d ' ')"
  done | sort >> "$rindex"
  if ! cmp -s "$rindex" "$out/ranks.index.tsv" 2> /dev/null; then cp "$rindex" "$out/ranks.index.tsv"; fi
  echo "ranks index: $(($(wc -l < "$rindex") - 1)) tables"
fi
