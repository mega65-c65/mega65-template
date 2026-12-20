;=======================================================================================
; lib/video/v400.asm - 640x400 screens (H640 + V400): 80 x 50 cells of 8x8 pixels.
; Needs lib/core/dma.asm. For an 80x50 text console use lib/video/text.asm with text_rows = 50.
;
; Three modes. Each sets the VIC-IV, builds its screen RAM at V4_SCR (8000 bytes: 16-bit
; character numbers, 4000 cells) and its colour RAM (8000 bytes from $FF80000).
;
;   v4_chars_init   Characters: 80 x 50 cells, each showing any full-colour (256-colour,
;                   64-byte) character. Every cell starts as character V4_BLANK. For
;                   tiles: copy a tile's characters (tset_copy) where the VIC can see
;                   them (chip RAM, address / 64 = character number) and put their
;                   numbers in the cells.
;     v4_char_put   X = column 0-79, Y = row 0-49, tmp4 = character number (word)
;     v4_chars_fill tmp4 = character number: every cell
;
;   v4_fb_init      Framebuffer: every pixel its own byte, 256 colours, cells laid out
;                   row by row like lib/video/fcm640.asm:
;                     V4_FB + (y >> 3) * 5120 + (x >> 3) * 64 + (y & 7) * 8 + (x & 7)
;                   256,000 bytes. The default V4_FB = $20000 (to $5E7FF) is the C65
;                   ROM area: call rom_unprotect first, after the takeover, and don't
;                   call the KERNAL afterwards (no kfile / kstream / BASIC). One buffer:
;                   the VIC can't show attic, and two don't fit in chip RAM.
;     v4_fb_clear   A = colour: the whole framebuffer (DMA)
;     v4_plot       v4_x (word, 0-639), v4_y (word, 0-399), A = colour
;   Pixel value $FF shows the cell's colour-RAM colour, not palette entry 255.
;
;   v4_ncm_init     16 colours per cell (NCM): 40 x 50 cells of 16 x 8 pixels, 4 bits a
;                   pixel (low nibble = left pixel), cells row by row:
;                     V4_NCM + (y >> 3) * 2560 + (x >> 4) * 64 + (y & 7) * 8 + (x & 15) / 2
;                   128,000 bytes, default $40000-$5F3FF. A pixel value v shows palette
;                   entry bank * 16 + v, the bank set per cell in colour RAM:
;                   v4_ncm_init sets every cell to v4_ncm_bank.
;     v4_ncm_clear  A = colour 0-15: every pixel
;     v4_ncm_plot   v4_x (word, 0-639), v4_y (word, 0-399), A = colour 0-15
;     v4_ncm_cellbank  X = cell column 0-39, Y = row 0-49, A = palette bank 0-15
;
; The palette is the caller's (lib/video/fcm640.asm f640_palette, tset_palette, ...).
; v4_x / v4_y are plain variables; the plot routines change ptr0 and tmp0-tmp3.
;=======================================================================================

        .weak
V4_SCR          = $12000                ; 8000-byte screen RAM (bank 1 leaves bank 0 free)
V4_FB           = $20000                ; framebuffer, 256,000 bytes (chip RAM to be seen)
V4_NCM          = $40000                ; NCM pixels, 128,000 bytes
V4_BLANK        = 0                     ; v4_chars_init's character in every cell
        .endweak
        .cerror (V4_FB & 63) != 0 || (V4_NCM & 63) != 0, "v400 buffers must be 64-byte aligned"

V4_CELLS        = 80 * 50
V4_FB_ROWBYTES  = 80 * 64               ; one row of 8x8 cells
V4_NCM_ROWBYTES = 40 * 64               ; one row of 16x8 cells

v4_x:           .word 0
v4_y:           .word 0
v4_ncm_bank:    .byte 0
l_v4_cols:      .byte 0                 ; screen RAM entries a row (80, or 40 for NCM)

