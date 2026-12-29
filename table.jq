# The rows of one system's games table.
# $dats: one line per game of the system's DATs (label, name, serial, crc, md5, size, region, genre, publisher, year,
# users, rom name, description). $tree: the file list of the system's thumbnails. $cols: the columns to write, spelled as
# in the table's first line and separated by spaces. $digits: how many digits of the MD5 the md5 column keeps. $only: which ROM files the table
# holds, by extension: empty for all, "ext" for those with it, "!ext" for those without it.

def strip: sub("^\\s+"; "") | sub("\\s+$"; "");

def tidy: gsub("[\u0001-\u001f\u007f-\u009f]+"; " ") | strip;

# A file name in the thumbnails: each of & * / : ` " < > ? \ | written as _.
def clean: gsub("[&*/:`\"<>?\\\\|]"; "_");

def folders: [["b", "Named_Boxarts"], ["t", "Named_Titles"], ["s", "Named_Snaps"]];

# libretro's genre words as the app's genre keys; a word with no key is left out.
def genre_key: {
  "Action": "action", "Adventure": "adventure", "Beat'em Up": "fighting", "Board": "board", "Card": "board",
  "Casual Game": "arcade", "Dancing": "music", "Educational": "education", "Fighting": "fighting",
  "Gambling": "board", "Hunting and Fishing": "sports", "Interactive Fiction": "adventure", "Mini Games": "party",
  "Music": "music", "Pinball": "arcade", "Platform": "platformer", "Puzzle": "puzzle", "Quiz": "puzzle",
  "Racing": "racing", "Role-playing (RPG)": "rpg", "Shoot'em Up": "shooter", "Shooter": "shooter",
  "Simulation": "simulation", "Sports": "sports", "Sports with Animals": "sports", "Strategy": "strategy",
  "Survival Horror": "adventure", "Thinking": "puzzle"
}[.];

def genre_order: ["action", "adventure", "arcade", "board", "education", "fighting", "music", "party", "platformer",
                  "puzzle", "racing", "rpg", "shooter", "simulation", "sports", "strategy"];

def genres: split(" / ") | map(genre_key | select(. != null)) as $keys | [genre_order[] | select(. as $k | $keys | index($k))] | join("|");

# A game code is four capitals or digits; any other serial is no code.
def code: if test("^[A-Z0-9]{4}$") then . else "" end;

