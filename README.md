# retro-games-info - a concise collection about retro games

This repository holds information about retro-games, collected and updated from several sources regularly. A ROM file data can be found by the file's CRC32 and size. Collected info includes name, region, revision, year, publisher, genres, players and which pictures exist for it. A second table per system lists hacks, translations and homebrew by the file's hash. This repo only has metadata, you won't find ROMs here. See [Credits](#credits) for data sources.

## The tables

Everything is in the folder `tables/`. `index.tsv` lists every table with its number of rows, the SHA-256 of its text, its size and its packed size; it is the one file to read first.

- `<key>.tsv`: the table as text, one line per row, sorted, the first line naming them.
- `<key>.tsv.gz`: the same, gzip-packed; this is what a small client fetches. Each table is under 1 MiB (1,048,576 bytes) as text and under 256 KiB (262,144 bytes) packed.
- `<key>.sha256`: the SHA-256 of the `.tsv` as 64 hex digits and a newline.
- `<key>.sha256.sig` and `index.tsv.sig`: Ed25519 signatures, see below.

`<key>` is a line of `systems.tsv`, the list of systems; the keys are in the table at the end. A system with hack, translation or homebrew lists also has `<key>-hacks`.

## How a row is keyed

- A game table is keyed by `crc` and `size` together: the CRC32 of the whole file (8 hex digits, lower case) and its size in bytes. The three arcade tables are keyed by `romset`, the name of the set's zip file without `.zip`, because the same set is in many different zips.
- A hacks table is keyed by `md5`: the first 12 hex digits of the file's MD5, lower case (the exception for DS rows from RetroAchievements is below). No `md5` appears twice in a table.
- A Nintendo Entertainment System file comes in two forms in libretro's list, with its 16-byte header (`nes`) and without (`nes-headerless`); a file's header decides which table to look in.

## The columns of a game table

- `code`: the four-letter game code from the list's serial, when it names one game; empty when more than twenty entries share it.
- `crc`, `size`: see above.
- `name`: the name as the list spells it.
- `region`: the list's region with its slashes written as commas, for example `USA,Europe`.
- `rev`: the revision, when the name has one in the form `Rev 1`, `Rev A`, `v1.1` or `v2.0`; empty otherwise.
- `tags`: every other bracketed word of the name that is not the region, a language list or the revision, joined with `|`, for example `Virtual Console`, `Proto`, `Demo 1`; empty when there is none.
- `year`, `publisher`, `genres`, `players`: from libretro's lists; genres are fixed keys joined with `|`. Empty when libretro has none. In the Nintendo DS table most of these come from GameTDB through libretro, see [Credits](#credits).
- `kinds`: the pictures libretro has for the game, as letters in the order `b`, `t`, `s`: box art, title screen, in-game shot.

The languages of a name such as `(En,Fr,De)` are not stored. Three rows of `gba.tsv`, read from the names `Super Mario Advance 4 - Super Mario Bros. 3 (USA, Australia) (Rev 1)`, `Super Mario Advance 4 - Super Mario Bros. 3 (USA) (Rev 1) (Virtual Console)` and `Minicraft (World) (v1.1)`:

```
code	crc	size	name	region	rev	tags
AX4E	88dab27f	4194304	Super Mario Advance 4 - Super Mario Bros. 3 (USA, Australia) (Rev 1)	USA,Australia	Rev 1
AX4E	d4c13ac3	8388608	Super Mario Advance 4 - Super Mario Bros. 3 (USA) (Rev 1) (Virtual Console)	USA	Rev 1	Virtual Console
	07595773	131072	Minicraft (World) (v1.1)	World	v1.1
```

Region, revision and tags together add 3,061 packed bytes to the Game Boy Advance table (87,144 to 90,205, 3.5 %) and 5,176 to the DS table (202,264 to 207,440, 2.5 %).

The arcade tables (`mame2000`, `mame2003`, `fbneo`) have the columns `romset`, `name`, `year`, `publisher` and `kinds`.

## The hacks tables

`<key>-hacks.tsv` has one row per file that is not an official dump:

