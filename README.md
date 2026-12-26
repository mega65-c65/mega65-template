PROJECT NAME
============

One paragraph: what this is (a MEGA65 game: genre, goal, players).

Build
-----

Run `build.bat`. It assembles `src/main.asm` with 64tass and writes `target/<project>.d81` with
c1541. If the project ships assets, `tools/build_assets.py` runs first: it turns
`src/assets/` into `src/gen/` and the packed files in `target/assets/`, using
`tools/m65assets.py` and `tools/pack.py` (and `tools/mcts.py` for full-colour character
tilesets, `docs/TILESET_FORMAT.md`). With code overlays (`OVERLAYS=` in `build.bat`, see
`src/lib/README.md`), each overlay becomes its own file on the disk, cut out of the one
assembly by `tools/cut.py`. (Delete this sentence if the project has none.)

The default asset builder reserves palette entries 0-15 for fixed colours and uses
16-254 for art. FCM pixel value `$FF` selects the cell's colour-RAM colour, so the
builder leaves index 255 unused.

Run
---

`run.bat` builds the project and starts Xemu with `-autoload`. On a real MEGA65, mount the
D81 and run it; `AUTOBOOT.C65` starts it automatically.


Bundled tools
-------------

The repo root includes three Windows command-line tools that `build.bat` runs:

| Tool | Used for | Project | Source |
|---|---|---|---|
| `64tass.exe` (v1.60.3243) | Assembler | [64tass](https://tass64.sourceforge.net/) | [SourceForge](https://sourceforge.net/projects/tass64/) |
| `c1541.exe` (VICE 3.9) | Writes the D81 | [VICE](https://vice-emu.sourceforge.io/) | [GitHub mirror](https://github.com/VICE-Team/svn-mirror) |
| `petcat.exe` (VICE 3.6.1) | Tokenises BASIC 65 programs (`src/basic/*.bas`, `-w65`) | [VICE](https://vice-emu.sourceforge.io/) | [GitHub mirror](https://github.com/VICE-Team/svn-mirror) |

These are separate projects by their own authors, distributed under the GNU GPL, and included
unmodified so that the project builds without installing anything else. Their licences apply to them,
not to this project.

Controls
--------

...

Architecture
------------

Built on the template's library (`src/lib/`, see its README): list the modules used here.


* Boot: assets are KERNAL-loaded once, in the untouched BASIC65 state, into attic RAM. Then the
  program takes over the machine and DMAs data in as needed.
* ...

**Starting a new game or app:** `docs/CHOOSING_MODULES.md` says which library modules and which
example program to start from for each kind of program (arcade, platformer, board game, text,
editor...).

Note: this is a 45GS02 target. `STZ` stores the Z register, not zero; use `LDA #0 / STA`. See
`docs/MEGA65_NOTES.md` for MEGA65 programming notes, and `.claude/CLAUDE.md` for the short
list of gotchas.

`tools/` holds only the scripts the build needs. `private/` holds local notes, the library
examples, test and development tools, temporary data and the MEGA65 book. A project made from
this template keeps it out of git: copy `project.gitignore` over `.gitignore` (and delete
`project.gitignore`) before the project's first commit. The template repo itself tracks
everything.
