;=======================================================================================
; lib/draw/draw640.asm - drawing into a lib/video/fcm640.asm framebuffer (640x200 or 640x400, 256
; colours or 16 (F640_NCM), cells laid out row by row). Everything is clipped to the
; rectangle d6_cx0..d6_cx1, d6_cy0..d6_cy1 (words).
;
;   d6_clip_all    clip to the whole screen (640 x F640_H)
;   d6_plot        (d6_x, d6_y) in d6_col
;   d6_hline       d6_x .. d6_x1 on row d6_y
;   d6_vline       d6_y .. d6_y1 in column d6_x
;   d6_fill        the rectangle d6_x..d6_x1, d6_y..d6_y1
;   d6_frame       its outline
;   d6_line        (d6_x, d6_y) to (d6_x1, d6_y1), signed 16-bit ends (clipped per pixel,
;                  unless both ends are inside); d6_line_in when the caller knows they are
;   d6_inside      carry set if point X (0: d6_x, d6_y; 4: d6_x1, d6_y1) is inside the clip
;   d6_text        A/X = zero-terminated ASCII at column d6_tc (0-79, 8-pixel cells), row
;                  d6_y (any pixel row), in d6_col on d6_bg ($ff = transparent)
;   d6_char        one character A there; d6_tc moves on
;   d6_bits        A = 8 pixels (bit 7 = the left one) at (d6_x, d6_y) and to its right:
;                  set bits d6_col, clear bits d6_bg ($ff = left alone). Not clipped
;   d6_copy        A = n (1-255) pixels from the 28-bit pointer ptr0 to (d6_x, d6_y) and
;                  to its right ($ff skipped when d6_transp bit 7 is set). Not clipped.
;                  16 colours: each byte's low nibble
;   d6_addr        d6_p = the byte of pixel (d6_x, d6_y) (NCM: l_d6_nb = which nibble)
;
;   d6_target      A/X = bits 16-23, 24-31 of the buffer to draw into (bank aligned, may
;                  be in attic: an off-screen buffer); d6_target_screen puts F640_BUF0 back
;
; Colours are palette entries (256 colours) or 0-15 (16: the high bits are ignored).
; Needs fcm640 (F640_BUF0 is drawn into) and a font: D6_FONT, glyphs for ASCII 32-127,
; 8 bytes each, bit 7 = the left pixel. d6_p is a 4-byte base-page pointer (default ptr1).
;=======================================================================================

        .weak
D6_FONT         = font8
d6_p            = ptr1
        .endweak

d6_x:           .word 0
d6_y:           .word 0                 ; (words: lines can start off screen)
d6_x1:          .word 0
d6_y1:          .word 0
d6_col:         .byte 1
d6_bg:          .byte 0
d6_tc:          .byte 0
d6_cx0:         .word 0
d6_cx1:         .word 639
d6_cy0:         .word 0
d6_cy1:         .word F640_H - 1
l_d6_t:         .byte 0
l_d6_n:         .word 0
l_d6_dx:        .word 0
l_d6_dy:        .word 0
l_d6_sx:        .byte 0
l_d6_sy:        .byte 0
l_d6_err:       .word 0
l_d6_e2:        .word 0
l_d6_str:       .word 0
l_d6_gl:        .word 0
l_d6_row:       .byte 0
l_d6_fast:      .byte 0
l_d6_nb:        .byte 0                 ; (NCM) the cursor's nibble: 0 low (even x), 1 high
l_d6_pt:        .byte 0
l_d6_bits:      .byte 0
l_d6_cn:        .byte 0
d6_transp:      .byte 0                 ; bit 7: d6_copy skips $ff
d6_bk:          .byte `F640_BUF0        ; the buffer drawn into: bits 16-23, 24-31
d6_hi:          .byte F640_BUF0 >> 24

d6_target_screen:
        lda #`F640_BUF0
        ldx #F640_BUF0 >> 24
d6_target:
        sta d6_bk
        stx d6_hi
        rts

d6_clip_all:
        lda #0
        sta d6_cx0
        sta d6_cx0+1
        sta d6_cy0
        sta d6_cy0+1
        lda #<639
        sta d6_cx1
        lda #>639
        sta d6_cx1+1
        lda #<(F640_H - 1)
        sta d6_cy1
        lda #>(F640_H - 1)
        sta d6_cy1+1
        rts

