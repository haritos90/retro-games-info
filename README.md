# retro-games-info - a concise collection about retro games

This repository holds information about retro-games, collected and updated from several sources regularly. Cartridge ROMs are matched by CRC32 and size, arcade sets by zip stem, and PlayStation discs by serial. Collected info includes name, region, revision, year, publisher, genres, number of players, and which pictures exist for it. Additional per-system tables list hacks, translations, and homebrew by MD5 hash and RetroAchievements popularity and difficulty metrics by table key. This repo only has metadata, you won't find ROMs here. See [Credits](#credits) for data sources.

## Files

Everything lives in [`tables/`](tables/) (served raw from `https://raw.githubusercontent.com/haritos90/retro-games-info/main/tables/`). Each table is under 1 MiB unpacked and 256 KiB gzipped.

| File | Contents |
| --- | --- |
| `index.tsv` | Manifest of every game and hacks table (`rows`, `sha256`, `bytes`, `packed`) — check this first |
| `ranks.index.tsv` | Separate manifest of per-system RetroAchievements ranks tables (`rows`, `sha256`, `bytes`, `packed`), keeping `index.tsv` backward-compatible |
| `<key>.tsv` / `<key>.tsv.gz` | Tab-separated game table, sorted, header on line 1 (`.gz` for small clients) |
| `<key>-hacks.tsv` / `<key>-hacks.tsv.gz` | Hacks, translations, and homebrew for systems that have them (18 systems) |
| `<key>.ranks.tsv` / `<key>.ranks.tsv.gz` | Deterministic RetroAchievements ranking metrics per system (sorted, `gzip -9n` with `mtime=0`) |
| `<key>.sha256` | SHA-256 of the corresponding `.tsv` file (64 hex digits + newline) |
| `*.sig` | Ed25519 signatures verified with [`table.pub`](table.pub) |

## Lookup & schema

| Table type | Key | Notes |
| --- | --- | --- |
| Official ROMs (`<key>.tsv`) | `crc` + `size` | 8-digit lowercase CRC32 and file size in bytes. NES has both `nes` (16-byte header) and `nes-headerless`. |
| Optical discs (`psx`) | `serial` | Canonical Redump disc serial (such as `SLUS-00067` or `SLES-01234-d2` when multi-disc entries share a base serial) with a `disc` column for multi-disc titles. |
| Arcade (`mame2000`, `mame2003`, `fbneo`) | `romset` | Zip stem without `.zip`; columns are `romset`, `name`, `year`, `publisher`, `kinds`. |
| Hacks & homebrew (`<key>-hacks.tsv`) | `md5` | First 12 lowercase hex digits of the file's MD5 (DS rows from `ra` use RetroAchievements' DS hash). |
| Ranks (`<key>.ranks.tsv`) | `key` | Primary key matching `<key>.tsv` (`crc`, `serial`, or `romset`) paired with RetroAchievements metrics (`ra_game_id`, `players`, `achievements`, `points`, `true_ratio`, `hardcore_players`). |

<details>
<summary><strong>Column definitions &amp; examples</strong></summary>

### Game table columns

