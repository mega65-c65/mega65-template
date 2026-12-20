# MCTS tileset file format

A tileset file holds a palette and a set of tiles drawn in MEGA65 full-colour
(256-colour) characters. It describes itself: a program can read the file and
know each tile's size, name and colours without knowing which game it belongs
to. It comes from mega-simcity, whose game and tile editor (TILE-EDIT) both
read and write it.

Version 1.

## On disk

The file is saved as a PRG, so the KERNAL puts a 2-byte load address in front
of it. Writers put `$00 $00` there. Those two bytes are not part of the format:
every offset below counts from the byte after them (the `M` of `MCTS`).

The whole file, without the 2 PRG bytes, must be no larger than 65,534 bytes,
so that a single KERNAL load can bring it into one 64 KB bank. A game may set
a smaller limit of its own.

## Layout

The file has four parts, in this order:

| Part | Size | Starts at |
|---|---|---|
| Header | header length (64 in version 1) | 0 |
| Tile table | 16 × tile count | header length |
| Palette | 3 × colour count | header length + 16 × tile count |
| Character data | 64 bytes per character, to the end of the file | palette start + 3 × colour count |

Readers must use the header length field to find the tile table, not a fixed
64, so that a later version can add header fields.

### Header

| Offset | Size | Field | Notes |
|---|---|---|---|
| 0 | 4 | ID | `MCTS` (`$4D $43 $54 $53`). A file without it is not a tileset. |
| 4 | 1 | Version | 1. |
| 5 | 2 | Header length | 64. Where the tile table starts. |
| 7 | 1 | Character format | 0 = full-colour, 64 bytes per character. Other values are reserved. |
| 8 | 12 | Tileset name | PETSCII, padded with spaces. |
| 20 | 1 | Colour count | Number of palette colours, counted from colour 0. 1–255, or 0 for 256. |
| 21 | 2 | Tile count | Number of entries in the tile table. |
| 23 | 41 | Spare | Zero. |

### Tile table

One 16-byte entry per tile.

| Offset | Size | Field | Notes |
|---|---|---|---|
| 0 | 2 | Tile ID | 1–65535, unique within the file. 0 is never used, so a game can use it to mean "no tile". |
| 2 | 1 | Width | In 8×8 characters, 1–255. |
| 3 | 1 | Height | In 8×8 characters, 1–255. |
| 4 | 1 | Flags | Zero. Reserved. |
| 5 | 1 | Category | 0 = none. Other values are defined by each game. |
| 6 | 10 | Tile name | PETSCII, padded with spaces. |

### Palette

Three blocks, each one byte per colour: every colour's red, then every
colour's green, then every colour's blue.

Each byte has its two halves (nibbles) swapped, which is how the VIC-IV
palette registers take them: a red of `$37` is stored as `$73`. Each block can
be copied straight to `$D100` (red), `$D200` (green) or `$D300` (blue),
starting at colour 0.

A program that loads a palette of fewer than 256 colours leaves the other
colours as they were.

### Character data

Each character is 64 bytes: 8 rows of 8 pixels, one byte per pixel, each byte
a palette colour.

The tiles' characters are stored back to back, in the order of the tile table,
with nothing between them. Inside a tile, characters run left to right, then
top to bottom:

```
character = tile's first character + row × width + column
```

Nothing in the file says where a tile starts. A reader works it out by adding
up width × height for each tile before it in the table. The character data
holds exactly the sum of width × height over all the tiles.

## Rules

- **Byte order:** two-byte fields are low byte first.
- **Names** are upper-case PETSCII, padded with spaces (`$20`), so they print
  straight to the screen.
- **Unknown values:** writers set flags, spare bytes and reserved values to
  zero. Readers ignore flags and spare bytes they don't understand.
- **Versions:** adding a field in spare space does not change the version.
  Moving or changing the meaning of a field does. A reader refuses a version
  newer than it knows.
