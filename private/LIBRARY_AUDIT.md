# MEGA65 template library audit

Reviewed 2026-12-20, template commit `8bf2780`. Six confirmed defects follow,
ordered by severity. The library source and existing build outputs were not changed.

The reproducer is [tools/audit_library.py](tools/audit_library.py). Run it from the
repository root with `python private/tools/audit_library.py`. It assembles the
unmodified library into isolated PRGs and runs the local Release build of
`mega65-emu`, using ROM V920413, PAL, and deterministic input. Its default exit code
is 1 while any regression assertion fails. Programs, scripts, logs, screenshots,
and [the result summary](temp/audit/summary.json) are in `private/temp/audit/`.

## 1. P1: printing at the bottom of the text console can crash

Locations: [text.asm:307](../src/lib/video/text.asm#L307),
[text.asm:326](../src/lib/video/text.asm#L326),
[text.asm:226](../src/lib/video/text.asm#L226).

`puts` keeps its string pointer in `tmp7`; `#PRINT` also uses `tmp7` for the
inline-string address from which it reconstructs its return address. `putc` can
scroll through `l_txt_scroll`, which calls `dma_copy_far`. That routine overwrites
`tmp7` with destination-boundary scratch data. Both print loops then read from the
wrong address, and `#PRINT` additionally constructs a wrong return address.

Reproduction: 40 columns, cursor at row 24, column 39, then print `"AB"`.
`print_scroll` never reaches its completion marker and the CPU has escaped to
`$FB86` after 20 frames. `puts_scroll` returns but writes `$35` instead of `B`
at screen address `$0BC0`. Both matching tests beginning on row 23 pass.

Correction: preserve the string/return pointer across every `putc`, or give the
printing routines persistent storage that nested library calls do not use.

Evidence: [print log](temp/audit/print_scroll.log),
[puts log](temp/audit/puts_scroll.log), [screenshot](temp/audit/puts_scroll.png).
The DMA layout and trigger were checked against Compendium 14-30, PDF page 256,
and the core's F018B option handling. The overwrite occurs in library scratch
storage; it is not a discrepancy between emulators.

## 2. P2: a one-frame palette fade never returns

Location: [palette.asm:121](../src/lib/video/palette.asm#L121).

With A=1, `l_pal_step` adds 1 until the accumulator overflows. That takes 256
iterations; X wraps to zero, which is stored as the fade step. `pal_fade_out`
then subtracts zero forever, and `pal_fade_in` similarly adds zero forever.
This is a valid duration under the documented API, with no minimum of 2.

`pal_fade_one` remains unfinished with `tmp6=$00` and nonzero brightness after
20 frames. The otherwise identical two-frame control completes at brightness 0.
The duration calculation also rounds some longer fades substantially short.

Correction: handle a one-frame fade explicitly and use a progress calculation
that can reach the endpoint in the requested number of frames.

Evidence: [failing log](temp/audit/pal_fade_one.log),
[two-frame control](temp/audit/pal_fade_two.log).

## 3. P2: `rom_unprotect` corrupts an existing byte when RAM is already writable

Location: [system.asm:113](../src/lib/core/system.asm#L113).

`l_rom_writable` XORs physical `$2FFFF` with `$5A` to test writability and never
restores the original byte. Consequently, calling the advertised helper again
after installing sprite or framebuffer data changes that data.

`rom_probe` unprotects the region, stores `$69` at `$2FFFF`, calls the helper
again, and reads `$33` rather than `$69`.

Correction: use the documented idempotent `hyppo_rom_writeenable` service
(A=$02, write to `$D641`, then `CLV`), or restore the probe byte before returning.
The supplied Compendium documents write-enable on N-50 (PDF page 1008) and the
toggle service on N-58 (PDF page 1016). The VHDL's write-protection check also
confirms that CPU writes to this region succeed once protection is disabled.

Evidence: [log](temp/audit/rom_probe.log).

## 4. P2: `#FAR` does not preserve incoming processor flags

Location: [overlay.asm:167](../src/lib/core/overlay.asm#L167).

The public contract says A, X, Y, and flags pass through in both directions.
`ovl_far` saves the incoming registers but not the incoming status. Address
arithmetic, comparisons, and overlay loading replace the flags before the
target executes. Only the target's returned flags are explicitly preserved.

`far_flags` executes `CLC` before `#FAR 0, audit_callee`, with overlay 0 already
current. The callee observes carry set, while A/X/Y arrive correctly. In this
simple case `l_ovl_swap`'s equal comparison supplies the wrong carry.

Correction: save status before any flag-changing instruction and restore it
immediately before entering the target, including the same-overlay path.
The Compendium's JSR flag table (L-89, PDF page 905) and the VHDL's
`alu_op_cmp` confirm the relevant flag semantics.

Evidence: [log](temp/audit/far_flags.log).

## 5. P2: bottom clipping changes rectangle geometry

Location: [draw.asm:288](../src/lib/draw/draw.asm#L288).

`draw_rect` draws its left edge with `draw_vline`, which clips by reducing
`draw_h`. It then computes the bottom edge using that modified height. A
rectangle extending below the framebuffer gains a false horizontal bottom
edge at the last visible row.

`rect_clip` draws x=10, y=190, width=20, height=20 on the 320x200 buffer.
The true bottom edge is y=209 and should be invisible, but interior pixel
(15,199), physical address `$40C7F`, becomes colour 1. The height-10 control
correctly draws its actual bottom edge at the same location.

Correction: keep the original height for edge placement and clip each edge
independently.

Evidence: [failing log](temp/audit/rect_clip.log),
[inside-screen control](temp/audit/rect_inside.log).

## 6. P3: maximum palette brightness loses one level

Location: [palette.asm:74](../src/lib/video/palette.asm#L74).

`l_pal_scale` computes floor(component * level / 256). At the documented full
level of 255, every nonzero component is reduced; white 255 becomes 254.
Fading back in therefore does not restore the source palette exactly.

`palette_full` observes `$EF` at the red palette register for white, instead
of `$FF`. Those are VIC-IV nibble-swapped values: `$EF` represents 254.
This interpretation was checked against the actual palette wiring in
`viciv.vhdl` and Compendium Q-42 (PDF page 1110).

Correction: scale over 255 with suitable rounding, or copy the source bytes
directly at maximum brightness.

Evidence: [log](temp/audit/palette_full.log).

## Validation and limits

- Seven regression cases reproduce the six defects; all five neighboring or
  file-load control cases pass. The file-load control verifies a successful
  KERNAL load and preservation of the screen pointer; it is not a full file-I/O audit.
- The skeleton and `libdemo2`, `shapesdemo`, `platdemo`, `v400demo`, `guidemo`,
  and `tui50demo` all assemble with the bundled 64tass. Build logs are in the
  evidence folder. `tools/check_colours.py` passes.
- The GUI and platform demos each ran for 350 frames in `mega65-emu`; their
  [GUI](temp/audit/guidemo.png) and [platform](temp/audit/platdemo.png)
  screenshots were visually inspected.
- Hardware-sensitive assumptions were checked against the bundled
  [Compendium](docs/mega65-book.pdf) and the local clean `mega65-core` VHDL
  checkout at commit `6c7cae53a41e229df7ab3e75b0313debf3ebc6ee`.
  Relevant source: [CPU flags](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/gs4510.vhdl#L3884),
  [ROM protection](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/gs4510.vhdl#L3640),
  [DMA options](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/gs4510.vhdl#L5881),
  and [palette wiring](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/viciv.vhdl#L3865).
  [VHDL excerpts](temp/audit/vhdl-evidence.txt) and
  [PDF extracts](temp/audit/pdf-evidence.txt) are saved locally.
- The emulator was the existing local Release binary. Its checkout has
  pre-existing uncommitted changes; this audit did not change or rebuild it.
  No physical MEGA65 or VHDL simulation was run. An optional Xemu cross-check
  timed out at startup and provides no validation.
- This is a targeted review of shared core, loading, video, text and drawing
  paths, with sampling of other modules. It does not exhaustively certify
  GUI interactions, every file format, or all project-specific memory layouts.
