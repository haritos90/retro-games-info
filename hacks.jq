# The rows of one system's hacks table: files that are not official dumps, such as hacks, translations and homebrew.
# $dats: one line per game of the system's DATs, as in table.jq. $ra: what fetch.sh kept of RetroAchievements for the
# system, {"games": its game list with hashes, "hashes": {game ID: its API_GetGameHashes answer}}, or {} without any.
# A row is the file's MD5, the game code of the official game it is made from when its name leads there, a kind, a name of
# at most 64 characters, and where the row came from: lr for libretro's lists, ra for RetroAchievements.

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

# The folder of RetroAchievements' patch repository a patch lies in: ".../RAPatches/raw/main/GBA/Translation/x.zip".
def patch_kind: if . == null then null else (capture("/RAPatches/(raw|blob)/[^/]+/[^/]+/(?<kind>[^/]+)/")?.kind | ascii_downcase) end;

($dats | split("\n") | map(select(. != "") | split("\t")
    | {label: .[0], name: (.[1] | tidy), serial: .[2], md5: .[4], rom: .[11]})) as $lines
| ($lines | map(select(.label == "list" and .name != ""))) as $official
| ($official | map({key: .md5, value: true}) | from_entries) as $known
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
| ([($ra[0].games // [])[] | select(.Hashes != null)
    | (.Title | tidy) as $title
    | ([$title | match("~([^~]+)~"; "g").captures[0].string | title_kind | select(. != null)] | first) as $tagged
    | select(($title | test("\\[Subset - ")) | not)
    | ($title | gsub("~[^~]+~"; "") | tidy | limit64) as $plain
    | (($ra[0].hashes // {})[.ID | tostring].Results // null) as $answer
    | if $answer != null then
        $answer[] | select((.Labels // [] | index("nointro") | not) and (.MD5 | ascii_downcase | test("^[0-9a-f]{32}$")) and ((.MD5 | ascii_downcase | in($known)) | not))
        | (.PatchUrl | patch_kind) as $patch
        | ($patch // $tagged) as $kind
        | select($kind != null)
        | {md5: (.MD5 | ascii_downcase), code: ((.Name // "") | base), kind: $kind,
           name: ((.Name // "" | stem | tidy | limit64) as $n | if $n == "?" then $plain else $n end), src: "ra"}
      else
        select($tagged != null)
        | .Hashes[] | ascii_downcase | select(test("^[0-9a-f]{32}$") and ((in($known)) | not))
        | {md5: ., code: "", kind: $tagged, name: $plain, src: "ra"}
      end]) as $from_ra
| ($from_lists + $from_ra) | unique_by(.md5)
| .[] | [.md5[:$digits], .code, .kind, .name, .src] | join("\t")
