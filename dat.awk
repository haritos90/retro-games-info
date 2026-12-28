# Reads clrmamepro DATs ("key value" pairs and "key ( ... )" blocks) and prints one line per game block with a tab between:
# label, name, serial, crc, md5, size, region, genre, publisher, year, users, rom name, description.
# The label is the DAT's file name without its folder and extension. A game's name is its `name`, else its `comment`.
# A game of several ROMs is read by its first non-.cue track, falling back to its first ROM.
FNR == 1 { count = split(FILENAME, parts, "/"); label = parts[count]; sub(/\.dat$/, "", label); depth = 0; haskey = 0; inrom = 0 }
function text(token) {
  if (substr(token, 1, 1) == "\"") token = substr(token, 2, length(token) - 2)
  gsub(/[\t\r\n]/, " ", token)
  return token
}
function reset_rom() { rname = rcrc = rmd5 = rsize = rserial = "" }
function reset() { name = comment = serial = romserial = crc = md5 = size = region = genre = publisher = year = users = rom = desc = ""; hasrom = 0; reset_rom() }
{
  rest = $0
  while (match(rest, /^[ \t\r]*(\(|\)|"[^"]*"|[^ \t\r()"]+)/)) {
    token = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
    sub(/^[ \t\r]+/, "", token)
    if (token == "(") {
      if (depth == 0) { top = key; reset() }
      else if (depth == 1 && top == "game" && key == "rom") { inrom = 1; reset_rom() }
      depth++; haskey = 0
    } else if (token == ")") {
      depth--; haskey = 0
      if (depth == 1 && inrom) {
        inrom = 0
        if (romserial == "" && rserial != "") romserial = rserial
        if (!hasrom || (tolower(rom) ~ /\.cue$/ && rname != "" && tolower(rname) !~ /\.cue$/)) {
          rom = rname; crc = rcrc; md5 = rmd5; size = rsize; hasrom = 1
        }
      }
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
        if (key == "name" && rname == "") rname = value
        else if (key == "crc" && rcrc == "") rcrc = tolower(value)
        else if (key == "md5" && rmd5 == "") rmd5 = tolower(value)
        else if (key == "size" && rsize == "") { rsize = value; gsub(/,/, "", rsize) }
        else if (key == "serial" && rserial == "") rserial = value
      }
    }
  }
  if (rest ~ /[^ \t\r]/) { print FILENAME ": cannot read line " FNR > "/dev/stderr"; failed = 1; exit 1 }
}
END { if (!failed && depth != 0) { print "a DAT ends inside a block" > "/dev/stderr"; exit 1 } }
