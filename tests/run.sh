#!/usr/bin/env bash
# Tests of the published tables and of the build that makes them. They need bash, jq, awk, openssl and gzip, and no
# network: the build is tried on made-up lists in tests/fixtures.
# usage: tests/run.sh      (exit 0 when every test passes)
set -u
export LC_ALL=C
unset RA_API_KEY RA_STATE RA_MAX_CALLS RA_PAUSE GAMETDB

root=$(cd "$(dirname "$0")/.." && pwd)
tables=$root/tables
fixtures=$root/tests/fixtures/in
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tests.XXXXXX")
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

limit_unpacked=2097152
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
  keycol=$(head -n 1 "$tsv" | tr '\t' '\n' | grep -n -x -e crc -e md5 -e romset -e serial -e key | head -n 1 | cut -d: -f1)
  if [ -n "$(tail -n +2 "$tsv" | cut -f "$keycol" | sort | uniq -d | head -n 1)" ]; then unique=false; detail="$detail $table: a key twice;"; fi
  if [ "$(awk -F '\t' 'NR == 1 { n = NF } NF != n { bad++ } END { print bad + 0 }' "$tsv")" != 0 ]; then rectangular=false; detail="$detail $table: ragged rows;"; fi
  [ "$rows" = "$(($(wc -l < "$tsv") - 1))" ] && [ "$bytes" = "$size" ] && [ "$packed" = "$gzsize" ] || { agrees=false; detail="$detail $table: index line differs;"; }
  [ "$sha" = "$(cat "$tables/$table.sha256")" ] && [ "$sha" = "$(openssl dgst -sha256 -r "$tsv" | cut -d ' ' -f 1)" ] || { hashes=false; detail="$detail $table: hash differs;"; }
  [ "$(gunzip -c "$gz" | cmp - "$tsv" > /dev/null 2>&1; echo $?)" = 0 ] || { packs=false; detail="$detail $table: gz differs;"; }
done < <(tail -n +2 "$index")
$under_limits && ok "every table is under 2 MiB as text and 256 KiB packed" || bad "every table is under 2 MiB as text and 256 KiB packed" "$detail"
$sorted && ok "every table is sorted" || bad "every table is sorted" "$detail"
$unique && ok "no table has a key twice" || bad "no table has a key twice" "$detail"
$rectangular && ok "every row has as many cells as its header" || bad "every row has as many cells as its header" "$detail"
$agrees && ok "the index agrees with the files: rows, bytes and packed bytes" || bad "the index agrees with the files" "$detail"
$hashes && ok "the index, the .sha256 files and the tables agree on the SHA-256" || bad "the hashes agree" "$detail"
$packs && ok "every .tsv.gz unpacks to its .tsv" || bad "every .tsv.gz unpacks to its .tsv" "$detail"