| Column | Format / Example | Notes |
| --- | --- | --- |
| `code` | `AX4E` | 4-letter serial code when unique (empty if >20 entries share it) |
| `crc`, `size` | `88dab27f`, `4194304` | Lowercase CRC32 and exact byte size |
| `name` | `Super Mario Advance 4 ...` | Full title as listed (language lists like `(En,Fr,De)` are not split out) |
| `region` | `USA,Europe` | Slashes normalized to commas |
| `rev` | `Rev 1`, `v1.1` | Revision tag when present |
| `tags` | `Virtual Console\|Proto` | Other bracketed tags joined by `\|` |
| `year`, `publisher`, `genres`, `players` | `2003`, `Nintendo`, `platform`, `1` | From libretro (and GameTDB for DS); genres joined by `\|` |
| `kinds` | `bts` | Available [libretro-thumbnails](https://github.com/libretro-thumbnails/libretro-thumbnails) art: `b` box, `t` title, `s` snap |

```tsv
code	crc	size	name	region	rev	tags
AX4E	88dab27f	4194304	Super Mario Advance 4 - Super Mario Bros. 3 (USA, Australia) (Rev 1)	USA,Australia	Rev 1
AX4E	d4c13ac3	8388608	Super Mario Advance 4 - Super Mario Bros. 3 (USA) (Rev 1) (Virtual Console)	USA	Rev 1	Virtual Console
	07595773	131072	Minicraft (World) (v1.1)	World	v1.1
```

### Hacks table columns

| Column | Notes |
| --- | --- |
| `md5` | First 12 hex digits of whole-file MD5 (unique per table; `nds` + `src=ra` uses RetroAchievements' header+ARM+icon hash) |
| `code` | Base game code when known |
| `kind` | `hack`, `translation`, `homebrew` (`ra` also includes `prototype`, `unlicensed`, `demo`, `testkit`, `cosmetic`, `fix`, `improvement`) |
| `name` | Up to 64 characters |
| `src` | `lr` (libretro, takes precedence on overlap) or `ra` (RetroAchievements) |

### Ranks table columns

| Column | Notes |
| --- | --- |
| `key` | Primary key from `<key>.tsv` (`crc` for cartridges, `serial` for `psx`, `romset` for arcade) |
| `ra_game_id` | Numeric RetroAchievements game ID |
| `players` | Distinct player count (`NumDistinctPlayers`) when fetched, otherwise empty |
| `achievements` | Official RetroAchievements achievement count (`NumAchievements`) |
| `points` | Official RetroAchievements total points (`Points`) |
| `true_ratio` | Difficulty ratio (`TrueRatio`, formatted to two decimal places) when available, otherwise empty |
| `hardcore_players` | Distinct hardcore player count (`NumDistinctPlayersHardcore`) when present, otherwise empty |

</details>

## Supported systems

79 systems are indexed (listed in [`systems.tsv`](systems.tsv)); 18 also publish a `<key>-hacks` table and 22 core systems carry verified RetroAchievements console IDs for `<key>.ranks.tsv.gz`.

<details>
<summary><strong>All 79 systems</strong></summary>

| Key | System | Hacks | Libretro list |
| --- | --- | --- | --- |
| `32x` | Sega 32X | — | Sega - 32X |
| `a2600` | Atari 2600 | — | Atari - 2600 |
| `a5200` | Atari 5200 | — | Atari - 5200 |
| `a7800` | Atari 7800 | — | Atari - 7800 |
| `a8` | Atari 8-bit family | — | Atari - 8-bit Family |
| `advision` | Adventure Vision | — | Entex - Adventure Vision |
| `amiga` | Amiga | — | Commodore - Amiga |
| `arcadia` | Arcadia 2001 | — | Emerson - Arcadia 2001 |
| `arduboy` | Arduboy | — | Arduboy Inc - Arduboy |
| `atarist` | Atari ST | — | Atari - ST |
| `beena` | Beena | — | Sega - Beena |
| `c64` | Commodore 64 | — | Commodore - 64 |
| `channelf` | Fairchild Channel F | — | Fairchild - Channel F |
| `coleco` | ColecoVision | — | Coleco - ColecoVision |
| `creativision` | CreatiVision | — | VTech - CreatiVision |
| `dsi` | Nintendo DSi (DSiWare) | — | Nintendo - Nintendo DSi |
| `ereader` | e-Reader | — | Nintendo - e-Reader |
| `fbneo` | Arcade, FBNeo sets | — | fbneo-split/FBNeo - Arcade Games |
| `fds` | Famicom Disk System | — | Nintendo - Family Computer Disk System |
| `gamecom` | Game.com | — | Tiger - Game.com |
| `gamemaster` | Game Master | — | Hartung - Game Master |
| `gb` | Game Boy | yes | Nintendo - Game Boy |
| `gba` | Game Boy Advance | yes | Nintendo - Game Boy Advance |
| `gbc` | Game Boy Color | yes | Nintendo - Game Boy Color |
| `gg` | Game Gear | yes | Sega - Game Gear |
| `gp32` | GP32 | — | GamePark - GP32 |
| `intv` | Intellivision | yes | Mattel - Intellivision |
| `j2me` | Java ME | — | Mobile - J2ME |
| `jaguar` | Jaguar | — | Atari - Jaguar |
| `leappad` | LeapPad | — | LeapFrog - LeapPad |
| `leapster` | Leapster Learning Game System | — | LeapFrog - Leapster Learning Game System |
| `loopy` | Loopy | — | Casio - Loopy |
| `lynx` | Atari Lynx | — | Atari - Lynx |
| `mame2000` | Arcade, MAME 2000 sets | — | mame-split/MAME 2000 |
| `mame2003` | Arcade, MAME 2003 sets | — | mame-split/MAME 2003 |
| `md` | Mega Drive / Genesis | yes | Sega - Mega Drive - Genesis |
| `msx` | MSX | — | Microsoft - MSX |
| `msx2` | MSX2 | yes | Microsoft - MSX2 |
| `n64` | Nintendo 64 | yes | Nintendo - Nintendo 64 |
| `n64dd` | Nintendo 64DD | — | Nintendo - Nintendo 64DD |
| `nds` | Nintendo DS | yes | Nintendo - Nintendo DS |
| `ndsdp` | Nintendo DS Download Play | — | Nintendo - Nintendo DS (Download Play) |
| `nes` | Nintendo Entertainment System | yes | Nintendo - Nintendo Entertainment System |
| `nes-headerless` | Nintendo Entertainment System (no 16-byte header) | — | Nintendo - Nintendo Entertainment System |
| `ngp` | Neo Geo Pocket | — | SNK - Neo Geo Pocket |
| `ngpc` | Neo Geo Pocket Color | yes | SNK - Neo Geo Pocket Color |
| `o2` | Magnavox Odyssey2 | — | Magnavox - Odyssey2 |
| `palmos` | Palm OS | — | Mobile - Palm OS |
| `pce` | PC Engine / TurboGrafx-16 | yes | NEC - PC Engine - TurboGrafx 16 |
| `pcv2` | Pocket Challenge V2 | — | Benesse - Pocket Challenge V2 |
| `pico` | Sega PICO | — | Sega - PICO |
| `picno` | Picno | — | Konami - Picno |
| `plus4` | Commodore Plus/4 | — | Commodore - Plus-4 |
| `pokemini` | Pokemon mini | yes | Nintendo - Pokemon Mini |
| `psx` | PlayStation | — | redump/Sony - PlayStation |
| `pv1000` | PV-1000 | — | Casio - PV-1000 |
| `satellaview` | Satellaview | — | Nintendo - Satellaview |
| `scv` | Super Cassette Vision | — | Epoch - Super Cassette Vision |
| `sg1000` | SG-1000 | — | Sega - SG-1000 |
| `sgx` | PC Engine SuperGrafx | — | NEC - PC Engine SuperGrafx |
| `sms` | Master System | yes | Sega - Master System - Mark III |
| `snes` | Super Nintendo Entertainment System | yes | Nintendo - Super Nintendo Entertainment System |
| `studioii` | Studio II | — | RCA - Studio II |
| `sufami` | Sufami Turbo | — | Nintendo - Sufami Turbo |
| `superacan` | Super Acan | — | Funtech - Super Acan |
| `supervision` | Watara Supervision | — | Watara - Supervision |
| `symbian` | Symbian | — | Mobile - Symbian |
| `vb` | Virtual Boy | — | Nintendo - Virtual Boy |
| `vc4000` | VC 4000 | — | Interton - VC 4000 |
| `vectrex` | Vectrex | yes | GCE - Vectrex |
| `vic20` | Commodore VIC-20 | — | Commodore - VIC-20 |
| `videopac` | Philips Videopac+ | — | Philips - Videopac+ |
| `vsmile` | V.Smile | — | VTech - V.Smile |
| `ws` | WonderSwan | yes | Bandai - WonderSwan |
| `wsc` | WonderSwan Color | yes | Bandai - WonderSwan Color |
| `x1` | Sharp X1 | — | Sharp - X1 |
| `x68000` | X68000 | — | Sharp - X68000 |
| `zeebo` | Zeebo | — | Mobile - Zeebo |
| `zxs3` | ZX Spectrum +3 | — | Sinclair - ZX Spectrum +3 |

</details>

## Verifying updates

A scheduled workflow ([`update.yml`](.github/workflows/update.yml)) runs tests, rebuilds changed tables, and signs them with the Ed25519 key matching [`table.pub`](table.pub) (incremental RetroAchievements state is kept in `ra-state/`). While `index.tsv` is unchanged, no table changed; compare unpacked `.tsv` hashes only.

```sh
# OpenSSL 3+
openssl pkeyutl -verify -pubin -inkey table.pub -rawin -in tables/index.tsv -sigfile tables/index.tsv.sig
gunzip -c tables/gba.tsv.gz | openssl dgst -sha256 -r | cut -d ' ' -f 1
```

## Credits

- **libretro-database** (<https://github.com/libretro/libretro-database>, CC BY-SA 4.0) — ROM metadata, genres, publishers, years, player counts, hacks, arcade, Redump & DS lists.
- **No-Intro** (<https://no-intro.org>) — dump lists behind libretro's `no-intro` databases.
- **Redump** (<http://redump.org>) — optical disc dump lists behind libretro's `redump` PlayStation database.
- **MAME** (<https://www.mamedev.org>, GPL-2.0-or-later) & **FinalBurn Neo** (<https://github.com/finalburnneo/FBNeo>) — arcade sets.
- **GameTDB** (<https://www.gametdb.com>) — DS metadata via libretro (submit new DS entries and fixes there).
- **RetroAchievements** (<https://retroachievements.org>) — hack/translation/homebrew hashes (`src=ra`) and per-system ranking metrics (`<key>.ranks.tsv.gz`).
- **libretro-thumbnails** (<https://github.com/libretro-thumbnails/libretro-thumbnails>) — artwork filenames for `kinds`.

## License

Scripts are licensed under GPL-3.0-or-later ([`LICENSE`](LICENSE)).
