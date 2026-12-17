#!/usr/bin/env bash
# Writes the tables, their hashes and index.tsv from libretro's public lists: build.sh [FOLDER]
# FOLDER holds the lists as fetch.sh leaves them; without it the lists are fetched into a temporary folder.
# For each system of systems.tsv: <key>.tsv, <key>.tsv.gz (what a console fetches) and <key>.sha256 (the SHA-256 of the
# table); for systems with hacks, <key>-hacks.* the same way; and index.tsv, one line per table. A table whose hash did not
# change is left as it is, so nothing changes in the repository when nothing changed upstream.
# Settings, all optional:
#   SYSTEMS="gba nds"       build only these keys
#   COLUMNS="code crc ..."  the columns of the games tables, default below
#   MD5_DIGITS=12           how many digits the md5 column of a table keeps, when a table has one
#   HACK_DIGITS=12          how many digits of the file's MD5 a hacks table keeps
#   GAMETDB=off|on          on: DS year, publisher, genre and players from libretro's file made from GameTDB
#   ALLOW_SHRINK=true       accept a table that lost more than a tenth of its rows
#   DROP_RA=true            accept a hacks table that loses its RetroAchievements rows
#   RA_API_KEY              the RetroAchievements web key; without it no call is made (fetch.sh reads it)
#   RA_CACHE=DIR            where RetroAchievements' answers are kept between runs; lists already there are used with no key
#   OUT=DIR                 where the tables go, default the tables folder
set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "$0")" && pwd)
out=${OUT:-$here/tables}
cols=${COLUMNS:-code crc size name region rev tags year publisher genres players kinds}
digits=${MD5_DIGITS:-12}
hack_digits=${HACK_DIGITS:-12}
gametdb=${GAMETDB:-off}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out" "$work/stage"

in=${1:-}
if [ -z "$in" ]; then
  in=$work/in
  mkdir -p "$in"
  # RetroAchievements' answers are kept between runs in this folder, so a run asks only for what it has not got.
  if [ -n "${RA_CACHE:-}" ]; then mkdir -p "$RA_CACHE"; ln -s "$RA_CACHE" "$in/ra"; fi
  GAMETDB=$gametdb "$here/fetch.sh" "$in" > /dev/null
fi
if ! compgen -G "$in/ra/*.json" > /dev/null; then
  echo "note: no RetroAchievements list; the hacks tables hold libretro's rows only (RA_API_KEY is empty or unused here)"
fi
list=$here/systems.tsv
# The columns of a system come from where its main list is from: arcade sets are keyed by the name of the set, the rest
# by the CRC32. COLUMNS, when set, replaces all three.
columns_of() {
  case $1 in
    mame-split/* | fbneo-split/*) echo "${COLUMNS:-romset name year publisher kinds}" ;;
    *) echo "$cols" ;;
  esac
}
# The column that identifies a row: the CRC32, else the MD5, else the name of the set.
key_column() {
  echo "$1" | tr ' ' '\n' | grep -n -x -e crc -e md5 -e romset | head -n 1 | cut -d: -f1
}
systems=${SYSTEMS:-$(tail -n +2 "$list" | cut -f 1)}
echo '{}' > "$work/none.json"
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
  echo "$key: $rows rows"
}

for key in $systems; do
  row=$(awk -F '\t' -v key="$key" '$1 == key' "$list")
  [ -n "$row" ] || { echo "error: unknown system $key" >&2; exit 1; }
  IFS=$'\t' read -r _ name thumbs _ ra lists only from _ _ <<< "$row"
  syscols=$(columns_of "$name")
  keycol=$(key_column "$syscols")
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

  # The hacks table: libretro's lists and RetroAchievements', for systems that have either.
  if [ "$from" = - ] && { [[ ",$lists," == *,hacks,* ]] || [[ ",$lists," == *,homebrew,* ]] || [ -f "$in/ra/$key.json" ]; }; then
    rafile=$work/none.json
    if [ -f "$in/ra/$key.json" ]; then
      rafile=$work/ra-$key.json
      singles='{}'
      if compgen -G "$in/ra/$key/*.json" > /dev/null; then
        singles=$(jq -n 'reduce inputs as $r ({}; .[(input_filename | capture("(?<id>[0-9]+)\\.json$").id)] = $r)' "$in/ra/$key"/*.json)
      fi
      jq -n --slurpfile games "$in/ra/$key.json" --argjson hashes "$singles" '{games: $games[0], hashes: $hashes}' > "$rafile"
    fi
    jq -n -r --argjson digits "$hack_digits" --rawfile dats "$work/$key.lines" --slurpfile ra "$rafile" -f "$here/hacks.jq" |
      stage "$key-hacks" "$(printf 'md5\tcode\tkind\tname\tsrc')" "$key hacks" 1
    # Rows from RetroAchievements do not vanish because this run had no key.
    if [ -f "$out/$key-hacks.tsv" ] && [ "${DROP_RA:-}" != true ] \
      && [ -n "$(awk -F '\t' '$5 == "ra"' "$out/$key-hacks.tsv" | head -n 1)" ] \
      && [ -z "$(awk -F '\t' '$5 == "ra"' "$work/stage/$key-hacks.tsv" | head -n 1)" ]; then
      echo "error: the $key hacks table would lose its RetroAchievements rows; DROP_RA=true accepts that" >&2
      exit 1
    fi
  fi
done

# Every staged table is whole, so the files can go in place now. A table whose hash is unchanged stays as it is.
for table in "$work"/stage/*.tsv; do
  key=$(basename "$table" .tsv)
  sum=$(openssl dgst -sha256 -r "$table" | cut -d ' ' -f 1)
  if [ -f "$out/$key.sha256" ] && [ "$(cat "$out/$key.sha256")" = "$sum" ] && [ -f "$out/$key.tsv.gz" ]; then continue; fi
  cp "$table" "$out/$key.tsv"
  gzip -9n -c "$table" > "$out/$key.tsv.gz"
  echo "$sum" > "$out/$key.sha256"
done

# The index: each table with its rows, hash and sizes, for every table in place.
index=$work/index.tsv
printf 'table\trows\tsha256\tbytes\tpacked\n' > "$index"
for hash in "$out"/*.sha256; do
  key=$(basename "$hash" .sha256)
  [ -f "$out/$key.tsv" ] || continue
  printf '%s\t%s\t%s\t%s\t%s\n' "$key" "$(($(wc -l < "$out/$key.tsv") - 1))" "$(cat "$hash")" \
    "$(wc -c < "$out/$key.tsv" | tr -d ' ')" "$(wc -c < "$out/$key.tsv.gz" | tr -d ' ')"
done | sort >> "$index"
if ! cmp -s "$index" "$out/index.tsv" 2> /dev/null; then cp "$index" "$out/index.tsv"; fi
echo "index: $(($(wc -l < "$index") - 1)) tables"