- `md5`: the first 12 hex digits of the MD5 of the whole file, lower case. The exception is a Nintendo DS row from RetroAchievements (`src` of `ra` in `nds-hacks`): RetroAchievements hashes a DS file by a method of its own, over the header, the code of the two processors and the icon block, and the 12 digits are those of that hash, not of the whole file.
- `code`: the game code of the official game it is made from when its name leads to one; empty otherwise.
- `kind`: what the file is. From libretro's lists: `hack`, `translation`, `homebrew`. From RetroAchievements: `hack`, `translation`, `homebrew`, `prototype`, `unlicensed`, `demo`, `testkit`, or, for a patched file of RetroAchievements' patch collection, the folder the patch is in: `cosmetic`, `fix`, `improvement`.
- `name`: at most 64 characters; for libretro's rows without the author's tag, and a translation ends in `[T-En]` or the like; for RetroAchievements' rows the file's name without its extension.
- `src`: where the row came from: `lr` for libretro's lists, `ra` for RetroAchievements. Where both list the same file, the libretro row is kept.

The rows from RetroAchievements are also kept, one line per row and with the game's number, date and count of hashes, in `ra-state/<key>.tsv`; this is the file the daily build reads to know which games it has already seen. It holds no RetroAchievements answer, only these rows.

## Checking for updates

The tables are rebuilt by a scheduled workflow ([`update.yml`](.github/workflows/update.yml)), which commits only when a table or a file of `ra-state/` has changed. While `index.tsv` matches the last comparison, nothing has changed. Only the unpacked text should be compared. The test suite runs on every push to `main`, every pull request and by hand, and the update workflow runs it before building.

The signatures are made with the Ed25519 key whose public half is [`table.pub`](table.pub); checking them needs OpenSSL 3 or newer:

```sh
openssl pkeyutl -verify -pubin -inkey table.pub -rawin -in index.tsv -sigfile index.tsv.sig
gunzip -c gba.tsv.gz | openssl dgst -sha256 -r | cut -d ' ' -f 1    # the line's sha256
```

## Credits

Every row is made from public lists kept by others:

- **libretro-database** by libretro and its contributors, <https://github.com/libretro/libretro-database>, under CC BY-SA 4.0: the names, regions, serial numbers, CRC32, MD5 and sizes of the dumps, the genre, publisher, year and player lists, the hack and homebrew lists, the arcade set lists and the Nintendo DS list.
- **No-Intro**, <https://no-intro.org>: the dump lists behind libretro's `no-intro` lists.
- **MAME**, <https://www.mamedev.org>, under GPL-2.0-or-later, and **FinalBurn Neo**, <https://github.com/finalburnneo/FBNeo>, under a licence of its own (`src/license.txt`): the arcade sets behind libretro's arcade lists.
- **GameTDB**, <https://www.gametdb.com>: the year, publisher, genre and number of players of Nintendo DS games, through libretro's DS list. New games and corrections are added there.
- **RetroAchievements**, <https://retroachievements.org>: the hashes and names of hacks, translations and homebrew for the Game Boy Advance and the Nintendo DS (the rows with `src` of `ra`), through its web API.
- **libretro-thumbnails**, <https://github.com/libretro-thumbnails/libretro-thumbnails>: only the names of its picture files, to say which pictures exist for a game.

## The systems

