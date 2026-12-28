# Per-system RetroAchievements ranking metrics and incremental ranks state.
# $dats: one line per game of the system's DATs (dat.awk output).
# $table: the staged <sys>.tsv table (header on line 1; primary key column is $keycol_name).
# $keycol_name: name of the primary key column in $table ("crc", "serial", or "romset").
# $console_id: expected RetroAchievements console ID from systems.tsv.
# $ra: [{"games": array or null, "extended": {id: object}, "hashes": {id: object}}].
# $state: existing ra-state/ranks/<key>.tsv (tab-separated, header on line 1).
# Output, one line each, tab-separated:
#   "R", key, ra_game_id, players, achievements, points, true_ratio, hardcore_players
#   "S", game, modified, players, achievements, points, true_ratio, hardcore_players

def strip: sub("^\\s+"; "") | sub("\\s+$"; "");

def tidy: gsub("[\u0001-\u001f\u007f-\u009f]+"; " ") | strip;

def stem: sub("\\.[A-Za-z0-9]{1,4}$"; "");

def fold_latin:
  gsub("[ÀÁÂÃÄÅàáâãäå]"; "a")
  | gsub("[Çç]"; "c")
  | gsub("[ÈÉÊËèéêë]"; "e")
  | gsub("[ÌÍÎÏìíîï]"; "i")
  | gsub("[Ññ]"; "n")
  | gsub("[ÒÓÔÕÖØòóôõöø]"; "o")
  | gsub("[ÙÚÛÜùúûü]"; "u")
  | gsub("[ÝŸýÿ]"; "y")
  | gsub("[Œœ]"; "oe")
  | gsub("[Ææ]"; "ae")
  | gsub("ß"; "ss");

def norm_title:
  fold_latin
  | gsub("\\s*\\([^()]*\\)"; "")
  | ascii_downcase
  | sub(",\\s*(the|a|an)$"; "")
  | sub("^(the|a|an)\\s+"; "")
  | gsub("&"; " and ")
  | gsub("['’`]"; "")
  | gsub("[^a-z0-9]+"; " ")
  | strip;

def is_nonneg_int: type == "number" and floor == . and . >= 0;
def is_pos_int: type == "number" and floor == . and . > 0;
def is_nonneg_num: type == "number" and . >= 0;

def assert($cond; $msg): if $cond then . else error($msg) end;

# Deterministic 2-decimal formatter using integer math only.
def fmt2:
  ((. * 100) | round) as $n
  | "\($n / 100 | floor).\(($n % 100) | tostring | if length < 2 then "0" + . else . end)";

def parse_state:
  ($state | split("\n") | map(select(. != ""))) as $rows
  | if ($rows | length) == 0 then {}
    else
      assert($rows[0] == "game\tmodified\tplayers\tachievements\tpoints\ttrue_ratio\thardcore_players";
             "malformed ranks state header")
      | reduce ($rows[1:][]) as $line ({};
          ($line | split("\t")) as $c
          | assert(($c | length) == 7; "malformed ranks state row: expected 7 cells")
          | assert($c[0] | test("^[1-9][0-9]*$"); "malformed ranks state game id")
          | assert($c[1] != ""; "malformed ranks state modified")
          | assert($c[2] == "" or ($c[2] | test("^[0-9]+$")); "malformed ranks state players")
          | assert($c[3] | test("^[0-9]+$"); "malformed ranks state achievements")
          | assert($c[4] | test("^[0-9]+$"); "malformed ranks state points")
          | assert($c[5] == "" or ($c[5] | test("^[0-9]+\\.[0-9]{2}$")); "malformed ranks state true_ratio")
          | assert($c[6] == "" or ($c[6] | test("^[0-9]+$")); "malformed ranks state hardcore_players")
          | .[$c[0]] = {
              game: $c[0], modified: $c[1], players: $c[2],
              achievements: $c[3], points: $c[4], true_ratio: $c[5], hardcore_players: $c[6]
            })
    end;