# Canonical optical disc serial: first listed serial, uppercase, XXXX_NNN.NN / XXXXNNNNN / XXXX NNNNN -> XXXX-NNNNN.
def norm_serial:
  tidy | ((split(",")[0] // "") | (split("/")[0] // "") | strip | ascii_upcase)
  | if test("^[A-Z]{4}_[0-9]{2,3}\\.[0-9]{2,3}(-[0-9A-Z]+)?$") then
      sub("_"; "-") | sub("\\."; "")
    elif test("^[A-Z]{4}[0-9]{5}$") then
      "\(.[:4])-\(.[4:])"
    elif test("^[A-Z]{2,6} [0-9A-Z]{3,8}$") then
      sub(" "; "-")
    else . end;

def valid_serial:
  test("^[A-Z0-9]{2,6}-[A-Z0-9]{3,8}(-[A-Z0-9]+)?$") and (test("^(0+-0+|X+-X+)$") | not);

# Base serial without a trailing multi-disc suffix ("-0", "-1", "-d2").
def base_serial:
  if test("^[A-Z0-9]+-[A-Z0-9]+-d?[0-9]+$") then sub("-d?[0-9]+$"; "") else . end;

# A disc number from "(Disc 2)" or "(Disk 2)" in the name.
def disc_num:
  ([match("\\((Disc|Disk) ([0-9A-Za-z]+)\\)"; "g").captures[1].string] | first) // "";

def disc_tag: test("^(Disc|Disk) [0-9A-Za-z]+$");

# Whether a parenthetical tag is a Redump region list (used when a Redump DAT omits a top-level region field).
def redump_region:
  (. != "") and (split(", ") | all(test("^(USA|Europe|Japan|World|Asia|Australia|Brazil|Canada|China|France|Germany|Italy|Korea|Netherlands|Poland|Portugal|Russia|Scandinavia|Spain|Sweden|Taiwan|UK|Latin America|Hong Kong)$")));

# A tag in the name that names a revision: "Rev 1", "Rev A", "v1.1".
def revision: test("^(Rev [0-9A-Za-z]+|[vV][0-9][0-9A-Za-z.]*)$");

# A tag in the name that lists languages: "En", "En,Fr,De", "En,Fr+En,Es".
def languages: test("^[A-Z][a-z](-[A-Za-z]+)?([,+][A-Z][a-z](-[A-Za-z]+)?)*$");

def extension: ascii_downcase | (capture("\\.(?<e>[a-z0-9]+)$")? | .e) // "";

def wanted($only):
  if $only == "" then true
  elif $only[:1] == "!" then extension != $only[1:]
  else extension == $only end;

($cols | split(" ")) as $c
| if $tree[0].truncated != false or ($tree[0].tree | type) != "array" then error("the thumbnails' file list is cut short") else . end
| (reduce ($tree[0].tree[] | select(.type == "blob")
      | (.path | capture("^(?<folder>Named_(Boxarts|Titles|Snaps))/(?<name>.*)\\.png$")?) // empty) as $file
    ({}; .[$file.folder][$file.name] = true)) as $index
| ($dats | split("\n") | map(select(. != "") | split("\t")
    | {label: .[0], name: (.[1] | tidy), serial: .[2], crc: .[3], md5: .[4], size: .[5], region: .[6], genre: .[7],
       publisher: (.[8] | tidy), year: .[9], users: .[10], rom: .[11]})) as $lines
| ($lines | map(select(.label == "list" and .name != ""))) as $listed
# A code that many games share names no title.
| ($listed | map(.serial | code | select(. != "")) | group_by(.) | map(select(length > 20) | .[0])) as $shared
| ($listed | map(select(.rom | wanted($only)))) as $games
| def field($name): [$lines[] | select(.label == $name)];
  # Per key, the first value a list gives for its field.
  def by($list; $key; $field): reduce ($list[] | select(.[$key] != "" and .[$field] != "")) as $e ({}; if has($e[$key]) then . else .[$e[$key]] = $e[$field] end);
  ([["genre", "genre"], ["publisher", "publisher"], ["releaseyear", "year"], ["maxusers", "users"]]
     | map({key: .[1], value: by(field(.[0]); "crc"; .[1])}) | from_entries) as $by_crc
  | ([["genre", "genre"], ["publisher", "publisher"], ["releaseyear", "year"], ["maxusers", "users"]]
     | map(. as [$lbl, $fld] | {key: $fld, value: by(field($lbl) | map(.serial |= norm_serial); "serial"; $fld)}) | from_entries) as $by_serial
  # Combined per-system metadata DAT (for example libretro's metadat/Sony - PlayStation.dat), joined by serial.
  | (["genre", "publisher", "year", "users"] | map({key: ., value: by(field("meta") | map(.serial |= norm_serial); "serial"; .)}) | from_entries) as $meta_by_serial
  # GameTDB's file, when it is given, joins by game code.
  | (field("gametdb")) as $tdb
  | ($tdb | map(select(.crc != "")) | INDEX(.crc)) as $tdb_by_crc
  | (["genre", "publisher", "year", "users"] | map({key: ., value: by($tdb; "serial"; .)}) | from_entries) as $by_code
  | (($c | index("serial")) != null) as $has_serial
  | (($c | index("disc")) != null) as $has_disc
  | $games | map(
      . as $g
      | ($g.serial | code) as $code0
      | (if ($shared | index($code0)) then "" else $code0 end) as $code
      | ($g.serial | norm_serial) as $norm_serial
      | ($norm_serial | base_serial) as $base_serial
      | def pick($f): $by_crc[$f][$g.crc] // $by_serial[$f][$norm_serial] // $by_serial[$f][$base_serial] // $meta_by_serial[$f][$norm_serial] // $meta_by_serial[$f][$base_serial] // $by_code[$f][$g.serial] // $tdb_by_crc[$g.crc][$f] // "";
        ($g.name | [match("\\(([^()]*)\\)"; "g").captures[0].string]) as $parens
      | (if $g.region != "" then ($g.region | split(" / ") | join(", "))
         elif $has_serial and (($parens[0] // "") | redump_region) then $parens[0]
         else "" end) as $region_tag
      | ($region_tag | split(", ") | join(",")) as $region
      | ($g.name | disc_num) as $disc
      | ($parens | map(select(revision)) | first // "") as $rev
      | ([$parens[] | select(. != $region_tag and (languages | not) and (revision | not) and (($has_disc and disc_tag) | not))] | join("|")) as $tags
      | ([folders[] | . as [$kind, $folder] | select($index[$folder][$g.name | clean]) | $kind] | join("")) as $kinds
      | {code: $code, serial: $norm_serial, disc: $disc, crc: $g.crc, romset: ($g.rom | sub("\\.[^.]*$"; "") | ascii_downcase), md5: $g.md5[:$digits], size: $g.size, name: $g.name,
         region: $region, rev: $rev, tags: $tags,
         year: (pick("year") | if . == "" then $g.year else . end),
         publisher: (pick("publisher") | if . == "" then $g.publisher else . end), genres: (pick("genre") | genres), players: pick("users"), kinds: $kinds,
         valid: ((($g.crc | test("^[0-9a-f]{8}$")) or ($c | index("crc") | not)) and (($g.md5 | test("^[0-9a-f]{32}$")) or ($c | index("md5") | not))
                 and (($g.rom != "") or ($c | index("romset") | not)) and (($norm_serial | valid_serial) or ($has_serial | not)))})
  | map(select(.valid))
  | (if $has_serial and ($c | index("crc") | not) then
      group_by(.serial)
      | map(
          ([.[].disc | select(. != "")] | unique) as $discs
          | if ($discs | length) > 1 then
              map(if .disc != "" and .disc != "1" then .serial = "\(.serial)-d\(.disc)" else . end)
            else . end)
      | add // []
      | group_by(.serial)
      | map(
          sort_by([
            (if (.tags | test("(^|\\|)(Alt|Beta|Proto|Demo|Sample)(\\||$)")) then 1 else 0 end),
            (if .kinds != "" then 0 else 1 end),
            (if .rev == "" then 0 else 1 end),
            (.tags | length),
            .name
          ])
          | . as $grp
          | $grp[0]
          | .year = (if .year != "" then .year else ([$grp[].year | select(. != "")] | first // "") end)
          | .publisher = (if .publisher != "" then .publisher else ([$grp[].publisher | select(. != "")] | first // "") end)
          | .genres = (if .genres != "" then .genres else ([$grp[].genres | select(. != "")] | first // "") end)
          | .players = (if .players != "" then .players else ([$grp[].players | select(. != "")] | first // "") end)
          | .kinds = (if .kinds != "" then .kinds else ([$grp[].kinds | select(. != "")] | first // "") end)
        )
    else . end)
  | .[]
  | . as $row | [$c[] as $k | $row[$k] | tostring] | join("\t")
