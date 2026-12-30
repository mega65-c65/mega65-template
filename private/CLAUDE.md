# Private notes (not in git)

This file and everything else under `private/` is gitignored. It's imported by `.claude/CLAUDE.md`.
It holds the machine paths, the reference repos and anything else that shouldn't be published.

What's in this folder:

| Path | What |
|---|---|
| `private/docs/` | The MEGA65 book (`mega65-book.pdf`), a port's `FORMATS.md` and other project-private documents. General MEGA65 knowledge goes in the public `docs/MEGA65_NOTES.md` instead. |
| `private/examples/` | `libdemo.asm`, `libdemo2.asm`, `libdemo3.asm`: between them they use every library module. To build one, copy it over `src/main.asm` and run `build.bat`. `ovldemo.asm` tests `lib/core/overlay.asm` (11 overlays, nested `#FAR` calls); its header gives the `OVERLAYS=` line and the expected peeks. `v400demo.asm` shows the 640x400 modes, one screen each (80x50 text, characters, NCM, 256-colour framebuffer); fire or SPACE for the next; `-D V4D_FIRST=n -D V4D_AUTO=0` to test one. `tsetdemo.asm` tests `lib/files/tileset.asm`: it loads an MCTS tileset ("tileset" on the disk) and draws every tile; its header lists the results to peek. `megademo.asm` is an old-school demo ("FORTY MEGAHERTZ" by NIBBLE SWAP, 8 parts, fire skips) showing off `video_fcm`, `draw`, `fcm_text`, `fcm_cache`, `palette`, `hwsprite`, `rrb`, `fcm640`/`draw640` (640x400x16), `lib/gui` (a desktop driven by a script through `gui_dbg_ev`) and `text` (80x50); too big for bank 0, it uses `overlay` (resident + OVL0 effects + OVL1 desktop: build with `OVERLAYS=0 1`); `-D DM_FIRST=n -D DM_ONE=1` runs one part; the built disk is `private/demo/megademo.d81`. `sdwdemo.asm` tests `lib/files/sdwrite.asm`: writes files to the SD card, tries the refusals, reads them back with `sdfile` (results at `sdw_res`, listed in its header); run it on an SD image from `private/tools/make_sdimg.py` (mega65-emu `--sdimg`; or mega65-emu `--sd DIR`, where the written files appear in DIR), never your card. Xemu's HYPPO doesn't see such an image's files, so there only the raw writes can be checked. `tabsdemo.asm` shows `lib/gui`'s tab strips (`GK_TABS`): one that fits, one that scrolls. `streamdemo.asm` plays `lib/sound/audio.asm`'s attic streaming with no files (the sounds are made at start-up): keys 1-4 pick a 689 Hz or 172 Hz sine, a packed 4-bit sine or a sweep, B puts back the old end-address bug for comparison (a tick every ring loop), SPACE mutes; `-D SD_FIRST=n -D SD_BUG=1` for test builds (mega65-emu `--wav` records the output). `platdemo.asm` is a small side-scrolling platformer using `tilemap`, `tilecoll`, `actors`, `plat`, `tick50` and the SID sequencer; its header lists the test hooks. `guidemo.asm` has a canvas (`GK_CANVAS`). `chaindemo.asm` tests `lib/files/chain.asm`: it starts itself again from the disk after the takeover (SPACE), passing a run count at `$1D80`, and tries a missing file (F); `-D CD_AUTO=1` for the test. `iffdemo.asm` (built by `private/tests/iff_build.sh`) tests `lib/files/iff.asm`; `-D IFD_BUF=1` puts its buffers at `IFF_BUF`. |
| `private/resources/` | For a port, the original disks. |
| `private/tools/` | Every script the build doesn't need: `xemu_run.py` (headless Xemu test), `me_test.py SCRIPT.txt` (a mega65-emu `--script` test against the newest `target/*.d81` and its `.lbl`; run it from Git Bash; jumpmaker65's `private/tests/*.txt` are examples), `vice/` (VICE monitor helpers), `d64.py`, `adf.py`, `disasm6502.py`, `shade.py`, and any import/extract tools. Also: `pc_prof.py` (profiler: samples the PC over a kept-open monitor connection, names overlay code from the `.lst`, `--callers`), `pc_sample.py` (its simple ancestor), `lbl_near.py ADDR` (labels near an address), `ovl_check.py` (finds direct calls between overlays), `make_manual.py` (Markdown subset to a PDF manual with contents and screenshots; needs reportlab), `make_sdimg.py` (a blank FAT32 SD card image, 64 MB by default, for testing SD writes), `fat32img.py` (lists, extracts and checks the files on an SD card image), `audit_library.py` (regression tests in mega65-emu for six fixed library defects: text scroll, fades, palette brightness, `rom_unprotect`, `#FAR` flags, rectangle clipping); `audit_library_round2.py` to `audit_library_round8.py` cover the later rounds (HUD placement, unpack carries, overlay alignment, `key_flush`, stream end, `ftext_dec`, `d6_frame` past row 255, `d6_char` clipping, palette index 255, music voices, big-text width, `IFF_MAX_W`, `vblit` across a megabyte, long text-view lines, nested and focusless dialogs, `c64_charset` banks, `fcos_deg` overflow, patrols at the map edge, help topics 64+, audio control bytes, inline strings over a page, long help pages, framebuffers off a 64 KB bank, mouse limits, RRB objects over 16 rows, directory-name prefixes, PSID speed bits past song 32); results go to `private/temp/`. `sid_check.py ORIG.sid PATCHED GAME_PRG` runs a PSID and its `tools/sid_tune.py` patch in a 6502 emulator and checks every SID write matches and is mirrored. |
| `private/tests/` | Library tests beyond the audits: `rrb_terminator.py`, `guidemo_canvas.txt`, `guidemo_blink.txt`, `tabsdemo.txt`, `chaindemo.txt`, `iffdemo.txt` with `iff_build.sh` and `iff_verify.py` (an independent IFF decoder); how to run each is in its `README.md`. |
| `private/temp/` | Temporary extracted or intermediate data. |