; carry set if (d6_x, d6_y) is inside the clip rectangle (signed compares); d6_inside:
; X = 0 for (d6_x, d6_y), 4 for (d6_x1, d6_y1)
l_d6_inside:
        ldx #0
d6_inside:
        lda d6_x,x                      ; x >= cx0
        cmp d6_cx0
        lda d6_x+1,x
        sbc d6_cx0+1
        bvc +
        eor #$80
+       bmi _no
        lda d6_cx1                      ; cx1 >= x
        cmp d6_x,x
        lda d6_cx1+1
        sbc d6_x+1,x
        bvc +
        eor #$80
+       bmi _no
        lda d6_y,x
        cmp d6_cy0
        lda d6_y+1,x
        sbc d6_cy0+1
        bvc +
        eor #$80
+       bmi _no
        lda d6_cy1
        cmp d6_y,x
        lda d6_cy1+1
        sbc d6_y+1,x
        bvc +
        eor #$80
+       bmi _no
        sec
        rts
_no:    clc
        rts

; d6_p = the byte of pixel (d6_x, d6_y) (on screen); NCM: l_d6_nb = x & 1
d6_addr:
        lda d6_y
        and #7
        asl
        asl
        asl
        sta l_d6_t
        lda d6_x
        .if F640_NCM
        and #15                         ; (y & 7) * 8 + (x & 15) / 2
        lsr
        .else
        and #7                          ; (y & 7) * 8 + (x & 7)
        .endif
        ora l_d6_t
        sta d6_p
        lda d6_x+1                      ; c = x >> 3 (NCM: >> 4), the cell
        sta l_d6_t
        lda d6_x
        .if F640_NCM
        lsr l_d6_t
        ror
        .endif
        lsr l_d6_t
        ror
        lsr l_d6_t
        ror
        lsr l_d6_t
        ror
        pha
        and #3                          ; + (c & 3) << 6
        lsr
        ror
        ror
        ora d6_p
        sta d6_p
        pla
        lsr
        lsr
        sta l_d6_t                      ; + (c >> 2) << 8
        lda d6_y+1                      ; + the cell row: (y >> 3) * F640_ROWBYTES
        lsr
        lda d6_y
        ror
        lsr
        lsr
        tax
        clc
        lda l_d6_t
        adc l_d6_rowm,x
        sta d6_p+1
        lda l_d6_rowh,x
        adc d6_bk
        sta d6_p+2
        lda d6_hi
        sta d6_p+3
        .if F640_NCM
        lda d6_x
        and #1
        sta l_d6_nb
        .endif
        rts
l_d6_rowm:      .byte <((range(F640_ROWS) * F640_ROWBYTES) >> 8)
l_d6_rowh:      .byte >((range(F640_ROWS) * F640_ROWBYTES) >> 8)

; colour A at the cursor (d6_p, and l_d6_nb in NCM); X and Y kept, Z = 0
l_d6_put:
        ldz #0
        .if F640_NCM
        and #$0f
        sta l_d6_pt
        lda l_d6_nb
        beq _lo
        lda l_d6_pt                     ; odd x: the high nibble
        asl
        asl
        asl
        asl
        sta l_d6_pt
        lda [d6_p],z
        and #$0f
        bra _or
_lo:    lda [d6_p],z
        and #$f0
_or:    ora l_d6_pt
        .endif
        sta [d6_p],z
        rts

; the cursor one pixel right: + 1 (NCM: every other pixel), or + 57 into the next cell
; (X, Y kept)
l_d6_step:
        .if F640_NCM
        lda l_d6_nb
        eor #1
        sta l_d6_nb
        bne _r                          ; (low -> high nibble: the same byte)
        .endif
        lda d6_p
        and #7
        cmp #7
        beq _cell
        inc d6_p                        ; (cells are 64-byte aligned: no carry)
        rts
_cell:  clc
        lda d6_p
        adc #57
        sta d6_p
        bcc _r
        inc d6_p+1
        bne _r
        inc d6_p+2
_r:     rts

d6_bits:
        sta l_d6_bits
        phx
        jsr d6_addr
        ldx #8
