#!/usr/bin/env bash
# Tests of the published tables and of the build that makes them. They need bash, jq, awk, openssl and gzip, and no
# network: the build is tried on made-up lists in tests/fixtures.
# usage: tests/run.sh      (exit 0 when every test passes)
set -u
export LC_ALL=C

root=$(cd "$(dirname "$0")/.." && pwd)
tables=$root/tables
fixtures=$root/tests/fixtures/in
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

passed=0
failed=0
ok() { passed=$((passed + 1)); echo "ok - $1"; }
bad() { failed=$((failed + 1)); echo "not ok - $1"; [ -z "${2:-}" ] || echo "    $2"; }
# check NAME DETAIL COMMAND...: ok when the command succeeds, else the detail is shown.
check() { local name=$1 detail=$2; shift 2; if "$@" > /dev/null 2>&1; then ok "$name"; else bad "$name" "$detail"; fi; }

# The cell of the column named $2 in the first row of $1 whose column $3 is $4.
cell() { awk -F '\t' -v col="$2" -v by="$3" -v want="$4" 'NR == 1 { for (i = 1; i <= NF; i++) { if ($i == col) c = i; if ($i == by) b = i } } NR > 1 && $b == want { print $c; exit }' "$1"; }
# True when the cell is the expected text.
expect() { [ "$(cell "$1" "$2" "$3" "$4")" = "$5" ]; }

limit_unpacked=1048576
limit_packed=262144

# --- The published tables ---------------------------------------------------------------------------------------------

index=$tables/index.tsv
[ -s "$index" ] || { bad "index.tsv exists"; exit 1; }
count=$(($(wc -l < "$index") - 1))
ok "index.tsv lists $count tables"

under_limits=true
sorted=true
unique=true
rectangular=true
agrees=true
packs=true
hashes=true
detail=""
while IFS=$'\t' read -r table rows sha bytes packed; do
  tsv=$tables/$table.tsv
  gz=$tables/$table.tsv.gz
  [ -f "$tsv" ] && [ -f "$gz" ] || { agrees=false; detail="$detail $table: a file is missing;"; continue; }
  size=$(wc -c < "$tsv" | tr -d ' ')
  gzsize=$(wc -c < "$gz" | tr -d ' ')
  if [ "$size" -gt "$limit_unpacked" ] || [ "$gzsize" -gt "$limit_packed" ]; then under_limits=false; detail="$detail $table: $size/$gzsize bytes;"; fi
  tail -n +2 "$tsv" | sort -c 2> /dev/null || { sorted=false; detail="$detail $table: not sorted;"; }
  # The key is the first of these columns the table has.
  keycol=$(head -n 1 "$tsv" | tr '\t' '\n' | grep -n -x -e crc -e md5 -e romset | head -n 1 | cut -d: -f1)
  if [ -n "$(tail -n +2 "$tsv" | cut -f "$keycol" | sort | uniq -d | head -n 1)" ]; then unique=false; detail="$detail $table: a key twice;"; fi
  if [ "$(awk -F '\t' 'NR == 1 { n = NF } NF != n { bad++ } END { print bad + 0 }' "$tsv")" != 0 ]; then rectangular=false; detail="$detail $table: ragged rows;"; fi
  [ "$rows" = "$(($(wc -l < "$tsv") - 1))" ] && [ "$bytes" = "$size" ] && [ "$packed" = "$gzsize" ] || { agrees=false; detail="$detail $table: index line differs;"; }
  [ "$sha" = "$(cat "$tables/$table.sha256")" ] && [ "$sha" = "$(openssl dgst -sha256 -r "$tsv" | cut -d ' ' -f 1)" ] || { hashes=false; detail="$detail $table: hash differs;"; }
  [ "$(gunzip -c "$gz" | cmp - "$tsv" > /dev/null 2>&1; echo $?)" = 0 ] || { packs=false; detail="$detail $table: gz differs;"; }
