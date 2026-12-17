# The rows of one system's hacks table: files that are not official dumps, such as hacks, translations and homebrew,
# and the new state of the system's RetroAchievements rows.
# $dats: one line per game of the system's DATs, as in table.jq. $ra: {"games": RetroAchievements' game list with hashes,
# or null when this run has none, "hashes": {game ID: the answer for that game}}. $state: the state file of the system
# as it stands (tab-separated, first line the header), the rows built from RetroAchievements so far.
# Output, one line each, tab-separated: "R", md5, code, kind, name, src: a row of the table, where md5 is the file's MD5
# cut to $digits, code the game code of the official game it is made from when its name leads there, kind what it is, name
# at most 64 characters, src lr for libretro's lists and ra for RetroAchievements; and "S", game, modified, hashes, md5,
# code, kind, name: a line of the new state, md5 cut to 12 digits. A game of the state is listed with the last date it
# was changed and its number of hashes, and holds no row when its md5 is empty. A modified of "?" marks a game whose
# rows are to be asked for again.

def strip: sub("^\\s+"; "") | sub("\\s+$"; "");

def tidy: gsub("[\u0001-\u001f\u007f-\u009f]+"; " ") | strip;

def code: if test("^[A-Z0-9]{4}$") then . else "" end;

def limit64: (.[:64] | strip) as $cut | if $cut == "" then "?" else $cut end;

# A file name without its extension.
def stem: sub("\\.[A-Za-z0-9]{1,4}$"; "");

# libretro's hack name without the author's tag; a translation keeps its language: "Game [T-En]".
def display:
  . as $name
  | ([match(" \\[(Hack|T-[A-Za-z]{2}) by [^\\]]*\\]$")] | first) as $tag
  | (if $tag == null then [$name, ""]
     else [$name[:$tag.offset], (if $tag.captures[0].string == "Hack" then "" else " [\($tag.captures[0].string)]" end)]
     end) as [$head, $suffix]
  | ((($head[:64 - ($suffix | length)] | sub("\\s+$"; "")) + $suffix) | strip) as $shown
  | if $shown == "" then $name[:64] | strip else $shown end;

# RetroAchievements marks a game's kind with a tag in its title: "~Hack~ Title".
def title_kind: {"Hack": "hack", "Homebrew": "homebrew", "Prototype": "prototype", "Unlicensed": "unlicensed",
                 "Demo": "demo", "Test Kit": "testkit"}[.];