_px:    asl l_d6_bits
        bcc _bg
        lda d6_col
        bra _st
_bg:    lda d6_bg
        cmp #$ff
        beq _sk
_st:    jsr l_d6_put
_sk:    jsr l_d6_step
        dex
        bne _px
        plx
        ldz #0
        rts

d6_copy:
        sta l_d6_cn
        phy
        jsr d6_addr
        ldy #0
_px:    tya
        taz
        lda [ptr0],z
        bit d6_transp
        bpl _st
        cmp #$ff
        beq _sk
_st:    jsr l_d6_put
_sk:    jsr l_d6_step
        iny
        cpy l_d6_cn
        bne _px
        ply
        ldz #0
        rts

d6_plot:
        jsr l_d6_inside
        bcc +
        jsr d6_addr
        lda d6_col
        jsr l_d6_put
+       rts

; d6_hline and d6_vline are one-row and one-column fills (the ends and Y are kept)
d6_hline:
        lda d6_y1
        pha
        lda d6_y1+1
        pha
        lda d6_y
        sta d6_y1
        lda d6_y+1
        sta d6_y1+1
        jsr d6_fill
        pla
        sta d6_y1+1
        pla
        sta d6_y1
        rts

d6_vline:
        lda d6_x1
        pha
        lda d6_x1+1
        pha
        lda d6_x
        sta d6_x1
        lda d6_x+1
        sta d6_x1+1
        jsr d6_fill
        pla
        sta d6_x1+1
        pla
        sta d6_x1
        rts

; d6_fill: the rectangle d6_x..d6_x1, d6_y..d6_y1, clipped (the corners and Y are kept).
; By DMA, band by band (8 pixel rows: one cell row). A whole cell's rows in the band are
; contiguous: one fill. A part cell: one fill down each of its byte columns (step 8). NCM:
; a lone pixel at either end of a byte (odd x0, even x1) is read, changed and written.
L_D6W_X0        = 0                     ; l_d6w: a copy of d6_x .. d6_cy1
L_D6W_Y0        = d6_y - d6_x
L_D6W_X1        = d6_x1 - d6_x
L_D6W_Y1        = d6_y1 - d6_x
L_D6_CMASK      = F640_NCM ? 15 : 7     ; pixels in a cell - 1
d6_fill:
        phy
        ldx #d6_cy1 + 1 - d6_x
-       lda d6_x,x
        sta l_d6w,x
        dex
        bpl -
        ldx #L_D6W_X0                   ; x0 = max(x0, cx0)
        ldy #d6_cx0 - d6_x
        lda #0
        jsr l_d6_clamp
        ldx #L_D6W_Y0                   ; y0 = max(y0, cy0)
        ldy #d6_cy0 - d6_x
        lda #0
        jsr l_d6_clamp
        ldx #L_D6W_X1                   ; x1 = min(x1, cx1)
        ldy #d6_cx1 - d6_x
        lda #$80
        jsr l_d6_clamp
        ldx #L_D6W_Y1                   ; y1 = min(y1, cy1)
        ldy #d6_cy1 - d6_x
        lda #$80
        jsr l_d6_clamp
        ldx #L_D6W_X1                   ; nothing if x1 < x0 or y1 < y0
        ldy #L_D6W_X0
        jsr l_d6_lt
        bmi _r
        ldx #L_D6W_Y1
        ldy #L_D6W_Y0
        jsr l_d6_lt
        bmi _r
        lda d6_col                      ; the fill byte (NCM: the colour in both nibbles)
        .if F640_NCM
        and #$0f
        sta l_d6_t
        asl
        asl
        asl
        asl
        ora l_d6_t
        .endif
        sta l_d6f_v
        lda l_d6w+L_D6W_X0              ; the first and last cells, and the columns in them
        and #L_D6_CMASK
        sta l_d6f_xa
        lda l_d6w+L_D6W_X1
        and #L_D6_CMASK
        sta l_d6f_xb
        ldx #L_D6W_X0
        jsr l_d6_cell
        sta l_d6f_c0
        ldx #L_D6W_X1
        jsr l_d6_cell
        sta l_d6f_c1
        ldx #L_D6W_Y1                   ; the last band
        jsr l_d6_band
        sta l_d6f_b1
        ldx #L_D6W_Y0                   ; the first band, from row y0 & 7
        jsr l_d6_band
        sta l_d6f_b
        lda l_d6w+L_D6W_Y0
        and #7
        sta l_d6f_ra
