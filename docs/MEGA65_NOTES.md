# MEGA65 programming notes

The one reference for MEGA65 machine-code work: memory, boot and KERNAL, MAP, DMA, video, audio,
input, files, maths, Ethernet, Xemu and real hardware, and the toolchain. `.claude/CLAUDE.md`
has the short list of rules; this file has the detail behind them.

Facts are marked when they are not settled:

- **[Xemu]**: seen only in Xemu, not yet confirmed on a real MEGA65.
- **[HW]**: confirmed on real hardware.
- **[?]**: uncertain, inferred, or contradicted between sources.

Book references are to the MEGA65 Compendium (Dec 2024 build) by printed page number. To grep
it, extract its text once with pypdf (`PdfReader(...).pages[i].extract_text()`) into a scratch
file with a marker per page, then search for register names such as `MIXREGSEL`, `CH0CURADDR`,
`hyppo_d81attach0` or `ETRIG`.

| Topic | Book |
|---|---|
| Memory map | Chapter 14 (14-10 to 14-12: chip RAM, attic, reserved areas) |
| Audio DMA | Appendix P, P-18 to P-23 |
| Audio mixer | Appendix V, V-23 to V-26 |
| Hypervisor (HYPPO) calls | Appendix N |
| Memory restrictions | J-5 |

---

## 1. Memory

### Physical layout (28-bit addresses)

| Range | What |
|---|---|
| `$0000000-$005FFFF` | Chip RAM, 384 KB (banks 0-5). The CPU, the DMAgic, the VIC-IV and audio DMA all reach it. |
| `$0020000-$003FFFF` | Banks 2-3: the ROM image (BASIC65, KERNAL, DOS, charsets). Write-protected; hypervisor trap `$70` toggles the protection. Free RAM once the KERNAL is gone for good. |
| `$8000000-$87FFFFF` | Attic RAM (HyperRAM), 8 MB. CPU (32-bit indirect) and DMA only: **the VIC-IV and audio DMA can't read it**. The CPU reaches it more slowly than chip RAM. |
| `$FF80000-$FF87FFF` | Colour RAM, 32 KB |
| `$FFD3000-$FFD3FFF` | VIC-IV and other I/O, as seen at `$D000` |
| `$FFD6E00` | SD card sector buffer |
| `$FFDE800` | Ethernet TX/RX buffer |
| `$FF7E000` | WOM: the character set on real hardware |

### Reserved and free chip RAM

| Range | Status |
|---|---|
| `$00002-$015FF` | KERNAL / BASIC (book). After the takeover `$0200-$15FF` (5 KB) can be the program's if every KERNAL call swaps it: copy the KERNAL's `$0200-$15FF` to attic once after the takeover, then around each call DMA the program's out and the KERNAL's in, and back after; put the KERNAL's back before returning to BASIC. `lib/files/kstream.asm` does it (`KS_LOWSAVE`, `kst_low_take`). Tested in Xemu: disk jobs and the return to READY with junk written over `$0300-$031F` (the KERNAL's vectors). |
| `$01600-$01EFF` | **Always free** for programs. A good base page (`$1600`) and buffers. |
| `$00600-$007FF` | **Not free**: the C65 keeps sprite shapes there. |
| `$0E000-$0FFF9` | RAM under the KERNAL ROM. After the takeover (`$01` = `$35`) it is the program's, apart from the vectors at `$FFFA`: a good place for uninitialised buffers. jumpmaker65's editor keeps lib/gui's 7.9 KB of buffers there (`* = $e000` / `.dsection bss`: never loaded, cleared with `dma_fill` after the takeover). A KERNAL load can't put anything there (the boot MAP shows the ROM). kfile calls left them intact in mega65-emu; not tested on hardware. |
| `$0FF00-$0FFFF` | KERNAL (book) |
| `$10000-$11FFF` | **Reserved**: C65 DOS variables and buffers. Disk I/O overwrites it. Never load here. |
| `$12000-$1F6FF` | BASIC arrays and strings: free once BASIC isn't used. Bank-1 data usually starts at `$12000`. |
| `$1F700-$1F7FF` | Reserved (book) |
| `$1F800-$1FFFF` | First 2 KB of colour RAM (a window). A buffer that reaches it garbles the top character rows. |
| `$40000-$5FFFF` | Free after the takeover; the usual place for framebuffers and boot staging. BASIC65's bitplane graphics live here, and loading through bank 5 overwrites whatever is there (for example sprite shapes at `$5FA00`). |

- Banks 2 and 3 hold the ROM, so a program that keeps BASIC65 resident has chip banks 0, 1, 4 and 5 plus attic.
- A 320x200 FCM framebuffer is 64000 bytes and fits one bank. 640x200x8 fits in `$40000-$5F3FF`; 640x400x8 (256 KB) doesn't fit in banks 4-5.
- Real hardware doesn't clear RAM at power-on; Xemu does. Clear the base page and every uninitialised variable at boot. Test with Xemu `-initattic <8 MB random file>`.

### Colour RAM windows

Colour RAM appears three times:

- `$D800` (first 1 KB, only while I/O is banked in);
- `$1F800` (first 2 KB);
- `$FF80000` (all 32 KB).

Use `$FF80000` (32-bit pointer bytes `$00,$00,$F8,$0F`). COLPTR (`$D064-$D065`) moves where the
VIC-IV starts reading colour RAM. Push it 1-2 KB on to free `$D800`/`$1F800` as plain RAM at the
cost of that much colour RAM; the windows themselves don't move.

### Base page (zero page)

- BASIC owns `$02-$8F` while BASIC code runs. The KERNAL owns `$90-$FA` (some sources say up to `$FB`/`$FF`); `$FB-$FF` is free even with BASIC. During boot, use `$02-$8F` only.
- The KERNAL screen editor's line input (CHRIN from the keyboard) writes `$F7-$FE`. CHROUT, GETIN and file CHRIN don't.
- `TAB` moves the base page anywhere (B register). Put B back to `$00` before calling the KERNAL; the KERNAL's IRQ handler preserves a custom B.
- After a full takeover the whole page is yours.

### Example layouts that worked

- **Full takeover game:**
  - program `$2001`-`~$A000`;
  - screen RAMs at `$0800`, `$1000`;
  - sprites `$20000-$3FFFF` (ROM area, unprotected);
  - framebuffers `$40000`, `$50000` (also boot staging);
  - bank-1 data `$12000-$1F7FF`;
  - attic: sprite sheets, per-level sets, background caches.
- **KERNAL kept, ROMs banked out:**
  - base page `$1600`, line buffer `$1700`, stack `$1800-$1DFF`, file-name buffer `$1E00`;
  - code `$2001-$7DFF`;
  - overlay window `$8000-$CFFF`;
  - data `$E000-$EFFF`, code `$F000-$FEFF`.
- Lay the map out in one document and update it whenever a region moves. Guard every section with `.cerror * > $XXXX`.

---

## 2. Boot, KERNAL and loading

### Boot order (each step is where it is for a reason)

```
cld
cli                          ; pristine IRQ state for the boot LOADs
(capture $01, $D030, CHARPTR $D068-$D06B, IRQ/NMI vectors)
(short raster settle: a cold autoload races the drive)
(all KERNAL disk I/O)        ; here and nowhere else
sei
lda #65 / sta $00            ; 40 MHz
(MAP / takeover)
(re-pin CIA DDRs: $DC02 = $FF, $DC03 = 0)   ; the speed switch can disturb them
(screen mode, IRQ install)
```

Every reordering of this that has been tried broke something.

### KERNAL LOAD

- Works only in the pristine BASIC65 state: before `sei`, before the 40 MHz switch, before any MAP. 40 MHz itself is fine for LOAD/SAVE; it's the environment that breaks it.
- Call `SETBNK` (A = data bank, X = 0) before every `SETLFS`/`SETNAM`/`LOAD`/`SAVE`, or the data goes to whatever bank was set last.
- The 2-byte PRG header is part of the load: with secondary address 1 a load to `$07FE` puts the body at `$0800`. Secondary address 0 loads to X/Y and skips the header.
- Load big files to a chip-RAM staging buffer (bank 5, `$50000`) and DMA them up to attic. Files over one bank: split them at build time.
- [?] A SETBNK 5 load failed to land in bank 5 when called from a BASIC-resident runtime (not the boot state); reading the file byte by byte through the DOS data channel worked there. From the pristine boot state, staging at `$50000` works.
- Bound the retry loop for a missing file (3 attempts, then a visible error, for example a border colour). An unbounded retry hangs on hardware.
- A FILE NOT FOUND at start can look like a hang: blue screen, blinking drive LED, PC cycling in the C65 editor at `$E3xx-$EBxx`.
- About 160 KB packed takes a few seconds; 2.5 MB through the KERNAL takes a long time. `hyppo_loadfile_attic` for files on the SD card is a faster option [?, untested].
- **Reading the disk through the F011 directly** (TestDrive65's `src/d81-loader.asm`, verified on
  hardware): don't treat the LOST flag (`$D082` bit 2) as a read error. Real hardware sets it
  (Xemu and mega65-emu never do) when the previous sector's buffer wasn't read out completely
  through `$D087`; checking `$D082 & $1C` failed every read on hardware. Check only RNF and CRC
  (`$D082 & $18`), read all 512 bytes of each sector through `$D087` even when only one 256-byte
  block is needed, allow seconds (not a 65536-poll loop, ~16 ms at 40 MHz) for BUSY to clear,
  and retry a failed read a few times. On a failure, print the status, track and sector on the
  screen: a border colour alone doesn't tell you which check failed.

### BASIC stubs and autoboot

