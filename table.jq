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
  # GameTDB's file, when it is given, joins by game code.
  | (field("gametdb")) as $tdb
  | ($tdb | map(select(.crc != "")) | INDEX(.crc)) as $tdb_by_crc
  | (["genre", "publisher", "year", "users"] | map({key: ., value: by($tdb; "serial"; .)}) | from_entries) as $by_code
  | $games | map(
      . as $g
      | ($g.serial | code) as $code0
      | (if ($shared | index($code0)) then "" else $code0 end) as $code
      | def pick($f): $by_crc[$f][$g.crc] // $by_code[$f][$g.serial] // $tdb_by_crc[$g.crc][$f] // "";
        ($g.name | [match("\\(([^()]*)\\)"; "g").captures[0].string]) as $parens
      | ($g.region | split(" / ") | join(",")) as $region
      | ($parens | map(select(revision)) | first // "") as $rev
      | ([$parens[] | select(. != ($g.region | split(" / ") | join(", ")) and (languages | not) and (revision | not))] | join("|")) as $tags
      | ([folders[] | . as [$kind, $folder] | select($index[$folder][$g.name | clean]) | $kind] | join("")) as $kinds
      | {code: $code, crc: $g.crc, romset: ($g.rom | sub("\\.[^.]*$"; "") | ascii_downcase), md5: $g.md5[:$digits], size: $g.size, name: $g.name,
         region: $region, rev: $rev, tags: $tags,
         year: (pick("year") | if . == "" then $g.year else . end),
         publisher: (pick("publisher") | if . == "" then $g.publisher else . end), genres: (pick("genre") | genres), players: pick("users"), kinds: $kinds,
         valid: ((($g.crc | test("^[0-9a-f]{8}$")) or ($c | index("crc") | not)) and (($g.md5 | test("^[0-9a-f]{32}$")) or ($c | index("md5") | not))
                 and (($g.rom != "") or ($c | index("romset") | not)))})
  | .[] | select(.valid)
  | . as $row | [$c[] as $k | $row[$k] | tostring] | join("\t")