# The folder of RetroAchievements' patch repository a patch lies in, as a kind:
# ".../RAPatches/raw/main/GBA/Translation/x.zip" and ".../RAPatches/raw/refs/heads/main/GBA/Hacks/x.zip".
def patch_kind:
  if . == null then null
  else ((capture("/RAPatches/(raw|blob)/(refs/heads/)?[^/]+/[^/]+/(?<kind>[^/]+)/")? | .kind) // null)
       | if . == null then null else ascii_downcase | if . == "hacks" then "hack" else . end end
  end;

($dats | split("\n") | map(select(. != "") | split("\t")
    | {label: .[0], name: (.[1] | tidy), serial: .[2], md5: .[4], rom: .[11]})) as $lines
| ($lines | map(select(.label == "list" and .name != ""))) as $official
| ($official | map({key: .md5, value: true}) | from_entries) as $known
| ($official | map(.md5[:12] | {key: ., value: true}) | from_entries) as $known12
| ($official | map(.serial | code | select(. != "")) | group_by(.) | map(select(length > 20) | .[0])) as $shared
| ($official | reverse | map({key: .name, value: (.serial | code)}) | from_entries) as $serial_of
# The code of the official game whose name leads a file's name, dropping the last bracket group until one fits.
| def base: stem | tidy | . as $full
    | def go($n): if ($serial_of[$n] // "") != "" then $serial_of[$n]
                  elif ($n | test(" \\([^()]*\\)$")) then go($n | sub(" \\([^()]*\\)$"; "")) else "" end;
      go($full) | if ($shared | index(.)) then "" else . end;
  ($lines | map(select((.label == "hacks" or .label == "homebrew") and (.md5 | test("^[0-9a-f]{32}$")) and .name != ""
      and ($known[.md5] | not)))) as $listed
| ([$listed[] | {md5: .md5, code: (.rom | base),
       kind: (if .label == "homebrew" then "homebrew" elif (.name | test(" \\[T-[A-Za-z]{2} by ")) then "translation" else "hack" end),
       name: (.name | display), src: "lr"}]) as $from_lists
# What the state holds so far: {game: {modified, hashes, rows: [{md5, code, kind, name}]}}.
| (reduce ($state | split("\n") | .[1:][] | select(. != "") | split("\t")) as $cells ({};
    .[$cells[0]] |= ((. // {modified: $cells[1], hashes: ($cells[2] | tonumber), rows: []})
      | if $cells[3] != "" then .rows += [{md5: $cells[3], code: $cells[4], kind: $cells[5], name: $cells[6]}] else . end))) as $before
# The state after this run. With no game list the state stays as it is. With one, a game is taken from its answer when it
# has one, else from the state when neither its date nor its number of hashes moved, else it is marked to be asked for.
| (if $ra[0].games == null then ($before | to_entries | map({game: .key} + .value))
   else [$ra[0].games[] | select(.Hashes != null)
    | (.Title | tidy) as $title
    | select(($title | test("\\[Subset - ")) | not)
    | ([$title | match("~([^~]+)~"; "g").captures[0].string | title_kind | select(. != null)] | first) as $tagged
    | ($title | gsub("~[^~]+~"; "") | tidy | limit64) as $plain
    | (.ID | tostring) as $id
    | ((.DateModified // "-")) as $modified
    | (.Hashes | length) as $count
    | ($ra[0].hashes[$id].Results // null) as $answer
    | if $answer != null and (($answer | length) > 0 or $count == 0) then
        {game: $id, modified: $modified, hashes: $count, rows: [$answer[]
          | select((.MD5 | ascii_downcase | test("^[0-9a-f]{32}$")) and ((.Labels // []) | index("deprecated") | not)
                   and ((.MD5 | ascii_downcase | in($known)) | not))
          | ((.PatchUrl | patch_kind) // $tagged) as $kind
          | select($kind != null)
          | {md5: (.MD5 | ascii_downcase)[:12], code: ((.Name // "") | base), kind: $kind,
             name: ((.Name // "" | stem | tidy | limit64) as $n | if $n == "?" then $plain else $n end)}]}
      elif ($before[$id] // null) != null then
        $before[$id] as $old
        | {game: $id, modified: (if $old.modified == $modified and $old.hashes == $count then $modified else "?" end),
           hashes: $old.hashes, rows: $old.rows}
      elif $tagged != null then
        {game: $id, modified: "?", hashes: 0, rows: [.Hashes[] | ascii_downcase | select(test("^[0-9a-f]{32}$") and ((in($known)) | not))
          | {md5: .[:12], code: "", kind: $tagged, name: $plain}]}
      else empty end]
   end) as $states
| ($states | map(.rows |= (unique_by(.md5) | sort_by(.md5))) | sort_by(.game | tonumber)) as $states
| ([$states[] | .rows[] | select(.md5 | in($known12) | not) | . + {src: "ra"}]) as $from_ra
| (($from_lists + $from_ra) | unique_by(.md5[:12]) | .[] | ["R", .md5[:$digits], .code, .kind, .name, .src] | join("\t")),
  ($states[] | . as $s | (if ($s.rows | length) == 0 then [{md5: "", code: "", kind: "", name: ""}] else $s.rows end)[]
    | ["S", $s.game, $s.modified, ($s.hashes | tostring), .md5, .code, .kind, .name] | join("\t"))