def validate_ext($id):
  assert(type == "object"; "malformed RA extended response for \($id): expected object")
  | assert(.ID == null or ((.ID | is_pos_int) and ((.ID | tostring) == $id)); "malformed RA extended ID for \($id)")
  | assert(.NumDistinctPlayers == null or (.NumDistinctPlayers | is_nonneg_int); "malformed RA extended NumDistinctPlayers for \($id)")
  | assert(.NumDistinctPlayersHardcore == null or (.NumDistinctPlayersHardcore | is_nonneg_int); "malformed RA extended NumDistinctPlayersHardcore for \($id)")
  | assert(.NumAchievements == null or (.NumAchievements | is_nonneg_int); "malformed RA extended NumAchievements for \($id)")
  | assert(.Points == null or (.Points | is_nonneg_int); "malformed RA extended Points for \($id)")
  | assert(.TrueRatio == null or (.TrueRatio | is_nonneg_num); "malformed RA extended TrueRatio for \($id)")
  | assert(.Achievements == null or ((.Achievements | type) == "object") or ((.Achievements | type) == "array"); "malformed RA extended Achievements for \($id)")
  | if .Achievements != null then
      assert([.Achievements[] | (.Points == null or (.Points | is_nonneg_num)) and (.TrueRatio == null or (.TrueRatio | is_nonneg_num))] | all;
             "malformed RA extended achievement metrics for \($id)")
    else . end;

def validate_game:
  assert(type == "object"; "malformed RA game entry: expected object")
  | assert(.ID | is_pos_int; "malformed RA game ID")
  | assert((.Title | type) == "string" and ((.Title | tidy) != ""); "malformed RA game Title for \(.ID)")
  | assert(.ConsoleID == null or ((.ConsoleID | is_pos_int) and .ConsoleID == $console_id); "console ID mismatch for \(.ID): expected \($console_id)")
  | assert(.NumAchievements == null or (.NumAchievements | is_nonneg_int); "malformed RA NumAchievements for \(.ID)")
  | assert(.Points == null or (.Points | is_nonneg_int); "malformed RA Points for \(.ID)")
  | assert(.NumDistinctPlayers == null or (.NumDistinctPlayers | is_nonneg_int); "malformed RA NumDistinctPlayers for \(.ID)")
  | assert(.NumDistinctPlayersHardcore == null or (.NumDistinctPlayersHardcore | is_nonneg_int); "malformed RA NumDistinctPlayersHardcore for \(.ID)")
  | assert(.TrueRatio == null or (.TrueRatio | is_nonneg_num); "malformed RA TrueRatio for \(.ID)")
  | assert(.Hashes == null or (((.Hashes | type) == "array") and ([.Hashes[] | type == "string"] | all)); "malformed RA hashes for \(.ID)");

