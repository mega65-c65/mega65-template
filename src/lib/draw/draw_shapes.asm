;=======================================================================================
; lib/draw/draw_shapes.asm - flood fill, ellipses, polygons and gradients for the
; lib/video/video_fcm.asm back buffer, on top of lib/draw/draw.asm (include draw.asm first).
; The algorithms come from deluxepaint65 (src/graphics/: floodfill_core, ellipse,
; polygon, gradient), rebased on draw.asm's addressing; every horizontal run is one
; draw_hline (a tight CPU loop), so fills are fast. Uses the hardware multiplier and
; divider (MULTINA/MULTINB/MULTOUT/DIVOUT).
;
; Arguments are draw.asm's (draw_col, draw_x0/draw_y0, draw_w/draw_h; x a signed word,
; y a byte) plus the ones below. Everything is clipped to the buffer. All the draw_*
; arguments (draw_col .. draw_r) are the same afterwards. May change tmp0-tmp7, ptr0.
;
;   draw_flood         fill the 4-connected area of the colour at x0,y0 with draw_col.
;                      Carry set: the span stack overflowed and part of the area may be
;                      left unfilled (call again on a pixel still in the old colour).
;                      Seed off the buffer or already draw_col: nothing, carry clear.
;                      Stack: DS_FLOOD_MAX seeds (.weak, default 255, at most 255),
;                      3 bytes each, at DS_FLOOD_STACK (.weak; 0 = inside the module).
;                      Scanline fill: one seed per run, so 255 is plenty for ordinary
;                      shapes; only mazes of many separate gaps run out.
;   draw_ellipse       outline: centre x0,y0, radii draw_rx (x) and draw_ry (y), bytes.
;                      8-connected, symmetric and closed, so a flood fill inside stays in.
;   draw_ellipse_fill  the same, filled (a circle: draw_rx = draw_ry)
;   draw_poly          outline through draw_vcount vertices at draw_vptr (an address in
;                      the CPU's view of memory: 3 bytes a vertex: x lo, x hi, y), closed
;                      back to the first. 2 vertices: one line. Up to DS_POLY_MAX (.weak,
;                      32, at most 85); more are ignored.
;   draw_poly_fill     the same, filled by the even-odd rule (concave and crossing shapes
;                      work: a star's middle stays filled, a pentagram's is a hole), then
;                      outlined in the same colour so its edges match draw_poly's
;   draw_gradient      rectangle x0,y0,w,h stepping from palette index draw_col to
;                      draw_col2 (either way round), evenly spread; draw_gdir 0: the
;                      colour changes down the rows (one draw_hline a row), 1: across the
;                      columns (one DMA draw_vline a column)
;   draw_pal_ramp      palette entries draw_col..draw_col2 (draw_col <= draw_col2) set to
;                      a straight ramp from RGB draw_rgb0 to draw_rgb1 (3 bytes each:
;                      red, green, blue, 0-255); with draw_gradient that is
;                      deluxepaint's colour gradient
;
; Not ported from deluxepaint65: rotated ellipses, regular polygons from a centre and
; radius (make the vertex list; lib/core/fixtrig.asm has sine and cosine), the angular
; gradient fill (gradfill.asm), and its brush, pattern, cycle and magnify hooks.
;=======================================================================================

        .weak
DS_FLOOD_MAX    = 255                   ; flood-fill seed stack (entries, <= 255)
DS_FLOOD_STACK  = 0                     ; its address (3 * DS_FLOOD_MAX bytes); 0: in here
DS_POLY_MAX     = 32                    ; polygon vertices (<= 85)
        .endweak
        .cerror DS_FLOOD_MAX > 255, "DS_FLOOD_MAX is at most 255"
        .cerror DS_POLY_MAX > 85, "DS_POLY_MAX is at most 85"
        .cerror draw_r - draw_col != 10, "draw.asm's argument block changed"

draw_rx:        .byte 0
draw_ry:        .byte 0
draw_vptr:      .word 0
draw_vcount:    .byte 0
draw_col2:      .byte 0
draw_gdir:      .byte 0
draw_rgb0:      .byte 0, 0, 0
draw_rgb1:      .byte 0, 0, 0

;---------------------------------------------------------------------------------------
; shared helpers
;---------------------------------------------------------------------------------------
; keep draw_col .. draw_r (11 bytes) across a shape
l_ds_save:
        ldx #10
-       lda draw_col,x
        sta l_ds_saved,x
        dex
        bpl -
        rts
l_ds_restore:
        ldx #10
-       lda l_ds_saved,x
        sta draw_col,x
        dex
        bpl -
        rts
l_ds_saved:     .fill 11, 0

; run from l_ds_xa to l_ds_xb (signed words, inclusive) on row draw_y0
l_ds_span:
        lda l_ds_xa
        sta draw_x0
        lda l_ds_xa+1
        sta draw_x0+1
        sec
        lda l_ds_xb
        sbc l_ds_xa
        sta draw_w
        lda l_ds_xb+1
        sbc l_ds_xa+1
        sta draw_w+1
        bmi l_dsp_none                  ; xb < xa
        inc draw_w
        bne +
        inc draw_w+1
+       jmp draw_hline
l_dsp_none:
        rts
l_ds_xa:        .word 0
l_ds_xb:        .word 0

; A = round(sqrt(l_sq_in)), l_sq_in a word (bit by bit; l_sq_in is used up)
l_ds_isqrt:
        lda #0
        sta l_sq_root
        sta l_sq_rem
        sta l_sq_rem+1
        ldx #8
l_sq_loop:
        asl l_sq_in                     ; rem = rem * 4 + the next two bits
        rol l_sq_in+1
        rol l_sq_rem
        rol l_sq_rem+1
        asl l_sq_in
        rol l_sq_in+1
        rol l_sq_rem
        rol l_sq_rem+1
        asl l_sq_root
        lda l_sq_root                   ; test = root * 2 + 1 (9 bits)
        asl
        ora #1
        sta l_sq_t
        lda #0
        rol
        sta l_sq_t+1
        lda l_sq_rem+1                  ; rem >= test: take it
        cmp l_sq_t+1
        bcc l_sq_next
        bne +
        lda l_sq_rem
        cmp l_sq_t
        bcc l_sq_next
+       sec
        lda l_sq_rem
        sbc l_sq_t
        sta l_sq_rem
        lda l_sq_rem+1
        sbc l_sq_t+1
        sta l_sq_rem+1
        inc l_sq_root
l_sq_next:
        dex
        bne l_sq_loop
        lda l_sq_rem+1                  ; round to nearest: up when rem > root
        bne +
        lda l_sq_rem
        cmp l_sq_root
        bcc ++
        beq ++
+       inc l_sq_root
+       lda l_sq_root
        rts
l_sq_in:        .word 0
l_sq_rem:       .word 0
l_sq_t:         .word 0
l_sq_root:      .byte 0

; MULTINB = A (byte), upper bytes 0; MULTINA's upper two bytes 0
l_ds_mulb:
        sta MULTINB
        lda #0
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        sta MULTINA+2
        sta MULTINA+3
        rts

;---------------------------------------------------------------------------------------
; flood fill (scanline: fill a whole run, then push one seed per run of the old colour
; in the rows above and below it)
;---------------------------------------------------------------------------------------
        .if DS_FLOOD_STACK == 0
l_fl_sxl:       .fill DS_FLOOD_MAX, 0
l_fl_sxh:       .fill DS_FLOOD_MAX, 0
l_fl_sy:        .fill DS_FLOOD_MAX, 0
        .else
l_fl_sxl        = DS_FLOOD_STACK
l_fl_sxh        = DS_FLOOD_STACK + DS_FLOOD_MAX
l_fl_sy         = DS_FLOOD_STACK + 2 * DS_FLOOD_MAX
        .endif
l_fl_tgt:       .byte 0                 ; the colour being replaced
l_fl_sp:        .byte 0
l_fl_ovf:       .byte 0
l_fl_x:         .word 0                 ; the scan position (ptr0 points at it)
l_fl_l:         .word 0                 ; this run: l..r
l_fl_r:         .word 0
l_fl_p:         .word 0                 ; ptr0 at the seed
l_fl_in:        .byte 0

draw_flood:
        lda #0
        sta l_fl_ovf
        sta l_fl_sp
        jsr l_ds_save
        jsr draw_peek
        bcs l_fl_done                   ; off the buffer
        cmp draw_col
        beq l_fl_done                   ; already the colour
        sta l_fl_tgt
        lda draw_x0
        sta l_fl_x
        lda draw_x0+1
        sta l_fl_x+1
        jsr l_fl_push
l_fl_next:
        ldx l_fl_sp
        beq l_fl_done
        dex
        stx l_fl_sp
        lda l_fl_sxl,x
        sta draw_x0
        sta l_fl_x
        lda l_fl_sxh,x
        sta draw_x0+1
        sta l_fl_x+1
        lda l_fl_sy,x
        sta draw_y0
        jsr draw_peek
        cmp l_fl_tgt
        bne l_fl_next                   ; filled since it was pushed
        lda ptr0
        sta l_fl_p
        lda ptr0+1
        sta l_fl_p+1
l_fl_left:                              ; walk left while the old colour goes on
        lda l_fl_x
        ora l_fl_x+1
        beq l_fl_ldone
        jsr l_fl_stepl
        ldz #0
        lda [ptr0],z
        cmp l_fl_tgt
        beq l_fl_left
        jsr l_fl_stepr
l_fl_ldone:
        lda l_fl_x
        sta l_fl_l
        lda l_fl_x+1
        sta l_fl_l+1
        lda l_fl_p                      ; back to the seed, walk right
        sta ptr0
        lda l_fl_p+1
        sta ptr0+1
        lda draw_x0
        sta l_fl_x
        lda draw_x0+1
        sta l_fl_x+1
l_fl_right:
        lda l_fl_x+1
        cmp #>(FB_W - 1)
        bne +
        lda l_fl_x
        cmp #<(FB_W - 1)
        beq l_fl_rdone                  ; at the right edge
+       jsr l_fl_stepr
        ldz #0
        lda [ptr0],z
        cmp l_fl_tgt
        beq l_fl_right
        jsr l_fl_stepl
l_fl_rdone:
        lda l_fl_x
        sta l_fl_r
        lda l_fl_x+1
        sta l_fl_r+1
        lda l_fl_l                      ; fill l..r
        sta l_ds_xa
        lda l_fl_l+1
        sta l_ds_xa+1
        lda l_fl_r
        sta l_ds_xb
        lda l_fl_r+1
        sta l_ds_xb+1
        jsr l_ds_span
        lda draw_y0                     ; seeds in the row above
        beq +
        dec draw_y0
        jsr l_fl_row
        inc draw_y0
+       lda draw_y0                     ; and below
        cmp #FB_H - 1
        bcs +
        inc draw_y0
        jsr l_fl_row
        dec draw_y0
+       jmp l_fl_next
l_fl_done:
        jsr l_ds_restore
        lda l_fl_ovf
        cmp #1                          ; carry set = overflowed
        rts

; row draw_y0, x from l_fl_l to l_fl_r: push the first pixel of each run of l_fl_tgt
l_fl_row:
        lda l_fl_l
        sta draw_x0
        sta l_fl_x
        lda l_fl_l+1
        sta draw_x0+1
        sta l_fl_x+1
        jsr l_draw_addr
        lda #0
        sta l_fl_in
l_fr_loop:
        ldz #0
        lda [ptr0],z
        cmp l_fl_tgt
        bne l_fr_not
        lda l_fl_in
        bne l_fr_next
        inc l_fl_in
        jsr l_fl_push
        bra l_fr_next
l_fr_not:
        lda #0
        sta l_fl_in
l_fr_next:
        lda l_fl_x
        cmp l_fl_r
        bne +
        lda l_fl_x+1
        cmp l_fl_r+1
        beq l_fr_done
+       jsr l_fl_stepr
        bra l_fr_loop
l_fr_done:
        rts

; push (l_fl_x, draw_y0); full: count the overflow and drop it
l_fl_push:
        ldx l_fl_sp
        cpx #DS_FLOOD_MAX
        bcs +
        lda l_fl_x
        sta l_fl_sxl,x
        lda l_fl_x+1
        sta l_fl_sxh,x
        lda draw_y0
        sta l_fl_sy,x
        inc l_fl_sp
        rts
+       lda #1
        sta l_fl_ovf
        rts

; one pixel right / left along a row: l_fl_x and ptr0 together (column-major chars:
; the step from x&7 = 7 to the next char is FB_COL_BYTES - 7)
l_fl_stepr:
        inc l_fl_x
        bne +
        inc l_fl_x+1
+       lda l_fl_x
        and #7
        bne +
        clc
        lda ptr0
        adc #<(FB_COL_BYTES - 7)
        sta ptr0
        lda ptr0+1
        adc #>(FB_COL_BYTES - 7)
        sta ptr0+1
        rts
+       inw ptr0
        rts
l_fl_stepl:
        lda l_fl_x
        and #7
        bne +
        sec
        lda ptr0
        sbc #<(FB_COL_BYTES - 7)
        sta ptr0
        lda ptr0+1
        sbc #>(FB_COL_BYTES - 7)
        sta ptr0+1
        bra ++
+       dew ptr0
+       lda l_fl_x
        bne +
        dec l_fl_x+1
+       dec l_fl_x
        rts

;---------------------------------------------------------------------------------------
; ellipses. Half-width at height y: f(y) = rx * sqrt(1 - y^2 / ry^2), worked out on the
; divider and multiplier in half rows (k = 2y). Filled row dy spans +-f(dy). Outline
; row dy runs from f(dy + 1/2) + 1 out to f(dy - 1/2): the curve pixels whose height
; rounds to dy, so each row meets the next one at least diagonally.
;---------------------------------------------------------------------------------------
l_el_fill:      .byte 0
l_el_cx:        .word 0
l_el_cy:        .byte 0
l_el_dy:        .byte 0
l_el_rx2:       .word 0                 ; rx^2
l_el_ry4:       .byte 0, 0, 0           ; (2 ry)^2
l_el_k:         .word 0
l_el_t:         .byte 0, 0, 0
l_el_out:       .byte 0                 ; outline: outer, start of the run
l_el_start:     .byte 0

draw_ellipse:
        lda #0
        bra +
draw_ellipse_fill:
        lda #1
+       sta l_el_fill
        jsr l_ds_save
        lda draw_x0
        sta l_el_cx
        lda draw_x0+1
        sta l_el_cx+1
        lda draw_y0
        sta l_el_cy
        lda #0
        sta l_el_dy
        lda draw_ry
        bne l_el_round
        lda draw_rx                     ; flat: one run
        jsr l_el_sym
        jsr l_el_rows
        jmp l_ds_restore
l_el_round:
        lda draw_rx                     ; rx^2
        sta MULTINA
        lda #0
        sta MULTINA+1
        lda draw_rx
        jsr l_ds_mulb
        lda MULTOUT
        sta l_el_rx2
        lda MULTOUT+1
        sta l_el_rx2+1
        lda draw_ry                     ; (2 ry)^2 = ry^2 * 4
        sta MULTINA
        lda #0
        sta MULTINA+1
        lda draw_ry
        jsr l_ds_mulb
        lda MULTOUT
        sta l_el_ry4
        lda MULTOUT+1
        sta l_el_ry4+1
        lda #0
        sta l_el_ry4+2
        ldx #2
-       asl l_el_ry4
        rol l_el_ry4+1
        rol l_el_ry4+2
        dex
        bne -
l_el_row:
        lda l_el_fill
        beq l_el_outline
        lda l_el_dy                     ; filled: +-f(dy)
        asl
        sta l_el_k
        lda #0
        rol
        sta l_el_k+1
        jsr l_el_f
        jsr l_el_sym
        jsr l_el_rows
        jmp l_el_nextrow
l_el_outline:
        lda #0                          ; outer = f(dy - 1/2): k = 2 dy - 1; row 0: f(0)
        sta l_el_k
        sta l_el_k+1
        lda l_el_dy
        beq +
        dec a
        asl
        ora #1
        sta l_el_k
        lda #0
        rol
        sta l_el_k+1
+       jsr l_el_f
        sta l_el_out
        lda l_el_dy                     ; the top row: one run across
        cmp draw_ry
        beq l_el_whole
        asl                             ; inner = f(dy + 1/2): k = 2 dy + 1
        ora #1
        sta l_el_k
        lda #0
        rol
        sta l_el_k+1
        jsr l_el_f
        cmp l_el_out                    ; start = min(inner + 1, outer)
        bcc +
        lda l_el_out
        bra ++
+       inc a
+       sta l_el_start
        beq l_el_whole
        clc                             ; right: cx + start .. cx + outer
        lda l_el_cx
        adc l_el_start
        sta l_ds_xa
        lda l_el_cx+1
        adc #0
        sta l_ds_xa+1
        clc
        lda l_el_cx
        adc l_el_out
        sta l_ds_xb
        lda l_el_cx+1
        adc #0
        sta l_ds_xb+1
        jsr l_el_rows
        sec                             ; left: cx - outer .. cx - start
        lda l_el_cx
        sbc l_el_out
        sta l_ds_xa
        lda l_el_cx+1
        sbc #0
        sta l_ds_xa+1
        sec
        lda l_el_cx
        sbc l_el_start
        sta l_ds_xb
        lda l_el_cx+1
        sbc #0
        sta l_ds_xb+1
        jsr l_el_rows
        bra l_el_nextrow
l_el_whole:
        lda l_el_out
        jsr l_el_sym
        jsr l_el_rows
l_el_nextrow:
        lda l_el_dy
        cmp draw_ry
        beq +
        inc l_el_dy
        jmp l_el_row
+       jmp l_ds_restore

; l_ds_xa/xb = cx - A .. cx + A
l_el_sym:
        sta tmp0
        sec
        lda l_el_cx
        sbc tmp0
        sta l_ds_xa
        lda l_el_cx+1
        sbc #0
        sta l_ds_xa+1
        clc
        lda l_el_cx
        adc tmp0
        sta l_ds_xb
        lda l_el_cx+1
        adc #0
        sta l_ds_xb+1
        rts

; the run l_ds_xa..xb on rows cy - dy and cy + dy (once when dy = 0)
l_el_rows:
        sec
        lda l_el_cy
        sbc l_el_dy
        bcc +
        sta draw_y0
        jsr l_ds_span
+       lda l_el_dy
        beq +
        clc
        lda l_el_cy
        adc l_el_dy
        bcs +
        sta draw_y0
        jsr l_ds_span
+       rts

; A = f(k / 2) = round(sqrt(rx^2 * (4 ry^2 - k^2) / (4 ry^2))), 0 <= k <= 2 ry
l_el_f:
        lda l_el_k
        ora l_el_k+1
        bne +
        lda draw_rx
        rts
+       lda l_el_k                      ; k^2
        sta MULTINA
        sta MULTINB
        lda l_el_k+1
        sta MULTINA+1
        sta MULTINB+1
        lda #0
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+2
        sta MULTINB+3
        sec                             ; t = 4 ry^2 - k^2
        lda l_el_ry4
        sbc MULTOUT
        sta l_el_t
        lda l_el_ry4+1
        sbc MULTOUT+1
        sta l_el_t+1
        lda l_el_ry4+2
        sbc MULTOUT+2
        sta l_el_t+2
        lda l_el_t                      ; t / (4 ry^2): a fraction below 1
        sta MULTINA
        lda l_el_t+1
        sta MULTINA+1
        lda l_el_t+2
        sta MULTINA+2
        lda l_el_ry4
        sta MULTINB
        lda l_el_ry4+1
        sta MULTINB+1
        lda l_el_ry4+2
        sta MULTINB+2
-       bit DIVBUSY
        bmi -
        lda DIVOUT+2                    ; its top 16 bits
        sta l_el_t
        lda DIVOUT+3
        sta l_el_t+1
        lda l_el_rx2                    ; q = rx^2 * fraction
        sta MULTINA
        lda l_el_rx2+1
        sta MULTINA+1
        lda #0
        sta MULTINA+2
        sta MULTINB+2
        lda l_el_t
        sta MULTINB
        lda l_el_t+1
        sta MULTINB+1
        lda MULTOUT+2
        sta l_sq_in
        lda MULTOUT+3
        sta l_sq_in+1
        jmp l_ds_isqrt

;---------------------------------------------------------------------------------------
; polygons. Fill: for each row, the x where each edge crosses it (an edge counts for
; rows top <= y < bottom, so a vertex is never counted twice), sorted; runs between
; pairs. Then the outline, which also gives the bottom rows the rule leaves out.
;---------------------------------------------------------------------------------------
l_pv_xl:        .fill DS_POLY_MAX, 0
l_pv_xh:        .fill DS_POLY_MAX, 0
l_pv_y:         .fill DS_POLY_MAX, 0
l_px_lo:        .fill DS_POLY_MAX, 0    ; crossings on this row
l_px_hi:        .fill DS_POLY_MAX, 0
l_pv_n:         .byte 0
l_pv_i:         .byte 0
l_pf_y:         .byte 0
l_pf_ymax:      .byte 0
l_pf_cnt:       .byte 0
l_pf_xa:        .word 0                 ; an edge, top end first
l_pf_ya:        .byte 0
l_pf_xb:        .word 0
l_pf_yb:        .byte 0
l_pf_dy:        .byte 0
l_pf_neg:       .byte 0
l_pf_key:       .word 0

draw_poly:
        jsr l_ds_save
        jsr l_pv_load
        jsr l_pv_outline
        jmp l_ds_restore

draw_poly_fill:
        jsr l_ds_save
        jsr l_pv_load
        lda l_pv_n
        cmp #3
        bcc l_pf_outline
        lda #$ff                        ; rows: lowest .. highest vertex y
        sta l_pf_y
        lda #0
        sta l_pf_ymax
        ldx #0
-       lda l_pv_y,x
        cmp l_pf_y
        bcs +
        sta l_pf_y
+       cmp l_pf_ymax
        bcc +
        sta l_pf_ymax
+       inx
        cpx l_pv_n
        bne -
        lda l_pf_ymax
        cmp #FB_H
        bcc +
        lda #FB_H - 1
        sta l_pf_ymax
+       lda l_pf_y
        cmp l_pf_ymax
        bcc l_pf_scan
        bne l_pf_outline
l_pf_scan:
        lda #0
        sta l_pf_cnt
        sta l_pv_i
l_pf_edge:
        ldx l_pv_i                      ; edge i -> i + 1
        lda l_pv_xl,x
        sta l_pf_xa
        lda l_pv_xh,x
        sta l_pf_xa+1
        lda l_pv_y,x
        sta l_pf_ya
        inx
        cpx l_pv_n
        bne +
        ldx #0
+       lda l_pv_xl,x
        sta l_pf_xb
        lda l_pv_xh,x
        sta l_pf_xb+1
        lda l_pv_y,x
        sta l_pf_yb
        cmp l_pf_ya
        beq l_pf_enext                  ; flat: no crossing
        bcs +
        ldx l_pf_ya                     ; upside down: swap the ends
        sta l_pf_ya
        stx l_pf_yb
        ldx l_pf_xa
        lda l_pf_xb
        sta l_pf_xa
        stx l_pf_xb
        ldx l_pf_xa+1
        lda l_pf_xb+1
        sta l_pf_xa+1
        stx l_pf_xb+1
+       lda l_pf_y                      ; ya <= y < yb
        cmp l_pf_ya
        bcc l_pf_enext
        cmp l_pf_yb
        bcs l_pf_enext
        jsr l_pf_isect
l_pf_enext:
        inc l_pv_i
        lda l_pv_i
        cmp l_pv_n
        bne l_pf_edge
        ; insertion sort, signed
        ldx #1
l_ps_outer:
        cpx l_pf_cnt
        bcs l_ps_done
        lda l_px_lo,x
        sta l_pf_key
        lda l_px_hi,x
        sta l_pf_key+1
        txa
        tay
l_ps_inner:
        cpy #0
        beq l_ps_place
        lda l_pf_key                    ; key >= x[y-1]: here
        cmp l_px_lo-1,y
        lda l_pf_key+1
        sbc l_px_hi-1,y
        bvc +
        eor #$80
+       bpl l_ps_place
        lda l_px_lo-1,y
        sta l_px_lo,y
        lda l_px_hi-1,y
        sta l_px_hi,y
        dey
        bra l_ps_inner
l_ps_place:
        lda l_pf_key
        sta l_px_lo,y
        lda l_pf_key+1
        sta l_px_hi,y
        inx
        bra l_ps_outer
l_ps_done:
        lda l_pf_y
        sta draw_y0
        lda #0
        sta l_pv_i                      ; (now the pair index)
l_pf_pair:
        lda l_pv_i
        inc a
        cmp l_pf_cnt
        bcs l_pf_rownext
        tax
        lda l_px_lo,x
        sta l_ds_xb
        lda l_px_hi,x
        sta l_ds_xb+1
        lda l_px_lo-1,x
        sta l_ds_xa
        lda l_px_hi-1,x
        sta l_ds_xa+1
        jsr l_ds_span
        inc l_pv_i
        inc l_pv_i
        bra l_pf_pair
l_pf_rownext:
        lda l_pf_y
        cmp l_pf_ymax
        bcs l_pf_outline
        inc l_pf_y
        jmp l_pf_scan
l_pf_outline:
        jsr l_pv_outline
        jmp l_ds_restore

; this edge's x on row l_pf_y, rounded, appended to l_px
; x = xa + (y - ya) * (xb - xa) / (yb - ya)
l_pf_isect:
        sec
        lda l_pf_yb
        sbc l_pf_ya
        sta l_pf_dy
        lda #0
        sta l_pf_neg
        sec                             ; |xb - xa|
        lda l_pf_xb
        sbc l_pf_xa
        sta MULTINA
        lda l_pf_xb+1
        sbc l_pf_xa+1
        sta MULTINA+1
        bpl +
        inc l_pf_neg
        sec
        lda #0
        sbc MULTINA
        sta MULTINA
        lda #0
        sbc MULTINA+1
        sta MULTINA+1
+       sec
        lda l_pf_y
        sbc l_pf_ya
        jsr l_ds_mulb                   ; * (y - ya)
        lda l_pf_dy                     ; + dy / 2 (rounding)
        lsr
        clc
        adc MULTOUT
        sta l_el_t
        lda MULTOUT+1
        adc #0
        sta l_el_t+1
        lda MULTOUT+2
        adc #0
        sta l_el_t+2
        lda l_el_t                      ; / dy
        sta MULTINA
        lda l_el_t+1
        sta MULTINA+1
        lda l_el_t+2
        sta MULTINA+2
        lda l_pf_dy
        jsr l_ds_mulb
        lda l_el_t+2                    ; (l_ds_mulb cleared MULTINA+2)
        sta MULTINA+2
-       bit DIVBUSY
        bmi -
        ldx l_pf_cnt
        lda l_pf_neg
        bne +
        clc
        lda l_pf_xa
        adc DIVOUT+4
        sta l_px_lo,x
        lda l_pf_xa+1
        adc DIVOUT+5
        sta l_px_hi,x
        inc l_pf_cnt
        rts
+       sec
        lda l_pf_xa
        sbc DIVOUT+4
        sta l_px_lo,x
        lda l_pf_xa+1
        sbc DIVOUT+5
        sta l_px_hi,x
        inc l_pf_cnt
        rts

; copy the caller's vertices into l_pv_*
l_pv_load:
        lda draw_vptr
        sta tmp4
        lda draw_vptr+1
        sta tmp4+1
        ldx #0
        ldy #0
-       cpx draw_vcount
        beq +
        cpx #DS_POLY_MAX
        beq +
        lda (tmp4),y
        sta l_pv_xl,x
        iny
        lda (tmp4),y
        sta l_pv_xh,x
        iny
        lda (tmp4),y
        sta l_pv_y,x
        iny
        inx
        bra -
+       stx l_pv_n
        rts

l_pv_outline:
        lda l_pv_n
        cmp #2
        bcc l_po_done
        lda #0
        sta l_pv_i
l_po_loop:
        ldx l_pv_i
        lda l_pv_xl,x
        sta draw_x0
        lda l_pv_xh,x
        sta draw_x0+1
        lda l_pv_y,x
        sta draw_y0
        inx
        cpx l_pv_n
        bne +
        ldx #0
+       lda l_pv_xl,x
        sta draw_x1
        lda l_pv_xh,x
        sta draw_x1+1
        lda l_pv_y,x
        sta draw_y1
        jsr draw_line
        inc l_pv_i
        lda l_pv_i
        cmp l_pv_n
        bne l_po_loop
l_po_done:
        rts

;---------------------------------------------------------------------------------------
; gradients
;---------------------------------------------------------------------------------------
l_gr_i:         .word 0
l_gr_n1:        .word 0                 ; steps - 1
l_gr_n:         .word 0                 ; steps
l_gr_c0:        .byte 0
l_gr_d:         .byte 0                 ; |draw_col2 - draw_col|
l_gr_neg:       .byte 0

draw_gradient:
        jsr l_ds_save
        lda draw_col
        sta l_gr_c0
        lda #0
        sta l_gr_neg
        sec
        lda draw_col2
        sbc draw_col
        bcs +
        eor #$ff
        inc a
        inc l_gr_neg
+       sta l_gr_d
        lda draw_gdir
        bne +
        lda draw_h                      ; down the rows: h steps
        sta l_gr_n
        lda #0
        sta l_gr_n+1
        bra ++
+       lda draw_w                      ; across: w steps
        sta l_gr_n
        lda draw_w+1
        sta l_gr_n+1
+       lda l_gr_n
        ora l_gr_n+1
        beq l_gr_done
        sec
        lda l_gr_n
        sbc #1
        sta l_gr_n1
        lda l_gr_n+1
        sbc #0
        sta l_gr_n1+1
        lda #0
        sta l_gr_i
        sta l_gr_i+1
l_gr_loop:
        jsr l_gr_colour
        sta draw_col
        lda draw_gdir
        bne l_gr_col
        clc                             ; row y0 + i, width w
        lda l_ds_saved+3                ; (the caller's draw_y0)
        adc l_gr_i
        bcs l_gr_done
        sta draw_y0
        jsr draw_hline
        bra l_gr_step
l_gr_col:
        clc                             ; column x0 + i, height h
        lda l_ds_saved+1
        adc l_gr_i
        sta draw_x0
        lda l_ds_saved+2
        adc l_gr_i+1
        sta draw_x0+1
        lda l_ds_saved+9                ; (draw_vline cuts draw_h)
        sta draw_h
        jsr draw_vline
l_gr_step:
        inc l_gr_i
        bne +
        inc l_gr_i+1
+       lda l_gr_i+1
        cmp l_gr_n+1
        bne l_gr_loop
        lda l_gr_i
        cmp l_gr_n
        bne l_gr_loop
l_gr_done:
        jmp l_ds_restore

; A = c0 +- round(d * i / (n - 1))
l_gr_colour:
        lda l_gr_n1
        ora l_gr_n1+1
        beq l_gc_c0
        lda l_gr_i
        sta MULTINA
        lda l_gr_i+1
        sta MULTINA+1
        lda l_gr_d
        jsr l_ds_mulb
        lda l_gr_n1+1                   ; + (n - 1) / 2
        lsr
        sta tmp1
        lda l_gr_n1
        ror
        clc
        adc MULTOUT
        sta l_el_t
        lda tmp1
        adc MULTOUT+1
        sta l_el_t+1
        lda MULTOUT+2
        adc #0
        sta l_el_t+2
        lda l_el_t
        sta MULTINA
        lda l_el_t+1
        sta MULTINA+1
        lda l_el_t+2
        sta MULTINA+2
        lda l_gr_n1
        sta MULTINB
        lda l_gr_n1+1
        sta MULTINB+1
-       bit DIVBUSY
        bmi -
        lda l_gr_neg
        bne +
        clc
        lda l_gr_c0
        adc DIVOUT+4
        rts
+       sec
        lda l_gr_c0
        sbc DIVOUT+4
        rts
l_gc_c0:
        lda l_gr_c0
        rts

; palette entries draw_col..draw_col2: a ramp from draw_rgb0 to draw_rgb1
l_pr_m:         .byte 0
l_pr_i:         .byte 0
l_pr_v:         .byte 0, 0, 0

draw_pal_ramp:
        sec
        lda draw_col2
        sbc draw_col
        bcc l_pr_done
        sta l_pr_m
        lda #4
        tsb VIC3_ROMBANK                ; colours 0-15 from the RAM palette too
        lda #0
        sta l_pr_i
l_pr_entry:
        ldy #2
l_pr_chan:
        lda l_pr_m
        beq l_pr_first
        sec                             ; |v1 - v0| * i, + m / 2, / m
        lda draw_rgb1,y
        sbc draw_rgb0,y
        bcs +
        eor #$ff
        inc a
+       sta MULTINA
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        lda l_pr_i
        sta MULTINB
        lda l_pr_m
        lsr
        clc
        adc MULTOUT
        sta tmp4
        lda MULTOUT+1
        adc #0
        sta MULTINA+1
        lda tmp4
        sta MULTINA
        lda l_pr_m
        sta MULTINB
        lda #0
        sta MULTINB+1
-       bit DIVBUSY
        bmi -
        lda draw_rgb1,y                 ; v0 +- that
        cmp draw_rgb0,y
        lda draw_rgb0,y
        bcc +
        clc
        adc DIVOUT+4
        bra l_pr_store
+       sec
        sbc DIVOUT+4
        bra l_pr_store
l_pr_first:
        lda draw_rgb0,y
l_pr_store:
        sta l_pr_v,y
        dey
        bpl l_pr_chan
        clc
        lda draw_col
        adc l_pr_i
        tax
        lda l_pr_v
        jsr l_pr_swap
        sta $d100,x
        lda l_pr_v+1
        jsr l_pr_swap
        sta $d200,x
        lda l_pr_v+2
        jsr l_pr_swap
        sta $d300,x
        lda l_pr_i
        cmp l_pr_m
        beq l_pr_done
        inc l_pr_i
        bra l_pr_entry
l_pr_done:
        rts

; nibble swap (the VIC-IV's palette byte order); only A changes
l_pr_swap:
        asl
        adc #$80
        rol
        asl
        adc #$80
        rol
        rts