;---------------------------------------------------------------------------------------
; mode set-up: A = screen RAM entries a row (80 or 40)
l_v4_mode:
        sta l_v4_cols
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
        lda VIC3_CTRL                   ; H640 + V400, no ATTR (keep 40 MHz)
        and #%01010111
        ora #%10001000
        sta VIC3_CTRL
        lda l_v4_cols                   ; 2 bytes an entry
        asl
        sta VIC4_LINESTEP
        lda #0
        sta VIC4_LINESTEP+1
        lda l_v4_cols
        sta VIC4_CHRCOUNT
        lda #50
        sta VIC4_DISPROWS
        lda #0
        sta VIC4_COLPTR
        sta VIC4_COLPTR+1
        sta $d015                       ; no hardware sprites
        lda #$50
        sta VIC4_TEXTXPOS
        sta VIC4_SDBDRWD
        lda #<V4_SCR
        sta VIC4_SCRNPTR
        lda #>V4_SCR
        sta VIC4_SCRNPTR+1
        lda #`V4_SCR
        sta VIC4_SCRNPTR+2
        lda #0
        sta VIC4_SCRNPTR+3
        sta BORDERCOL
        sta BACKCOL
        rts

l_v4_display_on:
        lda VIC_CTRL1
        and #%01111111
        ora #%00010000
        ora #(>IRQ_LINE) << 7
        sta VIC_CTRL1
        rts

; colour RAM: tmp5 bytes from $FF80000 = A (DMA fill)
l_v4_cram:
        pha
        lda #0
        sta tmp4
        sta tmp4+1
        pla
        ldx #$ff
        ldy #$08
        jmp dma_fill

; screen RAM: l_v4_cols x 50 words counting up from tmp4 (a character number each)
l_v4_sequential:
        jsr l_v4_scr_ptr
        lda #50
        sta tmp0
l_v4_seq_row:
        ldx l_v4_cols
-       ldz #0
        lda tmp4
        sta [ptr0],z
        inz
        lda tmp4+1
        sta [ptr0],z
        inw tmp4
        jsr l_v4_next2
        dex
        bne -
        dec tmp0
        bne l_v4_seq_row
        ldz #0
        rts

l_v4_scr_ptr:
        lda #<V4_SCR
        sta ptr0
        lda #>V4_SCR
        sta ptr0+1
        lda #`V4_SCR
        sta ptr0+2
        lda #0
        sta ptr0+3
        rts

l_v4_next2:
        clc
        lda ptr0
        adc #2
        sta ptr0
        bcc +
        inc ptr0+1
        bne +
        inc ptr0+2
+       rts

;---------------------------------------------------------------------------------------
; characters
v4_chars_init:
        lda #80
        jsr l_v4_mode
        lda #<V4_BLANK
        sta tmp4
        lda #>V4_BLANK
        sta tmp4+1
        jsr v4_chars_fill
        lda #<(V4_CELLS * 2)
        sta tmp5
        lda #>(V4_CELLS * 2)
        sta tmp5+1
        lda #0
        jsr l_v4_cram
        jmp l_v4_display_on

v4_chars_fill:
        jsr l_v4_scr_ptr
        lda #<V4_CELLS
        sta tmp6
        lda #>V4_CELLS
        sta tmp6+1
-       ldz #0
        lda tmp4
        sta [ptr0],z
        inz
        lda tmp4+1
        sta [ptr0],z
        jsr l_v4_next2
        lda tmp6
        bne +
        dec tmp6+1
+       dec tmp6
        lda tmp6
        ora tmp6+1
        bne -
        ldz #0
        rts

v4_char_put:
        stx tmp0
        sty MULTINA                     ; (row * 80 + column) * 2
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        lda #80
        sta MULTINB
        clc
        lda MULTOUT
        adc tmp0
        sta tmp1
        lda MULTOUT+1
        adc #0
        sta tmp2
        asl tmp1
        rol tmp2
        jsr l_v4_scr_ptr
        clc
        lda ptr0
        adc tmp1
        sta ptr0
        lda ptr0+1
        adc tmp2
        sta ptr0+1
        lda ptr0+2
        adc #0
        sta ptr0+2
        ldz #0
        lda tmp4
        sta [ptr0],z
        inz
        lda tmp4+1
        sta [ptr0],z
        ldz #0
        rts

