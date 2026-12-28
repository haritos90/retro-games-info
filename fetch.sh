#!/usr/bin/env bash
# Fetches libretro's lists and the thumbnails' file lists into a folder: fetch.sh FOLDER
#   FOLDER/<key>/list.dat (the system's main list) and FOLDER/<key>/<list>.dat for each list systems.tsv names for the system
#   FOLDER/<key>/tree.json         the file list of the system's thumbnails
#   FOLDER/gametdb.dat             libretro's DS file made from GameTDB, only when GAMETDB=on
#   FOLDER/ra/<key>.json, FOLDER/ra/<key>/<game>.json   RetroAchievements' game list and the games' own lists, only when RA_API_KEY is set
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

# RetroAchievements' games of console $1 with their hashes into $in/ra/$2.json (one call), then, for the games that may
# hold a hack or a patched file and are new or changed, the game's own file list into $in/ra/$2/<id>.json: at most
# RA_MAX_CALLS new ones in all (default 300), games titled as hacks and the like first. A game may hold one when its
# title says so, or when some of its hashes are known official dumps and others not, or when no hash is known but other
# games' hashes are (a system whose hash is not the file's MD5, as the DS's is not, matches no game, so only the titled
# ones are asked about). A game is new or changed when RA_STATE/$2.tsv does not hold it with the same date of change and
# the same number of hashes. Subsets share the base game's files and are left out. What is already in the folder is kept,
# so a run that stopped goes on.
ra_games() {
  mkdir -p "$in/ra/$2"
  ra_call "API_GetGameList.php?i=$1&h=1" "$in/ra/$2.json" || return 1
  local known state id
  known=$(mktemp "${TMPDIR:-/tmp}/known.XXXXXX")
  state=${RA_STATE:-$here/ra-state}/$2.tsv
  [ -f "$state" ] || state=/dev/null
  awk 'match($0, /md5 [0-9A-Fa-f]+/) { print tolower(substr($0, RSTART + 4, RLENGTH - 4)) }' "$in/$2/list.dat" | sort -u > "$known"
  jq -r --rawfile known "$known" --rawfile state "$state" '
    ($known | split("\n") | map({key: ., value: true}) | from_entries) as $official
    | ($state | split("\n") | .[1:] | map(select(. != "") | split("\t") | {key: .[0], value: [.[1], .[2]]}) | from_entries) as $seen
    | [.[] | select(.Hashes != null and (.Title | test("\\[Subset") | not))
      | {id: .ID, tagged: (.Title | test("~(Hack|Homebrew|Prototype|Unlicensed|Demo|Test Kit)~")),
         known: ([.Hashes[] | ascii_downcase | select(in($official))] | length), all: (.Hashes | length),
         moved: (($seen[.ID | tostring] // null) != [(.DateModified // "-"), (.Hashes | length | tostring)])}] as $games
    | (any($games[]; .known > 0)) as $matches
    | ($games | map(select(.tagged)) + ($games | map(select((.tagged | not) and .known < .all and (.known > 0 or $matches)))))[]
    | select(.moved) | .id' "$in/ra/$2.json" > "$known.ids"
  rm -f "$known"
  local asked=0
  while read -r id; do
    [ -s "$in/ra/$2/$id.json" ] && continue
    if [ "$ra_budget" -le 0 ]; then
      [ -n "$ra_limited" ] || echo "RetroAchievements: the call limit of this run is reached; the games left are asked for next time" >&2
      ra_limited=yes
      break
    fi
    ra_call "API_GetGameHashes.php?i=$id" "$in/ra/$2/$id.json" || break
    ra_budget=$((ra_budget - 1))
    asked=$((asked + 1))
  done < "$known.ids"
  echo "RetroAchievements $2: one list, $asked of $(wc -l < "$known.ids" | tr -d ' ') new or changed games asked for" >&2
  rm -f "$known.ids"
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
    [ "$item" = - ] || list "metadat/$item/${name#*/}.dat" "$in/$key/$item.dat"
  done
  if [ "$thumbs" != - ]; then tree "$thumbs" "$in/$key/tree.json"; fi
  if [ "$ra" != - ] && [ -n "${RA_API_KEY:-}" ]; then
    ra_games "$ra" "$key" || echo "warning: RetroAchievements gave no list for $key; its rows stay as they were" >&2
  fi
  echo "fetched $key"
done
if [ -z "${RA_API_KEY:-}" ]; then
  echo "RA_API_KEY is empty: RetroAchievements is not asked, and the lists already in $in/ra are used as they are"
fi
if [ "${GAMETDB:-on}" = on ]; then list "metadat/gametdb/Nintendo - Nintendo DS.dat" "$in/gametdb.dat"; fi
