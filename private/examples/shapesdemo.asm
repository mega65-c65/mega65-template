;=======================================================================================
; private/examples/shapesdemo.asm - lib/draw/draw_shapes.asm test: palette ramps and
; gradients (vertical and horizontal), ellipse outlines flood-filled from inside (a
; leak would flood the screen), a filled tall ellipse and circle, a star outline
; flood-filled, a concave U and a crossing pentagram filled (even-odd: the pentagram's
; middle stays black), and shapes cut by the left, right and bottom edges.
; dbg_res: the three floods' carries (0 = no stack overflow), then $A5 when done.
;
; Build (own folder, not target\):
;   64tass -C -I src --cbm-prg private\examples\shapesdemo.asm -o private\temp\shapes\shapes
;=======================================================================================
        .cpu "45gs02"
        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"
        * = $2001
        .word (+), 2026
        .byte $fe, $02, $30, ':', $9e
        .text "8210"
        .byte 0
+       .word 0
        * = $2012
entry:
        cld
        #TAKEOVER
        jsr irq_install
        cli
        jsr fcm_init
        lda #0
        jsr fcm_clear

        ; ---- palette ramps 32..63 (dark blue -> yellow), 64..95 (red -> cyan) ----
        lda #32
        sta draw_col
        lda #63
        sta draw_col2
        ldx #5
-       lda ramp1,x
        sta draw_rgb0,x
        dex
        bpl -
        jsr draw_pal_ramp
        lda #64
        sta draw_col
        lda #95
        sta draw_col2
        ldx #5
-       lda ramp2,x
        sta draw_rgb0,x
        dex
        bpl -
        jsr draw_pal_ramp

        ; ---- gradients ----
        #SET_XY 4, 4
        #SET_WH 150, 40
        lda #32
        sta draw_col
        lda #63
        sta draw_col2
        lda #0
        sta draw_gdir
        jsr draw_gradient
        #SET_XY 164, 4
        #SET_WH 152, 40
        lda #95                         ; (high to low: the other way round)
        sta draw_col
        lda #64
        sta draw_col2
        lda #1
        sta draw_gdir
        jsr draw_gradient

        ; ---- ellipse outline, flood-filled inside ----
        #SET_XY 50, 85
        #SET_R 42, 26
        lda #1
        sta draw_col
        jsr draw_ellipse
        lda #5
        sta draw_col
        jsr draw_flood
        lda #0
        rol
        sta dbg_res

        ; ---- filled tall ellipse, filled circle with an outline ----
        #SET_XY 130, 85
        #SET_R 18, 30
        lda #7
        sta draw_col
        jsr draw_ellipse_fill
        #SET_XY 190, 85
        #SET_R 25, 25
        lda #14
        sta draw_col
        jsr draw_ellipse_fill
        lda #1
        sta draw_col
        jsr draw_ellipse

        ; ---- thin ellipse outline, flood-filled ----
        #SET_XY 160, 122
        #SET_R 60, 6
        lda #1
        sta draw_col
        jsr draw_ellipse
        lda #6
        sta draw_col
        jsr draw_flood
        lda #0
        rol
        sta dbg_res+1

        ; ---- star outline, flood-filled ----
        #SET_POLY star, 10
        lda #1
        sta draw_col
        jsr draw_poly
        #SET_XY 265, 85
        lda #2
        sta draw_col
        jsr draw_flood
        lda #0
        rol
        sta dbg_res+2

        ; ---- filled polygons: a U, a pentagram, a triangle cut by the left edge ----
        #SET_POLY ushape, 8
        lda #4
        sta draw_col
        jsr draw_poly_fill
        #SET_POLY pent, 5
        lda #13
        sta draw_col
        jsr draw_poly_fill
        #SET_POLY tri, 3
        lda #8
        sta draw_col
        jsr draw_poly_fill

        ; ---- filled ellipse cut by the right and bottom edges, outlined ----
        #SET_XY 300, 180
        #SET_R 35, 30
        lda #3
        sta draw_col
        jsr draw_ellipse_fill
        lda #1
        sta draw_col
        jsr draw_ellipse

        jsr fcm_present
        lda #$a5
        sta dbg_res+3
-       jsr wait_frame
        bra -

SET_XY  .macro x, y
        lda #<\x
        sta draw_x0
        lda #>\x
        sta draw_x0+1
        lda #\y
        sta draw_y0
        .endm
SET_WH  .macro w, h
        lda #<\w
        sta draw_w
        lda #>\w
        sta draw_w+1
        lda #\h
        sta draw_h
        .endm
SET_R   .macro rx, ry
        lda #\rx
        sta draw_rx
        lda #\ry
        sta draw_ry
        .endm
SET_POLY .macro list, n
        lda #<\list
        sta draw_vptr
        lda #>\list
        sta draw_vptr+1
        lda #\n
        sta draw_vcount
        .endm

dbg_res:        .byte $ff, $ff, $ff, 0
ramp1:          .byte $00, $00, $40, $ff, $f0, $00
ramp2:          .byte $ff, $20, $20, $20, $ff, $ff
V       .macro x, y
        .word (\x) & $ffff
        .byte \y
        .endm
star:   #V 265, 47
        #V 274, 72
        #V 301, 73
        #V 280, 90
        #V 287, 116
        #V 265, 101
        #V 243, 116
        #V 250, 90
        #V 229, 73
        #V 256, 72
ushape: #V 45, 135
        #V 125, 135
        #V 125, 190
        #V 105, 190
        #V 105, 155
        #V 65, 155
        #V 65, 190
        #V 45, 190
pent:   #V 185, 133
        #V 204, 191
        #V 155, 155
        #V 215, 155
        #V 166, 191
tri:    #V -30, 132
        #V 30, 162
        #V -30, 196

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/video/video_fcm.asm"
        .include "lib/draw/draw.asm"
        .include "lib/draw/draw_shapes.asm"