| key | system | libretro list |
|---|---|---|
| `a2600` | Atari 2600 | Atari - 2600 |
| `a5200` | Atari 5200 | Atari - 5200 |
| `a7800` | Atari 7800 | Atari - 7800 |
| `a8` | Atari 8-bit family | Atari - 8-bit Family |
| `coleco` | ColecoVision | Coleco - ColecoVision |
| `fds` | Famicom Disk System | Nintendo - Family Computer Disk System |
| `gb` | Game Boy | Nintendo - Game Boy |
| `gba` | Game Boy Advance | Nintendo - Game Boy Advance |
| `gbc` | Game Boy Color | Nintendo - Game Boy Color |
| `gg` | Game Gear | Sega - Game Gear |
| `intv` | Intellivision | Mattel - Intellivision |
| `md` | Mega Drive / Genesis | Sega - Mega Drive - Genesis |
| `msx` | MSX | Microsoft - MSX |
| `nes` | Nintendo Entertainment System | Nintendo - Nintendo Entertainment System |
| `nes-headerless` | Nintendo Entertainment System, files without the 16-byte header | Nintendo - Nintendo Entertainment System |
| `ngp` | Neo Geo Pocket | SNK - Neo Geo Pocket |
| `ngpc` | Neo Geo Pocket Color | SNK - Neo Geo Pocket Color |
| `pce` | PC Engine / TurboGrafx-16 | NEC - PC Engine - TurboGrafx 16 |
| `pokemini` | Pokemon mini | Nintendo - Pokemon Mini |
| `sg1000` | SG-1000 | Sega - SG-1000 |
| `sms` | Master System | Sega - Master System - Mark III |
| `snes` | Super Nintendo Entertainment System | Nintendo - Super Nintendo Entertainment System |
| `ws` | WonderSwan | Bandai - WonderSwan |
| `wsc` | WonderSwan Color | Bandai - WonderSwan Color |
| `dsi` | Nintendo DSi (DSiWare) | Nintendo - Nintendo DSi |
| `nds` | Nintendo DS | Nintendo - Nintendo DS |
| `ndsdp` | Nintendo DS Download Play | Nintendo - Nintendo DS (Download Play) |
| `32x` | Sega 32X | Sega - 32X |
| `arduboy` | Arduboy | Arduboy Inc - Arduboy |
| `atarist` | Atari ST | Atari - ST |
| `c64` | Commodore 64 | Commodore - 64 |
| `channelf` | Fairchild Channel F | Fairchild - Channel F |
| `j2me` | Java ME | Mobile - J2ME |
| `lynx` | Atari Lynx | Atari - Lynx |
| `msx2` | MSX2 | Microsoft - MSX2 |
| `o2` | Magnavox Odyssey2 | Magnavox - Odyssey2 |
| `palmos` | Palm OS | Mobile - Palm OS |
| `pico` | Sega PICO | Sega - PICO |
| `plus4` | Commodore Plus/4 | Commodore - Plus-4 |
| `satellaview` | Satellaview | Nintendo - Satellaview |
| `sufami` | Sufami Turbo | Nintendo - Sufami Turbo |
| `supervision` | Watara Supervision | Watara - Supervision |
| `vb` | Virtual Boy | Nintendo - Virtual Boy |
| `vectrex` | Vectrex | GCE - Vectrex |
| `vic20` | Commodore VIC-20 | Commodore - VIC-20 |
| `videopac` | Philips Videopac+ | Philips - Videopac+ |
| `x1` | Sharp X1 | Sharp - X1 |
| `advision` | Adventure Vision | Entex - Adventure Vision |
| `amiga` | Amiga | Commodore - Amiga |
| `arcadia` | Arcadia 2001 | Emerson - Arcadia 2001 |
| `beena` | Beena | Sega - Beena |
| `creativision` | CreatiVision | VTech - CreatiVision |
| `ereader` | e-Reader | Nintendo - e-Reader |
| `gamecom` | Game.com | Tiger - Game.com |
| `gamemaster` | Game Master | Hartung - Game Master |
| `gp32` | GP32 | GamePark - GP32 |
| `jaguar` | Jaguar | Atari - Jaguar |
| `leappad` | LeapPad | LeapFrog - LeapPad |
| `leapster` | Leapster Learning Game System | LeapFrog - Leapster Learning Game System |
| `loopy` | Loopy | Casio - Loopy |
| `n64` | Nintendo 64 | Nintendo - Nintendo 64 |
| `n64dd` | Nintendo 64DD | Nintendo - Nintendo 64DD |
| `sgx` | PC Engine SuperGrafx | NEC - PC Engine SuperGrafx |
| `picno` | Picno | Konami - Picno |
| `pcv2` | Pocket Challenge V2 | Benesse - Pocket Challenge V2 |
| `pv1000` | PV-1000 | Casio - PV-1000 |
| `studioii` | Studio II | RCA - Studio II |
| `superacan` | Super Acan | Funtech - Super Acan |
| `scv` | Super Cassette Vision | Epoch - Super Cassette Vision |
| `symbian` | Symbian | Mobile - Symbian |
| `vc4000` | VC 4000 | Interton - VC 4000 |
| `vsmile` | V.Smile | VTech - V.Smile |
| `x68000` | X68000 | Sharp - X68000 |
| `zeebo` | Zeebo | Mobile - Zeebo |
| `zxs3` | ZX Spectrum +3 | Sinclair - ZX Spectrum +3 |
| `mame2003` | Arcade, MAME 2003 sets | mame-split/MAME 2003 |
| `mame2000` | Arcade, MAME 2000 sets | mame-split/MAME 2000 |
| `fbneo` | Arcade, FBNeo sets | fbneo-split/FBNeo - Arcade Games |

## The licence

The scripts are free software under the GNU General Public License, version 3 or later: see `LICENSE`.
