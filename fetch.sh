#!/usr/bin/env bash
# Fetches libretro's lists and the thumbnails' file lists into a folder: fetch.sh FOLDER
#   FOLDER/<key>/list.dat (the system's main list) and FOLDER/<key>/<list>.dat for each list systems.tsv names for the system
#   FOLDER/<key>/tree.json         the file list of the system's thumbnails
#   FOLDER/gametdb.dat             libretro's DS file made from GameTDB, only when GAMETDB=on
#   FOLDER/ra/<key>.json, FOLDER/ra/<key>/<game>.json, FOLDER/ra/<key>/ext/<game>.json   RetroAchievements' game list, hash lists, and extended metrics, only when RA_API_KEY is set
# SYSTEMS limits the keys, as in SYSTEMS="gba nds". A file already in the folder is kept, so a run that stopped goes on.
# RA_MAX_CALLS (default 300) caps the calls of one run for single games, RA_PAUSE (default 2) is the seconds between calls.
# RA_STATE (default ra-state next to this script) is where build.sh keeps the rows built from RetroAchievements; games
# it holds unchanged are not asked for again. GAMETDB=off leaves out libretro's DS file made from GameTDB.
# No GitHub API call and no token is used: the lists come from raw.githubusercontent.com and the picture lists from git clones.
set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "$0")" && pwd)
in=${1:?usage: fetch.sh FOLDER}
mkdir -p "$in"
client='games-table-build/1.0'
raw=https://raw.githubusercontent.com/libretro/libretro-database/master
systems=${SYSTEMS:-$(tail -n +2 "$here/systems.tsv" | cut -f 1)}
ra_budget=${RA_MAX_CALLS:-300}
ra_limited=""

get() { curl -fsSL --retry 3 --max-time 180 --compressed -A "$client" "$@"; }

# A list of libretro-database, by its path in the repository, into the file $2.
list() {
  local path=${1// /%20}
  if [ ! -s "$2" ]; then
    get -o "$2.part" "$raw/$path" || { echo "error: cannot fetch $raw/$path" >&2; rm -f "$2.part"; exit 1; }
    mv "$2.part" "$2"
    sleep 0.3
  fi
}

# The file list of a thumbnails repository into $2, as the GitHub trees API would give it. It is read from a clone that
# holds the trees and no pictures, so the API and its request limit are not involved.
tree() {
  [ -s "$2" ] && return 0
  local clone
  clone=$(mktemp -d "${TMPDIR:-/tmp}/clone.XXXXXX")
  GIT_TERMINAL_PROMPT=0 git clone --quiet --bare --depth 1 --filter=blob:none --single-branch \
    "https://github.com/libretro-thumbnails/$1.git" "$clone/repo" || { echo "error: cannot clone $1" >&2; rm -rf "$clone"; exit 1; }
  git -C "$clone/repo" ls-tree -r -z --format='%(objectmode)%x09%(objectname)%x09%(path)' HEAD | tr '\0' '\n' \
    | jq -R -s '{truncated: false, tree: (split("\n") | map(select(. != "") | split("\t")
        | {path: .[2], mode: .[0], type: "blob", sha: .[1]}))}' > "$2.part"
  mv "$2.part" "$2"
  rm -rf "$clone"
  sleep 1
}

# One call to RetroAchievements into the file $2. $1 is the path and query after the key's place. The key goes to curl's
# own input, not to the command line, and is never printed. A 429 waits as long as the site says and tries once more.
ra_call() {
  [ -s "$2" ] && return 0
  local headers status wait
  headers=$(mktemp "${TMPDIR:-/tmp}/headers.XXXXXX")
  for attempt in 1 2; do
    status=$(printf 'url = "https://retroachievements.org/API/%s&y=%s"\n' "$1" "$RA_API_KEY" |
      curl -sS --max-time 300 --compressed -A "$client" -K - -D "$headers" -o "$2.part" -w '%{http_code}') || status=000
    if [ "$status" = 200 ]; then
      mv "$2.part" "$2"; rm -f "$headers"; sleep "${RA_PAUSE:-2}"; return 0
    fi
    wait=$(tr -d '\r' < "$headers" | awk -F': ' 'tolower($1) == "retry-after" { value = $2 } END { print value }')
    rm -f "$2.part"
    if [ "$status" = 429 ] && [ "$attempt" = 1 ]; then
      echo "RetroAchievements asked for a pause of ${wait:-60} seconds" >&2
      sleep "${wait:-60}"
      continue
    fi
    rm -f "$headers"
    echo "error: RetroAchievements answered $status for $1" >&2
    return 1
  done
}