done < <(tail -n +2 "$index")
$under_limits && ok "every table is under 1 MiB as text and 256 KiB packed" || bad "every table is under 1 MiB as text and 256 KiB packed" "$detail"
$sorted && ok "every table is sorted" || bad "every table is sorted" "$detail"
$unique && ok "no table has a key twice" || bad "no table has a key twice" "$detail"
$rectangular && ok "every row has as many cells as its header" || bad "every row has as many cells as its header" "$detail"
$agrees && ok "the index agrees with the files: rows, bytes and packed bytes" || bad "the index agrees with the files" "$detail"
$hashes && ok "the index, the .sha256 files and the tables agree on the SHA-256" || bad "the hashes agree" "$detail"
$packs && ok "every .tsv.gz unpacks to its .tsv" || bad "every .tsv.gz unpacks to its .tsv" "$detail"

on_disk=$(cd "$tables" && ls ./*.tsv | sed 's|^\./||; s|\.tsv$||' | grep -v '^index$' | sort)
listed=$(tail -n +2 "$index" | cut -f 1 | sort)
[ "$on_disk" = "$listed" ] && ok "the index names exactly the tables in the folder" || bad "the index names exactly the tables in the folder"
tail -n +2 "$index" | cut -f 1 | sort -c 2> /dev/null && ok "the index is sorted" || bad "the index is sorted"

missing=""
while IFS=$'\t' read -r key _; do
  grep -q -x "$key" <<< "$listed" || missing="$missing $key"
  grep -q "^| \`$key\` |" "$root/README.md" || missing="$missing README:$key"
done < <(tail -n +2 "$root/systems.tsv")
[ -z "$missing" ] && ok "every system of systems.tsv has a table and a line in the README" || bad "every system of systems.tsv has a table and a line in the README" "$missing"
orphans=$(grep -x '.*-hacks' <<< "$listed" | sed 's/-hacks$//' | while read -r key; do awk -F '\t' -v key="$key" '$1 == key { found = 1 } END { exit !found }' "$root/systems.tsv" || echo "$key"; done)
[ -z "$orphans" ] && ok "every hacks table belongs to a system" || bad "every hacks table belongs to a system" "$orphans"

# --- Known games and their version text --------------------------------------------------------------------------------

# A game's row from a published table: TABLE KEYCOLUMN KEY, then COLUMN EXPECTED pairs.
known() {
  local label=$1 table=$tables/$2.tsv by=$3 want=$4
  shift 4
  while [ $# -ge 2 ]; do
    expect "$table" "$1" "$by" "$want" "$2" || { bad "$label" "$1 is '$(cell "$table" "$1" "$by" "$want")', not '$2'"; return; }
    shift 2
  done
  ok "$label"
}
known "gba: a game's second revision, two regions" gba crc 88dab27f name "Super Mario Advance 4 - Super Mario Bros. 3 (USA, Australia) (Rev 1)" region "USA,Australia" rev "Rev 1" tags "" code AX4E size 4194304
known "gba: a Virtual Console reissue keeps its revision and its tag" gba crc d4c13ac3 region USA rev "Rev 1" tags "Virtual Console" code AX4E
known "gba: a version in the form v1.1" gba crc 07595773 region World rev v1.1 tags "" code ""
known "gba: a plain first release has no revision" gba crc a44ba79f region USA rev "" tags ""
known "nds: languages are dropped, the other tag stays" nds crc 3892a3de region Europe rev "Rev 1" tags "Wii U Virtual Console"
known "nes: a revision letter" nes crc b373644c region USA rev "Rev A" name "Action 52 (USA) (Rev A)"
known "snes: a prototype" snes crc 02972591 region USA rev "" tags Proto
known "gb: two regions in one" gb crc 0030e61f region "USA,Europe" tags ""
known "mame2003: a set is found by its zip name" mame2003 romset 1941 name "1941 - Counter Attack (World)" year 1990 publisher Capcom
known "nds hacks: a translation from libretro's list" nds-hacks md5 0cde783d226a kind translation name "Tales of Innocence (Japan) [T-En]" src lr

# --- The NES split loses no row -----------------------------------------------------------------------------------------

[ "$(wc -l < "$tables/nes.tsv")" = "$(wc -l < "$tables/nes-headerless.tsv")" ] \
  && ok "nes and nes-headerless have as many rows" || bad "nes and nes-headerless have as many rows"
# The two lists differ only where libretro's holds a game in one form alone.
differing=$(comm -3 <(cut -f 4 "$tables/nes.tsv" | sort) <(cut -f 4 "$tables/nes-headerless.tsv" | sort) | wc -l | tr -d ' ')
[ "$differing" -le 6 ] && ok "nes and nes-headerless hold the same games but for at most six names" || bad "nes and nes-headerless hold the same games but for at most six names" "$differing names differ"

# --- The build on made-up lists ----------------------------------------------------------------------------------------

out=$scratch/out
mkdir -p "$out"
if OUT=$out SYSTEMS=gba "$root/build.sh" "$fixtures" > "$scratch/build.log" 2>&1; then ok "build.sh builds the fixture system"; else bad "build.sh builds the fixture system" "$(tail -n 3 "$scratch/build.log")"; fi
[ "$(wc -l < "$out/gba.tsv" | tr -d " ")" = 9 ] && ok "the fixture table has its eight games and a header" || bad "the fixture table has its eight games and a header"
expect "$out/gba.tsv" rev crc 11111112 "Rev 1" && ok "fixture: a revision is read from the name" || bad "fixture: a revision is read from the name"
expect "$out/gba.tsv" tags crc 11111114 "Virtual Console" && expect "$out/gba.tsv" rev crc 11111114 "v1.1" \
  && ok "fixture: a version and a tag are read from one name" || bad "fixture: a version and a tag are read from one name"
expect "$out/gba.tsv" tags crc 11111113 "" && expect "$out/gba.tsv" region crc 11111113 "Europe" \
  && ok "fixture: a language list is not a tag" || bad "fixture: a language list is not a tag"
expect "$out/gba.tsv" region crc 11111114 "USA,Europe" && ok "fixture: slashes in a region become commas" || bad "fixture: slashes in a region become commas"
expect "$out/gba.tsv" kinds crc 55555551 "t" && ok "fixture: a picture named with a replaced character is found" || bad "fixture: a picture named with a replaced character is found"
expect "$out/gba.tsv" year crc 22222221 2004 && expect "$out/gba.tsv" players crc 22222221 4 && expect "$out/gba.tsv" genres crc 22222221 "action|racing" \
  && ok "fixture: year, players and genres are joined by CRC32" || bad "fixture: year, players and genres are joined by CRC32"
[ "$(tail -n +2 "$out/gba-hacks.tsv" | cut -f 5 | sort | uniq -c | tr -s ' ' | tr '\n' ';')" = " 3 lr; 2 ra;" ] \
  && ok "fixture: the hacks table holds libretro's rows and RetroAchievements'" || bad "fixture: the hacks table holds libretro's rows and RetroAchievements'" "$(cut -f 5 "$out/gba-hacks.tsv" | sort | uniq -c | tr '\n' ';')"
expect "$out/gba-hacks.tsv" kind md5 bbbbbbbbbbbb translation && expect "$out/gba-hacks.tsv" kind md5 dddddddddddd homebrew \
  && expect "$out/gba-hacks.tsv" kind md5 ffffffffffff hack && ok "fixture: a hack's kind comes from its name or its title tag" || bad "fixture: a hack's kind comes from its name or its title tag"
expect "$out/gba-hacks.tsv" code md5 bbbbbbbbbbbb AAQE && ok "fixture: a hack names the code of the game it is made from" || bad "fixture: a hack names the code of the game it is made from"
[ -z "$(tail -n +2 "$out/gba-hacks.tsv" | cut -f 1 | awk 'length($0) != 12')" ] && ok "fixture: a hack's MD5 is cut to twelve digits" || bad "fixture: a hack's MD5 is cut to twelve digits"
[ "$(cat "$out/gba.sha256")" = "$(openssl dgst -sha256 -r "$out/gba.tsv" | cut -d ' ' -f 1)" ] && ok "fixture: the hash file is the SHA-256 of the table" || bad "fixture: the hash file is the SHA-256 of the table"

before=$(cd "$out" && find . -type f -exec openssl dgst -sha256 -r {} + | sort)
touch "$scratch/stamp"
sleep 1
OUT=$out SYSTEMS=gba "$root/build.sh" "$fixtures" > /dev/null 2>&1
after=$(cd "$out" && find . -type f -exec openssl dgst -sha256 -r {} + | sort)
[ "$before" = "$after" ] && [ -z "$(find "$out" -type f -newer "$scratch/stamp")" ] \
  && ok "a second build of the same lists rewrites no file" || bad "a second build of the same lists rewrites no file"

# A list that lost more than a tenth of its rows stops the build and leaves the tables as they were.
short=$scratch/short
cp -R "$fixtures" "$short"
awk '/^game \(/ { n++ } n <= 5' "$fixtures/gba/list.dat" > "$short/gba/list.dat"
if OUT=$out SYSTEMS=gba "$root/build.sh" "$short" > "$scratch/short.log" 2>&1; then bad "a table that shrank by more than a tenth stops the build"; else
  grep -q "would go from" "$scratch/short.log" && ok "a table that shrank by more than a tenth stops the build" || bad "a table that shrank by more than a tenth stops the build" "$(tail -n 2 "$scratch/short.log")"
fi
[ "$(cd "$out" && find . -type f -exec openssl dgst -sha256 -r {} + | sort)" = "$before" ] && ok "a stopped build leaves the last good tables" || bad "a stopped build leaves the last good tables"
OUT=$out SYSTEMS=gba ALLOW_SHRINK=true "$root/build.sh" "$short" > /dev/null 2>&1 && [ "$(wc -l < "$out/gba.tsv" | tr -d " ")" = 6 ] \
  && ok "ALLOW_SHRINK=true accepts it" || bad "ALLOW_SHRINK=true accepts it"

# Two entries with one CRC32 are a failure.
dup=$scratch/dup
cp -R "$fixtures" "$dup"
sed 's/crc 11111113/crc 11111111/' "$fixtures/gba/list.dat" > "$dup/gba/list.dat"
if OUT="$scratch/dupout" SYSTEMS=gba "$root/build.sh" "$dup" > "$scratch/dup.log" 2>&1; then bad "two rows with one key stop the build"; else
  grep -q "share a key" "$scratch/dup.log" && ok "two rows with one key stop the build" || bad "two rows with one key stop the build" "$(tail -n 2 "$scratch/dup.log")"
fi

# --- The workflow and the scripts ---------------------------------------------------------------------------------------

wf=$root/.github/workflows/update.yml
grep -q "cron:" "$wf" && grep -q "workflow_dispatch" "$wf" && grep -q "allow_shrink" "$wf" && grep -q "concurrency:" "$wf" \
  && ok "the workflow runs daily and by hand, one at a time" || bad "the workflow runs daily and by hand, one at a time"
grep -q 'git status --porcelain -- tables' "$wf" && grep -q "The tables are unchanged" "$wf" \
  && ok "the workflow commits only when a table changed" || bad "the workflow commits only when a table changed"
secrets=$(grep -o 'secrets\.[A-Z_]*' "$wf" | sort -u | tr '\n' ' ')
[ "$secrets" = "secrets.RA_API_KEY secrets.TABLE_SIGNING_KEY " ] && ok "the workflow reads only the two keys of its design from secrets" || bad "the workflow reads only the two keys of its design from secrets" "$secrets"
! grep -q -i -w -e 'GITHUB_TOKEN' -e 'github\.token' -e 'PAT' "$wf" && ok "the workflow uses no token of its own" || bad "the workflow uses no token of its own"
for script in build.sh fetch.sh tests/run.sh; do
  bash -n "$root/$script" 2> /dev/null && ok "$script is valid bash" || bad "$script is valid bash"
done
[ "$(wc -c < "$root/LICENSE" | tr -d ' ')" = 35149 ] && ok "LICENSE is the GPL-3.0 text" || bad "LICENSE is the GPL-3.0 text"
# The words are split here so that this file does not name itself.
private=$(grep -R -l -E '/Us''ers/|hub''3d|k''gb' "$root" --include='*.sh' --include='*.jq' --include='*.awk' --include='*.md' --include='*.yml' --include='*.tsv' 2> /dev/null)
[ -z "$private" ] && ok "nothing private is in the repository's text files" || bad "nothing private is in the repository's text files" "$private"

echo
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
