# Choosing modules: which parts of `src/lib/` a new project needs

The library has about 50 modules. A project includes only the ones it uses. This page gets you
from "what kind of program am I making?" to a short list of includes and an example to start
from. Each module's routines are documented at the top of its file, and `src/lib/README.md`
has the full table. The examples are in `private/examples/`: copy one over `src/main.asm` and
run `build.bat`.

## 1. Every project

| Module | Why |
|---|---|
| `platform.asm`, `lib/core/zp.asm`, the project's `zp.asm` | Register names, the base page |
| `core/system.asm` | `#TAKEOVER`, the frame IRQ (`irq_install`, `irq_hook`), `wait_frame`, `tick50` |
| `core/dma.asm` | Copies and fills, including `dma_copy_far` across megabytes. Nearly everything else needs it |
| `files/loader.asm` | Loading files at boot, before the takeover (`load_file`, `load_to_attic`). Add `files/manifest.asm` and `files/unpack.asm` when `tools/build_assets.py` packs your assets |
| `input/input.asm` *or* `input/keyboard.asm` | Joystick and game keys (`read_input`) *or* typed text (`key_get`) |
| `sound/sid.asm` | Sound effects with priorities, and a small three-voice music sequencer |

## 2. Pick by kind of program

The screen technique is the decision that is hardest to change later, so it comes first.

| Kind of program | Screen | Add these modules | Start from |
|---|---|---|---|
| **Arcade or shooter**: many moving objects on a 320x200 picture | `video/video_fcm.asm` (double-buffered Full Colour framebuffers, optional HUD rows) | `draw/blit.asm` (sprites with transparency and clipping) or `draw/vblit.asm` (any size up to 255x255), `draw/sprite_touch.asm` (pixel-exact hits), `draw/fcm_text.asm` (score text), `draw/fcm_cache.asm` (restore the background from attic), `video/palette.asm` (fades) | `libdemo.asm` (framebuffers, `blit`), `libdemo3.asm` (`fcm_text`, `fcm_cache`, `sprite_touch`). Whole games: mega-dust, archon65 |
| **Side-scrolling platformer** | `video/rrb.asm`: the VIC-IV draws the objects over a character map, with little CPU time | `game/tilemap.asm`, `game/tilecoll.asm` (slopes, one-way platforms), `game/actors.asm`, `game/plat.asm` (jump feel), `video/rrbframes.asm` (hundreds of animation frames in attic), `system`'s `tick50` | `platdemo.asm`, and the "Platform games" section of `src/lib/README.md`. Whole game: jumpmaker65 |
| **Top-down or single-screen game with many objects over tiles** (maze, puzzle, sports) | `video/rrb.asm` | `files/tileset.asm` (MCTS tiles from `tools/mcts.py`), `game/tilecoll.asm` if walls matter, `game/actors.asm` if the objects move with physics | `platdemo.asm`, without the scrolling |
| **Board, card or strategy game**: few objects moving at once | `video/video_fcm.asm` | `draw/draw.asm` and `draw/draw_shapes.asm` (lines, boxes, fills), `draw/fcm_text.asm`, `video/hwsprite.asm` (a pointer), `input/mouse.asm` | `libdemo2.asm`, `shapesdemo.asm` |
| **Text adventure or text-mode game** | `video/text.asm` (40 or 80 columns, 25 or 50 rows) | `input/keyboard.asm` | `libdemo2.asm`'s last screen (80-column results); `v400demo.asm` for 80x50 |
| **Tool with menus and dialogs, DOS style** | `lib/tui/` (80x25 or 80x50, colour per cell, mouse) | `files/kstream.asm` (the file dialog needs it), `input/mouse.asm`, `video/hwsprite.asm` | `tui50demo.asm`, and `src/lib/tui/README.md` |
| **Editor, paint program or mouse-driven app** | `video/fcm640.asm` + `draw/draw640.asm`: 640x200 or 640x400, 256 or 16 colours | `lib/gui/` (Windows 95-style windows, menus, lists, tab strips, canvases), `input/mouse.asm`, `video/hwsprite.asm`, `files/kstream.asm` or `files/kfile.asm` for files, `files/iff.asm` for pictures, `core/overlay.asm` once the code outgrows bank 0 | `guidemo.asm`, and `src/lib/gui/README.md`. Whole app: jumpmaker65's JMAKER |
| **640x400 graphics** | `video/v400.asm` (80x50 characters, a 256-colour framebuffer, or 16-colour NCM) | As for the matching 320x200 kind | `v400demo.asm` |
| **Demo or effects** | Any of the above | `video/palette.asm` (fades, rainbow cycles), `draw/draw.asm`, `video/hwsprite.asm` | `megademo.asm` (eight parts, one per technique) |

