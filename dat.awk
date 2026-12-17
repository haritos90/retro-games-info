# Reads clrmamepro DATs ("key value" pairs and "key ( ... )" blocks) and prints one line per game block with a tab between:
# label, name, serial, crc, md5, size, region, genre, publisher, year, users, rom name, description.
# The label is the DAT's file name without its folder and extension. A game's name is its `name`, else its `comment`.
# A game of several ROMs is read by its first.
FNR == 1 { count = split(FILENAME, parts, "/"); label = parts[count]; sub(/\.dat$/, "", label); depth = 0; haskey = 0; inrom = 0 }
function text(token) {
  if (substr(token, 1, 1) == "\"") token = substr(token, 2, length(token) - 2)
  gsub(/[\t\r\n]/, " ", token)
  return token
}
function reset() { name = comment = serial = romserial = crc = md5 = size = region = genre = publisher = year = users = rom = desc = "" }
{
  rest = $0
  while (match(rest, /^[ \t\r]*(\(|\)|"[^"]*"|[^ \t\r()"]+)/)) {
    token = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
    sub(/^[ \t\r]+/, "", token)
    if (token == "(") {
      if (depth == 0) { top = key; reset() }
      else if (depth == 1 && top == "game" && key == "rom") { inrom = 1 }
      depth++; haskey = 0
    } else if (token == ")") {
      depth--; haskey = 0
      if (depth == 1 && inrom) inrom = 0
      else if (depth == 0 && top == "game") {
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", label, (name != "" ? name : comment),
          (serial != "" ? serial : romserial), crc, md5, size, region, genre, publisher, year, users, rom, desc
      }
    } else if (!haskey) { key = token; haskey = 1 }
    else {
      haskey = 0
      value = text(token)
      if (depth == 1 && top == "game") {
        if (key == "name" && name == "") name = value
        else if (key == "comment" && comment == "") comment = value
        else if (key == "serial" && serial == "") serial = value
        else if (key == "region" && region == "") region = value
        else if (key == "genre" && genre == "") genre = value
        else if ((key == "publisher" || key == "developer") && publisher == "") publisher = value
        else if (key == "releaseyear" && year == "") year = value
        else if (key == "users" && users == "") users = value
        else if (key == "description" && desc == "" && label ~ /^(hacks|homebrew)$/) desc = value
      } else if (depth == 2 && inrom && top == "game") {
        if (key == "name" && rom == "") rom = value
        else if (key == "crc" && crc == "") crc = tolower(value)
        else if (key == "md5" && md5 == "") md5 = tolower(value)
        else if (key == "size" && size == "") { size = value; gsub(/,/, "", size) }
        else if (key == "serial" && romserial == "") romserial = value
      }
    }
  }
  if (rest ~ /[^ \t\r]/) { print FILENAME ": cannot read line " FNR > "/dev/stderr"; failed = 1; exit 1 }
}
END { if (!failed && depth != 0) { print "a DAT ends inside a block" > "/dev/stderr"; exit 1 } }