;---------------------------------------------------------------------------------------
; 256-colour framebuffer
v4_fb_init:
        lda #80
        jsr l_v4_mode
        lda #<(V4_FB / 64)
        sta tmp4
        lda #>(V4_FB / 64)
        sta tmp4+1
        jsr l_v4_sequential
        lda #<(V4_CELLS * 2)
        sta tmp5
        lda #>(V4_CELLS * 2)
        sta tmp5+1
        lda #0
        jsr l_v4_cram
        jmp l_v4_display_on
        .cerror V4_FB / 64 + V4_CELLS > $10000, "V4_FB: its character numbers must fit 16 bits"

; fill len bytes at the 28-bit address with tmp3, as dma_fill jobs that each stay
; inside one 64 KB bank (len up to 65535)
L_V4_FILL .macro addr, len
        .if ((\addr) & $ffff) + (\len) > $10000
        #L_V4_FILL1 \addr, $10000 - ((\addr) & $ffff)
        #L_V4_FILL1 ((\addr) | $ffff) + 1, ((\addr) & $ffff) + (\len) - $10000
        .else
        #L_V4_FILL1 \addr, \len
        .endif
.endmacro
L_V4_FILL1 .macro addr, len
        lda #<(\addr)
        sta tmp4
        lda #>(\addr)
        sta tmp4+1
        lda #<(\len)
        sta tmp5
        lda #>(\len)
        sta tmp5+1
        lda tmp3
        ldx #(\addr) >> 20
        ldy #((\addr) >> 16) & $0f      ; (not `(addr) & $0f: ` takes the whole expression)
        jsr dma_fill
.endmacro

; A = colour: 256,000 bytes as 64,000-byte fills, split at banks
v4_fb_clear:
        sta tmp3
        .for l_p = 0, l_p < 4, l_p += 1
        #L_V4_FILL V4_FB + l_p * 64000, 64000
        .next
        rts

v4_plot:
        sta tmp3
        lda v4_y                        ; (y & 7) * 8
        and #7
        asl
        asl
        asl
        sta tmp0
        lda v4_x                        ; | (x & 7)
        and #7
        ora tmp0
        sta tmp0
        lda v4_x+1                      ; (x >> 3) * 64
        sta tmp1
        lda v4_x
        lsr tmp1
        ror
        lsr tmp1
        ror
        lsr tmp1
        ror
        sta tmp1                        ; x >> 3 (0-79)
        lsr
        lsr
        sta tmp2                        ; high byte of (x >> 3) * 64
        lda tmp1
        asl
        asl
        asl
        asl
        asl
        asl
        ora tmp0
        sta tmp0                        ; low byte
        jsr l_v4_rowcell                ; X = y >> 3
        clc
        lda l_v4_fb0,x
        adc tmp0
        sta ptr0
        lda l_v4_fb1,x
        adc tmp2
        sta ptr0+1
        lda l_v4_fb2,x
        adc #0
        sta ptr0+2
        lda l_v4_fb3,x
        adc #0
        sta ptr0+3
        ldz #0
        lda tmp3
        sta [ptr0],z
        rts

; X = v4_y >> 3 (0-49)
l_v4_rowcell:
        lda v4_y+1
        sta tmp1
        lda v4_y
        lsr tmp1
        ror
        lsr tmp1
        ror
        lsr tmp1
        ror
        tax
        rts

l_v4_fb0:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte <(V4_FB + l_r * V4_FB_ROWBYTES)
        .next
l_v4_fb1:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte >(V4_FB + l_r * V4_FB_ROWBYTES)
        .next