on_disk=$(cd "$tables" && ls ./*.tsv | sed 's|^\./||; s|\.tsv$||' | grep -v -E '^(index|ranks\.index)$|\.ranks$' | sort)
listed=$(tail -n +2 "$index" | cut -f 1 | sort)
[ "$on_disk" = "$listed" ] && ok "the index names exactly the game and hacks tables in the folder" || bad "the index names exactly the game and hacks tables in the folder"
tail -n +2 "$index" | cut -f 1 | sort -c 2> /dev/null && ok "the index is sorted" || bad "the index is sorted"
! grep -q '\.ranks' "$index" && ok "index.tsv stays backward-compatible with no .ranks entries" || bad "index.tsv stays backward-compatible with no .ranks entries"

sigs_ok=true
sig_count=0
sig_detail=""
[ -s "$root/table.pub" ] || { sigs_ok=false; sig_detail="missing table.pub;"; }
for expected_signed in "$tables/index.tsv" "$tables"/*.sha256; do
  [ -f "$expected_signed" ] || continue
  if [ ! -f "$expected_signed.sig" ]; then
    sigs_ok=false
    sig_detail="$sig_detail missing $(basename "$expected_signed").sig;"
  fi
done
if [ -f "$tables/ranks.index.tsv" ] && [ ! -f "$tables/ranks.index.tsv.sig" ]; then
  sigs_ok=false
  sig_detail="$sig_detail missing ranks.index.tsv.sig;"
fi
for sig in "$tables"/*.sig; do
  [ -f "$sig" ] || continue
  target=${sig%.sig}
  if [ ! -f "$target" ]; then
    sigs_ok=false
    sig_detail="$sig_detail orphan $(basename "$sig");"
    continue
  fi
  if openssl pkeyutl -verify -pubin -inkey "$root/table.pub" -rawin -in "$target" -sigfile "$sig" > /dev/null 2>&1; then
    sig_count=$((sig_count + 1))
  else
    sigs_ok=false
    sig_detail="$sig_detail invalid $(basename "$sig");"
  fi
done
[ "$sig_count" -gt 0 ] || { sigs_ok=false; sig_detail="$sig_detail zero .sig files found;"; }
$sigs_ok && ok "all $sig_count committed tables/*.sig files verify against table.pub" \
  || bad "all committed tables/*.sig files verify against table.pub" "$sig_detail"

if [ -f "$tables/ranks.index.tsv" ]; then
  ranks_ok=true
  rdetail=""
  while IFS=$'\t' read -r rtable rrows rsha rbytes rpacked; do
    rtsv=$tables/$rtable.tsv
    rgz=$tables/$rtable.tsv.gz
    [ -f "$rtsv" ] && [ -f "$rgz" ] || { ranks_ok=false; rdetail="$rdetail $rtable: missing;"; continue; }
    rsize=$(wc -c < "$rtsv" | tr -d ' ')
    rgzsize=$(wc -c < "$rgz" | tr -d ' ')
    [ "$rsize" -le "$limit_unpacked" ] && [ "$rgzsize" -le "$limit_packed" ] || { ranks_ok=false; rdetail="$rdetail $rtable: size;"; }
    tail -n +2 "$rtsv" | sort -c 2> /dev/null || { ranks_ok=false; rdetail="$rdetail $rtable: unsorted;"; }
    [ -z "$(tail -n +2 "$rtsv" | cut -f 1 | sort | uniq -d | head -n 1)" ] || { ranks_ok=false; rdetail="$rdetail $rtable: dup key;"; }
    [ "$rrows" = "$(($(wc -l < "$rtsv") - 1))" ] && [ "$rbytes" = "$rsize" ] && [ "$rpacked" = "$rgzsize" ] || { ranks_ok=false; rdetail="$rdetail $rtable: index mismatch;"; }
    [ "$rsha" = "$(cat "$tables/$rtable.sha256")" ] && [ "$rsha" = "$(openssl dgst -sha256 -r "$rtsv" | cut -d ' ' -f 1)" ] || { ranks_ok=false; rdetail="$rdetail $rtable: sha mismatch;"; }
    [ "$(gunzip -c "$rgz" | cmp - "$rtsv" > /dev/null 2>&1; echo $?)" = 0 ] || { ranks_ok=false; rdetail="$rdetail $rtable: gz mismatch;"; }
  done < <(tail -n +2 "$tables/ranks.index.tsv")
  $ranks_ok && ok "published ranks tables match ranks.index.tsv, are sorted, unique and valid" || bad "published ranks tables match ranks.index.tsv, are sorted, unique and valid" "$rdetail"
fi

missing=""
while IFS=$'\t' read -r key _; do
  if ! grep -q -x "$key" <<< "$listed" && [ ! -f "$fixtures/$key/list.dat" ]; then missing="$missing $key"; fi
  grep -q "^| \`$key\` |" "$root/README.md" || missing="$missing README:$key"
done < <(tail -n +2 "$root/systems.tsv")
[ -z "$missing" ] && ok "every system of systems.tsv has a published table (or fixture pending first build) and a line in the README" || bad "every system of systems.tsv has a published table (or fixture pending first build) and a line in the README" "$missing"
orphans=$(grep -v -x '.*-hacks' <<< "$listed" | while read -r key; do awk -F '\t' -v key="$key" '$1 == key { found = 1 } END { exit !found }' "$root/systems.tsv" || echo "$key"; done)
[ -z "$orphans" ] && ok "every published game table belongs to a system in systems.tsv" || bad "every published game table belongs to a system in systems.tsv" "$orphans"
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
known "gba hacks: a translation from RetroAchievements, with its base game's code" gba-hacks md5 00adbd6a694f kind translation code AAME src ra
known "gba hacks: a patched file whose patch folder names its kind" gba-hacks md5 054b20eed28e kind fix code BPEE src ra
known "nds hacks: a homebrew row from RetroAchievements" nds-hacks md5 002edaa30e61 kind homebrew src ra
known "nds: year, publisher, genres and players from the GameTDB file" nds crc d47555be year 2007 publisher "Nintendo EAD" genres racing players 8

# --- The rows of RetroAchievements and their state -----------------------------------------------------------------------

state_ok=true
detail=""
for kept in "$root"/ra-state/*.tsv; do
  key=$(basename "$kept" .tsv)
  [ "$(awk -F '\t' 'NF != 7' "$kept" | wc -l | tr -d ' ')" = 0 ] || { state_ok=false; detail="$detail $key: a line without seven cells;"; }
  [ -z "$(tail -n +2 "$kept" | cut -f 4 | awk 'length($0) != 0 && length($0) != 12')" ] || { state_ok=false; detail="$detail $key: a hash that is not cut to 12 digits;"; }
  # Every row of RetroAchievements in the published table comes from the state.
  missing=$(comm -23 <(awk -F '\t' 'NR > 1 && $5 == "ra" { print $1 }' "$tables/$key-hacks.tsv" | sort -u) <(tail -n +2 "$kept" | cut -f 4 | sort -u))
  [ -z "$missing" ] || { state_ok=false; detail="$detail $key: rows that are not in the state;"; }
  [ -z "$(awk -F '\t' 'NR > 1 && $2 !~ /^(-|\?|[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})$/' "$kept" | head -n 1)" ] || { state_ok=false; detail="$detail $key: invalid modified field;"; }
done
$state_ok && ok "ra-state: seven cells a line, hashes of 12 digits, valid modified stamps, every published row of RetroAchievements in it" \
  || bad "ra-state: seven cells a line, hashes of 12 digits, valid modified stamps, every published row of RetroAchievements in it" "$detail"
[ -n "$(ls "$root"/ra-state/*.tsv 2> /dev/null)" ] && [ "$(awk -F '\t' 'FNR > 1 && $5 != "lr" && $5 != "ra"' "$tables"/*-hacks.tsv | wc -l | tr -d ' ')" = 0 ] \
  && ok "every hacks row comes from libretro's lists or RetroAchievements" || bad "every hacks row comes from libretro's lists or RetroAchievements"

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
[ "$(tail -n +2 "$out/gba-hacks.tsv" | cut -f 5 | sort | uniq -c | tr -s ' ' | tr '\n' ';')" = " 3 lr; 3 ra;" ] \
  && ok "fixture: the hacks table holds libretro's rows and RetroAchievements'" || bad "fixture: the hacks table holds libretro's rows and RetroAchievements'" "$(cut -f 5 "$out/gba-hacks.tsv" | sort | uniq -c | tr '\n' ';')"
expect "$out/gba-hacks.tsv" kind md5 bbbbbbbbbbbb translation && expect "$out/gba-hacks.tsv" kind md5 dddddddddddd homebrew \
  && expect "$out/gba-hacks.tsv" kind md5 ffffffffffff hack && ok "fixture: a hack's kind comes from its name or its title tag" || bad "fixture: a hack's kind comes from its name or its title tag"
expect "$out/gba-hacks.tsv" code md5 bbbbbbbbbbbb AAQE && ok "fixture: a hack names the code of the game it is made from" || bad "fixture: a hack names the code of the game it is made from"
[ -z "$(tail -n +2 "$out/gba-hacks.tsv" | cut -f 1 | awk 'length($0) != 12')" ] && ok "fixture: a hack's MD5 is cut to twelve digits" || bad "fixture: a hack's MD5 is cut to twelve digits"
[ "$(cat "$out/gba.sha256")" = "$(openssl dgst -sha256 -r "$out/gba.tsv" | cut -d ' ' -f 1)" ] && ok "fixture: the hash file is the SHA-256 of the table" || bad "fixture: the hash file is the SHA-256 of the table"
expect "$out/gba-hacks.tsv" kind md5 717171717171 hack && ok "fixture: a patch under refs/heads/main gives its folder as the kind" || bad "fixture: a patch under refs/heads/main gives its folder as the kind"
expect "$out/gba-hacks.tsv" kind md5 eeeeeeeeeeee translation && expect "$out/gba-hacks.tsv" name md5 eeeeeeeeeeee "Alpha Quest (USA) (Ru) (NewGame)" \
  && ok "fixture: a RetroAchievements row takes the file's name and its patch folder's kind" || bad "fixture: a RetroAchievements row takes the file's name and its patch folder's kind"
[ -z "$(cell "$out/gba-hacks.tsv" kind md5 727272727272)$(cell "$out/gba-hacks.tsv" kind md5 737373737373)" ] \
  && ok "fixture: a deprecated hash and a hash with neither patch nor title tag are no rows" || bad "fixture: a deprecated hash and a hash with neither patch nor title tag are no rows"
state=$scratch/ra-state
[ "$(head -n 1 "$state/gba.tsv")" = "$(printf 'game\tmodified\thashes\tmd5\tcode\tkind\tname')" ] && [ "$(cut -f 1 "$state/gba.tsv" | tail -n +2 | sort -u | tr '\n' ' ')" = "101 102 103 106 107 " ] \
  && ok "fixture: the state file holds the games that were asked for, with their dates and their rows" || bad "fixture: the state file holds the games that were asked for"
! grep -q -e '[0-9a-f]\{32\}' "$state/gba.tsv" && ok "fixture: the state file holds no whole hash" || bad "fixture: the state file holds no whole hash"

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

# Tables over the 2 MiB unpacked or 256 KiB packed cap stop the build and leave the last good tables untouched.
cap_out=$scratch/cap-out
cap_state=$scratch/cap-state
mkdir -p "$cap_out"
OUT=$cap_out RA_STATE=$cap_state SYSTEMS=gba "$root/build.sh" "$fixtures" > /dev/null 2>&1
cap_before=$(cd "$cap_out" && find . -type f -exec openssl dgst -sha256 -r {} + | sort)

over_raw=$scratch/over-raw
cp -R "$fixtures" "$over_raw"
awk 'BEGIN {
  printf "clrmamepro (\n\tname \"over-raw\"\n)\n"
  pad = sprintf("%0450d", 0)
  for (i = 1; i <= 4800; i++) {
    printf "game (\n\tname \"Raw Cap Game %04d %s (USA)\"\n\trom ( name \"g%04d.gba\" size 1024 crc %08x )\n)\n", i, pad, i, i
  }
}' > "$over_raw/gba/list.dat"
if OUT=$cap_out RA_STATE=$cap_state SYSTEMS=gba "$root/build.sh" "$over_raw" > "$scratch/over-raw.log" 2>&1; then
  bad "a table over 2 MiB unpacked stops the build" "build.sh unexpectedly succeeded"
else
  grep -q "2097152" "$scratch/over-raw.log" \
    && [ "$(cd "$cap_out" && find . -type f -exec openssl dgst -sha256 -r {} + | sort)" = "$cap_before" ] \
    && ok "a table over 2 MiB unpacked stops the build and leaves the last good tables" \
    || bad "a table over 2 MiB unpacked stops the build and leaves the last good tables" "$(tail -n 2 "$scratch/over-raw.log")"
fi

over_packed=$scratch/over-packed
cp -R "$fixtures" "$over_packed"
awk 'BEGIN {
  printf "clrmamepro (\n\tname \"over-packed\"\n)\n"
  alpha = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
  s = 1234567
  for (i = 1; i <= 1500; i++) {
    tok = ""
    for (j = 1; j <= 300; j++) {
      s = (s * 48271) % 2147483647
      c = s % 62 + 1
      tok = tok substr(alpha, c, 1)
    }
    printf "game (\n\tname \"Pack %04d %s (USA)\"\n\trom ( name \"p%04d.gba\" size 1024 crc %08x )\n)\n", i, tok, i, i
  }
}' > "$over_packed/gba/list.dat"
if OUT=$cap_out RA_STATE=$cap_state SYSTEMS=gba "$root/build.sh" "$over_packed" > "$scratch/over-packed.log" 2>&1; then
  bad "a table over 256 KiB packed stops the build" "build.sh unexpectedly succeeded"
else
  grep -q "262144" "$scratch/over-packed.log" \
    && [ "$(cd "$cap_out" && find . -type f -exec openssl dgst -sha256 -r {} + | sort)" = "$cap_before" ] \
    && ok "a table over 256 KiB packed stops the build and leaves the last good tables" \
    || bad "a table over 256 KiB packed stops the build and leaves the last good tables" "$(tail -n 2 "$scratch/over-packed.log")"
fi

# A table packed by another tool is not packed again while its text is unchanged.
out2=$scratch/out2
state=$scratch/state2
mkdir -p "$out2"
OUT=$out2 RA_STATE=$state SYSTEMS=gba "$root/build.sh" "$fixtures" > /dev/null 2>&1
other=$scratch/other
mkdir -p "$other"
cp "$out2"/* "$other/"
gzip -1 -n -c "$other/gba.tsv" > "$other/gba.tsv.gz"
packed_before=$(openssl dgst -sha256 -r "$other/gba.tsv.gz")
touch "$scratch/stamp-other"
sleep 1
OUT=$other RA_STATE=$state SYSTEMS=gba "$root/build.sh" "$fixtures" > /dev/null 2>&1
[ "$(openssl dgst -sha256 -r "$other/gba.tsv.gz")" = "$packed_before" ] && [ -z "$(find "$other" -type f -newer "$scratch/stamp-other" ! -name index.tsv)" ] \
  && [ "$(awk -F '\t' '$1 == "gba" { print $5 }' "$other/index.tsv")" = "$(wc -c < "$other/gba.tsv.gz" | tr -d ' ')" ] \
  && ok "a table whose packed file came from another tool is left alone while its text is the same, and the index follows the file" \
  || bad "a table whose packed file came from another tool is left alone while its text is the same, and the index follows the file"

# --- RetroAchievements: the state, the calls and the missing key ------------------------------------------------------

# With no list from RetroAchievements and no key, the tables and the state stay byte for byte as the last run made them.
nolist=$scratch/nolist
cp -R "$fixtures" "$nolist"
rm -rf "$nolist/ra"
cp -R "$out2" "$scratch/out-before"
cp -R "$state" "$scratch/state-before"
touch "$scratch/stamp-nolist"
sleep 1
env -u RA_API_KEY OUT=$out2 RA_STATE=$state SYSTEMS=gba "$root/build.sh" "$nolist" > "$scratch/nolist.log" 2>&1
[ "$(grep -c '^RetroAchievements: no list in this run' "$scratch/nolist.log")" = 1 ] \
  && ok "without a list from RetroAchievements the build says so in one line" || bad "without a list from RetroAchievements the build says so in one line" "$(cat "$scratch/nolist.log")"
diff -r "$scratch/out-before" "$out2" > /dev/null && diff -r "$scratch/state-before" "$state" > /dev/null && [ -z "$(find "$out2" "$state" -type f -newer "$scratch/stamp-nolist")" ] \
  && ok "without a list the hacks table and the state stay as the last run left them, no file written" || bad "without a list the hacks table and the state stay as the last run left them, no file written"

# A game whose date moved, with no new answer, keeps its rows and is marked to be asked for again.
moved=$scratch/moved
cp -R "$fixtures" "$moved"
rm -rf "$moved/ra/gba"
jq 'map(if .ID == 102 then .DateModified = "2027-01-01 00:00:00" else . end)' "$fixtures/ra/gba.json" > "$moved/ra/gba.json"
env -u RA_API_KEY OUT=$out2 RA_STATE=$state SYSTEMS=gba "$root/build.sh" "$moved" > /dev/null 2>&1
[ "$(awk -F '\t' '$1 == 102 { print $2 "/" $4 }' "$state/gba.tsv")" = "?/ffffffffffff" ] && expect "$out2/gba-hacks.tsv" kind md5 ffffffffffff hack \
  && ok "a changed game with no new answer keeps its rows and is marked to be asked for again" || bad "a changed game with no new answer keeps its rows and is marked to be asked for again" "$(cat "$state/gba.tsv")"
# The same lists and answers as before put everything back.
env -u RA_API_KEY OUT=$out2 RA_STATE=$state SYSTEMS=gba "$root/build.sh" "$fixtures" > /dev/null 2>&1
[ -z "$(awk -F '\t' '$2 == "?"' "$state/gba.tsv")" ] && ok "the answers of a later run make the games fresh again" || bad "the answers of a later run make the games fresh again"

# The calls: with the stand-in curl, a run asks for the list once, and for a game only when it is new or changed.
stub=$root/tests/fixtures/bin
key=made-up-key-0123
calls() { # folder, state folder, extra settings...: runs fetch.sh against the stand-in, prints the calls it made
  local folder=$1 kept=$2; shift 2
  rm -rf "$folder" "$scratch/stub"
  mkdir -p "$scratch/stub"
  cp -R "$fixtures" "$folder"
  rm -rf "$folder/ra"
  env PATH="$stub:$PATH" STUB_ROOT="$fixtures/ra" STUB_TMP="$scratch/stub" STUB_KEY=$key RA_API_KEY=$key RA_PAUSE=0 GAMETDB=off \
    SYSTEMS=gba RA_STATE="$kept" "$@" "$root/fetch.sh" "$folder" > "$scratch/calls.log" 2>&1
  cat "$scratch/stub/calls" 2> /dev/null | tr '\n' ' '
}
[ "$(calls "$scratch/fetch1" "$state")" = "API_GetGameList.php?i=5&h=1 " ] \
  && ok "a run that has the state of a full build asks for the list and for no game" || bad "a run that has the state of a full build asks for the list and for no game" "$(calls "$scratch/fetch1" "$state")"
! grep -q "$key" "$scratch/stub/arguments" && ok "the key is not in any argument of curl" || bad "the key is not in any argument of curl"
[ "$(calls "$scratch/fetch2" "$scratch/no-state" | tr ' ' '\n' | grep -c 'GetGameHashes')" = 5 ] \
  && ok "a run with no state asks for the five games that may hold a hack or a patched file" || bad "a run with no state asks for the five games that may hold a hack or a patched file"
[ "$(calls "$scratch/fetch3" "$scratch/no-state" RA_MAX_CALLS=2 | tr ' ' '\n' | grep -c 'GetGameHashes')" = 2 ] && grep -q 'call limit' "$scratch/calls.log" \
  && ok "RA_MAX_CALLS stops the calls for games, and says so" || bad "RA_MAX_CALLS stops the calls for games, and says so"
jq 'map(if .ID == 104 then .DateModified = "2027-01-01 00:00:00" else . end) | map(if .ID == 101 then .Hashes += ["e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2"] else . end)' "$fixtures/ra/gba.json" > "$scratch/list-moved.json"
mkdir -p "$scratch/ra-moved/gba"
cp "$fixtures/ra/gba"/*.json "$scratch/ra-moved/gba/"
cp "$scratch/list-moved.json" "$scratch/ra-moved/gba.json"
[ "$(calls "$scratch/fetch4" "$state" STUB_ROOT="$scratch/ra-moved")" = "API_GetGameList.php?i=5&h=1 API_GetGameHashes.php?i=101 " ] \
  && ok "a game with one more hash is asked for again, and a changed game that cannot hold a hack is not" || bad "a game with one more hash is asked for again, and a changed game that cannot hold a hack is not" "$(calls "$scratch/fetch4" "$state" STUB_ROOT="$scratch/ra-moved")"
[ -s "$scratch/fetch1/ra/gba.json" ] && [ ! -e "$scratch/fetch1/ra/gba/101.json" ] && ok "the answers of a run are in its own folder only" || bad "the answers of a run are in its own folder only"
calls "$scratch/fetch5" "$scratch/no-state" STUB_429=once > /dev/null
[ -s "$scratch/fetch5/ra/gba.json" ] && grep -q 'asked for a pause' "$scratch/calls.log" && ok "a 429 is waited out and the call is made again" || bad "a 429 is waited out and the call is made again" "$(cat "$scratch/calls.log")"
calls "$scratch/fetch6" "$scratch/no-state" RA_API_KEY=another-made-up-key > /dev/null
[ ! -e "$scratch/fetch6/ra/gba.json" ] && grep -q 'RetroAchievements gave no list for gba' "$scratch/calls.log" \
  && ok "a key that is refused ends the step with a warning, not the run" || bad "a key that is refused ends the step with a warning, not the run" "$(cat "$scratch/calls.log")"
unset RA_API_KEY
calls "$scratch/fetch7" "$scratch/no-state" RA_API_KEY= > /dev/null
[ ! -e "$scratch/fetch7/ra" ] && grep -q '^RA_API_KEY is empty' "$scratch/calls.log" && [ ! -s "$scratch/stub/calls" ] \
  && ok "with no key no call is made and one line says so" || bad "with no key no call is made and one line says so" "$(cat "$scratch/calls.log")"

# GameTDB's data is part of the build unless GAMETDB=off, at its current metadat/gametdb path, and failed DAT fetches print the URL.
grep -q 'GAMETDB:-on' "$root/build.sh" && grep -q 'GAMETDB:-on' "$root/fetch.sh" \
  && ok "libretro's DS file made from GameTDB is used unless GAMETDB=off" || bad "libretro's DS file made from GameTDB is used unless GAMETDB=off"

datroot=$scratch/datroot
mkdir -p "$datroot/metadat/gametdb" "$scratch/dat-stub" "$scratch/dat-in"
cp -R "$fixtures/gba" "$scratch/dat-in/gba"
printf 'clrmamepro (\n\tname "gametdb"\n)\n' > "$datroot/metadat/gametdb/Nintendo - Nintendo DS.dat"
if env PATH="$stub:$PATH" STUB_DAT_ROOT="$datroot" STUB_TMP="$scratch/dat-stub" RA_API_KEY= GAMETDB=on \
  SYSTEMS=gba "$root/fetch.sh" "$scratch/dat-in" > "$scratch/dat-ok.log" 2>&1 \
  && grep -q 'metadat/gametdb/Nintendo%20-%20Nintendo%20DS.dat' "$scratch/dat-stub/urls" \
  && [ -s "$scratch/dat-in/gametdb.dat" ]; then
  ok "fetch.sh downloads GameTDB DS metadata from metadat/gametdb"
else
  bad "fetch.sh downloads GameTDB DS metadata from metadat/gametdb" "$(cat "$scratch/dat-stub/urls" 2> /dev/null) $(cat "$scratch/dat-ok.log" 2> /dev/null)"
fi

rm -rf "$scratch/dat-fail-stub" "$scratch/dat-fail-in"
mkdir -p "$scratch/dat-fail-stub" "$scratch/dat-fail-in"
cp -R "$fixtures/gba" "$scratch/dat-fail-in/gba"
if env PATH="$stub:$PATH" STUB_DAT_ROOT="$scratch/empty-datroot" STUB_TMP="$scratch/dat-fail-stub" RA_API_KEY= GAMETDB=on \
  SYSTEMS=gba "$root/fetch.sh" "$scratch/dat-fail-in" > "$scratch/dat-fail.log" 2>&1; then
  bad "fetch.sh reports the failing URL when a DAT returns 404" "fetch.sh exited 0"
else
  if grep -q 'https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/gametdb/Nintendo%20-%20Nintendo%20DS.dat' "$scratch/dat-fail.log" \
    && [ ! -e "$scratch/dat-fail-in/gametdb.dat.part" ]; then
    ok "fetch.sh reports the failing URL and cleans up .part when a DAT fetch fails"
  else
    bad "fetch.sh reports the failing URL and cleans up .part when a DAT fetch fails" "$(cat "$scratch/dat-fail.log")"
  fi
fi

# --- PlayStation (psx) Redump DAT parsing, serial/disc keys and auxiliary fetch paths -----------------------------------

psx_out=$scratch/psx-out
mkdir -p "$psx_out"
if OUT=$psx_out SYSTEMS=psx "$root/build.sh" "$fixtures" > "$scratch/psx.log" 2>&1; then
  ok "build.sh builds the psx Redump fixture"
else
  bad "build.sh builds the psx Redump fixture" "$(tail -n 3 "$scratch/psx.log")"
fi
if [ -f "$psx_out/psx.tsv" ]; then
  [ "$(head -n 1 "$psx_out/psx.tsv")" = "$(printf 'serial\tdisc\tname\tregion\trev\ttags\tyear\tpublisher\tgenres\tplayers\tkinds')" ] \
    && ok "psx fixture: header uses serial and disc key columns" || bad "psx fixture: header uses serial and disc key columns" "$(head -n 1 "$psx_out/psx.tsv")"
  [ "$(wc -l < "$psx_out/psx.tsv" | tr -d ' ')" = 11 ] \
    && ok "psx fixture: ten unique serial rows after revision dedup and invalid-serial filtering" || bad "psx fixture: ten unique serial rows after revision dedup and invalid-serial filtering" "$(wc -l < "$psx_out/psx.tsv") rows"
  expect "$psx_out/psx.tsv" name serial SLUS-00067 "Castle Night (USA)" \
    && expect "$psx_out/psx.tsv" year serial SLUS-00067 1997 \
    && expect "$psx_out/psx.tsv" publisher serial SLUS-00067 "Example Studios" \
    && expect "$psx_out/psx.tsv" genres serial SLUS-00067 "action|adventure" \
    && expect "$psx_out/psx.tsv" players serial SLUS-00067 1 \
    && expect "$psx_out/psx.tsv" kinds serial SLUS-00067 bts \
    && ok "psx fixture: multi-track entry deduplicates revisions and joins serial metadata" || bad "psx fixture: multi-track entry deduplicates revisions and joins serial metadata" "$(grep SLUS-00067 "$psx_out/psx.tsv")"
  expect "$psx_out/psx.tsv" disc serial SCUS-94101 1 \
    && expect "$psx_out/psx.tsv" genres serial SCUS-94101 rpg \
    && expect "$psx_out/psx.tsv" publisher serial SCUS-94101 "Seven Works" \
    && expect "$psx_out/psx.tsv" tags serial SCUS-94101 "" \
    && expect "$psx_out/psx.tsv" disc serial SCUS-94102 2 \
    && ok "psx fixture: dat.awk prefers Track 1 bin over cue for CRC joins and extracts distinct disc serials" || bad "psx fixture: dat.awk prefers Track 1 bin over cue for CRC joins and extracts distinct disc serials" "$(grep SCUS-9410 "$psx_out/psx.tsv")"
  expect "$psx_out/psx.tsv" disc serial SLES-01234 1 \
    && expect "$psx_out/psx.tsv" disc serial SLES-01234-d2 2 \
    && expect "$psx_out/psx.tsv" tags serial SLES-01234 "" \
    && ok "psx fixture: multi-disc game sharing one serial disambiguates Disc 2 as -d2" || bad "psx fixture: multi-disc game sharing one serial disambiguates Disc 2 as -d2" "$(grep SLES-01234 "$psx_out/psx.tsv")"
  expect "$psx_out/psx.tsv" genres serial SLES-05555-0 strategy \
    && expect "$psx_out/psx.tsv" genres serial SLES-05555-1 strategy \
    && ok "psx fixture: pre-suffixed disc serials stay intact and inherit base-serial metadata" || bad "psx fixture: pre-suffixed disc serials stay intact and inherit base-serial metadata" "$(grep SLES-05555 "$psx_out/psx.tsv")"
  expect "$psx_out/psx.tsv" rev serial SLUS-00594 "Rev 1" \
    && expect "$psx_out/psx.tsv" year serial SLUS-00594 1998 \
    && expect "$psx_out/psx.tsv" name serial SCUS-94900 "Bandicoot Run (USA)" \
    && expect "$psx_out/psx.tsv" year serial SCUS-94900 1996 \
    && expect "$psx_out/psx.tsv" publisher serial SCUS-94900 "Naughty Fox" \
    && expect "$psx_out/psx.tsv" genres serial SCUS-94900 platformer \
    && expect "$psx_out/psx.tsv" players serial SCUS-94900 1 \
    && expect "$psx_out/psx.tsv" region serial SLPS-01057 Japan \
    && expect "$psx_out/psx.tsv" tags serial SLPS-01057 "" \
    && expect "$psx_out/psx.tsv" players serial SLPS-01057 2 \
    && ok "psx fixture: normalizes serials, joins combined meta.dat, and derives missing Redump region" || bad "psx fixture: normalizes serials, joins combined meta.dat, and derives missing Redump region" "$(grep -E 'SLUS-00594|SCUS-94900|SLPS-01057' "$psx_out/psx.tsv")"
  [ ! -e "$psx_out/psx-hacks.tsv" ] \
    && ok "psx fixture: no empty hacks table is written for a Redump system without hacks lists" || bad "psx fixture: no empty hacks table is written for a Redump system without hacks lists"
else
  bad "psx fixture: psx.tsv was created"
fi

psx_datroot=$scratch/psx-datroot
mkdir -p "$psx_datroot/metadat/redump" "$scratch/psx-stub" "$scratch/psx-fetch-in/psx"
cp "$fixtures/psx/list.dat" "$psx_datroot/metadat/redump/Sony - PlayStation.dat"
cp "$fixtures/psx/meta.dat" "$psx_datroot/metadat/Sony - PlayStation.dat"
cp "$fixtures/psx/tree.json" "$scratch/psx-fetch-in/psx/tree.json"
if env PATH="$stub:$PATH" STUB_DAT_ROOT="$psx_datroot" STUB_TMP="$scratch/psx-stub" RA_API_KEY= GAMETDB=off \
  SYSTEMS=psx "$root/fetch.sh" "$scratch/psx-fetch-in" > "$scratch/psx-fetch.log" 2>&1 \
  && grep -q 'metadat/redump/Sony%20-%20PlayStation.dat' "$scratch/psx-stub/urls" \
  && grep -q 'metadat/Sony%20-%20PlayStation.dat' "$scratch/psx-stub/urls" \
  && ! grep -q 'metadat/meta/' "$scratch/psx-stub/urls" \
  && ! grep -q 'metadat/genre/Sony%20-%20PlayStation.dat' "$scratch/psx-stub/urls"; then
  ok "fetch.sh downloads psx Redump DAT from metadat/redump and combined meta DAT from metadat root"
else
  bad "fetch.sh downloads psx Redump DAT from metadat/redump and combined meta DAT from metadat root" "$(cat "$scratch/psx-stub/urls" 2> /dev/null) $(cat "$scratch/psx-fetch.log" 2> /dev/null)"
fi

# --- RetroAchievements console IDs, per-system ranks tables and determinism ---------------------------------------------

ra_bad=""
for pair in md:1 snes:3 gb:4 gba:5 gbc:6 nes:7 pce:8 sms:11 psx:12 lynx:13 ngp:14 ngpc:14 gg:15 nds:18 a2600:25 fbneo:27 vb:28 a7800:51 ws:53 wsc:53 dsi:78 fds:81; do
  sys=${pair%%:*}
  want_id=${pair#*:}
  got_id=$(awk -F '\t' -v k="$sys" '$1 == k { print $5 }' "$root/systems.tsv")
  [ "$got_id" = "$want_id" ] || ra_bad="$ra_bad $sys=$got_id(want:$want_id)"
done
[ -z "$ra_bad" ] && ok "systems.tsv enables verified RetroAchievements console IDs for all 22 core systems" \
  || bad "systems.tsv enables verified RetroAchievements console IDs for all 22 core systems" "$ra_bad"

# Build ranks for psx (custom-hash serial key + extended metrics), nes (headerless MD5 -> headered CRC), and gba (exact MD5).
ranks_in=$scratch/ranks-in
cp -R "$fixtures" "$ranks_in"
mkdir -p "$ranks_in/ra/gba/ext"
jq 'map(if .ID == 101 then . + {NumAchievements: 54, Points: 412} elif .ID == 104 then . + {NumAchievements: 20, Points: 180, NumDistinctPlayers: 3200, TrueRatio: 1.5} else . end)' \
  "$fixtures/ra/gba.json" > "$ranks_in/ra/gba.json"
cat > "$ranks_in/ra/gba/ext/101.json" <<'EOF'
{"ID":101,"Title":"Alpha Quest","ConsoleID":5,"NumAchievements":54,"NumDistinctPlayers":12400,"NumDistinctPlayersHardcore":9800,"Achievements":{"1":{"ID":1,"Points":100,"TrueRatio":245}}}
EOF
# Pad an unrelated extended record past Linux's 128 KiB MAX_ARG_STRLEN to prove build.sh passes RA maps by file, not argv.
awk 'BEGIN { printf "{\"ID\":9999,\"Title\":\"Pad\",\"ConsoleID\":5,\"Note\":\""; for (i = 0; i < 2000; i++) printf "%0100d", 0; printf "\"}\n" }' \
  > "$ranks_in/ra/gba/ext/9999.json"

r1=$scratch/ranks-out1
r2=$scratch/ranks-out2
rs1=$scratch/ranks-state1
rs2=$scratch/ranks-state2
mkdir -p "$r1" "$r2"
if OUT=$r1 RA_STATE=$rs1 SYSTEMS="gba psx nes" "$root/build.sh" "$ranks_in" > "$scratch/ranks1.log" 2>&1; then
  ok "build.sh emits per-system ranks tables alongside game tables"
else
  bad "build.sh emits per-system ranks tables alongside game tables" "$(tail -n 5 "$scratch/ranks1.log")"
fi

if [ -f "$r1/gba.ranks.tsv" ] && [ -f "$r1/psx.ranks.tsv" ] && [ -f "$r1/nes.ranks.tsv" ]; then
  want_hdr=$(printf 'key\tra_game_id\tplayers\tachievements\tpoints\ttrue_ratio\thardcore_players')
  [ "$(head -n 1 "$r1/gba.ranks.tsv")" = "$want_hdr" ] && [ "$(head -n 1 "$r1/psx.ranks.tsv")" = "$want_hdr" ] \
    && ok "ranks fixture: header matches expected 7-column schema" || bad "ranks fixture: header matches expected 7-column schema" "$(head -n 1 "$r1/gba.ranks.tsv")"
  expect "$r1/gba.ranks.tsv" ra_game_id key 11111111 101 \
    && expect "$r1/gba.ranks.tsv" players key 11111111 12400 \
    && expect "$r1/gba.ranks.tsv" achievements key 11111111 54 \
    && expect "$r1/gba.ranks.tsv" points key 11111111 412 \
    && expect "$r1/gba.ranks.tsv" true_ratio key 11111111 2.45 \
    && expect "$r1/gba.ranks.tsv" hardcore_players key 11111111 9800 \
    && expect "$r1/gba.ranks.tsv" players key 22222221 3200 \
    && expect "$r1/gba.ranks.tsv" true_ratio key 22222221 1.50 \
    && expect "$r1/gba.ranks.tsv" hardcore_players key 22222221 "" \
    && [ "$(wc -l < "$r1/gba.ranks.tsv" | tr -d ' ')" = 3 ] \
    && ok "ranks fixture: gba matches official ROMs by MD5, computes true_ratio from Achievements, and skips hacks/subsets" \
    || bad "ranks fixture: gba matches official ROMs by MD5, computes true_ratio from Achievements, and skips hacks/subsets" "$(cat "$r1/gba.ranks.tsv")"
  expect "$r1/psx.ranks.tsv" ra_game_id key SLUS-00067 5001 \
    && expect "$r1/psx.ranks.tsv" players key SLUS-00067 14820 \
    && expect "$r1/psx.ranks.tsv" true_ratio key SLUS-00067 2.45 \
    && expect "$r1/psx.ranks.tsv" hardcore_players key SLUS-00067 11250 \
    && expect "$r1/psx.ranks.tsv" ra_game_id key SCUS-94101 5002 \
    && expect "$r1/psx.ranks.tsv" ra_game_id key SCUS-94102 5002 \
    && expect "$r1/psx.ranks.tsv" players key SCUS-94102 25400 \
    && [ "$(wc -l < "$r1/psx.ranks.tsv" | tr -d ' ')" = 4 ] \
    && ok "ranks fixture: psx matches serial keys across aliases and multi-disc entries, excluding subsets/hacks/zeros" \
    || bad "ranks fixture: psx matches serial keys across aliases and multi-disc entries, excluding subsets/hacks/zeros" "$(cat "$r1/psx.ranks.tsv")"
  expect "$r1/nes.ranks.tsv" ra_game_id key 99000001 7001 \
    && expect "$r1/nes.ranks.tsv" players key 99000001 42000 \
    && expect "$r1/nes.ranks.tsv" true_ratio key 99000001 1.75 \
    && ok "ranks fixture: nes resolves headerless RA MD5 to headered nes.tsv CRC key" \
    || bad "ranks fixture: nes resolves headerless RA MD5 to headered nes.tsv CRC key" "$(cat "$r1/nes.ranks.tsv")"

  # Byte-for-byte determinism across separate runs and gzip mtime=0 check.
  sleep 1
  OUT=$r2 RA_STATE=$rs2 SYSTEMS="gba psx nes" "$root/build.sh" "$ranks_in" > /dev/null 2>&1
  mtime_hex=$(od -An -tx1 -j4 -N4 "$r1/gba.ranks.tsv.gz" | tr -d ' \n')
  cmp -s "$r1/gba.ranks.tsv" "$r2/gba.ranks.tsv" \
    && cmp -s "$r1/gba.ranks.tsv.gz" "$r2/gba.ranks.tsv.gz" \
    && cmp -s "$r1/psx.ranks.tsv.gz" "$r2/psx.ranks.tsv.gz" \
    && cmp -s "$r1/ranks.index.tsv" "$r2/ranks.index.tsv" \
    && [ "$mtime_hex" = "00000000" ] \
    && ok "ranks fixture: .ranks.tsv.gz is byte-for-byte reproducible with gzip mtime=0" \
    || bad "ranks fixture: .ranks.tsv.gz is byte-for-byte reproducible with gzip mtime=0" "mtime=$mtime_hex"

  # Backward compatibility of index.tsv + separate ranks.index.tsv.
  [ "$(head -n 1 "$r1/index.tsv")" = "$(printf 'table\trows\tsha256\tbytes\tpacked')" ] \
    && ! grep -q '\.ranks' "$r1/index.tsv" \
    && [ "$(tail -n +2 "$r1/index.tsv" | cut -f 1 | tr '\n' ' ')" = "gba gba-hacks nes psx " ] \
    && [ "$(head -n 1 "$r1/ranks.index.tsv")" = "$(printf 'table\trows\tsha256\tbytes\tpacked')" ] \
    && [ "$(tail -n +2 "$r1/ranks.index.tsv" | cut -f 1 | tr '\n' ' ')" = "gba.ranks nes.ranks psx.ranks " ] \
    && ok "ranks fixture: index.tsv remains backward-compatible and ranks.index.tsv manifests ranks tables" \
    || bad "ranks fixture: index.tsv remains backward-compatible and ranks.index.tsv manifests ranks tables" "$(cat "$r1/index.tsv") --- $(cat "$r1/ranks.index.tsv" 2> /dev/null)"

  # Offline run without RA answers preserves existing ranks tables and ranks state byte-for-byte.
  ranks_nolist=$scratch/ranks-nolist
  cp -R "$ranks_in" "$ranks_nolist"
  rm -rf "$ranks_nolist/ra"
  cp "$r1/psx.ranks.tsv.gz" "$scratch/psx.ranks.before.gz"
  cp "$rs1/ranks/psx.tsv" "$scratch/psx.ranks.state.before"
  env -u RA_API_KEY OUT=$r1 RA_STATE=$rs1 SYSTEMS="psx" "$root/build.sh" "$ranks_nolist" > /dev/null 2>&1
  cmp -s "$scratch/psx.ranks.before.gz" "$r1/psx.ranks.tsv.gz" \
    && cmp -s "$scratch/psx.ranks.state.before" "$rs1/ranks/psx.tsv" \
    && grep -q '^psx\.ranks	' "$r1/ranks.index.tsv" \
    && ok "ranks fixture: offline build without RA list preserves existing ranks tables and state" \
    || bad "ranks fixture: offline build without RA list preserves existing ranks tables and state"
else
  bad "ranks fixture: expected gba.ranks.tsv, psx.ranks.tsv, nes.ranks.tsv to be created"
fi

# Fetch rate-limit & deduplication tests for expanded RA systems:
# 1. Shared console IDs (ngp & ngpc = 14) call API_GetGameList once.
rm -rf "$scratch/ra-shared" "$scratch/ra-shared-stub"
mkdir -p "$scratch/ra-shared/ngp" "$scratch/ra-shared/ngpc" "$scratch/ra-shared-stub" "$scratch/ra-shared-root"
cp "$fixtures/nes/list.dat" "$scratch/ra-shared/ngp/list.dat"
cp "$fixtures/nes/tree.json" "$scratch/ra-shared/ngp/tree.json"
cp "$fixtures/nes/list.dat" "$scratch/ra-shared/ngpc/list.dat"
cp "$fixtures/nes/tree.json" "$scratch/ra-shared/ngpc/tree.json"
for item in genre publisher releaseyear maxusers; do
  printf 'clrmamepro (\n\tname "%s"\n)\n' "$item" > "$scratch/ra-shared/ngp/$item.dat"
  printf 'clrmamepro (\n\tname "%s"\n)\n' "$item" > "$scratch/ra-shared/ngpc/$item.dat"
done
printf 'clrmamepro (\n\tname "hacks"\n)\n' > "$scratch/ra-shared/ngpc/hacks.dat"
printf '[]\n' > "$scratch/ra-shared-root/console-14.json"
env PATH="$stub:$PATH" STUB_ROOT="$scratch/ra-shared-root" STUB_TMP="$scratch/ra-shared-stub" STUB_KEY=$key \
  RA_API_KEY=$key RA_PAUSE=0 GAMETDB=off SYSTEMS="ngp ngpc" RA_STATE="$scratch/no-state" \
  "$root/fetch.sh" "$scratch/ra-shared" > "$scratch/ra-shared.log" 2>&1
[ "$(grep -c '^API_GetGameList\.php?i=14&h=1$' "$scratch/ra-shared-stub/calls" 2> /dev/null)" = 1 ] \
  && ok "fetch.sh deduplicates API_GetGameList calls across systems sharing an RA console ID" \
  || bad "fetch.sh deduplicates API_GetGameList calls across systems sharing an RA console ID" "$(cat "$scratch/ra-shared-stub/calls" 2> /dev/null)"

# 2. Non-hacks RA system (psx) fetches GetGameList + GetGameExtended (not GetGameHashes), and skips unchanged games once cached in ra-state/ranks.
rm -rf "$scratch/ra-psx-in" "$scratch/ra-psx-stub" "$scratch/ra-psx-root"
mkdir -p "$scratch/ra-psx-in" "$scratch/ra-psx-stub" "$scratch/ra-psx-root/ext"
cp -R "$fixtures/psx" "$scratch/ra-psx-in/psx"
cp "$fixtures/ra/psx.json" "$scratch/ra-psx-root/console-12.json"
cp "$fixtures/ra/psx/ext/5001.json" "$scratch/ra-psx-root/ext/5001.json"
env PATH="$stub:$PATH" STUB_ROOT="$scratch/ra-psx-root" STUB_TMP="$scratch/ra-psx-stub" STUB_KEY=$key \
  RA_API_KEY=$key RA_PAUSE=0 GAMETDB=off SYSTEMS=psx RA_STATE="$scratch/no-state" \
  "$root/fetch.sh" "$scratch/ra-psx-in" > "$scratch/ra-psx1.log" 2>&1
psx_calls1=$(tr '\n' ' ' < "$scratch/ra-psx-stub/calls" 2> /dev/null)
[ "$psx_calls1" = "API_GetGameList.php?i=12&h=1 API_GetGameExtended.php?i=5001 " ] \
  && [ -s "$scratch/ra-psx-in/ra/psx/ext/5001.json" ] \
  && ok "fetch.sh fetches GetGameExtended only for games missing players and never calls GetGameHashes for non-hacks systems" \
  || bad "fetch.sh fetches GetGameExtended only for games missing players and never calls GetGameHashes for non-hacks systems" "$psx_calls1"

rm -rf "$scratch/ra-psx-in2" "$scratch/ra-psx-stub2"
mkdir -p "$scratch/ra-psx-in2" "$scratch/ra-psx-stub2"
cp -R "$fixtures/psx" "$scratch/ra-psx-in2/psx"
env PATH="$stub:$PATH" STUB_ROOT="$scratch/ra-psx-root" STUB_TMP="$scratch/ra-psx-stub2" STUB_KEY=$key \
  RA_API_KEY=$key RA_PAUSE=0 GAMETDB=off SYSTEMS=psx RA_STATE="$rs1" \
  "$root/fetch.sh" "$scratch/ra-psx-in2" > "$scratch/ra-psx2.log" 2>&1
psx_calls2=$(tr '\n' ' ' < "$scratch/ra-psx-stub2/calls" 2> /dev/null)
[ "$psx_calls2" = "API_GetGameList.php?i=12&h=1 " ] \
  && ok "fetch.sh skips GetGameExtended for games already cached in ra-state/ranks with unchanged DateModified" \
  || bad "fetch.sh skips GetGameExtended for games already cached in ra-state/ranks with unchanged DateModified" "$psx_calls2"

# Malformed RA input rejection tests:
bad_ra_case() {
  local label=$1 dir=$scratch/bad-$2
  rm -rf "$dir" "$dir-out" "$dir-state"
  cp -R "$ranks_in" "$dir"
  mkdir -p "$dir-out" "$dir-state"
  shift 2
  "$@" "$dir"
  if OUT="$dir-out" RA_STATE="$dir-state" SYSTEMS=gba "$root/build.sh" "$dir" > "$dir.log" 2>&1; then
    bad "malformed RA input rejected: $label" "build.sh unexpectedly succeeded"
  else
    [ ! -e "$dir-out/gba.ranks.tsv" ] && ok "malformed RA input rejected: $label" \
      || bad "malformed RA input rejected: $label" "wrote output despite error"
  fi
}
bad_ra_case "non-array game list" nonarr bash -c 'printf "%s\n" "{\"message\":\"error\"}" > "$1/ra/gba.json"' _
bad_ra_case "console ID mismatch" cid bash -c 'jq "map(.ConsoleID = 99)" "$1/ra/gba.json" > "$1/ra/gba.tmp" && mv "$1/ra/gba.tmp" "$1/ra/gba.json"' _
bad_ra_case "negative points" negpts bash -c 'jq "map(if .ID == 101 then .Points = -5 else . end)" "$1/ra/gba.json" > "$1/ra/gba.tmp" && mv "$1/ra/gba.tmp" "$1/ra/gba.json"' _
bad_ra_case "negative true_ratio" negratio bash -c 'jq "map(if .ID == 104 then .TrueRatio = -1.2 else . end)" "$1/ra/gba.json" > "$1/ra/gba.tmp" && mv "$1/ra/gba.tmp" "$1/ra/gba.json"' _
bad_ra_case "mismatched extended game ID" badext bash -c 'printf "%s\n" "{\"ID\":999,\"NumDistinctPlayers\":10}" > "$1/ra/gba/ext/101.json"' _
bad_ra_case "corrupt ranks state file" badstate bash -c 'mkdir -p "$1-state/ranks" && printf "game\tmodified\tplayers\tachievements\tpoints\ttrue_ratio\thardcore_players\nbadid\t-\t10\t5\t50\t1.00\t5\n" > "$1-state/ranks/gba.tsv"' _

# --- The workflow and the scripts ---------------------------------------------------------------------------------------

wf=$root/.github/workflows/update.yml
test_wf=$root/.github/workflows/test.yml
grep -q "cron:" "$wf" && grep -q "workflow_dispatch" "$wf" && grep -q "allow_shrink" "$wf" && grep -q "concurrency:" "$wf" \
  && ok "the workflow runs daily and by hand, one at a time" || bad "the workflow runs daily and by hand, one at a time"
grep -q '^  push:$' "$test_wf" && grep -q '^      - main$' "$test_wf" && grep -q '^  pull_request:$' "$test_wf" \
  && grep -q '^  workflow_dispatch:$' "$test_wf" && grep -q '^  workflow_call:$' "$test_wf" \
  && ok "the tests run for main pushes, pull requests, manual runs and the update" || bad "the tests run for main pushes, pull requests, manual runs and the update"
grep -q '^  contents: read$' "$test_wf" && grep -q '^    runs-on: ubuntu-24.04$' "$test_wf" && grep -q '^        run: bash tests/run.sh$' "$test_wf" \
  && ! grep -q -e 'secrets\.' -e 'RA_API_KEY' -e 'TABLE_SIGNING_KEY' "$test_wf" \
  && ok "the test job is read-only on the fixed runner and names no secret" || bad "the test job is read-only on the fixed runner and names no secret"
grep -q '^  test:$' "$wf" && grep -q '^    uses: ./.github/workflows/test.yml$' "$wf" && grep -q '^    needs: test$' "$wf" \
  && ok "the update job needs the tests of the same run" || bad "the update job needs the tests of the same run"
grep -q 'git status --porcelain -- tables ra-state' "$wf" && grep -q "The tables are unchanged" "$wf" \
  && ok "the workflow commits only when a table or the state changed" || bad "the workflow commits only when a table or the state changed"
! grep -q -e 'actions/cache' -e 'ra-cache' -e 'RA_CACHE' "$wf" && grep -q 'git add tables ra-state' "$wf" && grep -q 'runs-on: ubuntu-24.04' "$wf" \
  && ok "the workflow keeps RetroAchievements' rows in the repository and no answer anywhere, on a fixed runner image" || bad "the workflow keeps RetroAchievements' rows in the repository and no answer anywhere, on a fixed runner image"
[ -z "$(git -C "$root" grep -l -e '"Patch''Url"' -e '"Hash''es"' -- . ':!tests/fixtures' 2> /dev/null)" ] \
  && ok "no raw RetroAchievements answer is tracked outside the made-up ones of the tests" || bad "no raw RetroAchievements answer is tracked outside the made-up ones of the tests"
secrets=$(grep -o 'secrets\.[A-Z_]*' "$wf" | sort -u | tr '\n' ' ')
[ "$secrets" = "secrets.RA_API_KEY secrets.TABLE_SIGNING_KEY " ] && ok "the workflow reads only the two keys of its design from secrets" || bad "the workflow reads only the two keys of its design from secrets" "$secrets"
! grep -q -i -w -e 'GITHUB_TOKEN' -e 'github\.token' -e 'PAT' "$wf" && ok "the workflow uses no token of its own" || bad "the workflow uses no token of its own"
for script in build.sh fetch.sh tests/run.sh; do
  bash -n "$root/$script" 2> /dev/null && ok "$script is valid bash" || bad "$script is valid bash"
done
# The runner's jq 1.7 refuses a field read straight after a question mark, as in `capture("x")?.e`.
! grep -q -E '[])]\?\.[A-Za-z_]' "$root"/*.jq "$root"/*.sh \
  && ok "no jq program reads a field straight after a question mark" || bad "no jq program reads a field straight after a question mark"
[ "$(wc -c < "$root/LICENSE" | tr -d ' ')" = 35149 ] && ok "LICENSE is the GPL-3.0 text" || bad "LICENSE is the GPL-3.0 text"
credits=$(awk '/^## Credits/ { on = 1; next } /^## / { on = 0 } on' "$root/README.md")
missing=""
for source in 'libretro-database' 'No-Intro' 'Redump' 'GameTDB' 'RetroAchievements' 'libretro-thumbnails'; do
  grep -q "^- \*\*$source\*\*.*https*://" <<< "$credits" || missing="$missing $source"
done
[ -z "$missing" ] && grep -q 'https://www.gametdb.com>' <<< "$credits" && ok "the README credits each source with its address, and links GameTDB" || bad "the README credits each source with its address, and links GameTDB" "$missing"
grep -q 'ranks\.index\.tsv' "$root/README.md" && grep -q '<key>\.ranks\.tsv' "$root/README.md" && grep -q 'Optical discs (`psx`)' "$root/README.md" \
  && ok "the README documents psx serial lookup and per-system ranks tables" || bad "the README documents psx serial lookup and per-system ranks tables"
grep -q 'tables/ranks\.index\.tsv' "$wf" \
  && ok "the workflow signs tables/ranks.index.tsv when present" || bad "the workflow signs tables/ranks.index.tsv when present"
grep -Eq 'uses:[[:space:]]*actions/checkout@[0-9a-f]{40}\b' "$test_wf" \
  && ! grep -Eq 'uses:[[:space:]]*actions/checkout@v[0-9]' "$test_wf" \
  && grep -Eq 'uses:[[:space:]]*actions/checkout@[0-9a-f]{40}\b' "$wf" \
  && ! grep -Eq 'uses:[[:space:]]*actions/checkout@v[0-9]' "$wf" \
  && ok "both workflows pin actions/checkout to a 40-hex commit SHA" \
  || bad "both workflows pin actions/checkout to a 40-hex commit SHA"
awk '
  /^permissions:/ { top = 1; next }
  top && /^  contents: read$/ { top_read = 1; top = 0; next }
  top && /^[^ ]/ { top = 0 }
  /^  update:/ { in_update = 1; next }
  in_update && /^  [^ ]/ { in_update = 0 }
  in_update && /^    permissions:/ { upd_perm = 1; next }
  upd_perm && /^      contents: write$/ { upd_write = 1; upd_perm = 0; next }
  upd_perm && /^    [^ ]/ { upd_perm = 0 }
  END { exit !(top_read && upd_write) }
' "$wf" && ! grep -q '^  contents: write$' "$wf" \
  && ok "update.yml sets top-level contents: read and scopes contents: write strictly to the update job" \
  || bad "update.yml sets top-level contents: read and scopes contents: write strictly to the update job"
grep -q 'openssl pkeyutl -verify -pubin -inkey table\.pub -rawin -in "\$file" -sigfile "\$file\.sig"' "$wf" \
  && ! grep -q 'openssl pkeyutl -verify -inkey "\$key"' "$wf" \
  && ok "update.yml verifies generated signatures against table.pub rather than the private key" \
  || bad "update.yml verifies generated signatures against table.pub rather than the private key"
awk '
  /\.\/build\.sh/ { build_line = NR }
  /bash tests\/run\.sh/ { test_line = NR }
  /git push/ { push_line = NR }
  END { exit !(build_line > 0 && test_line > build_line && push_line > test_line) }
' "$wf" \
  && ok "update.yml runs bash tests/run.sh after ./build.sh and before git push" \
  || bad "update.yml runs bash tests/run.sh after ./build.sh and before git push"
# Single-line markdown check on README.md: no hard-wrapped paragraphs or list items.
wrapped=$(awk '
  /^```/ { fence = !fence; prev = ""; next }
  fence { next }
  /^[ \t]*$/ { prev = ""; next }
  /^(#|\||<)/ { prev = ""; next }
  {
    if (prev == "para") { print NR; exit }
    if (prev == "list" && $0 !~ /^(- |\* |[0-9]+\. )/) { print NR; exit }
    prev = ($0 ~ /^(- |\* |[0-9]+\. )/) ? "list" : "para"
  }
' "$root/README.md")
[ -z "$wrapped" ] && ok "README.md keeps every paragraph and list item on one single line" || bad "README.md keeps every paragraph and list item on one single line" "wrapped near line $wrapped"
empty_cells=$(awk '
  /^```/ { fence = !fence; next }
  fence || !/^\|/ { next }
  /^\|[[:space:]:|-]+\|$/ { next }
  {
    line = $0
    gsub(/\\\|/, "/", line)
    sub(/^\|/, "", line)
    sub(/\|$/, "", line)
    n = split(line, cells, "|")
    for (i = 1; i <= n; i++) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", cells[i])
      if (cells[i] == "" || tolower(cells[i]) ~ /^(same|as above|see above|ditto|as [0-9]+)$/) {
        print NR ":" i
        exit
      }
    }
  }
' "$root/README.md")
[ -z "$empty_cells" ] && ok "README.md tables have no empty or lazy cells" || bad "README.md tables have no empty or lazy cells" "line:col $empty_cells"
! grep -q -e 'retro-info' -e 'RA_CACHE' "$root"/README.md "$root"/*.sh "$root"/*.jq "$root/.github/workflows/update.yml" \
  && grep -q '^# retro-games-info' "$root/README.md" && ok "the repository is named retro-games-info and nothing still uses the old name" || bad "the repository is named retro-games-info and nothing still uses the old name"
# Construct private tokens via octal escapes so this file stays free of literal workspace names.
tok_ws=$(printf '\150\165\142\063\144')
tok_app=$(printf '\153\147\142')
tok_ledger=$(printf '\142\141\143\153\154\157\147')
private_re="/Us""ers/|/ho""me/|${tok_ws}|${tok_app}|(^|[^A-Za-z0-9_])${tok_ledger}/|TA""SK-[0-9]+|deci""sion-[0-9]+|(^|[^A-Za-z0-9])q""-[a-z0-9]{6}([^A-Za-z0-9]|$)|(^|[^A-Za-z0-9_])(Way [A-E]|way_[a-e])([^A-Za-z0-9_]|$)"
private=$(grep -R -l -E --exclude-dir=.git "$private_re" "$root" \
  --include='*.sh' --include='*.jq' --include='*.awk' --include='*.md' --include='*.yml' --include='*.tsv' --include='*.json' 2> /dev/null)
[ -z "$private" ] && ok "nothing private or internal is in the repository's text files" || bad "nothing private or internal is in the repository's text files" "$private"

echo
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