- `BANK 0 : SYS 8210` puts the entry at `$2012` (the template's stub).
- `AUTOBOOT.C65` on the disk starts on reset. Make it the disk's first file and a one-line BASIC program
  `10 RUN "NAME"` (the template's `tools/autoboot.py` writes it; `$8A` is RUN's token): Xemu's
  `-autoload` runs the first file, so both start the game, and the game is on the disk once instead
  of twice.
- Tokenised BASIC PRG: load address, then lines of (next-line pointer, binary line number, tokens, `$00`), ending with a `$0000` pointer. BASIC65 extended tokens are two bytes, `CE xx` / `FE xx`.
- `DLOAD` of a PRG writes bank-0 RAM from `$2001` and can load contiguously up to `$F6FF`. [?] Bytes past `$C000` in a loaded PRG don't chain-load reliably; clear `$C000-$CFFF` at start.

### Calling the KERNAL after the takeover

Needs a trampoline that rebuilds the boot environment for one call and then puts the game back:

- It runs below `$2000`, so the boot MAP doesn't unmap it. It can be kept in attic and DMAd down only while file I/O runs.
- Restore:
  - the boot MAP (MAPLO `$E300`, MAPHI `$B300`; the SYS map is MAPH `$8300` with `$E000` from `$30000`);
  - the captured `$01` and `$D030` (don't hardcode them);
  - B = 0;
  - the stack on page 1;
  - the KERNAL's IRQ/NMI vectors;
  - then `cli`.
- Mask the VIC IRQ while it runs; put the game's MAP, `$01`, `$D030`, B, stack and IRQ back afterwards.
- The KERNAL changes the VIC-IV screen and charset pointers (`$D060-$D063`, `$D068-$D06A`), and writing `$D031` resets the sprite pointer (`$D06C-$D06E`). Save and restore them around every call. A LOAD of a missing file resets CHARPTR to `$021800`.
- The data must be in bank 1+ or below `$2000`. Code that runs a CHKIN/CHRIN or CHKOUT/CHROUT loop must sit below `$8000`, because the DOS maps itself in above that.
- The C65 DOS lives in the `$8000`/`$A000`/`$C000` ROMs: if the program banked them out, bank them back in before every channel or file call.
- **[Xemu]** In-game OPEN/CHKOUT/CHROUT/CLOSE worked in Xemu without a custom MAP. On hardware the same calls from a custom MAP hang HYPPO. Test disk I/O on hardware every time.
- The DOS maps the ROM away from `$E000`, so a BRK or interrupt during disk work reads its vector from RAM at `$FFFA-$FFFF`. A program's own IRQ vector there runs in the DOS's map and never gets acknowledged: put the boot RAM values back for the call (`lib/files/kstream.asm`). [Xemu]
- Keep interrupts off between KERNAL calls at boot if the trampoline ends with no MAP. The KERNAL's raster IRQ stays armed, and with no MAP its vector comes from RAM, so the IRQ lands on zeros and loops through BRK. It only struck when a bigger file made the copying loop long enough, so it looked like a timing fluke. [Xemu]
- Don't clear base page `$90-$FF` at boot if the KERNAL is called later. Clearing it sends the DOS through a zero pointer, into BRKs at address 0. Clear only your own variables. [Xemu]
- `lib/files/kstream.asm` does block-at-a-time SEQ/PRG I/O and directories this way.
- **Starting another program after the takeover** (`lib/files/chain.asm`): the same trampoline idea, but it doesn't come back. It restores the boot MAP, `$01`, `$D030` and the KERNAL's IRQ, turns the sprites off (a mouse pointer would otherwise stay up over the next program), KERNAL-loads the PRG to `$2001` with secondary address 0 and jumps to `$2012` with the stack reset, as RUN would. The new program boots as if RUN had started it: it can KERNAL-load its files, then take over. jumpmaker65's editor and game chain to each other this way (test play), leaving each other a message at `$1D80`. Tested in mega65-emu, drives 8 and 9; not yet on hardware.

### IRQ vectors with the KERNAL running

Poking `$0314`/`$0315` crashes: the MEGA65 KERNAL's RAM vector table isn't there. Use KERNAL
`VECTOR` (`$FF8D`): SEC with X/Y = a buffer reads the table, patch the IRQ word, CLC writes it
back, and chain with `jmp (oldvec)`.

### Returning to BASIC

- Save CHARPTR (`$D068-$D06A`, 24 bits) at boot. Write it back after CINT (`$FF81`): CINT's hot-register writes recompute the pointer and undo an earlier restore. A hardcoded `$02D000` works in Xemu and garbles the font on hardware, where the font is in WOM (`$FF7E000`); after CINT the pointer is left at `$021800` (ROM code, not a font). Take the copy the first time the program touches the screen, while BASIC's value is still there (mega-simcity `graphics/fcm_screen.asm`, `kst_to_basic` in `lib/files/kstream.asm`). `$D06B` is not part of the pointer: it is the 16-colour sprite enables (`kstream.asm` saves and restores it with the pointer, which only puts its boot value back). [HW]
- Set `$01 = $37` before CINT/IOINIT.
- A warm `JMP ($FFFC)` reloads the default palette, but it's a reset: with `AUTOBOOT.C65` on the disk, the program just starts again.
- To reach READY without a reset, return from the SYS: at entry save SP and pages 0 and 1; to leave, restore the boot MAP, `$01` and `$D030`, call IOINIT and CINT, restore CHARPTR, base page `$02-$8F` and page 1, set SP, `cli`, `rts`. `kst_to_basic` in `lib/files/kstream.asm` does it. [Xemu]

### Calling code in other banks from BASIC

- `JSRFAR` (`$FF6E`) can enter another bank only in the window `X.$2000-X.$7FFF`; bank-5 code must load at `$52000` or higher.
- `BLOAD "name",P($52000)` loads to a 28-bit address. `BLOAD "x",P($42000),R` loads machine code into bank 4, 2 KB past the bank start to respect BASIC's MAP.
- `SYS addr,a,x,y,z` passes registers in; `RREG A,X,Y,Z` reads them back.

---

## 3. Taking over the machine

```
sei
lda #65 / sta $00                 ; 40 MHz
lda #$47 / sta $D02F              ; VIC-IV unlock
lda #$53 / sta $D02F
lda #0 / tax / tay / taz / map / eom   ; no MAP: plain RAM
lda #$35 / sta $01                ; RAM everywhere except I/O
lda #4 / sta $D030                ; RAM palette
txs
tab                               ; base page = $00
lda #$ff / sta $DC02              ; re-pin the CIA data directions
lda #0 / sta $DC03
```

Then install your own `$FFFE` IRQ. An all-zero MAP while the KERNAL's IRQ is still live removes
its vectors: a BRK storm with PC = `$0000`. `sei` first.

`$C000-$CFFF` becomes usable RAM once the character ROM is mapped out. Until `$D030` banks the
ROMs out, CPU **reads** at `$C000-$CFFF` see the C64 KERNAL ROM shadow (`$2C000`) although writes go
to RAM (symptom: a screenful of pi characters from walking ROM `$FF` padding). One bank-out mask:
`$D030 & %11000111`. Data read before the bank-out must be below `$C000`.

MSEdit keeps its line buffers at `$C000`, uninitialised and not in the PRG. In Xemu, KERNAL disk jobs
(open, read, write, directory, DOS commands) left `$C400-$CFFF` untouched. Not yet checked on hardware.

---

## 4. MAP

Most programs don't need MAP. DMA and 32-bit indirect addressing (`lda [ptr],z`) reach all of
memory. Use MAP for fast repeated access to a window, or for banking code.

Dan Sanderson's recommended default model:

- Leave `$00/$01` and `$D030` at their defaults and launch from BASIC with SYS, assuming the SYS MAP.
- Reach above bank 0 with DMA and 32-bit indirect addressing.
- If you need MAP, design its use early and stick to it. Prefer MAPLO, and leave `$0000-$1FFF` alone.
- If you don't need the KERNAL, ditch it and install your own interrupt handlers.

### How it works

- The 64 KB CPU space is eight 8 KB blocks. MAPLO covers `$0000-$7FFF`, MAPHI `$8000-$FFFF`. Each half has **one shared offset** and four enable bits.
- `actual address = CPU address + offset`. The offset is in 256-byte units, and it is an offset, not a destination: `$2000` with offset `$45200` is `$47200`.
- Registers: MAPLO = X:A, MAPHI = Z:Y. X/Z high nibble = block enables, low nibble = offset bits 16-19; A/Y = offset bits 8-15.

  | Enable bit | MAPLO (X) | MAPHI (Z) |
  |---|---|---|
  | 7 | `$6000-$7FFF` | `$E000-$FFFF` |
  | 6 | `$4000-$5FFF` | `$C000-$DFFF` |
  | 5 | `$2000-$3FFF` | `$A000-$BFFF` |
  | 4 | `$0000-$1FFF` | `$8000-$9FFF` |

  Example: `lda #$52 / ldx #$24 / ldy #$00 / ldz #$B3 / map / eom` maps `$2000-$3FFF` with
  offset `$45200`, and `$8000-$BFFF` plus `$E000-$FFFF` with offset `$30000`.
- MAP freezes IRQ and NMI until EOM (the I flag is untouched). Always finish with EOM, and only after the last MAP of a sequence. Never run MAP code from a block the new map removes.
- **Unmapped is not offset 0.** An unmapped block falls through to the legacy banking (`$00/$01`, `$D030`, ROMs, I/O). A block mapped with offset 0 is plain RAM, ignoring all of that: even `$0000/$0001` become RAM.
- **The CPU port `$00/$01` is at physical `$0000000/$0000001`**, not at CPU address 0/1 (`gs4510.vhdl`). A flat `[zp],Z` pointer to 0/1, or another block MAPped onto physical 0, reaches the port too (MAP block 0 on: RAM). The DMAgic never sees it. Reading `$01` gives the data latch as written, whatever the DDR.
- **Beyond 1 MB:** issue MAP twice. The first MAP, with X = `$0F` / Z = `$0F`, sets the megabyte byte from A (MAPLO) / Y (MAPHI). The second MAP sets the enables and the offset. The megabyte takes effect right after the first MAP, so the running code must not disappear in between. For example, `$FF80000` to `$4000`: `lda #$FF / ldx #$0F / ldy #$FF / ldz #$0F / map / lda #$C0 / ldx #$C7 / ldy #$C0 / ldz #$17 / map / eom`.
- You can't read MAP back with an instruction: use the hypervisor `hyppo_get_mapping` or the Matrix Mode monitor. The BASIC `MONITOR` shows the CPU's mapped view; the Matrix monitor shows real memory.

### The boot map

| Range | At boot |
|---|---|
| `$0000-$1FFF` | Unmapped: bank 0 RAM |
| `$2000-$BFFF` | Mapped to ROM in bank 3 (MAPLO `$E300`, MAPHI `$B300`) |
| `$C000-$CFFF` | Unmapped, then ROM from bank 2 via `$D030` (a ROM-like mapping independent of MAP) |
| `$D000-$DFFF` | Unmapped, then I/O via `$01` |
| `$E000-$FFFF` | Mapped to the KERNAL in bank 3 |

- The KERNAL's IRQ handlers live at `$E000-$FFFF` through MAPHI. While KERNAL interrupts run, keep `$E000-$FFFF` mapped to `3.E000`.
- The SYS map is MAPH `$8300`, MAPL `$E000`: the KERNAL stays at `$E000`, and `$0000-$1FFF` and `$C000-$DFFF` are unmapped.
- Because each half shares one offset, the KERNAL can't stay mapped next to a movable `$8000` window. One alternative is a DMA swap, about 1 ms with IRQs still running: stash `$8000-$BFFF` to spare RAM, DMA the code in, `jmp ($8000,x)`, then copy it back if it holds state and restore the stash.
- The DOS maps itself in at `$8000`: DOS RAM (8 KB at `$10000`) and its ROM at `$8000 + $18000 = $20000`.

---

## 5. 45GS02 CPU and 64tass

### CPU

- `.cpu "45gs02"` at the top of every file (or `64tass --m45gs02`), or you don't get map/eom/bra/ldz/Q ops.
- **`STZ` stores the Z register, not zero.** Use `lda #0 / sta`. Code that assumes otherwise "works" while Z happens to be 0 and fails intermittently. [HW] Xemu accepted `stz $D063` while real hardware left the screen-pointer megabyte nonzero: never use STZ on VIC-IV registers. Grep for `stz` when something is subtly wrong.
- `inw`/`dew`/`asw` work on the base page only.
- There is no `lda abs,z`, `cpx abs,x`, `cpy abs,x` or `ldx abs,x`.
- 32-bit indirect: `lda [zp],z` / `sta [zp],z` with a 28-bit address in 4 base-page bytes reaches all chip RAM and attic. Set Z (`ldz #0`) before each one. Keep IRQs off if an IRQ handler might change Z [?].
- A pointer at base-page `$FF` (or `$FD`-`$FF` for `[zp],z`) takes its later bytes from the **next page**: `gs4510.vhdl` fetches them at `B:zp + 1` as a 16-bit address for `(zp),y`, `(zp),z` and `[zp],z`, and `inw`/`dew` at `$FF` change the next page's first byte too. Xemu wraps inside the base page. Don't put pointers there.
- `ldx #n-1 / ... / dex / bpl` handles at most 128 bytes. Count up (`inx / cpx #n / bne`) for longer blocks.
- An `asl`/`tax` index wraps past 127 entries: use separate lo/hi tables.
- Multi-byte `adc`/`sbc`/`rol`/`ror` loops: count with `dey`/`dex`, never a compare, which changes carry.
- Never keep a loop counter in A/X/Y (or a library `tmp`) across a `jsr` you don't control: use memory or `phx`/`plx`. Make helpers preserve the caller's registers on every path, including the miss path.
- BCD decimal mode works (handy for scores).
- `bra` (2 bytes) can replace a `jmp` (3 bytes) when patching code in place.
- The CPU stack can be 16-bit and outside page 1. Put it back on page 1 for KERNAL calls.
- A 320-pixel screen needs 16-bit X everywhere. Clip tests must be true 16-bit compares: high byte first, then the low byte only when the high bytes are equal.

### Hardware maths

| What | Registers |
|---|---|
| Multiply | MULTINA `$D770` (32-bit) Ã— MULTINB `$D774` (32-bit) = `$D778` (64-bit, immediate). The multiplier and the divider share the inputs: don't interleave unrelated maths. |
| Divide | Results at `$D768-$D76F`, 32.32 fixed point: `+0..+3` is the fraction, `$D76C` (+4) the integer part. Wait while `$D70F` bit 7 is set. |
| Random | `$D7EF`. `$D7FE` bit 7 set means it's **not** ready: bound the wait. |

Code that touches the `$D7xx` registers must not run from a window mapped over I/O.

- The multiplier is **unsigned**. For a signed 32x32 product, take the unsigned one and subtract B from bits 32-63 if A < 0, and A if B < 0. For 16.16 fixed point the result is bytes `+2..+5`, so only the top 16 bits need the correction (`src/fix.asm` `fmul` in Lightsource). [Xemu, bit-exact against a Python model over a whole ray-traced image]
- The divider is unsigned and exact in Xemu: `DIVOUT` = floor(A * 2^32 / B). For 16.16, `(|a| << 16) / |b|` is bytes `+2..+5` of `|a| / |b|`. An integer square root by Newton iteration on the divider (`g' = (g + N/g) / 2` from a power of two above the root, stop when it stops falling) gives the exact floor in a few iterations. [Xemu]

The multiplier's output is live: `MULTOUT` changes as soon as an input does. To feed a product into the divider, read all its bytes into registers or temporaries first. `lda MULTOUT / sta MULTINA / lda MULTOUT+1 / sta MULTINA+1` reads the second byte from a different product.

### 64tass

- **Q-register (32-bit) instructions in 64tass 1.60:** `ldq stq adq sbq cpq anq orq eoq btq inq deq`, with zero-page, absolute and indirect forms; there is no indexed Q form. The shifts (`asl/lsr/rol/ror/asr` on Q) have no mnemonic: emit the `$42 $42` prefix and the 8-bit opcode as bytes (`.byte $42,$42,$0a` = ASLQ Q, `$4a` LSRQ, `$43` ASRQ; `$0e lo hi` = ASLQ abs). `aslq` alone assembles as a label. Q loads and arithmetic set N from bit 31; test for zero with `lda v / ora v+1 / ...` to be safe. [Xemu]
- 64tass's prefix operators `<`, `>` and `` ` `` apply to the whole expression after them:
  `` #`ADDR & $0f `` is the bank byte of `ADDR & $0f` (0), not the bank's low nibble, and
  `.cerror <ADDR != 0` tests `<(ADDR != 0)`. Write `#(ADDR >> 16) & $0f` and
  `(ADDR & $ff) != 0`. A DMA from attic then read `$FF`s from the wrong bank. It struck again
  in `lib/video/v400.asm`: `` ldy #`(ADDR) & $0f `` sent a 256,000-byte fill to bank 0 and wiped the
  program (the CPU then sat in BRKs at the IRQ handler).
- `//` is **modulo** in 64tass (deprecated; `%` is the new spelling), not integer division:
  `/` already divides integers.
- 64tass emits the 45GS02's 16-bit relative branches by itself when a branch is out of range, and labels inside a `.macro` are local to each expansion: big unrolled macros are fine.
- A bare word on a line is a label, so a mistyped or non-existent no-operand instruction assembles without complaint and does nothing. `tzx` isn't a 45GS02 instruction (use `tza` / `tax`), and the only symptom was wrong behaviour at run time.

- Symbols are **case-insensitive by default** (`tool_fill` clashes with `TOOL_FILL`). `-C` makes them case-sensitive.
- `_local` labels are scoped between global labels: a global label in the middle of a routine breaks them. Anonymous `+`/`-` resolve to the next one and cause bugs in branchy code; prefer named labels. `--` can't be a label.
- Macro parameters need defaults to be optional: `NAME .macro a, b="", c=""`.
- `.null "a", "b"` makes one string `"ab"`.
- Data included before `* = $2001` makes the PRG load at `$0000` (`?SYNTAX ERROR`). Include generated data at the end.
- `range()`, `.for x in list`, `sin()` work; list comprehensions don't.
- `.weak` / `.endweak` gives overridable defaults. `.logical` assembles code at one run address while placing it elsewhere in the image (overlay segments).
- `-D NAME=value` sets build-time constants (test builds). A separate PRG can import another build's symbols by `.include`-ing its label file.
- To see by how much something overflows, temporarily turn the `.cerror` guard into `.warn format("...$%04x", *)`, or give `.cerror` the amount as a second argument: `.cerror * > OVL_END, "too big by ", * - OVL_END`.
- **A guard like `.cerror * > $fff0` never fires when the program counter wraps past `$FFFF`** (64tass only warns "processor program counter crossed bank"): jumpmaker65's buffers at `$E000` grew past `$FFFF` to `$01EA` and the check passed. Also test `* < START`.
- A label from inside a `.logical` block used in arithmetic with a big number keeps its address type and wraps to 16 bits (64tass warns "memory location address overflow"): `OVL_ATTIC + (label - OVL_BASE)` came out as `$101F`. Multiply by 1 to make it a plain number: `(label - OVL_BASE) * 1`.
- The CPU name `45gs02` is case-sensitive. Source typed on the MEGA65 may come out upper-case, so pass `--m45gs02` instead of `.cpu`.

---

## 6. DMA (F018B, enhanced)

- The list is `$0B` (F018B), then options: `$80 mb` / `$81 mb` source/destination megabyte, then `$00`. Then the job: cmd, count (2), source (3), destination (3), sub-command, modulo (2). Trigger by writing the list MSB to `$D701` (and bank to `$D702`), then the LSB to `$D705`.
- Useful options:

  | Option | Effect |
  |---|---|
  | `$83 n` | Source step (whole bytes) |
  | `$85 n` | Destination step (whole bytes) |
  | `$07` + `$86 v` | Transparency on, transparent value v |

  Destination step 8 writes one FCM pixel column. Destination step 21 transposes rows into column-major 24x21 sprites.
- **The DMAgic wraps inside a 1 MB megabyte.** A copy that crosses a megabyte boundary on either side silently wraps. Split it (the library's `dma_copy_far` does).
- DMA doesn't care about the MAP state: once data is in attic, the CPU map can be anything.
- Inline DMA lists (`sta $D707` followed by the list) can't be re-run; use static lists via `$D701`/`$D705` for parameterised jobs.
- About 4 KB moves in microseconds at 40 MHz. Swapping a 20-24 KB overlay takes about 1-2 ms. A DMA fill clears a whole attic region in one job.
- Audio DMA keeps running and steals cycles during other DMA jobs.

---

## 7. Video (VIC-IV)

### General

- Unlock with `$47`, `$53` to `$D02F`. Turn hot registers off (`$D05D` bit 7) so C64-style writes (`$D011`, `$D016`, `$D018`) don't undo your layout.
- The I/O mode changes only which registers the CPU sees, never the display (`viciv.vhdl` uses `viciii_iomode` for the I/O map alone): relocking with `$D02F` leaves an FCM or 16-bit-character screen as it is.
- `$D012` holds raster bits 0-7; bit 8 is `$D011` bit 7. **Never copy `$D011` bit 7 back**: reading it gives the beam's bit 8, but writing it sets the raster-compare bit 8. A read-modify-write (even TSB/TRB) while the beam is below line 256 moves the IRQ to a line that doesn't exist, and it never fires again. Mask bit 7 and OR in `(>IRQ_LINE) << 7`.
- `TEXTXPOS` and the side border are in H640 units (2 per H320 pixel). A black line at the top: TEXTYPOS hardcoded while TBDRPOS differed; copy TBDRPOS into TEXTYPOS.
- `$D031` holds the column/row mode. Writing it resets the sprite pointer (`$D06C-$D06E`).
- Screen RAM pointer `$D060-$D063`, CHARPTR `$D068-$D06A` (24 bits; `$D06B` is the 16-colour sprite enables), COLPTR `$D064-$D065`.
- The VIC-IV can't fetch from attic: DMA anything shown into chip RAM.
- A 256-line display needs PAL. 60 Hz logic on 50 Hz PAL: 6 logic ticks every 5 frames.
- **PAL or NTSC:** `$D06F` bit 7 is set on a 60 Hz NTSC display. Game logic stepped once a frame runs 20% faster on NTSC (the mega65-smb3 port corrected its music this way but not its physics, and then patched NTSC delays by hand). Run logic, timers and music at 50 Hz instead: skip one tick in six on NTSC and draw every frame (`lib/core/system.asm` `tick50`). Keep presses from a skipped frame for the next tick (`lib/game/plat.asm` `pl_latch`). Checked in mega65-emu with `--ntsc`: 597 frames, 498 ticks.
- **[Xemu]** Xemu ignores mid-frame `TEXTXPOS` and side-border changes, so raster splits for scrolling don't work there. Bake fine scroll into the framebuffer instead.

### Palette

- `$D100`/`$D200`/`$D300` = red/green/blue for 256 entries, **nibble-swapped**: write `(v & 15) << 4 | v >> 4`. `$D030` bit 2 selects the RAM palette. `$D070` picks the banks that are edited and shown (screen, sprites, alt).
- Reserve fixed entries (UI colours, cycling logos) and quantise the art around them at build time.
- FCM pixel `$FF` selects the cell's colour-RAM colour (Compendium Q-28; `viciv.vhdl`, `PaintFullColourPixels`). With the framebuffer modules' zeroed colour RAM it displays black. The default `tools/build_assets.py` therefore quantises art into 16..254 (239 colours), reserving 255.
- Palette-only effects (dimming, cycling, night) cost no redraw.
- **[Xemu] Read `$D070` after switching to VIC-IV mode.** mega-simcity's TILE-EDIT read it at the program's start, to put the bank selection back on quit, and got the wrong value in Xemu. Reading it once after the VIC-IV unlock gave the right one.
- **Fixed interface colours whatever palette the art loads: the alternate palette bank.** Fill a spare bank with the colours the interface needs and select it as the alternate bank (`$D070` bits 1-0, ABTPALSEL; the register is 7-6 MAPEDPAL, the bank `$D100-$D3FF` writes, 5-4 BTPALSEL, the bank text and bitmaps show, 3-2 SPRPALSEL, 1-0 ABTPALSEL). With attributes on (`$D031` bit 5), a cell whose colour-RAM byte 1 has bold + reverse set (`$60`) is painted from the alternate bank. Bold reads the cell's ink as 16 + ink, so put the interface's ink colours at 16 + ink in that bank. Every other cell must keep those bits clear, or it draws from the alternate bank too. mega-simcity's navy title bars (top row, map window) work this way, with no extra glyphs.
- Sprites can use their own palette bank (`$D070` bits 2-3) loaded with fixed colours, so a pointer or selection box looks the same whatever palette a loaded file brings. Writes to the screen's bank don't reach it.

### Full Colour Mode (FCM) framebuffer

- CHR16 + FCLRHI (`$D054` bits 0 and 2): 16-bit char numbers, one byte per pixel, 64 bytes per char. Char number = address / 64. Glyphs above `$3FC0` need char numbers above 255, so 8-bit char code silently truncates.
- Give each cell its own char and lay chars out **column by column**: offset = `(x>>3) * rows * 64 + y*8 + (x&7)` (for 32 rows that's `(x>>3)*$800`). Row-major also works: `((y>>3)*cols + (x>>3))*64 + (y&7)*8 + (x&7)`.
- Clearing colour RAM leaves the per-char NCM bit off, so chars render as FCM.
- Double-buffer by flipping `$D060-$D063` in a raster IRQ in the bottom border. The same IRQ can feed the music.
- Game-loop pattern: logic is plain sequential code that calls `frame` whenever it waits. `frame` draws into the back buffer, flips at the next vertical blank, and reads the controls.
- Sync heavy redraws to vertical blank; poll input before the wait so the blank is all drawing time.
- **Filling rectangles by DMA:** inside one 8-pixel band of rows, a cell's rows are contiguous (`rows * 8` bytes from `row*8`): one DMA fill per cell. In a row-major layout a whole band of whole cells is one block. A part cell (the rectangle's ends) is one fill per pixel column with a destination step of 8 (`$85 8`). `lib/draw/draw640.asm` `d6_fill` took Lightsource's empty modeller redraw from 216 ms to 51 ms.
- **Measure before speeding up the pixels:** Lightsource's wireframes average 3 pixels a line, so a faster per-pixel loop gained nothing until the per-line set-up (clip tests, the address) was made cheap too. Time a run with the routine stubbed out (`rts`), then with the loop stubbed out, to see which half costs.

- **640x200, 256 colours:** FCM with H640 (`$D031` bit 7), 80 chars a row (`$D05E` = 80, LINESTEP 160), 4000-byte screen RAM and 4000 bytes of colour RAM cleared. A framebuffer is 128,000 bytes: `$40000-$5F3FF`, and a second one fits in `$20000-$3F3FF` after `rom_unprotect`. `lib/video/fcm640.asm` lays the cells out row by row. Xemu shows a pixel 1 wide and 2 tall; on a 4:3 PAL display it is about 1.875 times taller than wide. [Xemu]

- **640x400 (H640 + V400, `$D031` bits 7 and 3):** 80 x 50 cells, `VIC4_DISPROWS` = 50. Works in Xemu for 8-bit text, 16-bit FCM characters, an FCM framebuffer and NCM (`lib/video/v400.asm`, `lib/video/text.asm` with `text_rows` = 50, `private/examples/v400demo.asm`); the 400 lines fill the same display area as 200, each pixel one line tall (about square on a 4:3 display). Not yet seen on hardware. A 256-colour framebuffer is 256,000 bytes and only fits in chip RAM from `$20000` (over the ROM: `rom_unprotect`, no KERNAL after); NCM (16 colours a 16x8 cell) is 128,000 bytes and fits in `$40000-$5F3FF`. NCM: 40 screen entries a row (`CHRCOUNT` 40, LINESTEP 80), colour RAM byte 0 = `$08` per cell, byte 1's high nibble the cell's palette bank (pixel value v shows bank * 16 + v). `lib/video/fcm640.asm` (`F640_ROWS` = 50, `F640_NCM`) with `lib/draw/draw640.asm` gives all four 640-wide modes behind one drawing API, and `lib/gui` runs on each of them (pixel-identical between 256 colours and NCM in a memory-dump comparison).
- **Hardware sprites under V400:** sprite Y stays in VIC-II units (2 raster lines a unit) unless `SPRENV400` (`$D076`) is set (book Q-32), so a sprite is placed at y / 2 and its rows are 2 lines tall: it looks the same size as at 640x200. `lib/video/hwsprite.asm`'s `hws_place` halves `hws_y` itself when `$D031` bit 3 is on. A pointer that should reach line 399 needs `mouse_y` as a word (`lib/input/mouse.asm`, `MOUSE_MAX_Y` = 399).

- **A colour for every cell's foreground and background:** text modes have one background colour for the whole screen. In FCM, pixel value `$FF` draws in the cell's colour-RAM colour (book, Q-28). So render the font once per background with foreground pixels at `$FF`: the character number picks glyph and background, colour RAM picks the foreground. 256 glyphs x 8 backgrounds = 128 KB, which fills banks 4-5. Works at 80 columns (H640) in Xemu. `src/lib/tui/tui_screen.asm`.

### Software sprites and scrolling in a framebuffer

- DMA blitter: one transparent F018B job per sprite pixel column (destination step 8, colour 0 transparent). No count or multiplexing limit. Store sprites column-major with per-sprite bounding boxes, so empty columns and rows cost nothing; the boxes double as hit boxes. Mirror horizontally by reversing the column order. The hardware multiplier computes offsets.
- Restore what sprites covered from a clean background copy in attic (dirty 8-pixel columns, or a whole-scene cache with one DMA a frame).
- Pixel-exact collision (overlap of two masks inside their boxes) behaves like the C64's hardware sprite collisions. Box tests were measurably different.
- **Fine scroll baked in:** prerender the level into attic column by column. When the scroll crosses a char column, DMA 41 columns into a chip-RAM stage. Every frame, copy the stage into the back buffer with 320 one-pixel-column jobs shifted by the fine scroll. Identical in Xemu and on hardware. **[Xemu]** The throughput on hardware (51 KB stage + 320 jobs a frame) is unmeasured.
- **Cheap 2-pixel scroll:** build the back buffer as the shown buffer moved 2 px left (8 DMA jobs, one per pixel phase, step 8), then DMA 2 new pixel columns from attic. 50 fps = 100 px/s.
- **Menus:** prebuild one full screen per selection and DMA the right one into the back buffer; draw only the changing text.
- **Split screen:** in one FCM screen, rows 0-19 as the double-buffered playfield and rows 20-24 as a static HUD (DMA digit cells into it).
- Draw a playfield that overlaps UI first and the UI on top, or give them separate cells.

### Text and NCM

- Text attributes reverse, underline, blink and bold are "colours 16-31" (VIC-III). Bold + reverse together paint the cell from the alternate palette bank (see Palette).
- ROM font A has the ASCII glyphs `{ } [ ] _ | \ ~`. The C64 upper-case font is at `$29000` in the ROM image, lower case at `$29800`.
- BASIC65's default sprite pointer table is at screen + `$7F8`.
- NCM (16 colours per char, 16 px wide chars): coarse and fine scroll work. Circles in 640-wide modes aren't aspect-corrected (the book).
- **Hardware sprite collision IRQs:** while `$D01E`/`$D01F` hold a bit, the core sets `$D019` bit 2 / bit 1 again on every clock (`viciv.vhdl`). Read the collision register first, then acknowledge `$D019`, or the IRQ comes straight back.

### RRB (raster rewrite buffer) soft sprites

- 40-column screen with CHR16 + FCLRLO + FCLRHI (`$D054`). Each cell is 2 screen bytes + 2 colour bytes.
- Each row: the background cells, then overlay cells. Each soft-sprite row is `GOTOX x` (with the transparent-overlay flag) followed by its tiles. End every row with `GOTOX right edge` plus a blank tile.
- A GOTOX can put the rest of its row in front of or behind the hardware sprites (`viciv.vhdl` `force_chars_foreground/background`): colour byte 0 bit 2 forces foreground, bit 6 (the flip-X bit) forces background.
- **Alpha characters and sprite priority:** with alpha blending (`$D054` bit 7, colour RAM bit 13), only an FCM pixel weight of `$80` or more (an NCM nybble with bit 3 set) counts as foreground (`viciv.vhdl`): a sprite behind the text shows through fainter pixels and doesn't collide with them.
- **Flipping a trimmed glyph** (`viciv.vhdl` PaintFullColourFetch): the core reads the row backwards and paints the first *width* pixels, so a trimmed, flipped glyph shows the glyph's right-hand end (flipped pixel x = FCM byte 7 - x, NCM pixel 15 - x). Xemu flips within the trimmed width instead, so the two differ for trimmed RRB objects.
- The visible 2 KB colour window limits a row to 80 bytes (6 sprite rows plus the terminator in a 40-column layout).
- Restore each row before appending overlays every frame.
- **Raster time: a row has to be drawn in one raster line** (`viciv.vhdl` raster_fetch_state; found on hardware by retro-gridiron). The VIC-IV fills the raster buffer for each physical line during the line before, on the 81 MHz pixel clock: 2592 cycles (PAL: 864 pixel strobes x 3; NTSC 2574). Each token takes 8 cycles (7 with 8-bit characters), plus 8 for the 8-byte fetch of a full-colour or nybble glyph, and a GOTOX counts as full-colour when its "character number" is in an FCLRHI/FCLRLO range (GOTOX 640 is `$0280`). So a 16-bit FCM token costs about 16 cycles. **The first line of each text row also copies the row's screen bytes, 1 a cycle (2 per 16-bit token)**, so it can overrun when the other lines fit. An overrun isn't cut off: the render runs into the next line's buffer from x = 0. That line's own render never happens, and the line after it shows only up to the last pixel the leftover painted, with the background colour (usually black) after it. On hardware this looks like **one black line across the screen in every text row, starting a few characters in**. retro-gridiron's rows had 153 tokens (81 FCM field cells + 24 slots of GOTOX + 2): about 2450 cycles on an ordinary line, 2760 on the first. Budget: `2 x cells (first line) + 16 x FCM tokens + 8 x others < 2592`, with a margin. **Fix: DBLRR, `$D051` bit 6** (write `$40`: bit 7 NORRDEL clear, see below; bits 0-5 are the raster-X compare). It fills the buffer only on even physical lines, giving each render 5184 cycles. **Set CHRYSCL (`$D05B`) to 0 with it** (hot registers off so it stays): the core moves to a character's next pixel row once every CHRYSCL + 1 fetches, so with V200's usual 1 and DBLRR's one fetch per V200 line, hardware showed the rows stretched, with the screen rows stuck repeating (retro-gridiron's first try). With 0 the picture is the same as before. Other fixes: fewer slots, or empty slots that cost less (a GOTOX below 256 and non-FCM characters cost 8). Xemu draws every row whole. mega65-emu models the time (`--no-rrb-time` turns it off), and its `tests/vic4_rrb_time.txt` shows the overrun. `lib/video/rrb.asm` rows (at most 128 cells, under 2400 cycles) always fit. **Clear NORRDEL (`$D051` bit 7) for long rows too.** It is set at reset, and it means no raster-buffer delay: the render, which starts at xcounter 719, writes the buffer half the next line reads from xcounter 0 (`raster_buffer_write_address(10) = half_toggle xor no_raster_buffer_delay`). The beam reaches frame x (H640 units) about (145 + x) x 3 cycles into the render and the painter does a pixel a cycle, so a short row stays ahead, but RRB slots painted after 80 field characters (1300+ cycles) come after the beam on the left part of the screen, and that line keeps what was there (the field). With DBLRR only the first line of each pair races, so on hardware the sprites got horizontal stripes, worst in crowded rows (retro-gridiron's players with `$C0`). NORRDEL clear renders into the other half, shown one fetch later (2 lines with DBLRR). mega65-emu models the race (`Vic4.RaceLate`). **Each line shows only up to the last pixel painted**, then the background colour to the right border: the core's `raster_buffer_max_write_address` is set on every pixel written, so it is the last address, not the highest. RRB rows that end with sprite slots must end with a token painted off the right edge (retro-gridiron: a GOTOX 640 + blank character after the slots), or a row whose last slot holds a sprite mid-screen shows a black box from that sprite to the edge, one text row tall (on hardware with many fireworks particles; mega65-emu shows it too). `lib/video/rrb.asm` ends every row with such a terminator (GOTOX 320 + a blank, `RRB_TERM_CELLS`). The terminator's x is counted from the text start, so when the text start moves left of the screen (a fine scroll, or `RRB_UNDER`'s 8-pixel lead) it must move right by as much: with the lead, a terminator at 320 left the last `fine` pixels of every line in the background colour (jumpmaker65, seen in mega65-emu). `rrb.asm` puts it at 320 + `RRB_XOFF`.
- **Text over the sprites:** a row is drawn left to right in cell order, so text written into the background cells is covered by every soft sprite on that row. To draw a panel over them, put it after the sprite slots: `GOTOX column*8` (in the background's units: no fine-scroll term, since GOTOX counts from the scrolled text start), then the text cells. Opaque glyph paper hides what's behind. To make room in a full row, drop the slots wholly behind the panel and pack the rest (retro-gridiron `video.asm` `ovt_lift`); turn any stale slot cells after the panel into `GOTOX right edge`, or they draw on top again.
- **[Xemu] Empty slots: GOTOX to the right border (320), not past it.** Xemu draws nothing past the right border, but it fills the gap between the border and a GOTOX target further right with a blue stripe drawn over the border (8 px for GOTOX 328, wider the further it goes). mega65-emu doesn't. `lib/video/rrb.asm` uses 320; the slot's blank characters are see-through, so drawing them over the last column changes nothing.
- **Scrolling a wide map under RRB objects** (`lib/game/tilemap.asm`, `private/examples/platdemo.asm`): 41 background cells a row (one more for the fine scroll), the visible window DMA'd from a 16-bit character map in attic into the back buffer each frame, and the fine scroll as the text start (`TEXTXPOS` = `$50` - 2 * (x & 7)), which slides the first cell under the left border. Change the text start **in the same frame IRQ as the buffer flip** (`rrb_textx`), or the picture jumps a pixel for a frame. GOTOX positions count from the text start, so an object at world x goes at GOTOX x - (camera & ~7). Works the same in Xemu and mega65-emu. A status bar in the same screen moves with the fine scroll (one text start for the whole screen; Xemu ignores mid-frame changes). An object partly off the left edge can't be drawn (GOTOX can't go negative), so it disappears 0-15 px early.
- **[Xemu]** A wider side border (`$D05C`) moved the left edge in Xemu but not the right one, so the C64-style "38 columns" trick can't hide the scroll column on the right there.

### Hardware sprites

- Coordinates are VIC sprite coordinates: in H320, the top-left visible pixel is X = 24, Y = 50. X low bytes `$D000+2n`, Y `$D001+2n`; the 9th X bit in `$D010`, more MSBs in `$D05F`/`$D077`/`$D078` (read-modify-write to keep other sprites' bits).
- **H320 sprite X on real hardware vs Xemu: not settled.** Some projects found real hardware showed sprites 16 px further left than Xemu and needed a +16 correction (detected with `$D60F` bit 5). Others (ms-pacman-mega65, Dec 2026) found that correction put sprites to the right on hardware and needed none. The MEGA65 core has not changed between them, so the cause is unknown. `lib/video/hwsprite.asm` defaults to `HWS_REALHW_FIX = 0` (changed from 16 after the deluxepaint65 result below); a project can define its own value (it is `.weak`), e.g. `HWS_REALHW_FIX = 16`. Check sprite placement on hardware for every project, and note here what made the difference if it turns up. deluxepaint65 (Dec 2026, 320x200 FCM bitmap, H640 off) is a third data point: the +16 drew its pointer 16 px right of where clicks and painting land, and with the correction at 0 the pointer was verified correct on hardware (and in mega65-emu, which reports real hardware through `$D60F` but places sprites as Xemu does). So two H320 projects need 0 on hardware against mega-simcity's +16. **In H640 (`$D031` bit 7) they agree: don't correct.** Lightsource's 640-wide GUI applied the +16 and the pointer sat 16 px right of the clicks on hardware, so it couldn't reach the left edge. `lib/video/hwsprite.asm` `hws_place` skips the correction at H640.
- **[HW] A sprite frame drawn to sit inside a 16-pixel box fell one pixel short on hardware.** TILE-EDIT's swatch frame (640-wide screen) had to be made 17 pixels wide (the right edge in the third byte) to reach the box's right edge. The cause wasn't found. Check where sprite edges meet character art on hardware.
- 16-bit sprite pointers: `$D06E` bit 7 (so `$80`) enables; the table base is `$D06C/$D06D`; each entry = data address / 64 (64-byte aligned).
- `$D01B` priority: bit clear = in front of the characters. `$D01D` X-expand. A 24-px sprite shows 16 px by leaving the third byte 0.
- `$D06B` is the 16-colour sprite enable (despite some code calling it a charset register). 16-colour sprites are 16 px wide, 8 bytes a row, high nibble = left pixel. The transparent nibble is `$D027+n`, so set it to 0. Colour c of sprite n is entry n*16+c of the sprite palette bank (`$D070` bits 2-3). After the takeover the screen used bank 3 (`$D070` = `$FF`), so bank 1 is free for sprites.
- Tall sprites: `$D055` enables, `$D056` is the one shared height.
- Two 16-colour sprites side by side make a 32x32 overlay (512 bytes a frame, 15 colours each). Four of them use all 8 sprites and cost no framebuffer drawing.

---

## 8. Audio

### Audio DMA

- Four channels at `$D720`, `$D730`, `$D740`, `$D750` (16 bytes each). Write `$80` to `$D711` (AUDEN) first. Other `$D711` bits: 4 NOMIX (bypass the mixer, full volume, other sources muted), 5 block writes, 6/2-0 debug.
- Per channel (offsets from the base):

  | Offset | What |
  |---|---|
  | +0 | Control |
  | +1..+3 | BADDR (loop start, 24-bit) |
  | +4..+6 | FREQ (24-bit) |
  | +7..+8 | TADDR (end, **16 bits compared**) |
  | +9 | Volume (own side) |
  | +A..+C | CURADDR (start / current, 24-bit) |
  | +D..+F | Timing counter |

- Control bits:
  - 7: enable;
  - 6: loop;
  - 5: **1 = unsigned, 0 = signed** [HW];
  - 4: built-in sine;
  - 3: stopped (set by the hardware at the end);
  - 1-0: width (`11` 16-bit, `10` 8-bit, `01` high nibble, `00` low nibble).

  So `$E2` = unsigned looping 8-bit, `$A2` unsigned one-shot, `$C2` signed looping, `$82` signed one-shot. Silence is `$00` for signed data and `$80` for unsigned.
- Write the start to CURADDR and BADDR, the end to TADDR, the rate, the volumes, and the control byte **last**.
- FREQ = rate Ã— 2^24 / 40.5 MHz:

  | Rate | FREQ |
  |---|---|
  | 8000 Hz | `$000CF2` |
  | 10947 Hz | 4535 |
  | 11025 Hz | `$0011D7` |
  | 20417 Hz | `$00210A` |
  | 22050 Hz | `$0023AE` |
  | 40834 Hz | `$004214` |
  | 44100 Hz | `$00475D` |

  Rate and volume can change while a sample plays.
- Channels 0-1 feed the left output, 2-3 the right. `$D71C-$D71F` set each channel's volume on the opposite side (panning). `$D712` bit 0: saturate instead of wrapping when summing.
- **Chip RAM only** (24-bit addresses). Only the low 16 bits of the end are compared, so a sample is at most 64 KB. The ROM area `$20000-$3FFFF`, unprotected with trap `$70` once the KERNAL is gone, is a good place for samples.
- **The CPU must run at 40 MHz and execute memory reads in its wait loops.** Audio DMA uses the wait state of memory-operand reads; `loop: jmp loop` starves it. Put an `lda abs` in idle loops.
- The C64 trick of writing 4-bit samples to `$D418` depends on ~1 MHz timing and plays 40Ã— too fast at 40 MHz. Use audio DMA.
- The book says audio DMA can't raise interrupts, although IRQ registers exist at `$D713-$D717` [?]: poll.

### Streaming long audio

- Keep the data in attic. Loop a chip-RAM ring buffer (for example 8-16 KB, loop mode with top = ring size) and refill it every frame from attic. Use CURADDR (`$D72A/$D72B`) as the read position. It updates live, but read it hi/lo/hi until stable (the book says it isn't latched). The writer stops when it would reach the read position, which throttles it to real time. A 16 KB prebuffer at ~40.8 kHz gives 0.4 s of cushion.
- Packed audio: 4-bit samples or nibble-packed patterns can be expanded into the ring by the frame IRQ.
- **Stopping a looping channel [HW]:** clearing the enable bit and clearing `$D711` both failed to stop it on hardware. Instead, wait until the read position is within 32 samples of the write position, set TADDR to the write offset, and rewrite the control byte without the loop bit; the hardware stops at TADDR and sets bit 3. Compute the gap as signed (write - read), not masked by the ring size, or it misfires at the wrap. Or play the remaining data as one-shot segments.
- About 50 s of 11 kHz 8-bit mono fits on a D81 beside a few 320x200 pictures.

### Mixer

- Write `$80` to `$D711`, then set coefficients through `$D6F4` (select) / `$D6F5` (data). Wait at least 32 cycles between selects, or a write is lost.
- 128 coefficients of 16 bits, LSB first. Register = `output*32 + source*2`.
  - **Sources:** digital audio L/R = sources 8 and 9 (the DMA channels while AUDEN is on, else `$D6F8-$D6FB`); source `$F` is each output's master volume.
  - **Outputs:** 0/1 speakers (HDMI), 6/7 headphones; 2-5 are MEGAphone only.
- Values that work: `$10,$11,$12,$13,$30,$31,$32,$33,$D0,$D1,$F2,$F3` â† `$FF,$BF,$FF,$3F,$FF,$3F,$FF,$BF,$FF,$BF,$FF,$BF`. Master volumes: `$1E/$1F`, `$3E/$3F`, `$DE/$DF`, `$FE/$FF`.
- The boot defaults for the digital inputs aren't documented. Set them, or use NOMIX (`$90` to `$D711`, which mutes SID). [?] NOMIX may be silent on some cores.

### SID

- SID registers are write-only (peeks read `$FF`).
- Frequency tables must be computed for the PAL clock.
- For stereo, mirror voices: SID 1 to SID 2 and SID 3 to SID 4, so every part sounds in both speakers [?: this assumes the default mixer pans the SID pairs to opposite sides].
- **Playing a C64 PSID tune in a game** (pokemon-battle, Dec 2026): run the player at its own load address. Relocating means patching its pointer tables. Keep that range free after boot and copy the image down from attic. Call INIT (A = song - 1) and then PLAY once a frame.
  - Undocumented NMOS opcodes are different instructions on the 45GS02, so trace the code first and refuse a tune that uses them.
  - A PSID writes SID 1 only. For stereo, rewrite each `sta/stx/sty $D4xx` (3 bytes) as a `jsr` to a routine that does the same store at `$D4xx` and `$D4xx+$20`, then `rts`. JSR/RTS touch no register or flag, and the write order stays exact.
  - Watch for players with digi samples: they can start CIA 2 NMIs.
  - `tools/sid_tune.py` does the checks and the patch. `private/tools/sid_check.py` runs the original and patched tunes in a 6502 emulator and compares every SID write.

---

## 9. Input

- The CIA reverses the ports: `$DC00` = port 2, `$DC01` = port 1. Bits (active low): 0 up, 1 down, 2 left, 3 right, 4 fire.
- The keyboard matrix needs `$DC02 = $FF`, `$DC03 = 0` after the 40 MHz switch, or it returns the last row written.
- **A joystick in port 1 types phantom keys:** it pulls the keyboard's row lines (`$DC01`) low, so every column scan sees its bits as pressed keys. Read port 1 with no column selected and mask those rows out of the scan (`lib/input/input.asm` `joy_key_mask`, from the mega65-smb3 port).
- The function keys are in column 0 of the matrix: F7 row 3, F1 row 4, F3 row 5, F5 row 6 (`lib/input/input.asm` `KEY_F1` ... in `key_extra` / `key_new`).
- `$D610` is the hardware key queue (ASCII-like): 0 = empty; skip `$FF`; write anything to dequeue. It gives `{ } [ ] _ | \ ~` as printed. Function keys are `$F1/$F3/$F5/$F7` (not C64 PETSCII `$85-$88`). A read-modify-write such as `INC $D610` writes it once and dequeues one key: the CPU writes the old value first (the C64 dummy write) only for `$D019`, where `INC $D019` acknowledges the VIC IRQ (`gs4510.vhdl`).
- `$D619` injects a PETSCII key (automation from tests or BASIC) [Xemu].
- `$D611` is the modifiers held now: bit 0 left shift, 1 right shift, 2 CTRL, 3 MEGA, 4 ALT, 5 NO SCROLL, 6 CAPS LOCK (`matrix_to_ascii.vhdl`: bit 0 is key 15, LEFT/LOCK SHIFT, as `c65uart.vhdl` documents it; the book's appendix F has the two shifts the other way round). Bit 7 reads and writes MDISABLE: set, the modifiers don't change the characters in the queue (every key from the plain table). `$D60A` bits 0-6 are the same for the event at the top of the queue.
- **Flush `$D610` at start, and drop keys nobody reads.** The queue still holds what was typed to start the program (`RUN"..."`, or an emulator's autoload text), and it is a queue: a key that no handler recognises stays at its head and blocks every later key. deluxepaint65's shortcuts all looked dead in mega65-emu because an `r` from the autoload text sat there. Empty it at boot (`lib/input/keyboard.asm` `key_flush`), and in a loop where each handler takes only its own keys, dequeue the head key if it is still the one every handler was offered on the previous pass.
- The CTRL combinations collide with other keys in `$D610`: CTRL+C = RUN/STOP `$03`, CTRL+S = HOME `$13`, CTRL+T = DEL `$14`, CTRL+Q = cursor down `$11`, CTRL+I = TAB `$09`. Tell them apart with the modifiers.
- CTRL+cursor right and down send `$9D` and `$91`, the same as cursor left and up.
- The cursor left and up keys are cursor right and down with a shift applied: the right shift on the MEGA65 (book), but the **left** shift in Xemu. So don't work out which key it was from the shift bits. `$D60F` bit 0 = left key down, bit 1 = up key down, in both. On `$9D`/`$91`: with that bit, it is the left or up key; without it, SHIFT or CTRL + right or down. In Xemu SHIFT+up with the left shift shows only the one shift, so it can't be told from plain up (the right shift works).
- To test key mapping in Xemu with real keys, post WM_KEYDOWN/WM_KEYUP to its SDL window (`private/tools/edit_keyprobe.py`): no focus needed. A test queue that injects the codes you expect only tests your expectations.
- MEGA+letter sends `$C0 | letter` (`$C1`-`$DA`), which makes clean shortcuts. ALT+letter is a Latin-1 table with gaps: ALT+F sends nothing, so an ALT+letter menu scheme can't work from the queue. Detect ALT tapped alone with `$D611` instead.
- Mouse (1351): pots at `$D620/$D621` (port 1) and `$D622/$D623` (port 2). Re-read until two samples agree, but cap the retries and fall back to the last sample, or the loop can spin forever inside `sei`.
- **Xemu puts the 1351's buttons on its joystick-emulation port** (port 2 unless toggled), not on the mouse's port: the pointer moves but a port-1-only button read never sees a click. `lib/input/mouse.asm` reads the buttons on both ports (`MOUSE_BUTTONS_BOTH`). Source: Xemu `c64_get_joy_state()`. Headless tests that poke click flags don't catch this.
- Printing `$0E` switches the KERNAL screen to upper/lower case.

---

## 10. Files, disks and the DOS

### Disk images and file names

- c1541 stores lower-case ASCII names as PETSCII `$41-$5A` (shown upper case) and upper-case ASCII as shifted `$C1-$DA`. DOS matches bytes exactly. So write files with **lower-case** names in c1541, and name them in the program with **upper-case** bytes (`$41-$5A`; 64tass `.text "NAME"` with the default or `none` encoding).
- Put all D81s of a multi-disk game in the same SD-card directory. Mount another D81 from the program:
  1. Copy the name to a page-aligned buffer below `$7E00` (`$1E00` works).
  2. Call `HYPPO_SETNAME` (`$2E` â†’ `$D640`, then `CLV`).
  3. Call `$40` (d81attach0). Carry is set on success.

  Fall back to "insert disk N (freezer), press RETURN".
- Hypervisor trap `$70` toggles the ROM write protection on `$20000-$3FFFF`; test before and after.

### SD card files (HYPPO)

- `lib/files/sdfile.asm` lists folders and loads files from the SD card through HYPPO, without the KERNAL (so after the takeover too): `sd_cd`, `sd_readdir`, `sd_find`, `sd_load` (to chip RAM or attic).
- **readdir** (`$14`): X = the descriptor opendir (`$12`) returned in A, Y = the page the 87-byte entry goes to (below `$80`). It doesn't use the transfer area. The entry: long name at +0 (not terminated; its length at +`$40`), 8.3 name at +`$41` (11 bytes, space padded), first cluster at +`$4E`, size at +`$52`, attributes at +`$56` (`$10` folder, `$08` volume label). Subfolders list `.` and `..` as well.
- **chdir** (`$0C`) and **openfile** (`$18`) act on the entry readdir or findfile found last, not on the setname name. Xemu's `-hdosvirt` chdir goes by the setname name instead, so set both. [Xemu]
- Keep the folder open until the file has been read: closing it first leaves HYPPO with no current file (`$89`). readfile (`$1A`) puts up to 512 bytes at `$FFD6E00` (`$D689` bit 7 set shows the SD buffer there), X/Y = the count. Read up to the size in the entry: end-of-file answers differ between HYPPO versions.
- **Don't rely on HYPPO to write files.** The current mega65-core source has mkfile (`$1E`: a new file of `$ZZYYXX` bytes allocated in one run, so a D81 made this way can be mounted; `$8D` "file exists" if it is there already) and writefile, but older HYPPO releases left them unimplemented. To save to the card on any core, write the FAT32 sectors yourself through the SD controller (`$D680`: `$57` opens the write gate, `$03` writes the sector numbered at `$D681-$D684`), as `lib/files/sdwrite.asm` (from MegaNet's `client-src/sdwrite.asm`) does. The gate is good for one write within 40000 ticks of the fixed 40.5 MHz clock (about 1 ms, `sdcardio.vhdl`), so issue `$03` straight after `$57`; at 1 MHz that is only about 1000 CPU cycles.
- Xemu needs an SD image of at least 64 MB (`-sdimg`). With a 64 MB FAT32 image made by `private/tools/make_sdimg.py`, Xemu's HYPPO (the Xemu installed here) found no folders or files on it (readdir / findfile), though mega65-emu's HYPPO and a Python reader did, and raw sector reads and writes worked: so in Xemu test raw writes against the image itself, and HYPPO calls with `-hdosvirt`. [Xemu]
- Xemu's virtual HDOS makes up 8.3 names (`LONG GAM.D81`); a FAT card has `LONGGA~1.D81`. [Xemu]
- readdir gives the entries in the folder's order on the card (the order they were written), not sorted: sort them yourself for a menu. Deleted entries and LFN pieces don't appear; skip a volume label (attribute ``) in case it does (this emulator leaves it out).

### Reading and writing files

- SEQ names: `name,s,r` read, `@0:name,s,w` write (replace), `name,s,a` append. `,P,W` writes a PRG. KERNAL SAVE replaces a file with the `@:` prefix.
- Status comes from channel 15: 62 = file not found, 26 = write protect on.
- **Closing the command channel closes every file on the unit.** Check DS only while no data file is open.
- `S0:name` scratches (reply `01, FILES SCRATCHED,nn`; nn = 0 means no such file). `R0:new=old` renames. Load `$` for the directory and pick out the quoted names.
- An open file can't be scratched (the drive says no such file). A file being written is only complete once closed.
- Safe save: write a temporary file, and only when it's complete scratch the target and rename the temporary file. (Scratching the target first, as this used to say, loses it if the write fails.)
- Does a file exist? Rename it to its own name, `R0:NAME=NAME`: it changes nothing and needs no file type. The reply is `00,OK` if it's there and 62 if not. (CBM DOS generally might say 63 FILE EXISTS, so accept either.) [Xemu]
- A write that fails, such as `72,DISK FULL`, leaves an unclosed "splat" file (`*SEQ`) even after CLOSE. The DOS won't scratch it, and creating that name again then fails with 63. `V0:` (validate) removes it. In a test with a full D81 the block map and other files stayed correct. [Xemu]
- **Subdirectories come in two kinds.** The MEGA65's own drives (CBDOS: the internal floppy and D81 images) list them as type `CBM`: `/0:NAME` enters (reply `02,SELECTED PARTITION`), `/` goes to the root, and there's no command for one level up. `CD:NAME` is `30,SYNTAX ERROR` there. Tested in Xemu, on a D81 made with BASIC's `MKDIR`, which also shows BASIC's `CHDIR` isn't simply `CD:`. CMD native partitions and sd2iec list them as `DIR` (filetype 6): `CD:NAME` enters and `CD` + left arrow (`$5F`) goes up (CMD HD manual, section 9). sd2iec also takes `CD:_`. [DIR side not tested]
- **Is a drive there?** LISTEN + SECOND with `$FF`, check status bit 7, UNLISTEN, opening nothing (Todd Elliott, "Providing Multiple Drive Support via Machine Language"). Worth doing first: if CHKIN fails, CHRIN reads the keyboard and waits forever. The same article identifies drives with `M-R` of ROM addresses.
- Internal floppy and managed D81s can be unit 8 or 10, and the second managed drive 9 or 11 (book, chapter 6), so a unit number doesn't say what kind of drive it is.
- Refuse `* ? , : =` and quotes in names: the DOS reads them as patterns or commands.
- Block I/O: move up to 255 bytes with the whole CHKIN/CHRIN loop inside one KERNAL session, and close as soon as EOF arrives with an empty buffer. A recipe that worked: lfn 4, device 8, secondary 4, CHRIN into a page buffer, no zero-page pointer live across KERNAL calls, then copy each 256-byte chunk far.

---

## 11. Overlays

- **The library has one scheme ready:** `lib/core/overlay.asm` (from Lightsource), with `OVERLAYS=` in `build.bat`, `private/tools/ovl_check.py` and the test `private/examples/ovldemo.asm`. It's one assembly with a section per overlay (`--output-section`, then `tools/cut.py`), all overlays in attic from boot, one window, `ovl_load`, and `#FAR` calls between overlays that keep both sides' variables. See `src/lib/README.md`, "Overlays". The notes below cover that scheme and the older ones it came from.
- Load every overlay PRG once at boot (staged in bank 5, header skipped), DMA it into an attic slot, and keep a "ready" flag per overlay so the caller can degrade gracefully if one was missing.
- To call one, DMA its slot into a fixed window and `JMP` (not `JSR`) to the window base; the overlay's `RTS` returns to the caller's caller.
- Two window classes work well:
  - **modal**: loaded per call, forgotten after RTS;
  - **mode**: stays loaded for a whole session, with a fixed `jmp` entry table at its base. Resident code calls only those offsets.
- Keep all changing state resident. The window is overwritten on every swap, so a swap is one inbound DMA. If a swapped tail must keep state, write it back only while one of its routines is mid-call.
- Each overlay is its own PRG: `.cpu "45gs02"`, `.include` the resident label file, `* = window`. Rebuild every overlay after the resident code changes. End each with a `.cerror` size guard.
- IRQ-resident code (sound engines) can't be swapped out while hooked.
- Re-DMAing a 4 KB overlay per keystroke is cheap. One-time init code can live in an overlay.
- [?] An attic mirror path (`$801xxxx`) written back with enhanced DMA corrupted memory once; a CPU copy loop worked.
- **Two overlays that call each other** (Lightsource's modeller, overlays 4 and 6): a resident `ovl_far` reads its target from the bytes after the `jsr` (`jsr ovl_far / .byte overlay / .word routine`, a `FAR` macro), pushes the caller's overlay number, swaps, calls, swaps back and returns past the bytes. The swap writes the window back to its attic slot before it copies the other in, so both keep their variables and calls can nest (4 -> 6 -> 4 -> 6 works). Keep A, X, Y and the flags going through both ways, and use fixed DMA lists, not the base-page pointers a copy routine uses, so the callee's arguments survive. Don't write back after disk work that may have used the window: reload fresh from attic. A swap is two 20 KB DMA copies, which didn't show in a redraw's timing.
- With one assembly (shared labels), data both overlays use has to be resident, and a script that lists identifiers in one overlay's files naming labels defined in the other's (Lightsource's `private/tools/ovl_check.py`) catches what the assembler can't; the template's `private/tools/ovl_check.py` reads the layout from `main.asm` and checks every pair of overlays. Resident routines the second overlay calls mustn't use the first's labels either (`ovl_check.py --resident` lists those references to read by hand).
- **An overlay's variables don't survive a plain reload.** When resident code loads another overlay and then reloads the caller's fresh from attic (no write-back), every variable the caller changed since its image was last stored is back to its old value. Keep anything needed across such a call resident.
- **`ldq` loads X and Y too** (Q is A, X, Y, Z), so a `#MOVQ`-style macro between setting an index register and using it destroys it: set X and Y after the Q moves.
- **A Q access takes its four bytes at address+0..3 with a 16-bit add** (`gs4510.vhdl` LoadTarget32/StoreTarget32): a base-page `ldq $FF` reads `$xxFF`-`$(xx+1)02`, carrying into the next page rather than wrapping to `$xx00` as 8-bit base-page pointers do. A flat `ldq [zp],z` keeps the upper 12 address bits, so it wraps inside its 64 KB bank (`$xFFFF` -> `$x0000`).
- **`PHP` always stacks bits 4 and 5 set** (`gs4510.vhdl` mcStoreP), also with a 16-bit stack (E clear), so `php / pla` can't tell you E.
- **Text past the window's end:** an overlay's file can go on past the window (`.fill OVL_END - *` then the data, or a `.section` in the source collected there by `.dsection`). `ovl_load` copies only the window, so the rest stays in attic, and the overlay DMAs the piece it needs into a small buffer. Lightsource's modeller help lines and parser error messages (about 1.2 KB) live this way; keep the pointer table in the window, pointing at the logical addresses past `OVL_END`, and subtract `OVL_BASE` for the attic offset.

---

## 12. Clocks

- RTC at `$FFD7110`: all BCD, except **[Xemu]** Xemu returns the month in binary. Hour byte: bit 7 = 24-hour mode, otherwise bit 5 = PM. It keeps local time with no time zone.
- CIA 1 time-of-day works as a monotonic 0.1 s timer: read hours first (latches) and tenths last (unlatches). It's a 12-hour clock with a PM bit. C65 `RDTIM` returns the TOD in BCD h/m/s, not a C64 jiffy count.
- `$D7FA` counts frames.

---

## 13. Ethernet

| Register | Use |
|---|---|
| `$D6E0` | CTRL1. Reset: write `$00`, wait 100 ms, write `$03`, wait 100 ms. Bit 7 = TX ready. |
| `$D6E1` | CTRL2. Pulse the TX state machine reset with `$03`, `$00`. Bit 5 = a frame is waiting. RX rotate (next frame): `$01` then `$03`. |
| `$D6E2/$D6E3` | TX length LSB/MSB |
| `$D6E4` | Command: `$01` = transmit |
| `$D6E5` | CTRL3: bit 0 NOPROM (1 = not promiscuous), bit 4 broadcast (keep on for ARP), bit 5 multicast, bits 2-3 TX phase, bits 6-7 RX phase delay. `$35` at power-on (ethernet.vhdl signal defaults; HYPPO doesn't write it), so broadcasts get through without setting it [core] |
| `$D6E9` | MAC address |
| `$FFDE800` | TX/RX buffer |

- Transmit: wait for `$D6E0` bit 7, write the length, make sure `$D6E0` = `$03`, write `$01` to `$D6E4`.
- Receive buffer: +0 = length LSB; +1 bits 0-3 = length MSB, bit 4 multicast, bit 5 broadcast, bit 6 unicast to us, bit 7 CRC error. The frame starts at `$FFDE802`.
- How the core classifies a frame (ethernet.vhdl): multicast = bit 0 of the first destination byte, so a broadcast is flagged multicast too (bits 4 and 5 both set); broadcast = all six bytes `$FF`; "to us" = all six bytes equal to `$D6E9`. A frame is kept if (multicast and bit 5) or (broadcast and bit 4) or "to us" or NOPROM is off, so with multicast on, broadcasts get through even with bit 4 off. [core]

---

## 14. Xemu, real hardware and testing

### Where Xemu and hardware differ

- **Disk I/O:** KERNAL I/O from a custom MAP works in Xemu and hangs HYPPO on hardware. Test disk I/O on hardware.
- **Timing:** IRQ races on cold autoload and some CIA edge cases differ.
- **Sprite X:** in H320, 16 px in some projects and none in others (not settled; see "Hardware sprites"); none in H640.
- **CHARPTR at boot**, and the font in WOM on hardware.
- **STZ on VIC-IV registers.**
- **RAM at power-on:** random on hardware, zero in Xemu.
- **Mid-frame TEXTXPOS changes:** Xemu ignores them.
- **RRB GOTOX past the right border:** Xemu draws a blue stripe over the border (see "RRB").
- **Writes to unmapped addresses:** Xemu logs "Unhandled memory write" with the address and PC; hardware silently loses them.

When something works in Xemu and not on hardware, suspect the environment (MAP, `$01`, `$D030`, IRQ state, hardcoded boot values) before the logic. Save and restore boot state rather than hardcoding it.

### Xemu tools

- Headless run: `-headless -sleepless -besure -uartmon :4510 -screenshot shot.png`. Look at the screenshot: screen RAM can be right while the display is garbage.
- Other options:
  - `-8 disk.d81 -autoload`;
  - `-hdosvirt -hdosdir <dir>` (HYPPO calls find files in `<dir>`);
  - `-prg file` (racy with `-prgexit` while a D81 is mounted);
  - `-importbas file.txt` (types and RUNs a BASIC program);
  - `-dumpscreen f`, `-dumpmem f` (all 384 KB of chip RAM; bank 1 at file offset `$10000`);
  - `-initattic f`;
  - `XEMU_LOG=file`.

  `-silent` isn't an option. Close Xemu gracefully (with `-besure`) rather than killing it, so the exit dumps get written.
- Xemu sometimes stalls at the boot banner: retry up to three times.
- uartmon:
  - `m <28-bit addr>` reads (`m ffd3060` for VIC-IV, `m 8000000` for attic); `r` shows PC and MAP live.
  - The C65 KERNAL image is at `$3E000`.
  - `b` breakpoints didn't stop the CPU, but `t1`/`t` single-stepping from a hold point did.
- Each poke or peek over the monitor takes about 0.3 s, which is many frames. Give the program a frame-timed input script (pairs of joystick bits and frame counts played into a `dbg_joy` byte) instead of timing pokes. In sleepless mode, idle timers run out within seconds; use real-time mode to catch timed animations.
- Expose `dbg_*` bytes and state bytes to poke and peek. Count the frames actually drawn as well as the frame counter. A per-tick trace buffer (x/y/state per logic tick) helps compare against expected motion. A program can also copy its text output to attic for the harness to read.
- Measure the frame rate in real-time mode by reading a frame counter twice, a few seconds apart.
- **Testing maths-heavy code:** write a bit-exact Python model of the integer arithmetic (the same truncations in the same order), then compare a whole screen at once. Boot headless, poll a `done` byte over uartmon, exit with `-dumpmem f`, and compare the framebuffer bytes in the dump with the model. Lightsource's `private/tools/rt_test.py` does this for 128,000 pixels in seconds, and the model doubles as the spec. Peeks are too slow for bulk data.
- **Profiling:** sample the PC with the uartmon `r` command while the program runs and map each address to the nearest label (`private/tools/pc_prof.py` reads the `.lst`, so it names overlay code correctly; `--ovl K` picks the overlay, `--callers` adds who called; send `r` raw and read until the register line, about 5 ms a sample instead of 0.3 s). Trust timings over samples:
  - **In sleepless mode the samples follow host time, not emulated time.** A DMA costs Xemu far more host time than emulated time, so code right after a DMA trigger showed 25% of the samples while the copy really cost 5%. Real-time mode is closer but still over-weighted it about 4x.
  - **Xemu doesn't make attic RAM slower than chip RAM:** moving a hot copy from attic to chip RAM changed nothing in Xemu (it should help on hardware).
  - Reliable measures: the frame counter around a whole render (`ticks`), an experiment build that does one thing twice (or not at all) to price it, and call counters in a debug build (a `php`/`inc`/`plp` macro).
- **An anonymous `+` that disappears moves every branch to it.** A script edit dropped the `+` from `+ lda tmp0`; the `bra ++` above it then went on to a `+` inside the next routine, entered without a `jsr`, and its `rts` returned into the middle of a loop. The symptom (a loop counter going past its end) was far from the cause. Check that labels survive edits, and prefer named labels across more than a few lines.
- **`cpy`/`cpx` in a multi-byte add loop overwrite the carry** between bytes (`lda a,x / adc b,y / sta a,x / inx / iny / cpy #4 / bne -` loses it). Unroll the bytes, or add through the Q register.
- Don't test "has a new frame started?" in two places. A tight idle loop can phase-lock with the raster, so the IRQ lands between the two tests on every frame and one of them never fires. It looked like a hang, and appeared only after an unrelated change moved the code. Act on a new frame in one place.
- c1541 `-read` needs the type for a SEQ file (`name,s`), and fails on an output path containing `C:` ("invalid filename"): use a relative path.

### Hardware debugging

- Write a different colour to `$D020` at each suspect stage: the colour it freezes on names the stage that hung.
- On a hang, capture PC, A/X/Y/Z, MAPHI/MAPLO and a dump of the buffer that should have been written (monitor `m`, `d`, `r`).
- Keep a known-good tag to diff against when something breaks on hardware.

---

## 15. Build environment (Windows)

- Running `cmd.exe /c build.bat` from git-bash does nothing silently: MSYS rewrites `/c`, and the exit code 0 misleads. `cmd //c` can hang. Run batch files from PowerShell; if the batch calls tools by bare name, put the repo root on PATH first: `$env:PATH = "$PWD;$env:PATH"; .\build.bat`.
- VICE `petcat` doesn't know the newer BASIC65 tokens (WPOKE, WPEEK, DECBIN, STRBIN$, CHDIR, HASBIT, RPT$). Patch them into the tokenised output, padding to keep lengths. It accepts lower-case keywords only and doesn't sort line numbers.

---

## 16. BASIC65 ROM notes (for tools that compile or test BASIC)

- `/` always gives a float. Floats are 5-byte CBM MFLP:
  - byte 0: exponent, excess 128 (`$00` = zero);
  - byte 1: mantissa MSB, with the sign in bit 7 (the leading 1 is implied);
  - bytes 2-4: the rest of the mantissa, big-endian.

  About 9 digits. `USR` passes its value in the FAC.
- Variable names are significant to 2 characters. `DT$` and `TI$` give the date and time.
- V920413 rejects FOREGROUND/COLOR values of 16 and above (the book says 0-31). `COLLISION` isn't implemented. MOVSPR motion carries over between RUNs. No space is allowed before the `(` of extended functions. The MOUSE position-pair form is rejected. Out-of-range graphics coordinates, WINDOW coordinates or GCOPY sizes give ILLEGAL QUANTITY.