l_v4_fb2:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte `(V4_FB + l_r * V4_FB_ROWBYTES)
        .next
l_v4_fb3:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte (V4_FB + l_r * V4_FB_ROWBYTES) >> 24
        .next

;---------------------------------------------------------------------------------------
; NCM: 16 colours per cell
v4_ncm_init:
        lda #40
        jsr l_v4_mode
        lda #<(V4_NCM / 64)
        sta tmp4
        lda #>(V4_NCM / 64)
        sta tmp4+1
        jsr l_v4_sequential
        ; colour RAM: byte 0 = $08 (NCM), byte 1 = bank << 4 | $0F, for every cell
        lda #<(40 * 50 * 2)
        sta tmp5
        lda #>(40 * 50 * 2)
        sta tmp5+1
        lda #$08
        jsr l_v4_cram
        lda #$f8                        ; then the odd bytes, one at a time
        sta ptr0+2
        lda #$0f
        sta ptr0+3
        lda #1
        sta ptr0
        lda #0
        sta ptr0+1
        lda v4_ncm_bank
        asl
        asl
        asl
        asl
        ora #$0f
        sta tmp0
        lda #<(40 * 50)
        sta tmp6
        lda #>(40 * 50)
        sta tmp6+1
-       ldz #0
        lda tmp0
        sta [ptr0],z
        jsr l_v4_next2
        lda tmp6
        bne +
        dec tmp6+1
+       dec tmp6
        lda tmp6
        ora tmp6+1
        bne -
        ldz #0
        jmp l_v4_display_on
        .cerror V4_NCM / 64 + 40 * 50 > $10000, "V4_NCM: its character numbers must fit 16 bits"

; A = colour 0-15: 2 fills of 64,000 bytes
v4_ncm_clear:
        and #$0f
        sta tmp3
        asl
        asl
        asl
        asl
        ora tmp3
        sta tmp3
        .for l_p = 0, l_p < 2, l_p += 1
        #L_V4_FILL V4_NCM + l_p * 64000, 64000
        .next
        rts

v4_ncm_plot:
        and #$0f
        sta tmp3
        lda v4_y                        ; (y & 7) * 8
        and #7
        asl
        asl
        asl
        sta tmp0
        lda v4_x                        ; | (x & 15) / 2
        and #$0e
        lsr
        ora tmp0
        sta tmp0
        lda v4_x+1                      ; (x >> 4) * 64
        sta tmp1
        lda v4_x
        lsr tmp1
        ror
        lsr tmp1
        ror
        lsr tmp1
        ror
        lsr tmp1
        ror
        sta tmp1                        ; x >> 4 (0-39)
        lsr
        lsr
        sta tmp2
        lda tmp1
        asl
        asl
        asl
        asl
        asl
        asl
        ora tmp0
        sta tmp0
        jsr l_v4_rowcell
        clc
        lda l_v4_nc0,x
        adc tmp0
        sta ptr0
        lda l_v4_nc1,x
        adc tmp2
        sta ptr0+1
        lda l_v4_nc2,x
        adc #0
        sta ptr0+2
        lda l_v4_nc3,x
        adc #0
        sta ptr0+3
        ldz #0
        lda v4_x                        ; even x: low nibble, odd: high nibble
        lsr
        bcs l_v4_np_hi
        lda [ptr0],z
        and #$f0
        ora tmp3
        sta [ptr0],z
        rts
l_v4_np_hi:
        lda tmp3
        asl
        asl
        asl
        asl
        sta tmp3
        lda [ptr0],z
        and #$0f
        ora tmp3
        sta [ptr0],z
        rts

v4_ncm_cellbank:
        asl
        asl
        asl
        asl
        ora #$0f
        sta tmp3
        stx tmp0
        sty MULTINA                     ; (row * 40 + column) * 2 + 1
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        lda #40
        sta MULTINB
        clc
        lda MULTOUT
        adc tmp0
        sta ptr0
        lda MULTOUT+1
        adc #0
        sta ptr0+1
        asl ptr0
        rol ptr0+1
        inc ptr0                        ; (even: no carry)
        lda #$f8
        sta ptr0+2
        lda #$0f
        sta ptr0+3
        ldz #0
        lda tmp3
        sta [ptr0],z
        rts

l_v4_nc0:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte <(V4_NCM + l_r * V4_NCM_ROWBYTES)
        .next
l_v4_nc1:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte >(V4_NCM + l_r * V4_NCM_ROWBYTES)
        .next
l_v4_nc2:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte `(V4_NCM + l_r * V4_NCM_ROWBYTES)
        .next
l_v4_nc3:
        .for l_r = 0, l_r < 50, l_r += 1
        .byte (V4_NCM + l_r * V4_NCM_ROWBYTES) >> 24
        .next