- **Tile IDs, not positions:** programs refer to tiles by ID. Tiles may be
  reordered, inserted or deleted (the editor may do all three), so a tile's
  position in the table means nothing outside the file. A game builds an
  ID → first-character table when it loads the file, and reports an ID it
  needs but can't find rather than drawing something else.
- **Character numbers are the game's business:** the file says nothing about
  where a game puts the characters in its character memory.

## Reading a file

1. Skip the 2 PRG bytes.
2. Check the ID is `MCTS`, the version is 1 or lower and the character format
   is 0.
3. Tile table at header length; palette at header length + 16 × tile count;
   character data at the palette start + 3 × colour count (with colour count
   0 meaning 256).
4. Walk the tile table keeping a running character count: each tile's first
   character is the count so far; then add width × height.
5. Check the character data is exactly 64 × that total.

## Worked example

A tileset called `DEMO` with 16 colours and two tiles:

- ID 1, `GRASS`, 1×1 characters, category 1.
- ID 2, `HOUSE`, 2×2 characters, category 4.

| Offset | Bytes | Meaning |
|---|---|---|
| (disk) | `00 00` | PRG load address, not part of the format |
| 0 | `4D 43 54 53` | `MCTS` |
| 4 | `01` | Version 1 |
| 5 | `40 00` | Header length 64 |
| 7 | `00` | Full-colour characters |
| 8 | `44 45 4D 4F 20 20 20 20 20 20 20 20` | `DEMO` and 8 spaces |
| 20 | `10` | 16 colours |
| 21 | `02 00` | 2 tiles |
| 23 | 41 × `00` | Spare |
| 64 | `01 00 01 01 00 01` + `GRASS` and 5 spaces | Tile ID 1, 1×1, flags 0, category 1 |
| 80 | `02 00 02 02 00 04` + `HOUSE` and 5 spaces | Tile ID 2, 2×2, flags 0, category 4 |
| 96 | 16 bytes | Red, colours 0–15 |
| 112 | 16 bytes | Green, colours 0–15 |
| 128 | 16 bytes | Blue, colours 0–15 |
| 144 | 64 bytes | `GRASS`: its one character |
| 208 | 256 bytes | `HOUSE`: top-left, top-right, bottom-left, bottom-right |

The file is 464 bytes, 466 on disk. `GRASS` starts at character 0 and
`HOUSE` at character 1.

## Tools

`tools/mcts.py` reads and writes the format, as a Python library and from the
command line:

| Command | Does |
|---|---|
| `python tools\mcts.py info FILE` | Prints the header and the tile list |
| `python tools\mcts.py png FILE OUT.png` | Draws every tile on a grey sheet, to look at |
| `python tools\mcts.py export FILE OUT.png OUT.txt` | Writes an editable sheet and its tile list |
| `python tools\mcts.py import SHEET.png TILES.txt OUT [NAME] [FIRST]` | Builds a tileset from a sheet and a tile list |

The sheet is an RGBA PNG on an 8×8 character grid. The tile list has one line
per tile: `id name x y w h [category]`, with x, y, w and h in characters and
`_` for a space in the name. Transparent pixels become colour 0, and the art's
colours are quantised into entries FIRST (default 1) to 255. An `export`
followed by an `import` gives back the same pixels, though palette entries may
move. In a build, call `mcts.from_sheet(...)` from `tools/build_assets.py` and
save the tileset into `target/assets/`.

A game can name its categories and fix palette entries of its own (mega-simcity
keeps 240–247 for its interface). Write them down in `src/assets/README.md`.

On the MEGA65, `src/lib/files/tileset.asm` loads a tileset: load the file into
attic at boot with `load_to_attic`, then `tset_open`, `tset_palette`, and
`tset_find` / `tset_copy` to get each tile's characters by ID
(`private/examples/tsetdemo.asm` shows every tile of a tileset).

mega-simcity's TILE-EDIT edits these files on the MEGA65 itself. It isn't
part of the template.