## Porting a C64 game (or making a replica)

- The original disks go in `private/resources/`. Using them is fine.
- Extract from them with a Python tool under `private/tools/` instead of hand-copying data, but
  **import once into editable sources in `src/assets/`**: PNG sprite sheets and asm tables,
  font and sound data, all checked in. The build compiles `src/assets/` and must never need
  the original disk. Keep the disks and anything copied straight from them out of git. The
  user edits these assets by hand, so re-importing overwrites edits; say so in the tool.
  Use a one-off `private/tools/import_original.py` (extraction) and a `tools/build_assets.py` that runs every build (build-only, so it stays in `tools/`). Put intermediate extracted data in `private/temp/`.
- `private/tools/d64.py` reads files straight from a D64; `private/tools/adf.py` reads AmigaDOS ADF images.
  `private/tools/disasm6502.py` is a tracing disassembler for the memory image. `private/tools/shade.py` turns
  low-resolution C64 shapes into smoothed, shaded 256-colour art.
- Ship the original's own graphics and sound wherever possible.
- Keep a `TODO.md` for parity with the original.
- **Pin down the design first:** study the original, write down its formats, and record its
  behaviour (see "Studying a C64 original" below).
- Workflow: study the original (VICE dumps, recordings, screenshots) and write the formats down
  in `private/docs/FORMATS.md`. Then write the import tool that reads `private/resources/` once
  and writes `src/assets/`.
- To compare a remake's pacing with the original, sample one value that tells the screens
  apart in both, a few times a second, over minutes of each demo. In VICE use `io d000`.

### Studying a C64 original

How mega-dust reverse-engineered Metal Dust:

- Boot the original in VICE, dump memory at known moments with the remote monitor, and match the
  dumps against the disk files. Watch for RLE or packed files; mega-dust's level files were
  zero-run RLE.
- Find the render routine from the VIC registers (`io d000`). Search the code for `STA` into
  screen RAM, then disassemble (`private/tools/disasm6502.py`; VICE `d` also works).