# RetroAchievements' games of console $1 with their hashes into $in/ra/$2.json (one call per unique console ID), then:
# 1. For systems with hacks/homebrew lists, API_GetGameHashes for new/changed games that may hold a hack or patched file.
# 2. For all RA-enabled systems, API_GetGameExtended into $in/ra/$2/ext/<id>.json for official achievement games whose
#    player/difficulty metrics are missing or whose DateModified changed since RA_STATE/ranks/$2.tsv.
# Both share the per-run call budget RA_MAX_CALLS (default 300) and pause RA_PAUSE (default 2s).
ra_games() {
  local cid=$1 key=$2 sys_lists=$3
  mkdir -p "$in/ra/$key"
  local console_cache="$in/ra/.console-$cid.json"
  if [ ! -s "$in/ra/$key.json" ]; then
    if [ ! -s "$console_cache" ]; then
      ra_call "API_GetGameList.php?i=$cid&h=1" "$console_cache" || return 1
    fi
    cp "$console_cache" "$in/ra/$key.json"
  fi

  local asked_hashes=0 total_hashes=0
  if [[ ",$sys_lists," == *,hacks,* ]] || [[ ",$sys_lists," == *,homebrew,* ]]; then
    local known state id
    known=$(mktemp "${TMPDIR:-/tmp}/known.XXXXXX")
    state=${RA_STATE:-$here/ra-state}/$key.tsv
    [ -f "$state" ] || state=/dev/null
    awk 'match($0, /md5 [0-9A-Fa-f]+/) { print tolower(substr($0, RSTART + 4, RLENGTH - 4)) }' "$in/$key/list.dat" | sort -u > "$known"
    jq -r --rawfile known "$known" --rawfile state "$state" '
      ($known | split("\n") | map({key: ., value: true}) | from_entries) as $official
      | ($state | split("\n") | .[1:] | map(select(. != "") | split("\t") | {key: .[0], value: [.[1], .[2]]}) | from_entries) as $seen
      | [.[] | select(.Hashes != null and (.Title | test("\\[Subset") | not))
        | {id: .ID, tagged: (.Title | test("~(Hack|Homebrew|Prototype|Unlicensed|Demo|Test Kit)~")),
           known: ([.Hashes[] | ascii_downcase | select(in($official))] | length), all: (.Hashes | length),
           moved: (($seen[.ID | tostring] // null) != [(.DateModified // "-"), (.Hashes | length | tostring)])}] as $games
      | (any($games[]; .known > 0)) as $matches
      | ($games | map(select(.tagged)) + ($games | map(select((.tagged | not) and .known < .all and (.known > 0 or $matches)))))[]
      | select(.moved) | .id' "$in/ra/$key.json" > "$known.ids"
    rm -f "$known"
    total_hashes=$(wc -l < "$known.ids" | tr -d ' ')
    while read -r id; do
      [ -s "$in/ra/$key/$id.json" ] && continue
      if [ "$ra_budget" -le 0 ]; then
        [ -n "$ra_limited" ] || echo "RetroAchievements: the call limit of this run is reached; the games left are asked for next time" >&2
        ra_limited=yes
        break
      fi
      ra_call "API_GetGameHashes.php?i=$id" "$in/ra/$key/$id.json" || break
      ra_budget=$((ra_budget - 1))
      asked_hashes=$((asked_hashes + 1))
    done < "$known.ids"
    rm -f "$known.ids"
  fi

  local rstate ext_ids ext_id ext_cache asked_ext=0 total_ext=0
  rstate=${RA_STATE:-$here/ra-state}/ranks/$key.tsv
  [ -f "$rstate" ] || rstate=/dev/null
  ext_ids=$(mktemp "${TMPDIR:-/tmp}/extids.XXXXXX")
  jq -r --rawfile state "$rstate" --arg refresh "${RA_RANKS_REFRESH:-}" '
    ($state | split("\n") | .[1:] | map(select(. != "") | split("\t") | {key: .[0], value: {modified: .[1], players: .[2]}}) | from_entries) as $seen
    | [.[]
       | select((.NumAchievements // 0) > 0
                and (.NumDistinctPlayers == null)
                and (.Title | test("\\[Subset") | not)
                and (.Title | test("~(Hack|Homebrew|Prototype|Unlicensed|Demo|Test Kit)~") | not))
       | (.ID | tostring) as $id
       | (.DateModified // "-") as $mod
       | select($refresh == "true" or ($seen[$id] == null) or ($seen[$id].players == "") or ($seen[$id].modified != $mod))]
    | sort_by([-((.Points // 0)), -((.NumAchievements // 0)), .ID])
    | .[].ID' "$in/ra/$key.json" > "$ext_ids"
  total_ext=$(wc -l < "$ext_ids" | tr -d ' ')
  if [ "$total_ext" -gt 0 ]; then
    mkdir -p "$in/ra/$key/ext"
    while read -r ext_id; do
      [ -s "$in/ra/$key/ext/$ext_id.json" ] && continue
      ext_cache="$in/ra/.ext-$ext_id.json"
      if [ -s "$ext_cache" ]; then
        cp "$ext_cache" "$in/ra/$key/ext/$ext_id.json"
        continue
      fi
      if [ "$ra_budget" -le 0 ]; then
        [ -n "$ra_limited" ] || echo "RetroAchievements: the call limit of this run is reached; the games left are asked for next time" >&2
        ra_limited=yes
        break
      fi
      ra_call "API_GetGameExtended.php?i=$ext_id" "$ext_cache" || break
      cp "$ext_cache" "$in/ra/$key/ext/$ext_id.json"
      ra_budget=$((ra_budget - 1))
      asked_ext=$((asked_ext + 1))
    done < "$ext_ids"
  fi
  rm -f "$ext_ids"
  echo "RetroAchievements $key: one list, $asked_hashes of $total_hashes hash lists, $asked_ext of $total_ext extended records asked for" >&2
}

for key in $systems; do
  row=$(awk -F '\t' -v key="$key" '$1 == key' "$here/systems.tsv")
  [ -n "$row" ] || { echo "error: unknown system $key" >&2; exit 1; }
  IFS=$'\t' read -r _ name thumbs _ ra lists _ from _ _ <<< "$row"
  [ "$from" = - ] || continue
  mkdir -p "$in/$key"
  # The main list is No-Intro's unless the name says another folder of libretro-database's metadat, as in "redump/Sega - Saturn".
  if [[ "$name" == */* ]]; then list "metadat/$name.dat" "$in/$key/list.dat"; else list "metadat/no-intro/$name.dat" "$in/$key/list.dat"; fi
  for item in $(echo "$lists" | tr ',' ' '); do
    if [ "$item" = meta ]; then
      list "metadat/${name#*/}.dat" "$in/$key/meta.dat"
    elif [ "$item" != - ]; then
      list "metadat/$item/${name#*/}.dat" "$in/$key/$item.dat"
    fi
  done
  if [ "$thumbs" != - ]; then tree "$thumbs" "$in/$key/tree.json"; fi
  if [ "$ra" != - ] && [ -n "${RA_API_KEY:-}" ]; then
    ra_games "$ra" "$key" "$lists" || echo "warning: RetroAchievements gave no list for $key; its rows stay as they were" >&2
  fi
  echo "fetched $key"
done
if [ -z "${RA_API_KEY:-}" ]; then
  echo "RA_API_KEY is empty: RetroAchievements is not asked, and the lists already in $in/ra are used as they are"
fi
if [ "${GAMETDB:-on}" = on ]; then list "metadat/gametdb/Nintendo - Nintendo DS.dat" "$in/gametdb.dat"; fi
