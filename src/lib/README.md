MEGA65 library modules
======================

Include only what a project needs, after `platform.asm`, `lib/core/zp.asm` and the project's `zp.asm`.
Each file documents its routines at the top. Everything was tested in Xemu:
`private/examples/libdemo.asm`, `libdemo2.asm` and `libdemo3.asm` (kept out of git) between them use every module;
`private/examples/platdemo.asm` uses the platform-game modules (`tilemap`, `tilecoll`, `actors`, `plat`),
tested in Xemu and mega65-emu. The code comes
from mega-dust, mega-kong, deluxepaint65, mega-simcity, mega-elite, mega-python,
little-mega-people and (the platform-game methods) mega65-smb3.

Not sure which modules a new project needs? `docs/CHOOSING_MODULES.md` picks them by kind of
program, with the example to start from.

The modules are in folders by area. Include them by path, for example `.include "lib/video/video_fcm.asm"`
(`build.bat` passes `-I src`).

### `core/`: takeover, IRQ, DMA, overlays, maths, clock

| Module | Needs | Gives |
|--------|-------|-------|
| `core/system.asm` | – | `#TAKEOVER` (macro), `irq_install` + `irq_hook` (per-frame routine), `wait_frame`, `rom_unprotect`, `tick50` (carry clear = run a game tick this frame: skips one frame in six on NTSC, so logic and music keep PAL speed) |
| `core/dma.asm` | – | `#DMA_RUN list`, `dma_job` / `dma_go`, `dma_fill`, `dma_copy_far` (28-bit, splits at 1 MB boundaries), `dma_blit` list |
| `core/overlay.asm` | dma, loader | Code overlays: more program than fits below `$D000`. `ovl_boot_load` (boot: every `OVLn` file into attic), `ovl_init`, `ovl_load` (one DMA into the window), `ovl_reload` (after disk calls), `#FAR OVL_X, routine` (call into another overlay and back, both keeping their variables; nests). See "Overlays" below |
| `core/rtc.asm` | – | `rtc_read`: time and date in binary, 24-hour, validated (handles Xemu's binary month) |
| `core/fixed.asm` | – | 16.16 signed fixed point on the 32-bit Q register: `fmul`, `fdiv`, `fsqrt` (exact floor, Newton on the divider), `ppow` (Phong powers); `#MOVQ #ADDQ #SUBQ #NEGQ #FMUL #FDIV`, vector `#VADD #VSUB #VSCALE #DOT`, the Q shifts 64tass lacks (`#ASLQ_Q` ...), compare-and-branch segments (`#BGTQ #BLEQ #BLTQ #BEQZ #BNEZ`), `#ABSQ`, `#DBLQ`, `FX(v)` for tables. Include `lib/core/fixed_zp.asm` inside the project's base-page block (39 bytes) |
| `core/fixtrig.asm` | fixed | `fsin_deg` / `fcos_deg`: sine and cosine of an angle in degrees (16.16), whole degrees from a table and linear in between. `FT_PTR`: a base-page word it may change (default `ptr0`) |
| `core/math.asm` | – | `mul16`, `smul16` (signed: sign-extends both, so MULTOUT is the signed product), `smul16_7` (signed, >> 7: rotations by sines scaled by 128), `div16` (hardware), `rand`, `rand_seed_hw` (hardware RNG, bounded wait) |

### `files/`: loading at boot, files after the takeover, SD card, packed assets, pictures, tilesets

| Module | Needs | Gives |
|--------|-------|-------|
| `files/loader.asm` | dma | Boot-time KERNAL loading: `load_file` (to chip RAM), `load_to_attic` (through a staging buffer), `mount_d81` (HYPPO, D81 from the SD card), `print` |
| `files/unpack.asm` | loader, dma | Boot-time `load_packed_to_attic`: files packed by `tools/pack.py` (zero runs; graphics often halve), unpacked through chip RAM into attic. `unpack` on its own |
| `files/manifest.asm` | loader, unpack, dma | Boot-time `load_manifest`: loads every file in `src/gen/manifest.asm` (written by `tools/m65assets.py` `write_manifest`) to its attic address; `manifest_hook` per file (progress dots). Include `gen/manifest.asm` too |
| `files/kfile.asm` | – | `kfile_save` / `kfile_load` **after** the takeover (high scores, save games), through a KERNAL trampoline below `$2000`. `kfile_capture` must run at boot. `kf_device` picks the drive (8, 9 ...). |
| `files/chain.asm` | – | `chain_run`: start another program from the disk **after** the takeover (an editor running its game to test it, a menu starting a game, a game going back to its editor). A trampoline at `CH_LOW` (`$1900`) puts back the boot state, KERNAL-loads the program over the running one and jumps to it as RUN would. `chain_capture` must run at boot. Leave the next program a message in memory both leave alone (jumpmaker65: 16 bytes at `$1D80`). `private/examples/chaindemo.asm` |
| `files/sdfile.asm` | dma | The SD card's folders and files through HYPPO, before or after the takeover (no KERNAL): `sd_cd` (a path, any case), `sd_opendir` / `sd_readdir` / `sd_closedir` (entries at `SD_DIRENT`), `sd_find` / `sd_find_path` (long or 8.3 name), `sd_chdir`, `sd_load` (a whole file to chip RAM or attic), `sd_root`. HYPPO only reads: `sdwrite.asm` writes. In Xemu, `-hdosvirt -hdosdir DIR` |
| `files/sdwrite.asm` | sdfile, dma | `sd_write`: a NEW file on the SD card (path from the root, 8.3 name, any folder that exists; up to 16 MB from chip RAM or attic), by writing the FAT32 sectors itself through the SD controller (from MegaNet). One contiguous run of clusters (so a written D81 can be mounted), both FATs, the folder entry, FSInfo; FAT and folder sectors read back and compared; never overwrites (`SDW_ERR_EXISTS`, checked on the card itself), never writes the MBR, refuses odd partitions. Dated `sdw_date` / `sdw_time`, or by the RTC (`SDW_RTC` = 1). Test on an image: `private/examples/sdwdemo.asm` |
| `files/kstream.asm` | – | SEQ and PRG files of any size **after** the takeover, a block at a time: `kst_open`, `kst_read`, `kst_write`, `kst_close`, `kst_status`, `kst_command` (DOS commands), `kst_getc` (a byte at a time), `kst_exists`, `kst_remove`, `kst_name_put`, `kst_present`, and `kst_dev` for the drive; directories (open `$`). `kst_to_basic` returns to READY. `kst_capture` must be the first call at boot. Its trampoline is `kstream_tramp.asm`. Options: `KS_SRC_OUT` (the trampoline's source in section `ks_src`, for under the variables) and `KS_LOWSAVE` (`$0200-$15FF` the program's after `kst_low_take`): see "More room in bank 0" |
| `files/tileset.asm` | dma | MCTS tilesets (`docs/TILESET_FORMAT.md`, built by `tools/mcts.py`) kept in attic: `tset_open` (checks the file, indexes tiles by ID), `tset_find` (size and attic address by ID), `tset_copy` (a tile's characters to any address by DMA), `tset_palette` (the file's colours to the VIC). Load the file at boot with `load_to_attic` to `TSET_ATTIC`. `private/examples/tsetdemo.asm` |
| `files/iff.asm` | kstream (or your own byte routines: `IFF_KSTREAM` = 0) | IFF ILBM pictures (Deluxe Paint .iff/.lbm), load and save after the takeover: `iff_load` (or `iff_read_head`, look at the size, then `iff_read_body`), `iff_save` (ByteRun1 or uncompressed; the BODY size is counted in a first pass). 1-8 bitplanes, width up to `IFF_MAX_W` (default 320, `.weak`, at most 2032), any height. Pixels go to / come from a row-major buffer anywhere in chip RAM or attic (`IFF_LINEAR`: 28-bit `iff_addr`, `iff_stride`), a video_fcm framebuffer (`IFF_FCM`, `iff_fcm_target`) or your routine a row at a time (`IFF_HOOK`); loading crops to `iff_clip_w` x `iff_clip_h`. Palette `iff_pal`: 256 8-bit RGB entries laid out as `pal_src` wants (`iff_pal_show`, `iff_pal_grab`). The parts on their own: `iff_unpack` / `iff_pack` (ByteRun1 rows), `iff_planar_to_chunky` / `iff_chunky_to_planar`. Errors: carry set, A = `IFF_ERR_*`. Chunks other than BMHD, CMAP, BODY are skipped (no HAM/EHB). The caller opens and closes the file (`kst_open` "NAME,P,R" / "@0:NAME,P,W"). Buffers in section `bss` (about 1.4 KB), or at `IFF_BUF` (`.weak` 0: set it to place them yourself, `IFF_BUF_SIZE` bytes, for example in an overlay's free space). With video_fcm, move its screen RAMs off `$1000` (kstream's trampoline is at `$1600`). `private/examples/iffdemo.asm` |

### `input/`: joysticks, keys, mice

| Module | Needs | Gives |
|--------|-------|-------|
| `input/input.asm` | – | `read_input`: both joysticks, cursor keys, WASD, SPACE/RETURN fire, RUN/STOP, F1/F3/F5/F7 (`key_extra` / `key_new`); `joy`/`joy_new`, `dbg_joy`. Each source alone too, for two players: `joy_port1`, `joy_port2`, `joy_keys`. A port-1 joystick doesn't type phantom keys (`joy_key_mask`). `INPUT_SCRIPT` = 1 adds a frame-timed test script: the harness pokes (joystick bits, frames) pairs into `dbg_script` and sets `dbg_scr_on`; `dbg_script_step`, called once a frame, plays them into `dbg_joy` |
| `input/keyboard.asm` | – | `key_get` / `key_wait` / `key_flush`: typed keys from the `$D610` hardware queue (for text entry); `dbg_keys` injection |
| `input/mouse.asm` | – | `mouse_init` / `mouse_poll`: 1351 mouse in either port, clamped position (`mouse_x` and `mouse_y` are words: `MOUSE_MAX_Y` = 399 at 640x400), debounced click and release edges. Also reads an Amiga mouse, which the core shows as a 1351 by default |
| `input/amouse.asm` | – | `amouse_init` / `amouse_sample` (often) / `amouse_poll` (once a frame) / `amouse_done`: an Amiga mouse read raw from its quadrature lines, with the core's 1351 emulation turned off for its port (`$D61B`); same position and click variables as `mouse.asm`, prefixed `amouse_` |

### `video/`: screen modes, palettes, hardware and RRB sprites

| Module | Needs | Gives |
|--------|-------|-------|
| `video/video_fcm.asm` | dma | 320x200 Full Colour framebuffers (double-buffered, optional static HUD rows), palette, `fcm_present` / `fcm_irq` (hooked automatically), `fcm_clear`, full-screen picture screen |
| `video/fcm640.asm` | dma | 640-wide bitmap screens: 640x200 or 640x400 (`F640_ROWS` 25 / 50), 256 colours (Full Colour Mode, 8x8 cells) or 16 (`F640_NCM` = 1: 4 bits a pixel, 16x8 cells; `F640_NCM_BANK` the palette bank). Two framebuffers of `F640_SIZE` bytes (128,000 / 256,000 / 64,000 / 128,000; row-major cells; defaults in the file's header), `f640_init`, `f640_show`, `f640_clear`, `f640_row` + `#F640_PUT` (256 colours: write a scan line pixel by pixel), `f640_palette` (256 entries from three tables), `f640_copy10` (buffer 1 to 0). Needs `f640_ptr` (dword) and `f640_pal_r/g/b` (words) on the project's base page. The buffers can be anywhere (`F640_BUF0/1`: buffer 1 in attic is drawn into, then shown with `f640_copy10`), and so can the screen RAMs (`F640_SCR0/1`, default `$12000` / `$13000` in bank 1, which leaves bank 0 to the program). A buffer in `$20000-$3FFFF` needs `rom_unprotect` first |
| `video/hwsprite.asm` | – | The VIC-IV's 8 hardware sprites: `hws_init` (16-bit pointers, Xemu/hardware detection), `hws_shape`, `hws_place` (screen coordinates, all high bits, hardware X correction; with V400 on, y counts 400 lines and is halved for the sprite), `hws_on`/`off`, `hws_colour`, `is_real_hw`. VIC-IV extras: `hws_full_colour` (16 colours, 16 px wide), `hws_height` (tall sprites), `hws_pal_bank` / `hws_pal_edit` (a palette bank of their own; `hws_screen_bank`). `hws_from_bitmap`: 16-colour sprite data from 256-colour pixels anywhere (a tile, part of a framebuffer, attic): any width up to 16, any height up to 64, a pixel step (2 for art drawn two screen pixels to one in H640), a row stride and a colour table; the rest see-through |
| `video/v400.asm` | dma | 640x400 (H640 + V400, 80 x 50 cells): `v4_chars_init` (full-colour characters in every cell, `v4_char_put`, `v4_chars_fill`: tiles), `v4_fb_init` (256-colour framebuffer, 256,000 bytes from `$20000`: needs `rom_unprotect`; `v4_fb_clear`, `v4_plot`), `v4_ncm_init` (16 colours a 16x8 cell, 128,000 bytes; `v4_ncm_clear`, `v4_ncm_plot`, `v4_ncm_cellbank`). For 80x50 text: `text.asm` with `text_rows` = 50. `private/examples/v400demo.asm` shows all four |
| `video/text.asm` | dma | 40 or 80 column (25 or 50 rows: `text_rows`) text console without the KERNAL: `text_init`, `text_clear`, `text_goto`, `putc`, `puts`, `#PRINT`, `put_hex`, `put_dec`; scrolls by DMA |
| `video/rrb.asm` | dma | RRB (raster rewrite buffer) software sprites: the VIC-IV draws any number of objects itself over a 16-bit character screen (FCM / NCM / text background cells from a template, then GOTOX overlay slots each row), double-buffered. `rrb_init`, `rrb_bg_set` (a background cell), `rrb_begin` (a frame: template copied in by DMA), `rrb_put` (one object row at pixel X), `rrb_put_obj` (a whole object at pixel X/Y), `rrb_make_shifts` (FCM characters for the 8 vertical pixel offsets, optional palette offset for recoloured copies), `rrb_flip` / `rrb_present` (with `rrb_textx`, a fine scroll shown in the same frame), `rrb_irq` (call from the frame hook). `RRB_ROLL` = 1 adds `rrb_set_roll`: the last n rows are shown at the top of the screen, with every row's number unchanged (a status bar above the picture). `RRB_UNDER` = 41 adds an under layer: a second row of cells drawn first in each row, the background cells over it with see-through pixels, each layer with its own fine scroll (`RRB_XOFF`: everything starts 8 pixels under the left border). The test disk's part 3 (`asm/rrbdemo.asm` in mega65-emu) shows 24 objects over a plasma |
| `video/rrbframes.asm` | dma, rrb | RRB objects from frames in attic, shifted to their pixel row by one DMA a column as they're drawn, so no pre-shifted copies and hundreds of frames: `rf_unpack` (packed column-major frames to `RF_FRAMES`), `rf_draw` (frame, slot, x, y, rows, flip; rows below `RF_ROW_END`, a status bar, are skipped). From jumpmaker65 |
| `video/palette.asm` | video_fcm | `pal_set`, `pal_set_level` (brightness 0-255), `pal_fade_out` / `pal_fade_in`. Filling the master table: `pal_reset` (the default C64 colours), `pal_read` (hardware entries back into it, so colours another module set fade with the rest), `pal_rainbow` (a smooth rainbow over any run of entries, with a phase for colour cycling; `PAL_RAINBOW` = 1, 768 bytes of tables) |

### `draw/`: drawing into framebuffers: shapes, sprites, text, fonts

| Module | Needs | Gives |
|--------|-------|-------|
| `draw/draw640.asm` | fcm640, font8, `dma_init` (the DMA list address bank 0) | Drawing into the fcm640 framebuffer (any of its four modes; y is a word), clipped to `d6_cx0..d6_cy1`: `d6_plot`, `d6_fill` (by DMA: one fill a cell, or one down each byte column of a part cell; NCM: a lone nibble at either end read, changed and written), `d6_hline` / `d6_vline` (one-row / one-column fills), `d6_frame`, `d6_line` (signed ends, clipped per pixel unless both ends are inside; `d6_line_in` when the caller knows they are), `d6_inside`, `d6_text` / `d6_char` (8x8 ASCII at any pixel row, transparent or on a colour), `d6_bits` (8 pixels from a bit pattern), `d6_copy` (a run of pixels from anywhere, `$ff` optionally see-through), `d6_addr`. Font: `D6_FONT` (default `font8`) |
| `draw/font8.asm` | - | An 8x8 font, ASCII 32-127, bit 7 = the left pixel (the IBM PC CGA ROM font, public domain) |
| `draw/blit.asm` | dma, video_fcm | `blit_sprite`: column-major FCM sprites, transparent, clipped, bounding boxes |
| `draw/vblit.asm` | dma, video_fcm | `vblit_sprite`: sprites of any size up to 255x255 (tables from a build tool, trimmed to the opaque box), from any chip-RAM or attic address; anchor-relative, clipped, `vb_clip` right edge for side panels |
| `draw/fcm_text.asm` | video_fcm | `ftext_draw` / `ftext_centre` / `ftext_char` / `ftext_dec`: 8x8 text at any pixel position in the back buffer, any palette colour, optional drop shadow, multi-line (13). `ftext_big` / `ftext_big_centre`: block letters, each font pixel a filled rectangle, with a colour step per glyph row for gradients (`FTEXT_BIG` = 1; needs draw). Font: `FTEXT_FONT`, 64 screen-code glyphs |
| `draw/fcm_cache.asm` | dma, video_fcm | `cache_restore` / `cache_save`: keep a scene's static background in attic and restore it with one DMA copy a frame, instead of redrawing it |
| `draw/sprite_touch.asm` | blit | `sprite_touch`: pixel-exact collision of two sprites at an offset (like hardware sprite collisions), reading only their bounding boxes' overlap |
| `draw/draw.asm` | dma, video_fcm | `draw_plot`, `draw_peek` (read a pixel), `draw_vline` (one DMA), `draw_hline` (one address, then a byte a pixel; x0 signed), `draw_rect`, `draw_fill`, `draw_line`, `draw_line_in` (both ends on the buffer: about 4x faster, stepping one pointer through the column-major buffer), `draw_circle`, `draw_disc` |
| `draw/draw_shapes.asm` | draw | From deluxepaint65, on the hardware multiplier and divider, every run one `draw_hline`: `draw_flood` (scanline flood fill; a stack of `DS_FLOOD_MAX` seeds, default 255, `.weak`; carry set = it overflowed and part may be unfilled), `draw_ellipse` / `draw_ellipse_fill` (radii `draw_rx` / `draw_ry`; outlines closed and symmetric, so a flood fill inside stays in), `draw_poly` / `draw_poly_fill` (`draw_vcount` vertices at `draw_vptr`, 3 bytes each; even-odd fill, concave and crossing shapes), `draw_gradient` (a rectangle stepping from palette index `draw_col` to `draw_col2`, down or across: `draw_gdir`), `draw_pal_ramp` (palette entries between two RGB colours). About 3.4 KB (765 bytes of it the flood stack, `DS_FLOOD_STACK` moves it). `private/examples/shapesdemo.asm` |
| `draw/c64gfx.asm` | dma, blit, video_fcm | `c64_sprite`, `c64_charset`, `c64_koala`: C64 graphics to Full Colour |

### `sound/`: audio DMA and SID

| Module | Needs | Gives |
|--------|-------|-------|
| `sound/audio.asm` | – | `audio_init` (mixer routing), `audio_play` / `audio_stop` (samples on any channel), `stream_start` / `stream_frame` (long 8-bit or packed 4-bit audio from attic) |
| `sound/sid.asm` | – | `sid_init`, `sfx_play` (keeps X), `sfx_frame`: table-driven SID effects (`SFX_PRIO` = 1: `sfx_prio` stops a jump cutting off a jingle); `SID_MIRROR` = a second SID's address sends every write there too, for both speakers. Music: `mus_play` / `mus_stop` / `mus_tick` / `mus_live`, a 1-3 voice event sequencer (frames, a note per voice; rests, holds, a loop point) with a semitone table |

C64 PSID tunes: `tools/sid_tune.py` (a build step) checks a tune for the 45GS02 (no undocumented opcodes, no CIA timing, base page from `$90`, inside a bank 0 window kept free after boot, default `$1000-$2FFF`), patches its SID 1 stores into SID 1+2 thunks for stereo, and writes the image plus `TITLE_SID_*` constants and the thunks for the program (assembled at `--thunks`, default `$3000`). Copy the image down from attic, call INIT with A = song - 1, then PLAY once a frame. pokemon-battle shows the whole setup.

### `game/`: platform-game modules

| Module | Needs | Gives |
|--------|-------|-------|
| `game/tilemap.asm` | dma, rrb | A sideways-scrolling character map wider than the screen, in attic, under RRB objects: `tm_init`, `tm_follow` (camera with a dead zone, kept in the map), `tm_clamp`, `tm_draw` (the 41 visible cells a row by DMA into the back buffer, fine scroll into `rrb_textx`), `tm_origin` (world x to RRB x); with `TM_UNDER` (a second map) and `RRB_UNDER`, a parallax layer drawn behind at the camera's speed `>> TM_UNDER_SHIFT`. `TM_STILL` = 1 keeps the status rows below the map still while the map scrolls (a GOTOX cell starts each status row; `tm_still_init` after clearing the template); with `RRB_ROLL` the status rows can be shown above the map. Needs `RRB_COLS = 41`. See "Platform games" |
| `game/tilecoll.asm` | – | Tile collision, one byte per 16x16 cell: empty, solid, one-way platforms, slopes (16-byte height profiles), and game-defined solid / non-solid values; `TC_ONEWAY2` (a second one-way value, e.g. a ladder top) and `tc_no_oneway` (climb or drop through one-way floors). `tc_cell` (with a `tc_override` hook for timed changes), `tc_set`, `tc_wall`, `tc_ceiling`, `tc_floor_pt`, `tc_ground` (swept floor probe with ground snap: no falling through floors, follows slopes) |
| `game/actors.asm` | tilecoll, tilemap, rrb | An actor pool (player, enemies, items): 16.8 positions, 8.8 velocities, update / draw routines by type, `act_spawn`, `act_free`, `act_update_all` (wakes actors as the camera reaches them), `act_draw_all`, `act_move` (gravity, walls, floors, slopes, ceilings, the bumped cell), `act_walk` (patrol, turning at walls and optionally at ledges), `act_overlap`, `act_stomp` (stomp or hurt, from last tick's feet) |
| `game/plat.asm` | actors, input | Platformer player controller: acceleration, friction, skid, a jump as high as fire is held, coyote time, jump buffer (`pl_control`, `pl_latch`, `pl_reset`); tunings `.weak` |

### `gui/`: a Windows 95-style GUI

| Module | Needs | Gives |
|--------|-------|-------|
| `gui/` | fcm640, draw640, font8, dma, mouse, hwsprite, keyboard | A Windows 95-style GUI on the 640x200 or 640x400 screen, 256 or 16 colours (fcm640's settings): windows, menus, buttons, text boxes and areas, lists, drop-downs, text views (links, bold, buttons), canvases the program draws and drags on (`GK_CANVAS`), tab strips that scroll when the tabs don't fit (`GK_TABS`, `gui/tabs.asm`), skins, cut and paste. `gui/autopilot.asm` drives it from a script (glide, click, drag, type: attract modes, tours, tests). See `src/lib/gui/README.md`; `private/examples/guidemo.asm` is a small program using it (`-D GD_ROWS=50`, `-D GD_NCM=1`). Shared with MegaNet, but the template's copy is ahead: y and heights are words here (see the GUI README) |

For a DOS-style text interface (80x25 or 80x50; menus, dialogs, a file dialog, mouse, per-cell colours), see `src/lib/tui/README.md`.

## Default memory layout

Override any default by defining the symbol before the `.include` (the defaults are `.weak`).

| Area | Default | Notes |
|------|---------|-------|
| Program | `$2001`-`$C7FF` | BASIC stub + `SYS 8210`. Must end below `$C800` when `video_fcm`'s picture screen is used. |
| Screen RAMs A / B | `$0800` / `$1000` | `video_fcm`: 2000 bytes each (16-bit chars) |
| Screen RAM C (pictures) | `$C800` | `video_fcm` |
| Text screen | `$0800` | `text.asm`: a different mode from `video_fcm`, so it can share the space |
| kfile trampoline | `$1800`-`$18CB` | Must be below `$2000`. Not `$0600`-`$07FF`, where the C65's sprite shapes live. |
| chain trampoline | `$1900`-`$19A1` | `CH_LOW`; below `$2000`, clear of kfile's. |
| kstream trampoline | `$1600`-`$18D6` | `KS_LOW`; its saves at `KS_SAVE` (`$1A00`), its buffer `KS_BUF` (`$1C00`) and file name (`$1D00`). Don't use kfile and kstream together: both live here |
| `$0200`-`$15FF` | the KERNAL's | The program's after `kst_low_take`, with `KS_LOWSAVE` (see "More room in bank 0") |
| HYPPO name buffer | `$1E00` | Only while mounting at boot |
| Hardware sprite pointers | inside the program | `hws_ptrs`, 16-byte aligned. Shapes must be 64-byte aligned. |
| Audio ring | `$14000`-`$15FFF` | Must be chip RAM for audio DMA |
| `fcm640` buffers 0 / 1 | 640x200x256: `$40000` / `$20000`; 640x400x256: `$20000` / `$8400000`; 640x200x16: `$40000` / `$50000`; 640x400x16: `$40000` / `$8400000` | `F640_SIZE` bytes each; screen RAMs `$12000` and `$13000` (`$14000` at 50 rows), bank 1 |
| `v400` screen RAM | `$12000` | `V4_SCR`: 8000 bytes (16-bit cells). Framebuffer `V4_FB` `$20000`-`$5E7FF`, NCM pixels `V4_NCM` `$40000`-`$5F3FF` |
| RRB buffers | `$40000` / `$41000` screen, colour RAM `+$1000` / `+$2000`, templates `$42000` / `$43000` | `rrb.asm` (`RRB_*`, `.weak`): 25 rows x (40 + slots x 3) cells x 2 bytes each |
| Collision map | `$48000` | `tilecoll.asm` (`TC_MAP`): width x height bytes; chip RAM is the fastest for the CPU |
| Scrolling map | `$8200000` | `tilemap.asm` (`TM_MAP`): width x rows x 2 bytes |
| FCM sprites | `$20000`-`$3FFFF` | Call `rom_unprotect` first. The text font is read from `$29800`, so don't overwrite it while text mode is in use. |
| Framebuffer A / picture | `$40000` | 64,000 bytes at 25 rows. `FB0` and `FB1` must each start on a 64 KB bank (`video_fcm` checks) |
| Framebuffer B | `$50000` | |
| Loader staging | `$50000` | Boot only |
| Static HUD rows | `FB0` + `FB_ROWS` × 2560 (`$4C800` at 20 rows) | Only when `FB_ROWS` < 25 |
| Unpack buffer | `$40000` | `unpack.asm`, boot only |
| Overlay window | `$8000`-`$CFFF` | `overlay.asm` (`OVL_BASE` / `OVL_END`); the resident part must end below it |
| Tileset | `$8300000` | `tileset.asm` (`TSET_ATTIC`): the MCTS file, up to 64 KB |
| Overlays in attic | `$8700000` + n × `$10000` | `overlay.asm` (`OVL_ATTIC`), up to 16 |
| Background cache | `$8100000` | `fcm_cache.asm`, 64,000 bytes. Not in bank 1: `$1F800`-`$1FFFF` is colour RAM |
| Attic | `$8000000`-`$87FFFFF` | 8 MB |

Base page: `lib/core/zp.asm` uses `$02` to about `$44`; the project continues from `LIB_ZP_END`.
Everything stays below `$90` while the KERNAL is in use, either at boot or during `kfile` calls.

## More room in bank 0

Three things won MegaNet's client about 6 KB of bank 0 when its resident part was down to a
few bytes. None changes how the program behaves.

1. **`$0200-$15FF` (5 KB): the program's after the takeover.** It's BASIC's and the KERNAL's
   workspace, but after `#TAKEOVER` the KERNAL only runs through `kstream`. Set `KS_LOWSAVE`
   to an attic address with 16 KB free and call `kst_low_take` straight after `#TAKEOVER`.
   Every KERNAL job then swaps the area by DMA (the program's out, the KERNAL's own copy in,
   and back after), and `kst_to_basic` puts the KERNAL's back before READY. Use it for
   buffers and tables, not code: it's swapped out while a job runs. Not with `video_fcm`'s
   screens or `text.asm` (`$0800`, `$1000`), and not with `kfile` (it has no swap).
2. **Boot-only bytes under the variables.** Anything only needed at boot (a palette copied
   elsewhere, `kstream`'s trampoline source with `KS_SRC_OUT`, which `kst_capture` copies
   to `KS_LOW`) can go at the program's end, with the uninitialised variables (a `bss`
   section) assembled over it:

   ```
   boot_only:
           .dsection ks_src                ; kstream's trampoline source (KS_SRC_OUT = 1)
           .include "gen/palette.asm"      ; copied away at boot
   prg_end:
           .send res
           .virtual boot_only
           .dsection bss
   bss_end:
           .endv
   ```

   Everything that reads them must run before anything writes a variable (`kst_capture`
   first thing at boot).
3. **64-byte-aligned data in one fixed place.** Hardware sprite shapes must be 64-byte
   aligned. At the end of a program the padding before them moves with every code change
   (0-63 bytes: a 16-byte change can cost 64). Put them straight after the entry point
   (`entry: jmp boot`, then the shapes, then `boot:`) and fill the gap before the first
   `.align 64` with small tables.

## Overlays

`lib/core/overlay.asm` lets a program be bigger than chip RAM's `$2000`-`$CFFF`: a resident part
that is always there, plus up to 16 overlays that take turns in one window (default
`$8000`-`$CFFF`, 20 KB). It comes from Lightsource (8 overlays: ray tracer, parser,
modeller, panel ...). `private/examples/ovldemo.asm` is a complete small example and test.

1. **Lay `main.asm` out in sections.** One assembly, so every overlay can use the resident
   part's labels:

   ```
   OVL_COUNT = 3                       ; (before including lib/core/overlay.asm)
   OVL_GAME  = 0
           * = $1fff
           .dsection res               ; the resident part
           .cerror * > OVL_BASE, "the resident part runs into the overlay window"
           * = $100000
           .dsection ovl0              ; overlay n at physical $100000 + n * $10000
           * = $110000
           .dsection ovl1
   ...
           .section res
           .word $2001                 ; the PRG's load address, then the BASIC stub
           ...
           .include "lib/core/overlay.asm"
           .send res

           .section ovl0
           .word 0                     ; the two bytes a LOAD skips
           .logical OVL_BASE
           .include "game.asm"
           .cerror * > OVL_END, "overlay 0 is too big"
           .endlogical
           .send ovl0
   ```

2. **Set `OVERLAYS=0 1 2` in `build.bat`** (hex digits). It writes the `res` section as the
   program and each `ovlN` as file `OVLN` on the disk (`64tass --flat --output-section`, then
   `tools/cut.py`).
3. **Boot:** `jsr ovl_boot_load` before `#TAKEOVER` (carry set: a file is missing), then
   `jsr ovl_init` after it.
4. **Run one:** `lda #OVL_GAME / jsr ovl_load`, then `jsr` its routines. A new `ovl_load` starts
   that overlay from its loaded state, so keep long-lived variables resident.
5. **From one overlay to another:** `#FAR OVL_MENU, menu_open`. The window goes back to attic
   first and returns afterwards, so both overlays keep their variables, and calls nest. A, X,
   Y and the flags pass both ways. A plain `jsr` to another overlay's label assembles but
   runs whatever is in the window: `python private/tools/ovl_check.py` finds those.
6. **After KERNAL disk calls** (`kstream`, `kfile`): `jsr ovl_reload`, because the DOS may
   have used part of the window.

Data an overlay reads only now and then (help text, error messages) can go past `OVL_END` in
its file (`.fill OVL_END - *, 0` first). `ovl_load` copies only the window, so it stays in
attic at `OVL_ATTIC + n * $10000 + (address - OVL_BASE)`, and the overlay DMAs in what it
needs. `docs/MEGA65_NOTES.md` section 11 has the rest of what was learned.

## Platform games

`tilemap`, `tilecoll`, `actors` and `plat` together make a side-scrolling platformer;
`private/examples/platdemo.asm` is a complete small one (level as text, graphics made by the
assembler) to start from. Frame order:

```
main_loop:  jsr wait_frame
            jsr read_input
            jsr pl_latch            ; keep presses for a skipped NTSC frame
            jsr tick50
            bcs draw                ; no game tick this frame (NTSC)
            jsr act_update_all      ; player (pl_control) and enemies (act_walk, act_stomp)
            ...                     ; tm_target = player centre: jsr tm_follow; sfx_frame; mus_tick
draw:       jsr rrb_begin
            jsr tm_draw
            jsr act_draw_all
            jsr rrb_flip            ; buffer and fine scroll shown together
            bra main_loop
irq hook:   jmp rrb_irq
```

What the modules do, and why (methods taken from the mega65-smb3 port, kept where they worked
and changed where they didn't):

- **Collision is separate from graphics:** one byte per 16x16 cell, classified by value range,
  so changing a tile's art never changes its physics, and a block that "bounces" stays solid in
  its cell while only its picture moves.
- **Swept floor probe:** feet are tested every pixel from last tick's height to this tick's, so
  a fast fall can't skip a floor. On the ground the window grows by `TC_STEP_UP` both ways, so
  bodies stick to downhill slopes and step up rises instead of bouncing or stopping.
- **Slopes** are height profiles; the foot under the body's centre decides on a slope, walls are
  tested only in the top half of the body so slopes and steps are walked, not bumped.
- **One-way platforms** count only for feet that come down onto their top row.
- **Stomp or hurt** is decided from where the stomper's feet were last tick, not from overlap
  depth.
- **Actors wake when the camera reaches them** (`ACT_MARGIN`) and wait while it's away: no spawn
  lists, and enemies don't wander off before the player arrives.
- **Fixed point and 50 Hz ticks:** 16.8 positions and 8.8 velocities give smooth acceleration;
  `tick50` keeps the speeds the same on NTSC. The smb3 port used whole-pixel steps and ran 20%
  faster on NTSC.
- **Responsive jumps:** variable height, coyote time and a jump buffer (`plat.asm`).

Structure a real game around data, not code (lessons from mega65-smb3, which put level
coordinates and level-specific branches throughout its engine):

- One **level descriptor** per level: map and collision addresses (attic), size, start, camera
  limits, music, and an object table (type, x, y, parameter) that `act_spawn` reads. Per-type
  behaviour goes in the `act_t_*` tables, not in `if level = 2` branches.
- Refer to levels by **stable IDs**, never by overlay slot or map cursor; save games keep
  working when levels are added.
- A level reports its result to the map/world code **once** (cleared, died, coins); the map owns
  progress, unlocks and the save.
- Give actors a **type and a separate animation frame** (`act_anim`): smb3 changed an enemy's art
  id to change its behaviour, which tied the two together.
- Keep level art, collision, objects and level-only code in an overlay or attic (`overlay.asm`)
  and the engine resident.

## Known working code elsewhere (not ported, use as reference)

| Need | Where |
|------|-------|
| RRB / GOTOX extras | `Mega65Tutorials/tutorial_8-10_*.asm` ("pixies", KickAss: pixel Y via the colour-RAM Y shift instead of pre-shifted characters, parallax, flipping); `mega65-rrb-sample` (NCM background) |
| NCM (16-colour chars), screen modes, NCM 4-way pixel scrolling | `m65-fcm/src/ncm.asm`, `fcm.asm` (`set_screen_mode`), `ncm_scroll.asm` |
| Arcs, rotated ellipses, angular gradient fills (flood fill, ellipses, polygons and gradients are ported: `draw_shapes.asm`) | `basic65-compiler/src/gfx/lib/arc.asm`; `deluxepaint65/src/overlays/ovr-shape.asm`, `deluxepaint65/src/graphics/gradfill.asm` |
| Directory listing, file-exists, scratch, streamed save (KERNAL, boot state) | `deluxepaint65/src/paint/files.asm`; `mega-simcity/src/overlays/ovr-disk.asm` |
| SD-card FAT32 files: HYPPO `loadfile_attic` / findfile / rmfile; raw FAT32 writer | `megapc/src/disk.asm` (1054, 1371), `megapc/src/fat_writer.asm` |
| D81 file loading through the floppy controller (no KERNAL, read-only) | `M65_Examples/_include/floppyio.s` (KickAss) |
| LZ decompressor that copies with DMA, plus its cruncher | `Mega65Tutorials/build/MegaTool/DecrZero.s` (ca65) |
| Line editor with history | `mega-python/src/keyboard.asm` (`rl_read`) |
| Music: BASIC65 PLAY player (6 voices, SID1 + SID3), Elite title-music interpreter, small tune player | `basic65-compiler/src/runtime/runtime.asm` ~8109; `mega-elite/src/overlays/title_music.asm`; `little-mega-people/src/engine/sound.asm` |
| TCP/IP (ARP, DHCP, DNS, TCP) | `mega-ip/src` (64tass, built as a BASIC SYS library) |
| SAM speech into an audio-DMA ring | `megasam/src` |
| Signed hardware maths, star field, 3D wireframe | `mega-elite/src/elite_math.asm`, `stars.asm`, `render.asm` |
| Tile editor on the MEGA65 (640x200, mouse, menus and dialogs, pixel grid, RGB colour sliders, character/palette export as asm), editing MCTS tilesets (`tools/mcts.py`) | `mega-simcity/src/tile-edit.asm`, `te_gui.asm`, `te_mcts.asm` (loading tilesets is ported: `tileset.asm`) |
| Returning cleanly to BASIC | `little-mega-people/src/engine/render.asm` (`screen_restore_basic`). Save the 4 CHARPTR bytes at boot: the font lives in WOM (`$FF7E000`) on real hardware. |