- Record gameplay by sampling the game's sprite multiplexer tables and scroll registers. Samples
  about 30 frames apart were too coarse for exact enemy paths: record every frame or two. A bot
  plays the game: see `mega-dust/tools/vice/bot.py` and `mega-dust/tools/record_waves.py`.
- Write the formats down in `private/docs/FORMATS.md` as you find them.
- archon65's comparison: original median fight 10.7 s and 49% of the time in the arena; the
  remake 11 s and 46%.

## Working code to copy (all 64tass, 45GS02)

The library already has the reusable parts (`src/lib/README.md`; `private/examples/` uses every
module). For whole-game code, look here:

| Need | Where |
|---|---|
| Boot loader: many files, several D81s, HYPPO auto-mount, staged into attic | `mega-dust/src/main.asm` (`boot_load`, `mount_disk`, `stage_to_attic`) + manifest generated by `mega-dust/tools/extract.py` |
| FCM 40x25 setup, three screen RAMs, palette, frame IRQ, double buffering | `mega-dust/src/video.asm` |
| Background scrolling in a framebuffer: per-pixel-column DMA with source/dest step 8 | `mega-dust/src/game.asm` (`draw_background`) |
| 2-pixel scroll by shifting the shown buffer (8 phase DMAs) | `Rocky65` |
| DMA sprite blitter (column-major FCM sprites, transparency, clipping, bounding boxes) | `mega-dust/src/blit.asm` |
| C64 multicolour sprite / charset / Koala picture to FCM conversion | `mega-dust/src/level.asm` (`convert_one`, `convert_charset`, `show_koala`) |
| Object pool, 8.8 movement, hit boxes, tile collision | `mega-dust/src/objects.asm` |
| Streaming long audio from attic through a chip-RAM ring buffer; mixer routing; SID effects | `mega-dust/src/sound.asm`; `megasam` (ring buffer, reliable stop of a looping channel, tested on hardware) |
| Joystick + keyboard matrix (cursor keys with SHIFT, WASD) | `mega-kong/src/input.asm`, `mega-dust/src/input.asm` |
| Dirty-rectangle restore from an attic background master | `mega-kong/src/gfx.asm` |
| 60 Hz logic on 50 Hz PAL, per-tick trace buffer, flow-test script | `mega-kong` |
| Overlays: modal and mode windows, jmp entry tables, overlays built against the resident `.lbl` | `deluxepaint65/src/overlays/` |
| KERNAL file I/O while BASIC65 stays resident; DOS command channel; returning to BASIC with CHARPTR restored | `mega-python` (`docs/INTERNALS.md`), `basic65-compiler` |
| RRB (raster rewrite buffer) sprites | `mega65-rrb-sample/src/modules/rrb_sprite.asm` |
| NCM fine and coarse scroll, generic screen modes | `m65-fcm/src/ncm_scroll.asm`, `m65-fcm/src/fcm.asm` |
| Ethernet: reset, transmit, receive, polled TCP/IP | `mega-ip/src/eth.asm`, `mega-ip/src/mega65.asm` |
| High-score table / score handling, collision on a playfield | `Pinball65` |
| Menu built from cell patches over a picture | `mega-dust/src/menu.asm` |
| 24-bit image to 256 colours on the machine: median-cut palette, Floyd-Steinberg, lazy inverse colour map (with a bit-exact Python model) | `lightsource/src/recolour.asm`, `lightsource/private/tools/ref_palette.py` |
| Recursive ray casting in fixed point: sphere / plane hits, shadows, reflection, refraction, a frame stack | `lightsource/src/trace.asm` (maths in `lib/core/fixed.asm`) |

## User preferences from past projects

- On the Metal Dust port the user asked for big data (music, levels) to load into attic RAM.
- Don't use the name of a commercial original if the user says otherwise. For example, "Mega Dust"
  not "Metal Dust": logos and text in pictures were edited to match.
- archon65 shows the import pattern for ports: `tools/import_original.py` (one-off),
  `tools/build_assets.py` (every build), `src/assets/README.md` (the formats). Its `tools/art.py`
  and `tools/build_assets.py` show the whole pipeline: rendering, PNG sheets, palette
  quantisation and packing.