_band:  ldx l_d6f_b                     ; this band: rows ra .. rb
        lda l_d6_rowm,x
        sta l_d6f_bm
        lda l_d6_rowh,x
        sta l_d6f_bh
        ldx #7
        lda l_d6f_b                     ; (y1's band: to y1 & 7)
        cmp l_d6f_b1
        bne +
        lda l_d6w+L_D6W_Y1
        and #7
        tax
+       txa
        sec
        sbc l_d6f_ra
        inc a
        sta l_d6f_n                     ; rows
        lda l_d6f_c0
        sta l_d6f_c
_cell:  ldx #0                          ; pixels pa .. pb of this cell
        lda l_d6f_c
        cmp l_d6f_c0
        bne +
        ldx l_d6f_xa
+       stx l_d6f_pa
        ldx #L_D6_CMASK
        cmp l_d6f_c1
        bne +
        ldx l_d6f_xb
+       stx l_d6f_pb
        .if F640_NCM
        lda l_d6f_pa                    ; odd first pixel: its high nibble alone
        lsr
        bcc +
        tay
        lda #1
        jsr l_d6_nibs
        inc l_d6f_pa
+       lda l_d6f_pb                    ; even last pixel: its low nibble alone
        lsr
        bcs +
        tay
        lda #0
        jsr l_d6_nibs
        dec l_d6f_pb
+       lda l_d6f_pb                    ; whole bytes left? (pb - pa can be -1 or -2)
        sec
        sbc l_d6f_pa
        bmi _nc
        lsr l_d6f_pa                    ; pixels -> byte columns
        lsr l_d6f_pb
        ldx l_d6f_pb
        .endif
        lda l_d6f_pa                    ; the whole cell: one fill of rows * 8
        bne _cols
        cpx #7
        bne _cols
        lda l_d6f_n
        asl
        asl
        asl
        ldx #1
        ldy #0
        jsr l_d6_dma
        bra _nc
_cols:  lda l_d6f_n                     ; else down each byte column
        ldx #8
        ldy l_d6f_pa
        jsr l_d6_dma
        lda l_d6f_pa
        inc l_d6f_pa
        cmp l_d6f_pb
        bcc _cols
_nc:    lda l_d6f_c
        inc l_d6f_c
        cmp l_d6f_c1
        bcc _cell
        lda l_d6f_b                     ; the next band, if y1 is past this one
        cmp l_d6f_b1
        bcs _r
        inc l_d6f_b
        lda #0
        sta l_d6f_ra
        jmp _band
_r:     ply
        rts

; N set if the word l_d6w + X < l_d6w + Y (signed)
l_d6_lt:
        lda l_d6w,x
        cmp l_d6w,y
        lda l_d6w+1,x
        sbc l_d6w+1,y
        bvc +
        eor #$80
+       rts

; A = 0: raise the word l_d6w + X to l_d6w + Y; A = $80: lower it to it
l_d6_clamp:
        sta l_d6_t
        jsr l_d6_lt
        eor l_d6_t
        bpl +
        lda l_d6w,y
        sta l_d6w,x
        lda l_d6w+1,y
        sta l_d6w+1,x
+       rts

; A = the word l_d6w + X (0-639) >> 3 (NCM: >> 4): its cell
l_d6_cell:
        lda l_d6w+1,x
        asl
        asl
        asl
        asl
        .if !F640_NCM
        asl
        .endif
        sta l_d6_t
        lda l_d6w,x
        lsr
        lsr
        lsr
        .if F640_NCM
        lsr
        .endif
        ora l_d6_t
        rts

; A = the word l_d6w + X (0-511) >> 3: its band (cell row)
l_d6_band:
        lda l_d6w+1,x
        lsr
        lda l_d6w,x
        ror
        lsr
        lsr
        rts

; d6_p = the byte at column Y of row ra of cell c in this band (28 bits)
l_d6_cadr:
        lda l_d6f_ra                    ; (c & 3) << 6 | ra << 3 | column
        asl
        asl
        asl
        sta l_d6_t
        tya
        ora l_d6_t
        sta l_d6_t
        lda l_d6f_c
        and #3
        lsr
        ror
        ror
        ora l_d6_t
        sta d6_p
        lda l_d6f_c                     ; + (c >> 2) << 8 + the band
        lsr
        lsr
        clc
        adc l_d6f_bm
        sta d6_p+1
        lda l_d6f_bh
        adc d6_bk
        sta d6_p+2
        lda d6_hi
        sta d6_p+3
        rts

; fill A bytes with l_d6f_v, destination step X, from column Y of row ra of cell c in this
; band
l_d6_dma:
        sta l_d6_fj_n
        stx l_d6_fj_st
        jsr l_d6_cadr
        lda d6_p
        sta l_d6_fj_d
        lda d6_p+1
        sta l_d6_fj_d+1
        lda d6_p+2
        and #$0f
        sta l_d6_fj_b
        lda d6_p+2                      ; the megabyte: bits 20-23, then 24-27 above them
        lsr
        lsr
        lsr
        lsr
        sta l_d6_fj_mb
        lda d6_p+3
        asl
        asl
        asl
        asl
        ora l_d6_fj_mb
        sta l_d6_fj_mb
        lda l_d6f_v
        sta l_d6_fj_v
        lda #>l_d6_fj
        sta DMA_ADDRMSB
        lda #<l_d6_fj
        sta DMA_ADDRLSB_ETRIG
        rts

        .if F640_NCM
; (NCM) one nibble (A = 0 low, 1 high) of byte column Y, down the band's l_d6f_n rows of
; cell c, set to d6_col
l_d6_nibs:
        sta l_d6_nb
        jsr l_d6_cadr
        ldx l_d6f_n
-       lda d6_col
        jsr l_d6_put                    ; (Z = 0: d6_p moves instead)
        clc
        lda d6_p
        adc #8
        sta d6_p
        dex
        bne -
        rts
        .endif

l_d6_fj:        .byte DMAOPT_F018B, DMAOPT_DST_MB
l_d6_fj_mb:     .byte 0
                .byte DMAOPT_DST_STEP_INT
l_d6_fj_st:     .byte 1
                .byte DMAOPT_END, DMACMD_FILL
l_d6_fj_n:      .word 0
l_d6_fj_v:      .byte 0, 0, 0           ; (a fill's value is the source's low byte)
l_d6_fj_d:      .word 0
l_d6_fj_b:      .byte 0
                .byte 0
                .word 0
l_d6w:          .fill d6_cy1 + 2 - d6_x
l_d6f_c0:       .byte 0
l_d6f_c1:       .byte 0
l_d6f_xa:       .byte 0
l_d6f_xb:       .byte 0
l_d6f_b:        .byte 0
l_d6f_b1:       .byte 0
l_d6f_ra:       .byte 0
l_d6f_pa:       .byte 0
l_d6f_pb:       .byte 0
l_d6f_c:        .byte 0
l_d6f_n:        .byte 0
l_d6f_bm:       .byte 0
l_d6f_bh:       .byte 0
l_d6f_v:        .byte 0

d6_frame:
        lda d6_y                        ; save the corners
        pha
        lda d6_x
        pha
        lda d6_x+1
        pha
        lda d6_x1
        pha
        lda d6_x1+1
        pha
        jsr d6_hline                    ; top
        pla
        sta d6_x1+1
        pla
        sta d6_x1
        pla
        sta d6_x+1
        pla
        sta d6_x
        pla
        sta d6_y
        jsr d6_vline                    ; left
        lda d6_x
        pha
        lda d6_x+1
        pha
        lda d6_x1                       ; right
        sta d6_x
        lda d6_x1+1
        sta d6_x+1
        jsr d6_vline
        pla
        sta d6_x+1
        pla
        sta d6_x
        lda d6_y
        pha
        lda d6_y+1
        pha
        lda d6_y1                       ; bottom
        sta d6_y
        lda d6_y1+1
        sta d6_y+1
        jsr d6_hline
        pla
        sta d6_y+1
        pla
        sta d6_y
        rts

; Bresenham, every pixel clipped. When both ends are inside the clip (so every pixel is),
; the pixels' address steps along with them instead (l_d6_fast; 256 colours only).
d6_line:
        .if F640_NCM
d6_line_in:
        .endif
        lda #0
        sta l_d6_fast
        .if !F640_NCM
        jsr l_d6_inside                 ; both ends inside?
        bcc l_d6_slow
        ldx #d6_x1 - d6_x
        jsr d6_inside
        bcc l_d6_slow
d6_line_in:                             ; (the caller knows both ends are inside)
        lda #$80
        sta l_d6_fast
        jsr d6_addr
        ldz #0
        .endif
l_d6_slow:
        sec                             ; dx = |x1 - x|, sx
        lda d6_x1
        sbc d6_x
        sta l_d6_dx
        lda d6_x1+1
        sbc d6_x+1
        sta l_d6_dx+1
        lda #1
        sta l_d6_sx
        bit l_d6_dx+1
        bpl +
        lda #$ff
        sta l_d6_sx
        sec
        lda #0
        sbc l_d6_dx
        sta l_d6_dx
        lda #0
        sbc l_d6_dx+1
        sta l_d6_dx+1
+       sec                             ; dy = -|y1 - y|, sy
        lda d6_y1
        sbc d6_y
        sta l_d6_dy
        lda d6_y1+1
        sbc d6_y+1
        sta l_d6_dy+1
        lda #1
        sta l_d6_sy
        bit l_d6_dy+1
        bmi +
        sec                             ; (dy = -dy when positive)
        lda #0
        sbc l_d6_dy
        sta l_d6_dy
        lda #0
        sbc l_d6_dy+1
        sta l_d6_dy+1
        bra ++
+       lda #$ff
        sta l_d6_sy
+       clc                             ; err = dx + dy
        lda l_d6_dx
        adc l_d6_dy
        sta l_d6_err
        lda l_d6_dx+1
        adc l_d6_dy+1
        sta l_d6_err+1
_l:
        bit l_d6_fast
        bpl _plot
        lda d6_col
        sta [d6_p],z
        bra _end
_plot:  jsr d6_plot
_end:   lda d6_x
        cmp d6_x1
        bne +
        lda d6_x+1
        cmp d6_x1+1
        bne +
        lda d6_y
        cmp d6_y1
        bne +
        lda d6_y+1
        cmp d6_y1+1
        bne +
        rts
+       lda l_d6_err                    ; e2 = 2 err
        asl
        sta l_d6_e2
        lda l_d6_err+1
        rol
        sta l_d6_e2+1
        ; e2 >= dy: err += dy, x += sx
        lda l_d6_e2
        cmp l_d6_dy
        lda l_d6_e2+1
        sbc l_d6_dy+1
        bvc +
        eor #$80
+       bmi _ny
        clc
        lda l_d6_err
        adc l_d6_dy
        sta l_d6_err
        lda l_d6_err+1
        adc l_d6_dy+1
        sta l_d6_err+1
        lda l_d6_sx
        jsr l_d6_addx
_ny:    ; e2 <= dx: err += dx, y += sy
        lda l_d6_dx
        cmp l_d6_e2
        lda l_d6_dx+1
        sbc l_d6_e2+1
        bvc +
        eor #$80
+       bmi _l
        clc
        lda l_d6_err
        adc l_d6_dx
        sta l_d6_err
        lda l_d6_err+1
        adc l_d6_dx+1
        sta l_d6_err+1
        lda l_d6_sy
        bmi _up
        inc d6_y                        ; down: + 8, or + a cell row - 56 into the next
        bne +
        inc d6_y+1
+       lda d6_y
        and #7
        beq +
        lda #8
        ldx #0
        bra _dy
+       lda #<(F640_ROWBYTES - 56)
        ldx #>(F640_ROWBYTES - 56)
        bra _dy
_up:    lda d6_y                        ; up: - 8, or - (a cell row - 56)
        bne +
        dec d6_y+1
+       dec d6_y
        lda d6_y
        and #7
        cmp #7
        beq +
        lda #<-8
        ldx #>-8
        bra _dy
+       lda #<-(F640_ROWBYTES - 56)
        ldx #>-(F640_ROWBYTES - 56)
_dy:    jsr l_d6_padd
        jmp _l
; x += A (1 or -1): + 1, or + 64 - 7 into the next cell
l_d6_addx:
        cmp #1
        bne _left
        inc d6_x
        bne +
        inc d6_x+1
+       lda d6_x
        and #7
        beq +
        lda #1
        ldx #0
        bra l_d6_padd
+       lda #57
        ldx #0
        bra l_d6_padd
_left:  lda d6_x
        bne +
        dec d6_x+1
+       dec d6_x
        lda d6_x
        and #7
        cmp #7
        beq +
        lda #<-1
        ldx #>-1
        bra l_d6_padd
+       lda #<-57
        ldx #>-57
; d6_p (24 bits) += X:A (signed)
l_d6_padd:
        clc
        adc d6_p
        sta d6_p
        txa
        adc d6_p+1
        sta d6_p+1
        txa
        and #$80
        beq +
        lda #$ff
+       adc d6_p+2
        sta d6_p+2
        rts

; text: 8-pixel columns, any row
d6_text:
        sta l_d6_str
        stx l_d6_str+1
_c:     lda l_d6_str
        sta txt_ptr
        lda l_d6_str+1
        sta txt_ptr+1
        ldy #0
        lda (txt_ptr),y
        beq +
        jsr d6_char
        inc l_d6_str
        bne _c
        inc l_d6_str+1
        bra _c
+       rts

d6_char:
        sec                             ; the glyph: D6_FONT + (A - 32) * 8
        sbc #32
        bcs +
        lda #0
+       cmp #96
        bcc +
        lda #0
+       sta l_d6_gl
        lda #0
        sta l_d6_gl+1
        asl l_d6_gl
        rol l_d6_gl+1
        asl l_d6_gl
        rol l_d6_gl+1
        asl l_d6_gl
        rol l_d6_gl+1
        clc
        lda l_d6_gl
        adc #<D6_FONT
        sta l_d6_gl
        lda l_d6_gl+1
        adc #>D6_FONT
        sta l_d6_gl+1
        lda d6_tc                       ; on screen at all?
        cmp #80
        bcs _done
        lda d6_y
        pha
        lda d6_y+1
        pha
        lda d6_tc                       ; x = column * 8
        asl
        asl
        asl
        sta d6_x
        lda d6_tc
        lsr
        lsr
        lsr
        lsr
        lsr
        sta d6_x+1
        lda #0
        sta l_d6_row
_r:
        jsr l_d6_inside                 ; a whole glyph row inside the clip?
        bcc _clipped
        lda d6_x
        ora #7                          ; the last pixel (text columns are 8-aligned)
        sta l_d6_t
        lda d6_cx1
        cmp l_d6_t
        lda d6_cx1+1
        sbc d6_x+1
        bvc +
        eor #$80
+       bmi _clipped
        jsr _glyph
        jsr d6_bits
        bra _next
_clipped:
        jsr _glyph
        jsr l_d6_clip_bits
_next:
        inc d6_y
        bne +
        inc d6_y+1
+       inc l_d6_row
        lda l_d6_row
        cmp #8
        bne _r
        pla
        sta d6_y+1
        pla
        sta d6_y
_done:
        inc d6_tc
        rts
_glyph:
        lda l_d6_gl
        sta tmp6
        lda l_d6_gl+1
        sta tmp6+1
        ldy l_d6_row
        lda (tmp6),y
        rts

; A glyph row crossing a clip edge: test each pixel, keeping the text column's X.
l_d6_clip_bits:
        sta l_d6_bits
        lda d6_x
        pha
        lda d6_x+1
        pha
        lda #8
        sta l_d6_cn
_px:    asl l_d6_bits
        bcc _bg
        lda d6_col
        bra _clip
_bg:    lda d6_bg
        cmp #$ff
        beq _next
_clip:  pha
        jsr l_d6_inside
        bcc _pop
        jsr d6_addr
        pla
        jsr l_d6_put
        bra _next
_pop:   pla
_next:  inc d6_x
        bne +
        inc d6_x+1
+       dec l_d6_cn
        bne _px
        pla
        sta d6_x+1
        pla
        sta d6_x
        rts