## 3. Add by need

| You need | Module | Notes |
|---|---|---|
| High scores or save games | `files/kfile.asm` | Saves and loads a block after the takeover, on any drive (`kf_device`) |
| Big files after the takeover, or reading a directory | `files/kstream.asm` | A block at a time; SEQ and PRG. Don't combine with `kfile`: both use `$1600`-`$1DFF` |
| Files on the SD card | `files/sdfile.asm`, `files/sdwrite.asm` | Lists and loads through HYPPO; writes new files with raw FAT32 sector writes |
| Pictures (IFF ILBM, as Deluxe Paint saves them) | `files/iff.asm` | Load and save, 1-8 bitplanes. `IFF_BUF` puts its buffers where you want them |
| More code than fits below `$D000` | `core/overlay.asm` | Code swapped in from attic, with calls between overlays (`OVERLAYS=` in `build.bat`); `ovldemo.asm` |
| An editor that runs its game, or a menu that starts games | `files/chain.asm` | Starts another program from the disk after the takeover; `chaindemo.asm` |
| Large data: levels, music, graphics | `files/loader.asm` `load_to_attic` | Load into attic RAM at boot, then DMA in what's needed. Never load into `$10000`-`$11FFF` |
| Packed assets | `files/unpack.asm` + `tools/pack.py` | Zero-run packing; graphics often halve |
| Music | `sound/sid.asm` (`mus_*`), or `tools/sid_tune.py` for C64 PSID tunes | Both SIDs, mirrored for stereo |
| Samples, or long streamed audio | `sound/audio.asm` | Audio DMA reads chip RAM only. Streaming refills a ring buffer from attic; `streamdemo.asm` |
| Mouse | `input/mouse.asm` (1351) or `input/amouse.asm` (Amiga mouse) | Show the pointer with `video/hwsprite.asm` |
| The same speed on PAL and NTSC | `core/system.asm` `tick50` | 50 game ticks a second on both |
| Hardware sprites (pointers, a few objects) | `video/hwsprite.asm` | Check X positions on real hardware: see `docs/MEGA65_NOTES.md` |
| Text drawn into a framebuffer | `draw/fcm_text.asm` (320x200), `draw/draw640.asm` `d6_text` (640 wide) | 8x8, at any pixel position |
| Fixed-point maths, trigonometry | `core/math.asm`, `core/fixed.asm`, `core/fixtrig.asm` | On the hardware multiplier and divider |
| Date and time | `core/rtc.asm` | Handles BCD, 12/24-hour and Xemu's binary month |
| C64 graphics (sprites, charsets, Koala pictures) | `draw/c64gfx.asm` | Converts them to Full Colour |
| Automated tests | `input/input.asm` with `INPUT_SCRIPT = 1` (frame-timed joystick playback), `gui/autopilot.asm` (drives a GUI from a script) | Run them headless in mega65-emu or Xemu; see `.claude/CLAUDE.md` "Testing" |

## 4. Things to settle early

- **Where things go in memory.** Each module lists its defaults in `src/lib/README.md`
  ("Default memory layout"), and most can be moved with a `.weak` setting. Watch these:
  - `video_fcm`'s screens use `$0800`, `$1000` and `$C800`, so the program must end below
    `$C800`. Move its screens if `kstream` is used: its trampoline is at `$1600`.
  - `fcm640`'s 256-colour buffers, FCM sprites in `$20000`-`$3FFFF` and `v400`'s framebuffer
    use the ROM area: call `rom_unprotect` first, and keep clear of the text font at `$29800`
    while `text.asm` is on screen.
  - Keep big buffers out of `$1F800`-`$1FFFF`: that is colour RAM.
- **One screen mode at a time.** `text.asm`, `video_fcm`, `fcm640`, `v400` and `rrb` each set
  their own mode. A program can switch between them (a text title screen, then the game), but
  not show two at once.
- **RRB row length.** Every row must be drawn within one raster line. Long rows (many objects
  on one row) show black lines on real hardware but not in Xemu. See `docs/MEGA65_NOTES.md`
  "RRB" and "Raster time".
- **Overlays from the start.** If the program may outgrow bank 0 (editors usually do), set up
  `core/overlay.asm` early. Moving code into overlays later means untangling direct calls
  between them (`private/tools/ovl_check.py` finds them).
- **Test on real hardware before calling it done.** Emulators hide several timing and memory
  differences; `docs/MEGA65_NOTES.md` lists the ones found so far.