- Frame-timed input scripts: see archon65's `dbg_script` in `src/player.asm`. Count drawn frames
  with something like archon65's `frames_shown`.
- Pacing comparison against an original: archon65's `TODO.md` shows the result (in VICE, `$D018`
  was `$18`/`$19` in the Archon arena). It confirmed pixel-exact hits.

## Machine and tool locations

| What | Where |
|---|---|
| MEGA65 book (the "Compendium" PDF) | `private\docs\mega65-book.pdf`, also `C:\Users\scott\Downloads\mega65-book.pdf` (1437 pages) |
| Xemu MEGA65 emulator | `C:\Emulation\Mega65\xmega65.exe` (`run.bat` and `private/tools/xemu_run.py` use this path) |
| VICE 3.9 (GTK3) | `C:\Emulation\Commodore\vice\GTK3VICE-3.9-win64\bin\`, for example `x64sc.exe` (C64) and `xscpu64.exe` (C64 + SuperCPU) |
| VICE ROMs (SuperCPU, JiffyDOS) | `C:\Emulation\Commodore\roms\` (already configured in VICE) |
| Assembler / disk tool | `64tass.exe` (v1.60) and `c1541.exe` in the repo root (run as `.\64tass.exe`). Manual: https://tass64.sourceforge.net/ (anchors such as `#branch-long`) |
| Python | `python` (3.11, Pillow, pypdf and reportlab installed) |
| Shells | PowerShell 5.1 is primary (no `&&`). Git Bash is available for POSIX scripts. |

**Searching the book:** extract its text once to a scratch file:

```python
import pypdf
r = pypdf.PdfReader(r"private\docs\mega65-book.pdf")
open("book.txt", "w", encoding="utf-8").write(
    "\n".join("=====PAGE %d\n" % i + (p.extract_text() or "") for i, p in enumerate(r.pages)))
```

Then grep it, for example for `MIXREGSEL`, `CH0CURADDR`, `hyppo_d81attach0` or `ETRIG`.

Useful sections:

| Topic | Location |
|---|---|
| Audio DMA | Appendix P, pp. P-18 to P-23 |
| Audio mixer | Appendix V, pp. V-23 to V-26 |
| Hypervisor (HYPPO) calls | Appendix N |
| Memory map | Chapter 14 |

## Reference repos (`C:\Users\scott\repos\`)

All are 64tass / 45GS02 unless noted. Lift code from them; don't reinvent it. The template itself
lives at `C:\Users\scott\repos\.template`; add new reusable library code there as well.

| Repo | Good for |
|---|---|
| `mega-dust` | Most complete reference. It has: <ul><li>a 4-D81 boot loader with HYPPO auto-mount, loading everything to attic</li><li>a 28-bit `dma_copy_far` that splits at megabyte boundaries</li><li>a double-buffered FCM column-major framebuffer, with fine scroll baked in (320 pixel-column DMAs)</li><li>a DMA sprite blitter with transparency and bounding boxes</li><li>audio-DMA streaming from attic through a ring buffer</li><li>mixer setup, SID sound effects, the HUD, and a menu built from picture patches</li><li>`tools/xemu_run.py`, plus the VICE recording bot in `tools/vice/` (`bot.py` plays a game and records its sprite tables)</li></ul> Its `objects.asm` / `enemies.asm` / `game.asm` are a good pattern for action games. |
| `archon65` | Port with the full asset pipeline (import once, build every time), frame-timed debug input scripts, `fcm_text`, `fcm_cache`, `sprite_touch`, `unpack` |
| `lightsource` | Ray tracer at 640x200x256: `lib/core/fixed.asm` 16.16 maths, `lib/video/fcm640.asm`, a 2-pass adaptive palette, and the test pattern of a bit-exact Python model compared against `-dumpmem` (`private/tools/rt_test.py`) |
| `mega-kong` | DMA column blitter with dirty rectangles, raster IRQ without the KERNAL, joystick and keyboard input, audio-DMA samples (`docs/AUDIO_DMA.md` is a good register reference) |
| `little-mega-people` | FCM screen setup, CPU sprite blitter with masks, nibble-swapped palette, attic layout, sample playback |
| `mega-simcity` | Where this template came from. Separate loader PRG with a trampoline, overlays in attic, mouse driver, hardware sprites for pointers, Xemu-vs-hardware sprite-X correction (`$D60F` bit 5). Its `.claude/CLAUDE.md` has the original long gotcha list. |
| `m65-fcm` | Generic `set_screen_mode` (text/FCM/NCM, 40/80 columns), NCM coarse and fine scroll |
| `mega65-rrb-sample` | Minimal RRB (raster rewrite buffer) software sprites with GOTOX. Mega65Tutorials 8-10 also cover RRB. |
| `fcmlib` | BASIC65 / CBM prg Studio. Not useful for assembly. |
| `M65_Examples`, `Mega65Tutorials`, `megagfx`, `megapc`, `mega128`, ... | Various experiments; grep them when looking for a specific register use |

