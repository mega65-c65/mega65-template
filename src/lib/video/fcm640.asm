;=======================================================================================
; lib/video/fcm640.asm - the 640-wide bitmap screens: 640x200 or 640x400 (F640_ROWS 25 / 50,
; V400), in 256 colours (Full Colour Mode, one byte a pixel, 8x8 cells: H640, CHR16 +
; FCLRHI) or 16 (F640_NCM = 1: nibble colour mode, 4 bits a pixel, 16x8 cells).
;
; Cells are laid out ROW by row (unlike video_fcm's columns). 256 colours: cell (cx, cy)
; is char F640_BUFn / 64 + cy * 80 + cx, so a pixel is at
;     buffer + (y >> 3) * 5120 + (x >> 3) * 64 + (y & 7) * 8 + (x & 7)
; and a scan line is 80 runs of 8 bytes, 64 bytes apart. 16 colours (NCM): 40 cells a row,
;     buffer + (y >> 3) * 2560 + (x >> 4) * 64 + (y & 7) * 8 + (x & 15) / 2
; with the left pixel of a byte in its low nibble; colours are palette entries
; F640_NCM_BANK * 16 + 0..15 (nibble 15 too: colour RAM says so).
;
; Sizes (F640_SIZE): 640x200x256 128,000 bytes, 640x400x256 256,000, 640x200x16 64,000,
; 640x400x16 128,000. Default buffers:
;     640x200x256  BUF0 $40000, BUF1 $20000 (the C65 ROM area: rom_unprotect, no KERNAL)
;     640x400x256  BUF0 $20000 (to $5E7FF: the ROM area, so no KERNAL), BUF1 $8400000
;     640x200x16   BUF0 $40000, BUF1 $50000
;     640x400x16   BUF0 $40000, BUF1 $8400000 (the ROM area stays the KERNAL's)
; A buffer in attic can be drawn into (draw640's d6_target) but not shown: f640_copy10
; copies buffer 1 to buffer 0.
;
;   f640_init        mode, the screen RAMs, colour RAM; shows buffer 0. Doesn't touch the
;                    framebuffers or the palette.
;   f640_show        A = 0/1: show that buffer (the screen-pointer write; call it right
;                    after wait_frame to switch cleanly; buffer 1 only in chip RAM)
;   f640_clear       A = 0/1: fill that buffer with colour f640_fill (DMA)
;   f640_copy10      buffer 1 -> buffer 0
;   f640_row         (256 colours) f640_buf = 0/1, f640_y = line (word): f640_ptr -> pixel
;                    (0, y); then write pixels with #F640_PUT (x = f640_x, counts it on)
;   f640_palette     load 256 entries from the tables at f640_pal_r/g/b (pointers set
;                    by the caller: 3 x 256 bytes, plain 8-bit values; swapped here)
;
; Pixel value $FF (256 colours) shows the cell's colour-RAM colour, not palette entry 255:
; use 0..254.
;=======================================================================================

        .weak
F640_ROWS       = 25                    ; 25: 640x200; 50: 640x400 (V400)
F640_NCM        = 0                     ; 1: 16 colours, 4 bits a pixel
F640_NCM_BANK   = 0                     ; (NCM) the palette entries: bank * 16 + 0..15
F640_BUF0       = (F640_ROWS == 50 && !F640_NCM) ? $20000 : $40000
F640_BUF1       = F640_ROWS == 50 ? $8400000 : (F640_NCM ? $50000 : $20000)
F640_SCR0       = $12000                ; screen RAMs (any chip RAM: bank 1 leaves bank 0 to
F640_SCR1       = F640_ROWS == 50 ? $14000 : $13000     ; the program)
        .endweak

F640_CELLS_X    = F640_NCM ? 40 : 80    ; cells across
F640_ROWBYTES   = F640_CELLS_X * 64     ; one row of cells
F640_SIZE       = F640_ROWBYTES * F640_ROWS
F640_H          = F640_ROWS * 8         ; lines
F640_CHUNKS     = F640_SIZE / 64000     ; (clears and copies: 64,000 bytes at a time)
        .cerror F640_ROWS != 25 && F640_ROWS != 50, "F640_ROWS: 25 or 50"
        .cerror F640_SIZE % 64000 != 0, "fcm640: the size isn't whole chunks"
        .cerror (F640_BUF0 & $ffff) != 0 || (F640_BUF1 & $ffff) != 0, "fcm640 buffers must start a bank"
        .cerror (F640_BUF0 >> 20) != ((F640_BUF0 + F640_SIZE - 1) >> 20), "F640_BUF0 crosses a megabyte"
        .cerror (F640_BUF1 >> 20) != ((F640_BUF1 + F640_SIZE - 1) >> 20), "F640_BUF1 crosses a megabyte"
        .cerror F640_BUF0 + F640_SIZE > $60000, "F640_BUF0 must be in chip RAM (it's shown)"

; write A as the next pixel of the line set up by f640_row (A, Z changed; 256 colours)
F640_PUT .macro
        ldz f640_x
        sta [f640_ptr],z
        inz
        cpz #8
        bne +
        ldz #0
        clc                             ; next cell: +64
        lda f640_ptr
        adc #64
        sta f640_ptr
        bcc +
        inc f640_ptr+1
        bne +
        inc f640_ptr+2
+       stz f640_x
.endmacro

f640_init:
        lda #$47
        sta VIC4_KEY
        lda #$53
        sta VIC4_KEY
        lda #$80
        trb VIC4_HOTREG                 ; hot registers off: the layout must stick
        lda VIC_CTRL1                   ; display off while we rebuild (bit 7: see notes)
        and #%01101111
        ora #(>IRQ_LINE) << 7
        sta VIC_CTRL1
        lda VIC4_CTRL                   ; CHR16 + FCLRHI (keep VFAST)
        and #%01000000
        ora #%00000101
        sta VIC4_CTRL
        lda VIC3_CTRL                   ; H640, V400 for 50 rows, no ATTR (keep 40 MHz)
        and #%01010111
        ora #F640_ROWS == 50 ? %10001000 : %10000000
        sta VIC3_CTRL
        lda #F640_CELLS_X * 2
        sta VIC4_LINESTEP
        lda #0
        sta VIC4_LINESTEP+1
        lda #F640_CELLS_X
        sta VIC4_CHRCOUNT
        lda #F640_ROWS
        sta VIC4_DISPROWS
        lda #0
        sta VIC4_COLPTR
        sta VIC4_COLPTR+1
        sta $d015                       ; no hardware sprites
        lda #$50
        sta VIC4_TEXTXPOS
        sta VIC4_SDBDRWD
        ; the screen RAMs
        lda #<F640_SCR0
        sta ptr0
        lda #>F640_SCR0
        sta ptr0+1
        lda #`F640_SCR0
        sta ptr0+2
        lda #0
        sta ptr0+3
        lda #<(F640_BUF0 / 64)
        sta tmp4
        lda #>(F640_BUF0 / 64)
        sta tmp4+1
        jsr l_f640_screen
        .if F640_BUF1 + F640_SIZE <= $60000     ; (buffer 1 in chip RAM: a screen RAM of its own)
        lda #<F640_SCR1
        sta ptr0
        lda #>F640_SCR1
        sta ptr0+1
        lda #`F640_SCR1
        sta ptr0+2
        lda #0
        sta ptr0+3
        lda #<(F640_BUF1 / 64)
        sta tmp4
        lda #>(F640_BUF1 / 64)
        sta tmp4+1
        jsr l_f640_screen
        .endif
        ; colour RAM: 2 bytes per cell. 256 colours: 0, 0. NCM: $08, bank << 4 | 15
        lda #<(F640_CELLS_X * F640_ROWS * 2)
        sta tmp5
        lda #>(F640_CELLS_X * F640_ROWS * 2)
        sta tmp5+1
        lda #0
        sta tmp4
        sta tmp4+1
        lda #F640_NCM ? $08 : 0
        ldx #$ff
        ldy #$08
        jsr dma_fill
        .if F640_NCM
        lda #1                          ; the odd bytes, one at a time
        sta ptr0
        lda #0
        sta ptr0+1
        lda #$f8
        sta ptr0+2
        lda #$0f
        sta ptr0+3
        lda #<(F640_CELLS_X * F640_ROWS)
        sta tmp6
        lda #>(F640_CELLS_X * F640_ROWS)
        sta tmp6+1
        ldz #0
-       lda #(F640_NCM_BANK << 4) | 15
        sta [ptr0],z
        clc
        lda ptr0
        adc #2
        sta ptr0
        bcc +
        inc ptr0+1
+       lda tmp6
        bne +
        dec tmp6+1
+       dec tmp6
        lda tmp6
        ora tmp6+1
        bne -
        .endif
        lda #0
        sta BORDERCOL
        sta BACKCOL
        jsr f640_show
        lda VIC_CTRL1                   ; display on
        and #%01111111
        ora #%00010000
        ora #(>IRQ_LINE) << 7
        sta VIC_CTRL1
        rts

; F640_CELLS_X x F640_ROWS words: tmp4, tmp4 + 1, ... at the 28-bit address in ptr0 (it
; stays inside its bank)
l_f640_screen:
        lda #F640_ROWS
        sta tmp0
l_f640_srow:
        ldx #F640_CELLS_X
-       ldz #0
        lda tmp4
        sta [ptr0],z
        inz
        lda tmp4+1
        sta [ptr0],z
        inw tmp4
        clc
        lda ptr0
        adc #2
        sta ptr0
        bcc +
        inc ptr0+1
+       dex
        bne -
        dec tmp0
        bne l_f640_srow
        ldz #0
        rts

f640_show:
        tax
        lda l_f640_scr_lo,x
        sta VIC4_SCRNPTR
        lda l_f640_scr_hi,x
        sta VIC4_SCRNPTR+1
        lda l_f640_scr_bk,x
        sta VIC4_SCRNPTR+2
        lda #0
        sta VIC4_SCRNPTR+3
        rts
l_f640_scr_lo:  .byte <F640_SCR0, <F640_SCR1
l_f640_scr_hi:  .byte >F640_SCR0, >F640_SCR1
l_f640_scr_bk:  .byte `F640_SCR0, `F640_SCR1

; fill a whole buffer: F640_CHUNKS DMA fills of 64,000 bytes (NCM: the colour in both
; nibbles)
f640_clear:
        tax
        lda l_f640_bank,x
        sta tmp6
        lda l_f640_mb,x
        sta tmp7
        lda f640_fill
        .if F640_NCM
        and #$0f
        sta tmp3
        asl
        asl
        asl
        asl
        ora tmp3
        .endif
        sta tmp3
        ldx #0
-       phx
        lda l_f640_ck_lo,x
        sta tmp4
        lda l_f640_ck_hi,x
        sta tmp4+1
        lda #<64000
        sta tmp5
        lda #>64000
        sta tmp5+1
        lda l_f640_ck_bk,x
        clc
        adc tmp6
        and #$0f                        ; (the DMA's bank byte: bits 16-19)
        tay
        lda tmp3
        ldx tmp7
        jsr dma_fill
        plx
        inx
        cpx #F640_CHUNKS
        bne -
        rts
; chunk k starts at buffer + k * 64000: its low 16 bits and its bank above the buffer's
l_f640_ck_lo:   .byte <(range(F640_CHUNKS) * 64000)
l_f640_ck_hi:   .byte >(range(F640_CHUNKS) * 64000)
l_f640_ck_bk:   .byte (range(F640_CHUNKS) * 64000) >> 16
; each buffer's bits 16-23 (f640_row), bits 20-27 (the DMA's megabyte), 24-31
l_f640_bank:    .byte `F640_BUF0, `F640_BUF1
l_f640_mb:      .byte F640_BUF0 >> 20, F640_BUF1 >> 20
l_f640_hi:      .byte F640_BUF0 >> 24, F640_BUF1 >> 24

; buffer 1 -> buffer 0 (F640_CHUNKS DMA copies of 64,000 bytes)
f640_copy10:
        .for l_h = 0, l_h < F640_CHUNKS, l_h += 1
        lda #<(F640_BUF1 + l_h * 64000)
        sta ptr1
        lda #>(F640_BUF1 + l_h * 64000)
        sta ptr1+1
        lda #((F640_BUF1 + l_h * 64000) >> 16) & $ff
        sta ptr1+2
        lda #(F640_BUF1 + l_h * 64000) >> 24
        sta ptr1+3
        lda #<(F640_BUF0 + l_h * 64000)
        sta ptr2
        lda #>(F640_BUF0 + l_h * 64000)
        sta ptr2+1
        lda #((F640_BUF0 + l_h * 64000) >> 16) & $ff
        sta ptr2+2
        lda #(F640_BUF0 + l_h * 64000) >> 24
        sta ptr2+3
        lda #<64000
        sta tmp5
        lda #>64000
        sta tmp5+1
        jsr dma_copy_far
        .next
        rts

f640_row:
        ldx f640_buf
        lda #0
        sta f640_x
        sta f640_ptr
        sta f640_ptr+1
        lda l_f640_hi,x
        sta f640_ptr+3
        lda l_f640_bank,x
        sta f640_ptr+2
        ; + (y >> 3) * F640_ROWBYTES (y: 9 bits)
        lda f640_y+1
        lsr
        lda f640_y
        ror
        lsr
        lsr
        tax
        lda l_f640_rowlo,x
        clc
        adc f640_ptr+1
        sta f640_ptr+1
        lda l_f640_rowhi,x
        adc f640_ptr+2
        sta f640_ptr+2
        ; + (y & 7) * 8
        lda f640_y
        and #7
        asl
        asl
        asl
        sta f640_ptr
        rts
; (y >> 3) * F640_ROWBYTES, as the middle and high bytes
l_f640_rowlo:   .byte <((range(F640_ROWS) * F640_ROWBYTES) >> 8)
l_f640_rowhi:   .byte >((range(F640_ROWS) * F640_ROWBYTES) >> 8)

f640_palette:
        ldy #0
-       lda (f640_pal_r),y
        jsr l_f640_swap
        sta $d100,y
        lda (f640_pal_g),y
        jsr l_f640_swap
        sta $d200,y
        lda (f640_pal_b),y
        jsr l_f640_swap
        sta $d300,y
        iny
        bne -
        rts
l_f640_swap:                            ; nibble swap (the VIC-IV's palette format)
        asl
        adc #$80
        rol
        asl
        adc #$80
        rol
        rts

; variables (base page pointers are in lib/core/zp.asm style: give f640_ptr / f640_pal_* to
; the project's base page)
f640_buf:       .byte 0
f640_y:         .word 0
f640_x:         .byte 0
f640_fill:      .byte 0