def ext_ratio($ext; $g; $prev_ratio):
  if ($ext != null and $ext.TrueRatio != null) then ($ext.TrueRatio | fmt2)
  elif ($ext != null and $ext.Achievements != null) then
    ([$ext.Achievements[]] as $achs
     | ([$achs[] | (.Points // 0)] | add // 0) as $pts
     | ([$achs[] | (.TrueRatio // 0)] | add // 0) as $rp
     | if $pts > 0 then (($rp / $pts) | fmt2)
       elif $g.TrueRatio != null then ($g.TrueRatio | fmt2)
       else $prev_ratio end)
  elif $g.TrueRatio != null then ($g.TrueRatio | fmt2)
  else $prev_ratio end;

def is_excluded_title:
  test("\\[Subset") or test("~(Hack|Homebrew|Prototype|Unlicensed|Demo|Test Kit)~");

parse_state as $before
| assert(($ra[0] | type) == "object"; "malformed RA container")
| assert($ra[0].games == null or (($ra[0].games | type) == "array"); "malformed RA game list: expected array")
| assert(($ra[0].extended // {} | type) == "object"; "malformed RA extended map")
| ($ra[0].extended // {}) as $ext_map
| ($ra[0].hashes // {}) as $hash_map
| assert([$ext_map | to_entries[] | .key as $eid | (.value | validate_ext($eid)) | true] | all; "malformed RA extended map")
| ($table | split("\n") | map(select(. != ""))) as $tlines
| assert(($tlines | length) >= 1; "empty system table")
| ($tlines[0] | split("\t")) as $hdr
| ($hdr | index($keycol_name)) as $kidx
| ($hdr | index("name")) as $nidx
| assert($kidx != null and $nidx != null; "missing key or name column in system table")
| ($tlines[1:] | map(split("\t") | {key: .[$kidx], name: (.[$nidx] | tidy)})) as $trows
| ($trows | map({key: .key, value: true}) | from_entries) as $table_keys
| (reduce $trows[] as $r ({}; .[$r.name] = ((.[$r.name] // []) + [$r.key]))) as $name_to_keys
| (reduce $trows[] as $r ({};
    ($r.name | norm_title) as $nt
    | if $nt != "" then .[$nt] = ((.[$nt] // []) + [$r.key]) else . end)) as $norm_to_keys
| ($dats | split("\n") | map(select(. != "") | split("\t")
    | {label: .[0], name: (.[1] | tidy), crc: .[3], md5: (.[4] | ascii_downcase)})
    | map(select(.label == "list" and .md5 != ""))) as $dat_list
| (reduce $dat_list[] as $d ({};
    (if $keycol_name == "crc" and $table_keys[$d.crc] then [$d.crc]
     elif $name_to_keys[$d.name] != null then $name_to_keys[$d.name]
     else [] end) as $ks
    | if ($ks | length) > 0 then .[$d.md5] = (((.[$d.md5] // []) + $ks) | unique) else . end)) as $md5_to_keys
| if $ra[0].games == null then
    ($before | to_entries | map(.value) | sort_by(.game | tonumber)[]
      | ["S", .game, .modified, .players, .achievements, .points, .true_ratio, .hardcore_players] | join("\t"))
  else
    assert([$ra[0].games[] | validate_game | true] | all; "malformed RA game list")
    | [$ra[0].games[]
       | (.Title | tidy) as $title
       | select($title | is_excluded_title | not)
       | (.ID | tostring) as $id
       | (.DateModified // "-") as $modified
       | ($ext_map[$id] // null) as $ext
       | ($before[$id] // null) as $old
       | ($old != null and $old.modified == $modified) as $same_mod
       | ($ext.NumAchievements // .NumAchievements
          // (if $ext != null and $ext.Achievements != null then ($ext.Achievements | length)
              elif $same_mod then ($old.achievements | tonumber) else 0 end)) as $ach
       | ($ext.Points // .Points
          // (if $ext != null and $ext.Achievements != null then ([$ext.Achievements[] | (.Points // 0)] | add // 0)
              elif $same_mod then ($old.points | tonumber) else 0 end)) as $pts
       | (if $ext != null and $ext.NumDistinctPlayers != null then ($ext.NumDistinctPlayers | tostring)
          elif .NumDistinctPlayers != null then (.NumDistinctPlayers | tostring)
          elif $same_mod then $old.players else "" end) as $players
       | (if $ext != null and $ext.NumDistinctPlayersHardcore != null then ($ext.NumDistinctPlayersHardcore | tostring)
          elif .NumDistinctPlayersHardcore != null then (.NumDistinctPlayersHardcore | tostring)
          elif $same_mod then $old.hardcore_players else "" end) as $hc
       | ext_ratio($ext; .; (if $same_mod then $old.true_ratio else "" end)) as $ratio
       | select($ach > 0 or ($players != "" and ($players | tonumber) > 0))
       | ([(.Hashes // [])[] | ascii_downcase | ($md5_to_keys[.] // [])[]] | unique) as $mkeys
       | {game: $id, title: $title, modified: $modified, players: $players,
          achievements: ($ach | tostring), points: ($pts | tostring),
          true_ratio: $ratio, hardcore_players: $hc, md5_keys: $mkeys}] as $entries
    | (any($entries[]; (.md5_keys | length) > 0)) as $has_md5
    | ($entries | map(
        . as $e
        | (if $has_md5 then $e.md5_keys
           else
             ([($hash_map[$e.game].Results // [])[] | (.Name // "") | stem | tidy
               | ($name_to_keys[.] // (if $table_keys[ascii_downcase] then [ascii_downcase] else [] end))[]]
              + [($e.title | split(" | "))[] | norm_title | select(. != "") | ($norm_to_keys[.] // [])[]])
             | unique
           end) as $keys
        | $keys[] | {
            key: ., game: $e.game, players: $e.players, achievements: $e.achievements,
            points: $e.points, true_ratio: $e.true_ratio, hardcore_players: $e.hardcore_players
          })
       | group_by(.key)
       | map(sort_by([
           -(if .players == "" then -1 else (.players | tonumber) end),
           -(.achievements | tonumber),
           -(.points | tonumber),
           (.game | tonumber)
         ]) | .[0])
       | sort_by(.key)) as $rows
    | ($rows[] | ["R", .key, .game, .players, .achievements, .points, .true_ratio, .hardcore_players] | join("\t")),
      ($entries | sort_by(.game | tonumber)[]
        | ["S", .game, .modified, .players, .achievements, .points, .true_ratio, .hardcore_players] | join("\t"))
  end