## Running the emulators on this machine

### Xemu

- Xemu is `C:\Emulation\Mega65\xmega65.exe`. Use it for every test; don't ask whether it's
  available.
- **Headless (what the harness runs):**
  `C:\Emulation\Mega65\xmega65.exe -headless -sleepless -besure -uartmon :4510 -screenshot shot.png -8 target\game.d81 -autoload`,
  plus `-dumpmem mem.bin` for a chip-RAM dump on exit. Leave Xemu with the uartmon `~exit`
  command so the exit files get written (`private/tools/xemu_run.py` does all of this).
- Never run it without `-headless` from a tool call (`-h` included): the window blocks the call.
- **Interactive:** `C:\Emulation\Mega65\xmega65.exe -8 target\game.d81 -autoload`. Add
  `-hdosvirt -hdosdir <dir>` so the program's HYPPO `d81attach` / `loadfile` calls find files in
  `<dir>` (that's how mega-dust auto-mounts disks 2-4).

### VICE (C64 / SuperCPU) for studying an original

- Start with a remote monitor, logging output so the bash tool doesn't capture it:

  ```
  C:\Emulation\Commodore\vice\GTK3VICE-3.9-win64\bin\x64sc.exe -remotemonitor -remotemonitoraddress ip4://127.0.0.1:6510 -8 disk.d64
  ```

  (use `xscpu64.exe -simmsize 16 -drive8type 1581` for SuperCPU D81 games). `-autostart` is
  unreliable with the SCPU ROM.
- **Typing:** the monitor command `keybuf load"*",8,1\nrun\n` types into the KERNAL buffer. It works
  for BASIC, but a game that scans the CIA matrix ignores it. Send real key presses to the VICE
  window with `private\tools\vice\hostkey.ps1 -Key " "` instead.
- **Joystick:** turn on keyset joystick through the monitor:

  ```
  resourceset "KeySetEnable" "1"
  resourceset "KeySet1Fire" "122"      (Z)
  resourceset "KeySet1North" "105"     (I)
  resourceset "KeySet1South" "107"     (K)
  resourceset "KeySet1West" "106"      (J)
  resourceset "KeySet1East" "108"      (L)
  resourceset "JoyDevice2" "2"
  ```

  Then send those keys. The numpad joystick and the binary monitor's `joyport set` didn't work.
- **Monitor commands:**

  | Command | Use |
  |---|---|
  | `bank ram` / `bank ram02` | Pick the C64 RAM or a SuperCPU bank |
  | `save "f" 0 0000 ffff` | Dump memory to a file |
  | `io d000` | VIC state: mode, screen, charset, sprites |
  | `screenshot "f.png" 2` | Save a screenshot |
  | `sw` | Cycle stopwatch |
  | `attach "disk2.d81" 8` | Swap disks |
  | `warp on` | Speed up loading |

- **Reconnect to the monitor for every command batch.** A long-lived connection, or a watchpoint,
  crashed VICE.
- `private\tools\vice\` has `vmon.py`, `snap.py` (screenshot), `mon.py "cmd ;; cmd"` and `hostkey.ps1`.
  `C:\Users\scott\repos\mega-dust\tools\vice\bot.py` shows a bot that plays a game and records its
  sprite tables.
