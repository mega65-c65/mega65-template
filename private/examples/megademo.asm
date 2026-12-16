;=======================================================================================
; private/examples/megademo.asm - "FORTY MEGAHERTZ" by NIBBLE SWAP
;
;   An old-school demo built from the template's library. No music (hum along).
;   Each part fades in, runs, fades out; fire / SPACE skips to the next. It loops.
;
;   0 intro    big chunky logo (draw_fill blocks), rainbow palette cycle, a parallax
;              starfield that goes BEHIND the logo (we peek before we poke)
;   1 main     "copper" bars without a copper: every pixel row of the background has its
;              own palette entry, 200 of them rewritten each frame; bars sorted front /
;              back like a helix. A sine scroller plotted column by column, 320 offsets a
;              frame. Background restored by one DMA from attic (fcm_cache)
;   2 plasma   a 4-term plasma computed once (64,000 pixels), then animated purely by
;              palette rotation; 8 hardware sprites (letters scaled from the ROM font)
;              bouncing over it
;   3 vectors  a cube and an octahedron rotated with the hardware multiplier, perspective
;              from a table, vertex bobs sized by depth, inside a 3D starfield; its own
;              pointer-stepping line routine keeps it at 50 fps
;   4 rrb      24 shaded bobs drawn by the VIC-IV itself (raster rewrite buffer), 5 colour
;              sets from one picture (rrb_shift_add), over a palette-cycled character
;              background with ROM-font text rows
;   5 hires    640x400, 16 colours (NCM): a moire sunburst drawn line by line with
;              draw640, spun by palette cycling
;   6 desktop  lib/gui on the same screen, driving itself: a script feeds gui_update one
;              event a frame (pointer glides, clicks, typing, a window drag, menus, skins,
;              a toast, minimize, close)
;   7 end      80x50 text: credits and greetings rolling up
;
;   Too big for bank 0 in one piece, so it uses lib/overlay.asm: the resident part (the
;   part framework and the libraries both halves share) at $2001-$43FF, and two overlays
;   that take turns in $4400-$CFFF: OVL0 = parts 0-5 and 7, OVL1 = the desktop (lib/gui).
;   ovl_boot_load puts both into attic at boot; switching is one DMA.
;
;   Build: copy over src/main.asm and set OVERLAYS=0 1 in build.bat (the disk then holds
;   the program, OVL0 and OVL1). Test defines: -D DM_FIRST=n (start at part n),
;   -D DM_ONE=1 (stay on that part). dm_part = the part showing, dm_t = its frame count.
;=======================================================================================
        .cpu "45gs02"
        .include "platform.asm"
        .include "lib/zp.asm"

        .virtual LIB_ZP_END
f640_ptr:       .dword ?                ; lib/fcm640.asm
f640_pal_r:     .word ?
f640_pal_g:     .word ?
f640_pal_b:     .word ?
dp:             .dword ?                ; demo pixel pointer
gp:             .word ?                 ; glyph pointer
sptr:           .word ?                 ; string pointer
p_x:            .word ?                 ; plasma table pointers
p_d:            .word ?
p_e:            .word ?
scp:            .word ?                 ; the desktop's script
sc_str:         .word ?                 ; the string it is typing
zp_end:
        .endv
        .cerror zp_end > $90, "base page variables overflow into KERNAL space"

        .weak
DM_FIRST        = 0
DM_ONE          = 0
        .endweak

OVL_COUNT       = 2
OVL_BASE        = $4400
OVL_FX          = 0                     ; parts 0-5 and 7
OVL_GUI         = 1                     ; the desktop
F640_ROWS       = 50                    ; 640x400, 16 colours (moire and desktop)
F640_NCM        = 1
MOUSE_MAX_X     = 639
MOUSE_MAX_Y     = 399
GUI_BACK        = $8400000              ; the desktop draws off-screen, then copies (no flicker)
SCREEN_C        = $1800                 ; video_fcm's picture screen: out of the window
RRB_SLOTS       = 10                    ; 40 + 10 * 3 = 70 cells a row
FTEXT_FONT      = c64font
FADE_STEP       = 8

BALLS           = $44000                ; RRB bob characters: 5 colour sets of $C00
BALL_SET_CHARS  = $c00 / 64
BGCH            = $47c00                ; 2 background characters for the RRB part

        * = $1fff
        .dsection res
        .cerror * > OVL_BASE, "the resident part runs into the overlay window"
        * = $100000
        .dsection ovl0
        * = $110000
        .dsection ovl1

;=======================================================================================
; the resident part
;=======================================================================================
        .section res
        .word $2001
        .word (+), 2026                 ; BASIC stub: BANK 0 : SYS 8210
        .byte $fe, $02, $30, ':', $9e
        .text "8210"
        .byte 0
+       .word 0
        .fill $2012 - *

entry:
        cld
        jsr dma_init
        jsr ovl_boot_load               ; both overlays into attic (KERNAL, before the takeover)
        bcc +
        rts                             ; a file missing: back to BASIC
+       #TAKEOVER
        lda #<demo_irq
        sta irq_hook
        lda #>demo_irq
        sta irq_hook+1
        lda #0
        sta irq_mode
        jsr irq_install
        cli
        jsr dma_init
        jsr ovl_init
        ; the C64 upper-case font from the ROM image to bank 0 (fcm_text, big letters)
        lda #<$29000
        sta ptr1
        lda #>$29000
        sta ptr1+1
        lda #`$29000
        sta ptr1+2
        lda #0
        sta ptr1+3
        sta ptr2+2
        sta ptr2+3
        lda #<c64font
        sta ptr2
        lda #>c64font
        sta ptr2+1
        lda #<512
        sta tmp5
        lda #>512
        sta tmp5+1
        jsr dma_copy_far
        jsr rand_seed_hw
        lda #<mpal
        sta pal_src
        lda #>mpal
        sta pal_src+1
        lda #DM_FIRST
        sta dm_part
dm_loop:
        lda #0                          ; (the IRQ hook may not call into a swapped overlay)
        sta irq_mode
        ldx dm_part
        lda dm_ovl,x
        jsr ovl_load
        lda dm_part
        asl
        tax
        jsr (dm_parts,x)
        .if !DM_ONE
        inc dm_part
        lda dm_part
        cmp #DM_NPARTS
        bcc dm_loop
        lda #0
        sta dm_part
        .endif
        bra dm_loop

dm_parts:       .word part_intro, part_main, part_plasma, part_vector, part_rrb, part_hires, part_gui, part_end
dm_ovl:         .byte OVL_FX, OVL_FX, OVL_FX, OVL_FX, OVL_FX, OVL_FX, OVL_GUI, OVL_FX
DM_NPARTS       = (* - dm_ovl)

dm_part:        .byte 0
irq_mode:       .byte 0                 ; 0 nothing, 1 fcm_irq, 2 rrb_irq
dm_t:           .word 0                 ; frames into the part
pf_time:        .word 0
pf_level:       .byte 0
pf_out:         .byte 0

demo_irq:
        lda irq_mode
        cmp #1
        bne +
        jmp fcm_irq
+       cmp #2
        bne +
        jmp rrb_irq
+       rts

;=======================================================================================
; part framework
;=======================================================================================
; A/X = frames the part lasts. Palette to black; the keys let go.
part_begin:
        .if DM_ONE
        lda #$ff
        tax
        .endif
        sta pf_time
        stx pf_time+1
        lda #0
        sta pf_level
        sta pf_out
        sta dm_t
        sta dm_t+1
        jsr pal_set_level
        ldx #8
-       phx
        jsr wait_frame
        jsr read_input
        plx
        dex
        bne -
        rts

; once a frame: input, the timer, the fade (mpal through pal_set_level).
; Carry set: the part has faded out.
part_frame:
        inc dm_t
        bne +
        inc dm_t+1
+       jsr read_input
        lda joy_new
        and #JOY_FIRE
        beq +
        sta pf_out
+       lda pf_out
        bne _out
        lda pf_time
        bne +
        dec pf_time+1
+       dec pf_time
        lda pf_time
        ora pf_time+1
        bne _in
        inc pf_out
        bra _out
_in:    lda pf_level
        clc
        adc #FADE_STEP
        bcc +
        lda #255
+       sta pf_level
        jsr pal_set_level
        clc
        rts
_out:   lda pf_level
        sec
        sbc #FADE_STEP
        bcs +
        lda #0
+       sta pf_level
        jsr pal_set_level
        lda pf_level
        bne +
        sec
        rts
+       clc
        rts

;=======================================================================================
; palette helpers (mpal = the master palette: 256 red, 256 green, 256 blue, 8-bit)
;=======================================================================================
mpal_reset:                             ; C64 colours in 0-15, black elsewhere
        ldx #0
        txa
-       sta mpal_r,x
        sta mpal_g,x
        sta mpal_b,x
        inx
        bne -
        ldx #15
-       lda c64_r,x
        sta mpal_r,x
        lda c64_g,x
        sta mpal_g,x
        lda c64_b,x
        sta mpal_b,x
        dex
        bpl -
        rts

; X = first entry, Y = count (0 = 256): mpal[first + i] = rainbow[rb_ph + i * rb_mul]
rainbow_fill:
        stx rf_e
        sty rf_n
        lda rb_ph
        sta rf_a
-       ldy rf_a
        ldx rf_e
        lda rb_r,y
        sta mpal_r,x
        lda rb_g,y
        sta mpal_g,x
        lda rb_b,y
        sta mpal_b,x
        lda rf_a
        clc
        adc rb_mul
        sta rf_a
        inc rf_e
        dec rf_n
        bne -
        rts
rb_ph:          .byte 0
rb_mul:         .byte 1
rf_e:           .byte 0
rf_n:           .byte 0
rf_a:           .byte 0

; the logo's 16 rainbow entries (240-255), turning with dm_t
logo_cycle:
        lda dm_t
        asl
        asl
        sta rb_ph
        lda #8
        sta rb_mul
        ldx #240
        ldy #16
        jmp rainbow_fill

; X = first entry, A/Y = table of n * 3 bytes (r, g, b), tmp0 = n
mpal_load:
        sta sptr
        sty sptr+1
        ldy #0
-       lda (sptr),y
        sta mpal_r,x
        iny
        lda (sptr),y
        sta mpal_g,x
        iny
        lda (sptr),y
        sta mpal_b,x
        iny
        inx
        dec tmp0
        bne -
        rts


        .include "lib/system.asm"
        .include "lib/dma.asm"
        .include "lib/loader.asm"
        .include "lib/overlay.asm"
        .include "lib/math.asm"
        .include "lib/input.asm"
        .include "lib/palette.asm"
        .include "lib/hwsprite.asm"
        .include "lib/fcm640.asm"
        .include "lib/draw640.asm"
        .include "lib/font8.asm"

;=======================================================================================
; resident tables
;=======================================================================================
rb_r:           .for i in range(256)    ; a smooth rainbow
                .byte round(127.5 + 127.5 * sin(i * pi / 128))
                .next
rb_g:           .for i in range(256)
                .byte round(127.5 + 127.5 * sin(i * pi / 128 + 2.0944))
                .next
rb_b:           .for i in range(256)
                .byte round(127.5 + 127.5 * sin(i * pi / 128 + 4.1888))
                .next
c64_r:          .for i in range(16)
                .byte FCM_PALETTE[i][0]
                .next
c64_g:          .for i in range(16)
                .byte FCM_PALETTE[i][1]
                .next
c64_b:          .for i in range(16)
                .byte FCM_PALETTE[i][2]
                .next
c64font:        .fill 512
mpal:
mpal_r:         .fill 256
mpal_g:         .fill 256
mpal_b:         .fill 256
res_end:
        .send res

;=======================================================================================
; OVL0: the effects (parts 0-5 and 7)
;=======================================================================================
        .section ovl0
        .word 0                         ; the two bytes a LOAD skips
        .logical OVL_BASE
;=======================================================================================
; text and pixel helpers for the 320x200 Full Colour screens
;=======================================================================================
; gp = the glyph of character A (ASCII upper case -> C64 screen code: A & 63)
glyph_addr:
        and #63
        sta gp
        lda #0
        sta gp+1
        asl gp
        rol gp+1
        asl gp
        rol gp+1
        asl gp
        rol gp+1
        clc
        lda gp
        adc #<c64font
        sta gp
        lda gp+1
        adc #>c64font
        sta gp+1
        rts

; big letters made of bp_sx x bp_sy blocks (draw_fill). bp_y, bp_col (glyph row 0) and
; bp_cstep (added per glyph row). big_centre: A/X = string, centred; big_print at bp_x.
big_centre:
        sta sptr
        stx sptr+1
        ldy #0
-       lda (sptr),y
        beq +
        iny
        bra -
+       sty MULTINA
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        lda bp_sx
        asl
        asl
        asl
        sta MULTINB
        sec
        lda #<320
        sbc MULTOUT
        sta bp_x
        lda #>320
        sbc MULTOUT+1
        lsr
        sta bp_x+1
        ror bp_x
        lda sptr
        ldx sptr+1
big_print:
        sta sptr
        stx sptr+1
_ch:    ldy #0
        lda (sptr),y
        bne +
        rts
+       jsr glyph_addr
        lda bp_y
        sta bp_cy
        lda bp_col
        sta bp_ccol
        lda #0
        sta bp_r
_row:   ldy bp_r
        lda (gp),y
        sta bp_bits
        lda bp_x
        sta bp_cx
        lda bp_x+1
        sta bp_cx+1
_bit:   asl bp_bits
        bcc _skip
        lda bp_cx
        sta draw_x0
        lda bp_cx+1
        sta draw_x0+1
        lda bp_cy
        sta draw_y0
        lda bp_sx
        sta draw_w
        lda #0
        sta draw_w+1
        lda bp_sy
        sta draw_h
        lda bp_ccol
        sta draw_col
        jsr draw_fill
_skip:  clc
        lda bp_cx
        adc bp_sx
        sta bp_cx
        bcc +
        inc bp_cx+1
+       lda bp_bits
        bne _bit
        clc
        lda bp_cy
        adc bp_sy
        sta bp_cy
        clc
        lda bp_ccol
        adc bp_cstep
        sta bp_ccol
        inc bp_r
        lda bp_r
        cmp #8
        bne _row
        lda bp_sx
        asl
        asl
        asl
        clc
        adc bp_x
        sta bp_x
        bcc +
        inc bp_x+1
+       inw sptr
        bra _ch

bp_x:           .word 0
bp_y:           .byte 0
bp_sx:          .byte 3
bp_sy:          .byte 3
bp_col:         .byte 1
bp_cstep:       .byte 0
bp_cx:          .word 0
bp_cy:          .byte 0
bp_ccol:        .byte 0
bp_r:           .byte 0
bp_bits:        .byte 0

; dp = back buffer address of (pl_x, pl_y)
pix_addr:
        lda pl_y
        sta dp
        lda #0
        sta dp+1
        asl dp
        rol dp+1
        asl dp
        rol dp+1
        asl dp
        rol dp+1
        lda pl_x+1
        lsr
        lda pl_x
        ror
        lsr
        lsr
        tax
        lda pl_x
        and #7
        clc
        adc fbcol_lo,x
        php
        clc
        adc dp
        sta dp
        lda fbcol_hi,x
        adc dp+1
        plp
        adc #0
        sta dp+1
        lda fb_bank
        sta dp+2
        lda #0
        sta dp+3
        rts

; a star at (pl_x, pl_y) in pl_col, only over background pixels (0 or the row colours
; 32-231): stars pass behind logos and text
plot_behind:
        jsr pix_addr
        ldz #0
        lda [dp],z
        beq _put
        cmp #32
        bcc _no
        cmp #232
        bcs _no
_put:   lda pl_col
        sta [dp],z
_no:    rts
pl_x:           .word 0
pl_y:           .byte 0
pl_col:         .byte 1

;---------------------------------------------------------------------------------------
; 2D parallax stars, 3 speeds
;---------------------------------------------------------------------------------------
NS2     = 48
stars2d_init:
        ldx #0
-       phx
        jsr rand
        plx
        sta s2x_lo,x
        phx
        jsr rand
        plx
        and #63
        clc
        adc s2x_lo,x
        sta s2x_lo,x
        lda #0
        adc #0
        sta s2x_hi,x
        phx
        jsr rand
        plx
        and #127
        clc
        adc #s2_ytop
        sta s2y,x
        txa
        and #3
        tay
        lda s2_speeds,y
        sta s2s,x
        lda s2_cols,y
        sta s2c,x
        inx
        cpx #NS2
        bne -
        rts
s2_ytop = 64
s2_speeds:      .byte 1, 2, 3, 4
s2_cols:        .byte 11, 12, 15, 1

stars2d:
        ldx #0
_s:     sec
        lda s2x_lo,x
        sbc s2s,x
        sta s2x_lo,x
        sta pl_x
        lda s2x_hi,x
        sbc #0
        bpl +
        clc                             ; off the left: back in at the right
        lda s2x_lo,x
        adc #<320
        sta s2x_lo,x
        sta pl_x
        lda #>320
        adc #$ff
+       sta s2x_hi,x
        sta pl_x+1
        lda s2y,x
        sta pl_y
        lda s2c,x
        sta pl_col
        phx
        jsr plot_behind
        plx
        inx
        cpx #NS2
        bne _s
        rts

;=======================================================================================
; PART 0: intro
;=======================================================================================
part_intro:
        jsr fcm_init
        lda #1
        sta irq_mode
        lda #0
        sta pal_count                   ; all 256 entries
        jsr mpal_reset
        jsr stars2d_init
        lda #<330
        ldx #>330
        jsr part_begin
_f:     lda #1
        jsr cache_restore
        bcc +
        jsr intro_bg
        jsr cache_save
+       jsr stars2d
        jsr logo_cycle
        jsr fcm_present
        jsr part_frame
        bcc _f
        rts

intro_bg:
        lda #0
        jsr fcm_clear
        lda #3
        sta bp_sx
        lda #5
        sta bp_sy
        lda #56
        sta bp_y
        lda #240
        sta bp_col
        lda #2
        sta bp_cstep
        lda #<t_group
        ldx #>t_group
        jsr big_centre
        lda #112
        sta ftext_y
        lda #1
        sta ftext_col
        lda #11
        sta ftext_shadow
        lda #<t_presents
        ldx #>t_presents
        jsr ftext_centre
        lda #186
        sta ftext_y
        lda #12
        sta ftext_col
        lda #0
        sta ftext_shadow
        lda #<t_intro2
        ldx #>t_intro2
        jmp ftext_centre

;=======================================================================================
; PART 1: palette copper bars, sine scroller, parallax stars
;=======================================================================================
SC_Y    = 132                           ; the wave's middle row
SC_SPEED = 3

part_main:
        jsr fcm_init
        lda #1
        sta irq_mode
        lda #0
        sta pal_count
        jsr mpal_reset
        lda #8
        sta tmp0
        ldx #16
        lda #<metal
        ldy #>metal
        jsr mpal_load
        jsr stars2d_init
        lda #0
        sta sc_pos
        sta sc_pos+1
        sta sc_ph
        lda #<9000
        ldx #>9000
        jsr part_begin
_f:     lda #2
        jsr cache_restore
        bcc +
        jsr main_bg
        jsr cache_save
+       jsr stars2d
        jsr scroller_draw
        jsr copper
        jsr logo_cycle
        jsr fcm_present
        clc
        lda sc_pos
        adc #SC_SPEED
        sta sc_pos
        bcc +
        inc sc_pos+1
+       clc
        lda sc_ph
        adc #4
        sta sc_ph
        lda sc_pos                      ; the text has run out: fade
        cmp #<(SC_LEN * 16)
        lda sc_pos+1
        sbc #>(SC_LEN * 16)
        bcc +
        lda #1
        sta pf_out
+       jsr part_frame
        bcc _f
        rts

main_bg:
        jsr bg_rows
        lda #3
        sta bp_sx
        lda #3
        sta bp_sy
        lda #10
        sta bp_y
        lda #240
        sta bp_col
        lda #2
        sta bp_cstep
        lda #<t_group
        ldx #>t_group
        jsr big_centre
        lda #42
        sta ftext_y
        lda #1
        sta ftext_col
        lda #0
        sta ftext_shadow
        lda #<t_title
        ldx #>t_title
        jmp ftext_centre

; every pixel row y of the back buffer = palette entry 32 + y
bg_rows:
        lda #0
        sta bg_c
_c:     ldx bg_c
        lda fbcol_lo,x
        sta dp
        lda fbcol_hi,x
        sta dp+1
        lda fb_bank
        sta dp+2
        lda #0
        sta dp+3
        sta bg_y
_y:     lda bg_y
        clc
        adc #32
        ldz #7
-       sta [dp],z
        dez
        bpl -
        clc
        lda dp
        adc #8
        sta dp
        bcc +
        inc dp+1
+       inc bg_y
        lda bg_y
        cmp #200
        bne _y
        inc bg_c
        lda bg_c
        cmp #40
        bne _c
        ldz #0
        rts
bg_c:           .byte 0
bg_y:           .byte 0

; the copper: a dark gradient, then 6 bars on a helix, the far ones first
copper:
        ldx #0
-       lda cb_r,x
        sta mpal_r+32,x
        lda cb_g,x
        sta mpal_g+32,x
        lda cb_b,x
        sta mpal_b+32,x
        inx
        cpx #200
        bne -
        lda #0
        sta cp_pass
_pass:  lda #0
        sta cp_k
_bar:   ldx cp_k
        lda dm_t
        asl
        clc
        adc cp_koff,x
        sta cp_a
        clc
        adc #64
        tay
        lda sin8,y                      ; cos: < 0 = the far side of the helix
        and #$80
        ldx cp_pass
        eor cp_want,x
        bne _next
        ldy cp_a
        lda ctab,y
        sec
        sbc #10
        sta cp_row
        ldx cp_k
        lda bar_off,x
        sta cp_src
        lda #21
        sta cp_n
-       ldx cp_src
        ldy cp_row
        lda bar_r,x
        sta mpal_r+32,y
        lda bar_g,x
        sta mpal_g+32,y
        lda bar_b,x
        sta mpal_b+32,y
        inc cp_src
        inc cp_row
        dec cp_n
        bne -
_next:  inc cp_k
        lda cp_k
        cmp #6
        bne _bar
        inc cp_pass
        lda cp_pass
        cmp #2
        bne _pass
        rts
cp_pass:        .byte 0
cp_k:           .byte 0
cp_a:           .byte 0
cp_row:         .byte 0
cp_src:         .byte 0
cp_n:           .byte 0
cp_want:        .byte $80, $00
cp_koff:        .byte 0, 43, 85, 128, 171, 213
bar_off:        .byte 0, 21, 42, 63, 84, 105

; the scroller: each of the 320 columns gets its own sine offset; glyphs 2x2
scroller_draw:
        lda #0
        sta sc_x
        sta sc_x+1
_col:   clc
        lda sc_pos
        adc sc_x
        sta sc_p
        lda sc_pos+1
        adc sc_x+1
        sta sc_p+1
        lda sc_p                        ; glyph column = (p >> 1) & 7
        lsr
        and #7
        tax
        lda bitmask,x
        sta sc_mask
        lda sc_p                        ; character = text[p >> 4]
        sta sptr
        lda sc_p+1
        sta sptr+1
        ldx #4
-       lsr sptr+1
        ror sptr
        dex
        bne -
        clc
        lda sptr
        adc #<sc_text
        sta sptr
        lda sptr+1
        adc #>sc_text
        sta sptr+1
        ldy #0
        lda (sptr),y
        jsr glyph_addr
        lda sc_x                        ; the row: SC_Y + sine
        asl
        clc
        adc sc_ph
        tay
        lda sin_sc,y
        clc
        adc #SC_Y
        sta pl_y
        lda sc_x
        sta pl_x
        lda sc_x+1
        sta pl_x+1
        jsr pix_addr
        ldy #0
        ldz #0
_r:     lda (gp),y
        and sc_mask
        beq _n
        lda sc_cols,y
        sta [dp],z
        tza
        clc
        adc #8
        taz
        lda sc_cols,y
        sta [dp],z
        tza
        clc
        adc #8
        taz
        bra _nx
_n:     tza
        clc
        adc #16
        taz
_nx:    iny
        cpy #8
        bne _r
        inc sc_x
        bne +
        inc sc_x+1
+       lda sc_x+1
        beq _col
        lda sc_x
        cmp #<320
        bne _col
        ldz #0
        rts
sc_pos:         .word 0
sc_ph:          .byte 0
sc_x:           .word 0
sc_p:           .word 0
sc_mask:        .byte 0
bitmask:        .byte $80, $40, $20, $10, $08, $04, $02, $01
sc_cols:        .byte 16, 17, 18, 19, 20, 21, 22, 23

;=======================================================================================
; PART 2: palette plasma + hardware sprites
;=======================================================================================
part_plasma:
        jsr fcm_init
        lda #1
        sta irq_mode
        lda #0
        sta pal_count
        jsr mpal_reset
        lda #<750
        ldx #>750
        jsr part_begin
        jsr plasma_draw
        lda #0                          ; title bands
        sta draw_x0
        sta draw_x0+1
        sta draw_y0
        sta draw_col
        lda #<320
        sta draw_w
        lda #>320
        sta draw_w+1
        lda #12
        sta draw_h
        jsr draw_fill
        lda #188
        sta draw_y0
        jsr draw_fill
        lda #2
        sta ftext_y
        lda #1
        sta ftext_col
        lda #0
        sta ftext_shadow
        lda #<t_plasma1
        ldx #>t_plasma1
        jsr ftext_centre
        lda #190
        sta ftext_y
        lda #15
        sta ftext_col
        lda #<t_plasma2
        ldx #>t_plasma2
        jsr ftext_centre
        jsr fcm_present
        jsr sprites_init
_f:     lda dm_t
        asl
        clc
        adc dm_t
        sta rb_ph
        lda #1
        sta rb_mul
        ldx #16
        ldy #240
        jsr rainbow_fill
        jsr sprites_move
        jsr wait_frame
        jsr part_frame
        bcc _f
        lda #0
        sta SPR_ENABLE
        sta SPR_YEXP
        rts

; v = xt[x] + yt[y] + dt[x + y] + et[x - y + 199], 0..252 -> entries 16..252
plasma_draw:
        lda #0
        sta pc_c
_c:     ldx pc_c
        lda fbcol_lo,x
        sta dp
        lda fbcol_hi,x
        sta dp+1
        lda fb_bank
        sta dp+2
        lda #0
        sta dp+3
        lda pc_c                        ; x0 = c * 8
        asl
        asl
        asl
        sta pc_x0
        lda #0
        rol
        sta pc_x0+1
        clc                             ; p_x = xt + x0, p_d = dt + x0, p_e = et + x0 + 199
        lda #<xt
        adc pc_x0
        sta p_x
        lda #>xt
        adc pc_x0+1
        sta p_x+1
        clc
        lda #<dt
        adc pc_x0
        sta p_d
        lda #>dt
        adc pc_x0+1
        sta p_d+1
        clc
        lda #<(et + 199)
        adc pc_x0
        sta p_e
        lda #>(et + 199)
        adc pc_x0+1
        sta p_e+1
        lda #0
        sta pc_y
_y:     ldx pc_y
        lda yt,x
        sta pc_yv
        ldy #0
        ldz #0
-       lda (p_x),y
        clc
        adc pc_yv
        adc (p_d),y
        adc (p_e),y
        tax
        lda pmap,x
        sta [dp],z
        iny
        inz
        cpy #8
        bne -
        clc
        lda dp
        adc #8
        sta dp
        bcc +
        inc dp+1
+       inw p_d
        lda p_e
        bne +
        dec p_e+1
+       dec p_e
        inc pc_y
        lda pc_y
        cmp #200
        bne _y
        inc pc_c
        lda pc_c
        cmp #40
        beq +
        jmp _c
+       ldz #0
        rts
pc_c:           .byte 0
pc_x0:          .word 0
pc_y:           .byte 0
pc_yv:          .byte 0

; 8 sprites: letters of t_sprites, the ROM glyph scaled 3x across, 2x down
sprites_init:
        jsr hws_init
        lda #0
        sta sp_i
_s:     ldx sp_i
        lda t_sprites,x
        jsr glyph_addr
        lda sp_i                        ; sptr = the shape
        asl
        asl
        asl
        asl
        asl
        asl
        clc
        adc #<spr_shapes
        sta sptr
        lda sp_i
        lsr
        lsr
        adc #>spr_shapes
        sta sptr+1
        ldy #63
        lda #0
-       sta (sptr),y
        dey
        bpl -
        lda #6                          ; first row written: 2 (byte 6)
        sta sp_o
        lda #0
        sta sp_r
_row:   ldy sp_r
        lda (gp),y
        sta sp_bits
        ldx #8
-       asl sp_bits                     ; each bit 3 times into e0 e1 e2
        lda #0
        rol
        sta sp_b
        .rept 3
        lda sp_b
        lsr
        rol sp_e+2
        rol sp_e+1
        rol sp_e
        .endrept
        dex
        bne -
        ldy sp_o
        ldx #2                          ; two rows the same
-       lda sp_e
        sta (sptr),y
        iny
        lda sp_e+1
        sta (sptr),y
        iny
        lda sp_e+2
        sta (sptr),y
        iny
        dex
        bne -
        sty sp_o
        inc sp_r
        lda sp_r
        cmp #8
        bne _row
        ldx sp_i
        lda sptr
        ldy sptr+1
        jsr hws_shape
        ldx sp_i
        lda sp_colours,x
        jsr hws_colour
        ldx sp_i
        jsr hws_on
        inc sp_i
        lda sp_i
        cmp #8
        beq +
        jmp _s
+       lda #$ff
        sta SPR_YEXP
        rts
sp_i:           .byte 0
sp_o:           .byte 0
sp_r:           .byte 0
sp_bits:        .byte 0
sp_b:           .byte 0
sp_e:           .fill 3
sp_colours:     .byte 1, 15, 1, 15, 1, 15, 1, 15

sprites_move:
        lda #0
        sta sp_i
-       ldx sp_i
        lda dm_t
        asl
        clc
        adc sp_phx,x
        tay
        lda sin8,y                      ; +-15 px sway
        cmp #$80
        ror
        cmp #$80
        ror
        cmp #$80
        ror
        sta tmp0
        clc
        adc sp_x0,x
        sta hws_x
        lda tmp0
        and #$80
        beq +
        lda #$ff
+       adc #0
        sta hws_x+1
        clc
        lda hws_x
        adc #16
        sta hws_x
        bcc +
        inc hws_x+1
+       lda dm_t
        asl
        asl
        clc
        adc sp_phy,x
        tay
        lda sp_ytab,y
        sta hws_y
        lda #0
        sta hws_y+1
        jsr hws_place
        inc sp_i
        lda sp_i
        cmp #8
        bne -
        rts
sp_x0:          .byte 6, 41, 76, 111, 146, 181, 216, 251    ; (+ 16)
sp_phx:         .byte 0, 32, 64, 96, 128, 160, 192, 224
sp_phy:         .byte 0, 20, 40, 60, 80, 100, 120, 140

;=======================================================================================
; PART 3: vectors in a 3D starfield
;=======================================================================================
part_vector:
        jsr fcm_init
        lda #1
        sta irq_mode
        lda #0
        sta pal_count
        jsr mpal_reset
        jsr stars3d_init
        lda #0
        sta ang
        sta ang+1
        sta ang+2
        lda #<900
        ldx #>900
        jsr part_begin
_f:     lda #0
        jsr fcm_clear
        jsr stars3d
        lda ang                         ; the cube
        sta rx
        lda ang+1
        sta ry
        lda ang+2
        sta rz
        lda #<cube_v
        sta ob_v
        lda #>cube_v
        sta ob_v+1
        lda #8
        sta ob_nv
        lda #<cube_e
        sta ob_e
        lda #>cube_e
        sta ob_e+1
        lda #12
        sta ob_ne
        lda #240
        sta ob_ecol
        lda #1
        sta ob_vcol
        jsr obj_draw
        lda #0                          ; the octahedron, the other way round
        sec
        sbc ang+1
        sta rx
        lda ang
        asl
        sta ry
        lda #0
        sec
        sbc ang+2
        sta rz
        lda #<octa_v
        sta ob_v
        lda #>octa_v
        sta ob_v+1
        lda #6
        sta ob_nv
        lda #<octa_e
        sta ob_e
        lda #>octa_e
        sta ob_e+1
        lda #12
        sta ob_ne
        lda #248
        sta ob_ecol
        lda #10
        sta ob_vcol
        jsr obj_draw
        lda #4
        sta ftext_y
        lda #1
        sta ftext_col
        lda #11
        sta ftext_shadow
        lda #<t_vec1
        ldx #>t_vec1
        jsr ftext_centre
        lda #188
        sta ftext_y
        lda #15
        sta ftext_col
        lda #<t_vec2
        ldx #>t_vec2
        jsr ftext_centre
        jsr logo_cycle
        jsr fcm_present
        inc ang
        lda ang+1
        clc
        adc #2
        sta ang+1
        lda ang+2
        clc
        adc #3
        sta ang+2
        jsr part_frame
        bcs +
        jmp _f
+       rts
ang:            .fill 3

; signed 16-bit sm_a * sm_b in the hardware multiplier (the low 32 bits of a product of
; sign-extended numbers are right whatever the signs)
smul:
        lda sm_a
        sta MULTINA
        lda sm_a+1
        sta MULTINA+1
        ldx #0
        lda sm_a+1
        bpl +
        dex
+       stx MULTINA+2
        stx MULTINA+3
        lda sm_b
        sta MULTINB
        lda sm_b+1
        sta MULTINB+1
        ldx #0
        lda sm_b+1
        bpl +
        dex
+       stx MULTINB+2
        stx MULTINB+3
        rts
; sm_r = (sm_a * sm_b) >> 7
smul7:
        jsr smul
        lda MULTOUT
        asl
        lda MULTOUT+1
        rol
        sta sm_r
        lda MULTOUT+2
        rol
        sta sm_r+1
        rts
sm_a:           .word 0
sm_b:           .word 0
sm_r:           .word 0

MUL7    .macro a, b, dst
        lda \a
        sta sm_a
        lda \a+1
        sta sm_a+1
        lda \b
        sta sm_b
        lda \b+1
        sta sm_b+1
        jsr smul7
        lda sm_r
        sta \dst
        lda sm_r+1
        sta \dst+1
        .endm
ADDW    .macro dst, a, b
        clc
        lda \a
        adc \b
        sta \dst
        lda \a+1
        adc \b+1
        sta \dst+1
        .endm
SUBW    .macro dst, a, b
        sec
        lda \a
        sbc \b
        sta \dst
        lda \a+1
        sbc \b+1
        sta \dst+1
        .endm
; A = signed byte -> word at dst
SEXT    .macro dst
        sta \dst
        and #$80
        beq +
        lda #$ff
+       sta \dst+1
        .endm

; rotate (vx, vy, vz) about X, Y and Z -> (x3, y3, z3)
rotate:
        #MUL7 vy, cxw, t1
        #MUL7 vz, sxw, t2
        #SUBW y1, t1, t2
        #MUL7 vy, sxw, t1
        #MUL7 vz, cxw, t2
        #ADDW z1, t1, t2
        #MUL7 vx, cyw, t1
        #MUL7 z1, syw, t2
        #ADDW x2, t1, t2
        #MUL7 z1, cyw, t1
        #MUL7 vx, syw, t2
        #SUBW z3, t1, t2
        #MUL7 x2, czw, t1
        #MUL7 y1, szw, t2
        #SUBW x3, t1, t2
        #MUL7 x2, szw, t1
        #MUL7 y1, czw, t2
        #ADDW y3, t1, t2
        rts

; an object: ob_v (nv x 3 signed bytes), ob_e (ne x 2 vertex numbers), rx/ry/rz,
; ob_ecol (edge e in ob_ecol + (e & 7)), ob_vcol (vertex bobs)
obj_draw:
        ldy rx
        lda sin8,y
        #SEXT sxw
        tya
        clc
        adc #64
        tay
        lda sin8,y
        #SEXT cxw
        ldy ry
        lda sin8,y
        #SEXT syw
        tya
        clc
        adc #64
        tay
        lda sin8,y
        #SEXT cyw
        ldy rz
        lda sin8,y
        #SEXT szw
        tya
        clc
        adc #64
        tay
        lda sin8,y
        #SEXT czw
        lda #0
        sta ob_i
        sta ob_o
_v:     ldy ob_o
        lda (ob_v),y
        #SEXT vx
        iny
        lda (ob_v),y
        #SEXT vy
        iny
        lda (ob_v),y
        #SEXT vz
        iny
        sty ob_o
        jsr rotate
        lda z3                          ; perspective: f = persp[z + 128]
        clc
        adc #128
        tay
        ldx ob_i
        sta pdep,x
        lda persp_lo,y
        sta sm_b
        lda persp_hi,y
        sta sm_b+1
        lda x3
        sta sm_a
        lda x3+1
        sta sm_a+1
        jsr smul
        ldx ob_i
        clc
        lda MULTOUT+1
        adc #160
        sta pxl,x
        lda MULTOUT+2
        adc #0
        sta pxh,x
        lda y3
        sta sm_a
        lda y3+1
        sta sm_a+1
        jsr smul
        ldx ob_i
        clc
        lda MULTOUT+1
        adc #100
        sta pyv,x
        inc ob_i
        lda ob_i
        cmp ob_nv
        bne _v
        ; edges
        lda #0
        sta ob_i
        sta ob_o
_e:     ldy ob_o
        lda (ob_e),y
        tax
        lda pxl,x
        sta draw_x0
        lda pxh,x
        sta draw_x0+1
        lda pyv,x
        sta draw_y0
        iny
        lda (ob_e),y
        tax
        iny
        sty ob_o
        lda pxl,x
        sta draw_x1
        lda pxh,x
        sta draw_x1+1
        lda pyv,x
        sta draw_y1
        lda ob_i
        and #7
        clc
        adc ob_ecol
        sta draw_col
        jsr fline
        inc ob_i
        lda ob_i
        cmp ob_ne
        bne _e
        ; vertex bobs, bigger when nearer
        lda #0
        sta ob_i
_b:     ldx ob_i
        lda pxl,x
        sta draw_x0
        lda pxh,x
        sta draw_x0+1
        lda pyv,x
        sta draw_y0
        lda #0
        sec
        sbc pdep,x                      ; 256 - depth index: 33 far .. 223 near
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr                             ; 0..3
        clc
        adc #1
        sta draw_r
        lda ob_vcol
        sta draw_col
        jsr draw_disc
        inc ob_i
        lda ob_i
        cmp ob_nv
        bne _b
        rts

; the vectors' own line: (draw_x0, draw_y0) - (draw_x1, draw_y1) in draw_col, both ends
; on screen. Bresenham stepping a pointer through the column-major buffer: +-1 inside a
; character column, +-(FB_COL_BYTES - 7) across one, +-8 a row. About 4x draw_line.
fline:
        lda draw_x0
        sta pl_x
        and #7
        sta fl_xs
        lda draw_x0+1
        sta pl_x+1
        lda draw_y0
        sta pl_y
        jsr pix_addr
        lda #1
        sta fl_sx
        sec
        lda draw_x1
        sbc draw_x0
        sta fl_dx
        lda draw_x1+1
        sbc draw_x0+1
        sta fl_dx+1
        bpl +
        lda #$ff
        sta fl_sx
        sec
        lda #0
        sbc fl_dx
        sta fl_dx
        lda #0
        sbc fl_dx+1
        sta fl_dx+1
+       lda #1
        sta fl_sy
        sec
        lda draw_y1
        sbc draw_y0
        bcs +
        eor #$ff
        inc a
        ldx #$ff
        stx fl_sy
+       sta fl_dy
        ldz #0
        lda fl_dx+1                     ; dx >= dy: x is the long axis
        bne _xmaj
        lda fl_dx
        cmp fl_dy
        bcs _xmaj
        ; y long: dy steps, x stepped when the error goes negative
        lda fl_dy
        sta fl_n
        lsr
        sta fl_err
        lda #0
        sta fl_err+1
_yl:    lda draw_col
        sta [dp],z
        lda fl_n
        beq _done
        dec fl_n
        sec
        lda fl_err
        sbc fl_dx
        sta fl_err
        lda fl_err+1
        sbc fl_dx+1
        sta fl_err+1
        bpl +
        clc
        lda fl_err
        adc fl_dy
        sta fl_err
        lda fl_err+1
        adc #0
        sta fl_err+1
        jsr fl_xstep
+       jsr fl_ystep
        bra _yl
_done:  rts
_xmaj:  lda fl_dx
        sta fl_n
        lda fl_dx+1
        sta fl_n+1
        lsr
        sta fl_err+1
        lda fl_dx
        ror
        sta fl_err
_xl:    lda draw_col
        sta [dp],z
        lda fl_n
        ora fl_n+1
        beq _done
        lda fl_n
        bne +
        dec fl_n+1
+       dec fl_n
        sec
        lda fl_err
        sbc fl_dy
        sta fl_err
        lda fl_err+1
        sbc #0
        sta fl_err+1
        bpl +
        clc
        lda fl_err
        adc fl_dx
        sta fl_err
        lda fl_err+1
        adc fl_dx+1
        sta fl_err+1
        jsr fl_ystep
+       jsr fl_xstep
        bra _xl

fl_xstep:
        lda fl_sx
        bmi _left
        lda fl_xs
        cmp #7
        beq _rcol
        inc fl_xs
        inw dp
        rts
_rcol:  lda #0
        sta fl_xs
        clc
        lda dp
        adc #<(FB_COL_BYTES - 7)
        sta dp
        lda dp+1
        adc #>(FB_COL_BYTES - 7)
        sta dp+1
        rts
_left:  lda fl_xs
        beq _lcol
        dec fl_xs
        dew dp
        rts
_lcol:  lda #7
        sta fl_xs
        sec
        lda dp
        sbc #<(FB_COL_BYTES - 7)
        sta dp
        lda dp+1
        sbc #>(FB_COL_BYTES - 7)
        sta dp+1
        rts
fl_ystep:
        lda fl_sy
        bmi _up
        clc
        lda dp
        adc #8
        sta dp
        bcc +
        inc dp+1
+       rts
_up:    sec
        lda dp
        sbc #8
        sta dp
        bcs +
        dec dp+1
+       rts
fl_dx:          .word 0
fl_dy:          .byte 0
fl_sx:          .byte 0
fl_sy:          .byte 0
fl_xs:          .byte 0
fl_n:           .word 0
fl_err:         .word 0

rx:             .byte 0
ry:             .byte 0
rz:             .byte 0
ob_v            = p_x                   ; (base page: the plasma's pointers)
ob_e            = p_d
ob_nv:          .byte 0
ob_ne:          .byte 0
ob_ecol:        .byte 0
ob_vcol:        .byte 0
ob_i:           .byte 0
ob_o:           .byte 0
sxw:            .word 0
cxw:            .word 0
syw:            .word 0
cyw:            .word 0
szw:            .word 0
czw:            .word 0
vx:             .word 0
vy:             .word 0
vz:             .word 0
t1:             .word 0
t2:             .word 0
y1:             .word 0
z1:             .word 0
x2:             .word 0
x3:             .word 0
y3:             .word 0
z3:             .word 0
pxl:            .fill 8
pxh:            .fill 8
pyv:            .fill 8
pdep:           .fill 8

CV = 55
cube_v:         .char -CV,-CV,-CV,  CV,-CV,-CV,  CV,CV,-CV,  -CV,CV,-CV
                .char -CV,-CV,CV,   CV,-CV,CV,   CV,CV,CV,   -CV,CV,CV
cube_e:         .byte 0,1, 1,2, 2,3, 3,0, 4,5, 5,6, 6,7, 7,4, 0,4, 1,5, 2,6, 3,7
OV = 32
octa_v:         .char OV,0,0, -OV,0,0, 0,OV,0, 0,-OV,0, 0,0,OV, 0,0,-OV
octa_e:         .byte 0,2, 2,1, 1,3, 3,0, 0,4, 2,4, 1,4, 3,4, 0,5, 2,5, 1,5, 3,5

;---------------------------------------------------------------------------------------
; 3D stars flying at the viewer
;---------------------------------------------------------------------------------------
NS3     = 100
stars3d_init:
        ldx #0
-       phx
        jsr rand
        plx
        sta s3x,x
        phx
        jsr rand
        plx
        sta s3y,x
        phx
        jsr rand
        plx
        ora #16
        sta s3z,x
        inx
        cpx #NS3
        bne -
        rts

stars3d:
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+2
        sta MULTINB+3
        ldx #0
_s:     lda s3z,x
        sec
        sbc #3
        cmp #8
        bcs +
        phx                             ; too near: a new star far away
        jsr rand
        plx
        sta s3x,x
        phx
        jsr rand
        plx
        sta s3y,x
        lda #255
+       sta s3z,x
        tay
        lda rec_lo,y
        sta MULTINB
        lda rec_hi,y
        sta MULTINB+1
        lda s3x,x                       ; x
        bpl +
        eor #$ff
        inc a
+       sta MULTINA
        lda MULTOUT+2
        bne _no
        lda MULTOUT+1
        cmp #160
        bcs _no
        sta tmp0
        lda s3x,x
        bmi +
        lda #160
        clc
        adc tmp0
        sta pl_x
        lda #0
        adc #0
        sta pl_x+1
        bra _y
+       lda #160
        sec
        sbc tmp0
        sta pl_x
        lda #0
        sta pl_x+1
_y:     lda s3y,x
        bpl +
        eor #$ff
        inc a
+       sta MULTINA
        lda MULTOUT+2
        bne _no
        lda MULTOUT+1
        cmp #100
        bcs _no
        sta tmp0
        lda s3y,x
        bmi +
        lda #100
        clc
        adc tmp0
        bra ++
+       lda #100
        sec
        sbc tmp0
+       sta pl_y
        lda s3z,x
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        tay
        lda s3_cols,y
        sta pl_col
        phx
        jsr plot_behind
        plx
_no:    inx
        cpx #NS3
        beq +
        jmp _s
+       rts
s3_cols:        .byte 1, 15, 12, 11

;=======================================================================================
; PART 4: RRB bobs
;=======================================================================================
NB      = 24
part_rrb:
        jsr rrb_init
        lda #0
        sta BORDERCOL
        sta BACKCOL
        lda #2
        sta irq_mode
        lda #0
        sta pal_count
        jsr mpal_reset
        lda #80
        sta tmp0
        ldx #48
        lda #<ballpal
        ldy #>ballpal
        jsr mpal_load
        lda #<$29000                    ; text cells: the C64 font in the ROM image
        sta VIC4_CHARPTR
        lda #>$29000
        sta VIC4_CHARPTR+1
        lda #`$29000
        sta VIC4_CHARPTR+2
        ; 5 colour sets of the bob at the 8 pixel offsets
        lda #0
        sta rb_k
_set:   lda #<ball_pic
        sta ptr0
        lda #>ball_pic
        sta ptr0+1
        lda #0
        sta ptr0+2
        sta ptr0+3
        ldx rb_k
        lda bset_lo,x
        sta ptr1
        lda bset_hi,x
        sta ptr1+1
        lda #`BALLS
        sta ptr1+2
        lda #0
        sta ptr1+3
        lda #2
        sta rrb_obj_h
        lda rb_k
        asl
        asl
        asl
        asl
        sta rrb_shift_add
        jsr rrb_make_shifts
        inc rb_k
        lda rb_k
        cmp #5
        bne _set
        ; the background characters
        lda #<bgchars
        sta ptr1
        lda #>bgchars
        sta ptr1+1
        lda #0
        sta ptr1+2
        sta ptr1+3
        sta ptr2+3
        lda #<BGCH
        sta ptr2
        lda #>BGCH
        sta ptr2+1
        lda #`BGCH
        sta ptr2+2
        lda #128
        sta tmp5
        lda #0
        sta tmp5+1
        jsr dma_copy_far
        ; the template: a checker of the two, text rows at the top and bottom
        lda #0
        sta rrb_cflags
        sta rrb_ccol
        sta rb_row
_tr:    lda #0
        sta rb_col
_tc:    lda rb_row
        eor rb_col
        and #1
        clc
        adc #<(BGCH / 64)
        sta rrb_char
        lda #>(BGCH / 64)
        sta rrb_char+1
        ldx rb_col
        ldy rb_row
        jsr rrb_bg_set
        inc rb_col
        lda rb_col
        cmp #40
        bne _tc
        inc rb_row
        lda rb_row
        cmp #25
        bne _tr
        lda #0
        ldx #<t_rrb1
        ldy #>t_rrb1
        jsr rrb_text_row
        lda #24
        ldx #<t_rrb2
        ldy #>t_rrb2
        jsr rrb_text_row
        lda #<900
        ldx #>900
        jsr part_begin
_f:     jsr rrb_begin
        lda #0
        sta rb_k
_b:     ldx rb_k
        lda dm_t
        asl
        clc
        adc bob_phx,x
        tay
        lda xs_lo,y
        sta rrb_x
        lda xs_hi,y
        sta rrb_x+1
        lda dm_t
        sta tmp0
        asl
        clc
        adc tmp0
        clc
        adc bob_phy,x
        tay
        lda ys_tab,y
        sta rrb_y
        lda #0
        sta rrb_y+1
        lda bob_set,x
        tay
        lda bchar_lo,y
        sta rrb_char
        lda bchar_hi,y
        sta rrb_char+1
        lda #2
        sta rrb_obj_h
        lda #0
        sta rrb_cflags
        sta rrb_ccol
        jsr rrb_put_obj
        inc rb_k
        lda rb_k
        cmp #NB
        bne _b
        jsr rrb_flip
        lda dm_t                        ; the background flows: entries 32-47
        sta tmp0
        ldx #0
-       txa
        clc
        adc tmp0
        and #15
        tay
        lda bgramp_r,y
        sta mpal_r+32,x
        lda bgramp_g,y
        sta mpal_g+32,x
        lda bgramp_b,y
        sta mpal_b+32,x
        inx
        cpx #16
        bne -
        jsr wait_frame
        jsr part_frame
        bcs +
        jmp _f
+       rts

; A = row, X/Y = 40-character text: ROM font cells, white
rrb_text_row:
        sta rb_row
        stx sptr
        sty sptr+1
        lda #0
        sta rb_col
        sta rrb_cflags
        sta rrb_char+1
        lda #1
        sta rrb_ccol
-       ldy rb_col
        lda (sptr),y
        and #63
        sta rrb_char
        ldx rb_col
        ldy rb_row
        jsr rrb_bg_set
        inc rb_col
        lda rb_col
        cmp #40
        bne -
        rts
rb_k:           .byte 0
rb_row:         .byte 0
rb_col:         .byte 0
bset_lo:        .for k in range(5)
                .byte <(BALLS + k * $c00)
                .next
bset_hi:        .for k in range(5)
                .byte >(BALLS + k * $c00)
                .next
bchar_lo:       .for k in range(5)
                .byte <(BALLS / 64 + k * BALL_SET_CHARS)
                .next
bchar_hi:       .for k in range(5)
                .byte >(BALLS / 64 + k * BALL_SET_CHARS)
                .next
bob_phx:        .for i in range(NB)
                .byte i * 10
                .next
bob_phy:        .for i in range(NB)
                .byte i * 11
                .next
bob_set:        .for i in range(NB)
                .byte i % 5
                .next

;=======================================================================================
; PART 5: 640x400 in 16 colours, a moire sunburst
;=======================================================================================
HL_STEP = 4
part_hires:
        lda #0
        sta irq_mode
        lda #16
        sta pal_count
        jsr mpal_reset
        lda #255                        ; entry 15 stays white
        sta mpal_r+15
        sta mpal_g+15
        sta mpal_b+15
        lda #<850
        ldx #>850
        jsr part_begin
        jsr f640_init
        lda #0
        sta f640_fill
        jsr f640_clear
        jsr d6_clip_all
        lda #0
        sta hl_p
        sta hl_p+1
        sta hl_n
        sta hl_done
_f:     lda hl_done
        bne _cyc
        ldx #6
-       phx
        jsr hires_line
        plx
        lda hl_done
        bne +
        dex
        bne -
        bra _cyc
+       jsr hires_box
_cyc:   lda dm_t
        asl
        asl
        sta rb_ph
        lda #18
        sta rb_mul
        ldx #1
        ldy #14
        jsr rainbow_fill
        jsr wait_frame
        jsr part_frame
        bcc _f
        rts

; the next line from the centre to the border point hl_p
hires_line:
        lda #<320
        sta d6_x
        lda #>320
        sta d6_x+1
        lda #<200
        sta d6_y
        lda #>200
        sta d6_y+1
        ; perimeter position -> (d6_x1, d6_y1)
        lda hl_p+1
        cmp #>640
        bcc _top
        bne +
        lda hl_p
        cmp #<640
        bcc _top
+       lda hl_p+1
        cmp #>1040
        bcc _right
        bne +
        lda hl_p
        cmp #<1040
        bcc _right
+       lda hl_p+1
        cmp #>1680
        bcc _bottom
        bne _left
        lda hl_p
        cmp #<1680
        bcc _bottom
_left:  lda #0
        sta d6_x1
        sta d6_x1+1
        sec
        lda #<2079
        sbc hl_p
        sta d6_y1
        lda #>2079
        sbc hl_p+1
        sta d6_y1+1
        bra _draw
_top:   lda hl_p
        sta d6_x1
        lda hl_p+1
        sta d6_x1+1
        lda #0
        sta d6_y1
        sta d6_y1+1
        bra _draw
_right: lda #<639
        sta d6_x1
        lda #>639
        sta d6_x1+1
        sec
        lda hl_p
        sbc #<640
        sta d6_y1
        lda hl_p+1
        sbc #>640
        sta d6_y1+1
        bra _draw
_bottom:
        sec
        lda #<1679
        sbc hl_p
        sta d6_x1
        lda #>1679
        sbc hl_p+1
        sta d6_x1+1
        lda #<399
        sta d6_y1
        lda #>399
        sta d6_y1+1
_draw:  ldx hl_n                        ; colours 1-14 in turn
        inx
        cpx #15
        bcc +
        ldx #1
+       stx hl_n
        stx d6_col
        jsr d6_line_in
        clc
        lda hl_p
        adc #HL_STEP
        sta hl_p
        bcc +
        inc hl_p+1
+       lda hl_p
        cmp #<2080
        lda hl_p+1
        sbc #>2080
        bcc +
        lda #1
        sta hl_done
+       rts
hl_p:           .word 0
hl_n:           .byte 0
hl_done:        .byte 0

hires_box:
        lda #<208
        sta d6_x
        lda #>208
        sta d6_x+1
        lda #<431
        sta d6_x1
        lda #>431
        sta d6_x1+1
        lda #<170
        sta d6_y
        lda #0
        sta d6_y+1
        sta d6_y1+1
        lda #<229
        sta d6_y1
        lda #0
        sta d6_col
        jsr d6_fill
        lda #15
        sta d6_col
        jsr d6_frame
        lda #0
        sta d6_bg
        lda #15
        sta d6_col
        lda #180
        sta d6_y
        lda #0
        sta d6_y+1
        lda #(80 - len(T_HI1)) / 2
        sta d6_tc
        lda #<t_hi1
        ldx #>t_hi1
        jsr d6_text
        lda #196
        sta d6_y
        lda #(80 - len(T_HI2)) / 2
        sta d6_tc
        lda #<t_hi2
        ldx #>t_hi2
        jsr d6_text
        lda #212
        sta d6_y
        lda #(80 - len(T_HI3)) / 2
        sta d6_tc
        lda #<t_hi3
        ldx #>t_hi3
        jmp d6_text

;=======================================================================================
; PART 6: the end scroller, 80x50 text
;=======================================================================================
END_SPEED = 7                           ; frames a line
part_end:
        lda #0
        sta irq_mode
        lda #16
        sta pal_count
        jsr mpal_reset
        lda #$ff
        ldx #$7f
        jsr part_begin
        lda #50
        sta text_rows
        lda #0
        sta text_colour
        lda #80
        jsr text_init
        ldx #49
        ldy #0
        jsr text_goto
        lda #<end_text
        sta en_p
        lda #>end_text
        sta en_p+1
        lda #0
        sta en_t
        sta en_line
        lda #30                         ; hold at the end before fading
        sta en_hold
_f:     inc en_t
        lda en_t
        cmp #END_SPEED
        bcc _w
        lda #0
        sta en_t
        jsr end_line
_w:     jsr wait_frame
        jsr part_frame
        bcc _f
        rts

; print the next line of end_text (13 ends a line, 0 the text) and scroll
end_line:
        lda en_p
        sta sptr
        lda en_p+1
        sta sptr+1
        ldy #0
        lda (sptr),y
        bne +
        dec en_hold                     ; the end: hold, then fade
        bne _r
        lda #1
        sta pf_out
_r:     rts
+       ldx en_line
        lda end_cols,x
        sta text_colour
        inx
        cpx #END_NCOLS
        bcc +
        ldx #0
+       stx en_line
        lda #13
        jsr putc
_c:     ldy #0
        lda (sptr),y
        beq _done
        inw sptr
        cmp #13
        beq _done
        jsr putc
        bra _c
_done:  lda sptr
        sta en_p
        lda sptr+1
        sta en_p+1
        rts
en_p:           .word 0
en_t:           .byte 0
en_line:        .byte 0
en_hold:        .byte 0
end_cols:       .byte 1, 15, 7, 13, 3, 14, 4, 10, 8, 7, 15
END_NCOLS       = * - end_cols

;=======================================================================================
; text
;=======================================================================================
t_group:        .null "NIBBLE SWAP"
t_presents:     .null "PRESENTS  -  FORTY MEGAHERTZ"
t_intro2:       .null "A MEGA65 DEMO IN PURE 45GS02"
t_title:        .null "-  FORTY MEGAHERTZ  -"
t_plasma1:      .null "PALETTE PLASMA  -  ZERO CPU PER FRAME"
t_plasma2:      .null "8 HARDWARE SPRITES ON TOP"
t_vec1:         .null "REAL TIME 3D VECTORS"
t_vec2:         .null "ROTATED BY THE HARDWARE MULTIPLIER"
t_sprites:      .text "MEGADEMO"
t_rrb1:         .text "  RRB BOBS: THE VIC-IV DRAWS THEM ALL   "
t_rrb2:         .text "  24 OBJECTS  -  NO BLITTING  -  NO CPU "
T_HI1           = "640 X 400 IN 16 COLOURS"
T_HI2           = "NIBBLE COLOUR MODE, 128,000 BYTES"
T_HI3           = "DRAWN LINE BY LINE WITH DRAW640"
t_hi1:          .null T_HI1
t_hi2:          .null T_HI2
t_hi3:          .null T_HI3

sc_text:        .fill 20, 32
        .text "YO! NIBBLE SWAP IS BACK WITH FORTY MEGAHERTZ, A FRESH SLICE OF 45GS02 "
        .text "MADNESS FOR THE MEGA65...   THOSE COPPER BARS? THERE IS NO COPPER HERE, "
        .text "MATE: EVERY PIXEL ROW OF THE BACKGROUND HAS ITS OWN PALETTE ENTRY, AND WE "
        .text "REWRITE 200 OF THEM EVERY FRAME...   THIS WAVY SCROLLER IS PLOTTED COLUMN "
        .text "BY COLUMN, 320 SINE OFFSETS A FRAME, AND THE CPU IS STILL YAWNING...   "
        .text "THE STARS PASS BEHIND THE LOGO BECAUSE WE PEEK BEFORE WE POKE...   "
        .text "THE BACKGROUND COMES BACK FROM ATTIC RAM WITH ONE DMA JOB A FRAME...   "
        .text "STAY TUNED FOR PLASMA, VECTORS, RRB BOBS, A HI-RES SCREEN THE BREADBIN "
        .text "COULD ONLY DREAM OF, AND A DESKTOP THAT DRIVES ITSELF...   NO MUSIC THIS TIME, SO HUM ALONG...   "
        .text "PRESS FIRE IF YOU ARE BORED, WE WON'T TELL ANYONE...   "
SC_LEN          = * - sc_text
        .fill 24, 32
        .byte 0

end_text:
        .text 13, 13
        .text "                              F O R T Y   M E G A H E R T Z", 13
        .text 13
        .text "                          a  NIBBLE SWAP  production, 2026", 13
        .text 13, 13
        .text "                    code ..................... bitshift", 13
        .text "                    graphics ................. sin(), sqrt() and the assembler", 13
        .text "                    music .................... your own humming", 13
        .text "                    tools .................... 64tass, c1541, Xemu", 13
        .text 13, 13
        .text "                    what you just saw:", 13
        .text 13
        .text "      intro ..... big blocky letters (draw_fill) and stars that go behind them", 13
        .text "      bars ...... 200 palette entries rewritten a frame, one per pixel row", 13
        .text "      scroller .. 320 columns, each with its own sine offset", 13
        .text "      plasma .... computed once, animated only by rotating the palette", 13
        .text "      sprites ... 8 hardware sprites built from the ROM font at run time", 13
        .text "      vectors ... 16-bit rotation on the hardware multiplier, 100 3D stars", 13
        .text "      bobs ...... 24 objects drawn by the VIC-IV's raster rewrite buffer", 13
        .text "      hi-res .... 640x400 nibble colour mode, a moire spun by the palette", 13
        .text "      desktop ... lib/gui at 640x400, driven by a script, swapped in as an overlay", 13
        .text "      this ...... 80 x 50 text, scrolled by DMA", 13
        .text 13, 13
        .text "                    greetings fly out to:", 13
        .text 13
        .text "             everyone still writing 6502 assembly in 2026", 13
        .text "             the people who built the MEGA65 and its emulators", 13
        .text "             all the sceners who made us stay up far too late", 13
        .text "             and you, for watching right to the end", 13
        .text 13, 13
        .text "                    no cycles were wasted in the making of this demo.", 13
        .text "                    (that's a lie. we wasted loads.)", 13
        .text 13, 13, 13
        .text "                                 T H E   E N D", 13
        .text 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13
        .byte 0


        .include "lib/video_fcm.asm"
        .include "lib/draw.asm"
        .include "lib/fcm_text.asm"
        .include "lib/fcm_cache.asm"
        .include "lib/rrb.asm"
        .include "lib/text.asm"

;=======================================================================================
; tables (made by the assembler)
;=======================================================================================
sin8:           .for i in range(256)    ; signed sine, +-127
                .char round(127 * sin(i * pi / 128))
                .next
sin_sc:         .for i in range(256)    ; the scroller's wave, +-22
                .char round(22 * sin(i * pi / 128))
                .next
ctab:           .for i in range(256)    ; copper bar centres
                .byte round(100 + 85 * sin(i * pi / 128))
                .next
sp_ytab:        .for i in range(256)    ; sprite bounce, 30..140
                .byte round(85 + 55 * sin(i * pi / 128))
                .next
xs_lo:          .for i in range(256)    ; bob paths
                .byte <round(152 + 140 * sin(i * pi / 128))
                .next
xs_hi:          .for i in range(256)
                .byte >round(152 + 140 * sin(i * pi / 128))
                .next
ys_tab:         .for i in range(256)
                .byte round(92 + 82 * sin(i * pi / 128))
                .next
; perspective f = 256 * 300 / (z + 128 + 200), z + 128 = 0..255
persp_lo:       .for i in range(256)
                .byte <round(256 * 300 / (i + 200))
                .next
persp_hi:       .for i in range(256)
                .byte >round(256 * 300 / (i + 200))
                .next
; stars: 120 * 256 / z
rec_lo:         .for i in range(256)
                .byte <(i < 1 ? 0 : round(30720 / i))
                .next
rec_hi:         .for i in range(256)
                .byte >(i < 1 ? 0 : round(30720 / i))
                .next
; plasma terms, 0..63 each
xt:             .for i in range(320)
                .byte round(31.5 + 31.5 * sin(i * pi / 90))
                .next
yt:             .for i in range(200)
                .byte round(31.5 + 31.5 * sin(i * pi / 65 + 1))
                .next
dt:             .for i in range(520)
                .byte round(31.5 + 31.5 * sin(i * pi / 120 + 2))
                .next
et:             .for i in range(520)
                .byte round(31.5 + 31.5 * sin(i * pi / 50))
                .next
pmap:           .for i in range(256)
                .byte 16 + floor(i * 236 / 252)
                .next
; copper base: dark blue to purple
cb_r:           .for i in range(200)
                .byte round(i * 40 / 200)
                .next
cb_g:           .for i in range(200)
                .byte 0
                .next
cb_b:           .for i in range(200)
                .byte round(24 + i * 60 / 200)
                .next
BARS    = [(255,40,40), (255,150,0), (255,240,40), (40,240,80), (40,150,255), (190,60,255)]
BARV    .function c, d
p       := sin(pi * (d + 1) / 22)
v       := c * p + 255 * p ** 8 * 0.7
        .endf round(v > 255 ? 255 : v)
bar_r:          .for k in range(6)
                .for d in range(21)
                .byte BARV(BARS[k][0], d)
                .next
                .next
bar_g:          .for k in range(6)
                .for d in range(21)
                .byte BARV(BARS[k][1], d)
                .next
                .next
bar_b:          .for k in range(6)
                .for d in range(21)
                .byte BARV(BARS[k][2], d)
                .next
                .next
; the scroller's colours 16-23: gold to white to orange
metal:          .byte 255,200,60, 255,230,120, 255,255,220, 255,255,255
                .byte 255,220,100, 240,160,40, 200,110,20, 150,70,10
; the bob: a 16x16 sphere lit from the top left, entries 48 + 0..15
SHADE   .function x, y
s       := 15 - floor(sqrt((x - 5.0) ** 2 + (y - 5.0) ** 2) * 1.25)
        .endf s < 0 ? 0 : s
ball_pic:       .for y in range(16)
                .for x in range(16)
                .byte (x - 7.5) ** 2 + (y - 7.5) ** 2 < 62 ? 48 + SHADE(x, y) : 0
                .next
                .next
; the bob palettes: 5 sets of 16 (48-127), dark to the colour to a white highlight
BALLC   = [(160,160,175), (255,60,60), (60,230,90), (80,120,255), (255,200,40)]
BALLV   .function c, i
v       := i <= 12 ? c * (0.25 + 0.75 * i / 12) : c + (255 - c) * (i - 12) / 3
        .endf round(v > 255 ? 255 : v)
ballpal:        .for k in range(5)
                .for i in range(16)
                .byte BALLV(BALLC[k][0], i), BALLV(BALLC[k][1], i), BALLV(BALLC[k][2], i)
                .next
                .next
; the RRB background: two diagonal-stripe characters in entries 32-47
bgchars:        .for y in range(8)
                .for x in range(8)
                .byte 32 + ((x + y) & 15)
                .next
                .next
                .for y in range(8)
                .for x in range(8)
                .byte 32 + ((7 - x + y + 8) & 15)
                .next
                .next
bgramp_r:       .for i in range(16)
                .byte round(10 + 30 * (0.5 + 0.5 * sin(i * pi / 8)))
                .next
bgramp_g:       .for i in range(16)
                .byte round(20 + 50 * (0.5 + 0.5 * sin(i * pi / 8)))
                .next
bgramp_b:       .for i in range(16)
                .byte round(60 + 120 * (0.5 + 0.5 * sin(i * pi / 8)))
                .next

s2x_lo:         .fill NS2
s2x_hi:         .fill NS2
s2y:            .fill NS2
s2s:            .fill NS2
s2c:            .fill NS2
s3x:            .fill NS3
s3y:            .fill NS3
s3z:            .fill NS3
        .align 64
spr_shapes:     .fill 8 * 64
ovl0_end:
        .cerror * > OVL_END, "overlay 0 is too big"
        .endlogical
        .send ovl0

;=======================================================================================
; OVL1: the self-driving desktop
;=======================================================================================
        .section ovl1
        .word 0
        .logical OVL_BASE
;=======================================================================================
; PART 6: a desktop that drives itself (lib/gui on the 640x400 16-colour screen). A small
; script feeds gui_update one event a frame through its test hook (gui_dbg_ev): the
; pointer glides, clicks, types, drags a window, picks menu items, changes skins.
;=======================================================================================
W1      = 1                             ; the main window
W1X     = 40
W1Y     = 40
W1W     = 360
W1H     = 236
G_NAMEL = 1
G_NAME  = 2
G_HELLO = 3
G_VIEW  = 4
G_STAT  = 5
W2      = 2                             ; greetings
W2X     = 404
W2Y     = 70
W2W     = 220
W2H     = 190
G_LIST  = 6
G_PICK  = 7
M_DEMO  = 1                             ; menu ids
M_CLASSIC = 11
M_PIN   = 12
M_DARK  = 13
M_TOAST = 14
M_GREET = 15
CX      = 4                             ; GUI_CLIENT_X / Y
CY      = 15

part_gui:
        lda #16
        sta pal_count
        lda #<4000
        ldx #>4000
        jsr part_begin
        jsr f640_init
        lda #GC_BLACK
        sta f640_fill
        lda #0
        jsr f640_clear
        jsr gui_init                    ; (writes palette entries 0-15)
        jsr pal_capture
        lda #0
        jsr pal_set_level
        lda #1
        sta gui_menubar
        jsr gui_menu_clear
        ldx #0
-       lda mnu_id,x
        sta gp_gid
        lda mnu_par,x
        sta gp_win
        lda mnu_lo,x
        sta gp_text
        lda mnu_hi,x
        sta gp_text+1
        phx
        jsr gui_menu_add
        plx
        inx
        cpx #MNU_N
        bne -
        jsr open_w1
        jsr gui_redraw
        lda #<script
        sta scp
        lda #>script
        sta scp+1
        lda #<320
        sta sx
        lda #>320
        sta sx+1
        lda #<330
        sta sy
        lda #>330
        sta sy+1
        lda #0
        sta sc_mode
        sta sc_held
_f:     jsr script_step
        jsr gui_update
        bcc +
        jsr gui_event
+       jsr wait_frame
        jsr part_frame
        bcc _f
        lda #0
        sta SPR_ENABLE
        rts

; palette entries 0-15 as the GUI set them -> mpal (so the part can fade)
pal_capture:
        ldx #15
-       lda $d100,x
        jsr gui_swap
        sta mpal_r,x
        lda $d200,x
        jsr gui_swap
        sta mpal_g,x
        lda $d300,x
        jsr gui_swap
        sta mpal_b,x
        dex
        bpl -
        rts

open_w1:
        #GUI_WIN W1, W1X, W1Y, W1W, W1H, GWF_CLOSE | GWF_MOVABLE, s_w1
        #GUI_GAD W1, G_NAMEL, GK_LABEL, 8, 6, 88, 12, 0, 0, s_name
        #GUI_GAD W1, G_NAME, GK_TEXT, 100, 4, 160, 12, 0, 20, 0
        #GUI_GAD W1, G_HELLO, GK_BUTTON, 270, 2, 72, 16, GGF_DEFAULT, 0, s_hello
        #GUI_GAD W1, G_VIEW, GK_VIEW, 8, 24, 334, 160, 0, 0, 0
        #GUI_GAD W1, G_STAT, GK_LABEL, 8, 190, 334, 10, 0, 0, s_stat
        ldx #0
-       lda vw_lo,x
        sta txt_ptr
        lda vw_hi,x
        sta txt_ptr+1
        phx
        lda #W1
        ldx #G_VIEW
        jsr gui_view_append
        plx
        inx
        cpx #VW_N
        bne -
        lda #W1
        jmp gui_win_show

open_w2:
        #GUI_WIN W2, W2X, W2Y, W2W, W2H, GWF_CLOSE | GWF_MOVABLE | GWF_MIN, s_w2
        #GUI_GAD W2, G_LIST, GK_LIST, 8, 4, 200, 140, 0, 0, 0
        #GUI_GAD W2, G_PICK, GK_LABEL, 8, 152, 200, 10, 0, 0, s_pick0
        ldx #0
-       stx gp_x
        lda #0
        sta gp_x+1
        lda gr_lo,x
        sta txt_ptr
        lda gr_hi,x
        sta txt_ptr+1
        lda #W2
        sta gp_win
        lda #G_LIST
        sta gp_gid
        phx
        jsr gui_list_row
        plx
        inx
        cpx #GR_N
        bne -
        lda #W2
        sta gp_win
        lda #G_LIST
        sta gp_gid
        lda #GR_N
        sta gp_w
        lda #0
        sta gp_w+1
        jsr gui_list_total
        lda #W2
        jmp gui_win_show

; what the program does with the events the script causes
gui_event:
        lda ge_type
        cmp #GE_CLICK
        bne _sel
        lda ge_gid
        cmp #G_HELLO
        bne _out
        lda #W1                         ; "Hello, NAME! ..." into the view
        ldx #G_NAME
        jsr gui_get_text
        sta ptr1
        stx ptr1+1
        ldx #0
-       lda s_hi_a,x
        beq +
        sta ev_buf,x
        inx
        bra -
+       ldy #0
-       lda (ptr1),y
        beq +
        sta ev_buf,x
        inx
        iny
        cpy #20
        bne -
+       ldy #0
-       lda s_hi_b,y
        sta ev_buf,x
        beq +
        inx
        iny
        bra -
+       lda #<ev_buf
        sta txt_ptr
        lda #>ev_buf
        sta txt_ptr+1
        lda #W1
        ldx #G_VIEW
        jmp gui_view_append
_sel:   cmp #GE_SELECT
        bne _menu
        lda ge_gid
        cmp #G_LIST
        bne _out
        lda ge_val                      ; "Greets to NAME"
        and #$7f
        cmp #GR_N
        bcs _out
        tay
        lda gr_lo,y
        sta ptr1
        lda gr_hi,y
        sta ptr1+1
        ldx #0
-       lda s_greets,x
        beq +
        sta ev_buf,x
        inx
        bra -
+       ldy #0
-       lda (ptr1),y
        sta ev_buf,x
        beq +
        inx
        iny
        bra -
+       lda #W2
        sta gp_win
        lda #G_PICK
        sta gp_gid
        lda #<ev_buf
        sta gp_text
        lda #>ev_buf
        sta gp_text+1
        jmp gui_set_text
_out:   rts
_menu:  cmp #GE_MENU
        bne _close
        lda ge_val
        cmp #M_TOAST
        bne +
        lda #<s_toast
        sta txt_ptr
        lda #>s_toast
        sta txt_ptr+1
        lda #4
        ldx #$ff
        jmp gui_toast
+       cmp #M_GREET
        bne +
        jmp open_w2
+       sec                             ; a skin: 11-13 -> 0-2
        sbc #M_CLASSIC
        cmp #3
        bcs _out
        jsr gui_set_skin
        jmp pal_capture
_close: cmp #GE_CLOSE
        bne _out
        lda ge_win
        jmp gui_win_close

;---------------------------------------------------------------------------------------
; the script engine: one event a frame
;---------------------------------------------------------------------------------------
SC_END  = 0
SC_MOVE = 1
SC_DOWN = 2
SC_UP   = 3
SC_WAIT = 5
SC_TYPE = 6
SC_CALL = 7
S_MOVE  .macro x, y
        .byte SC_MOVE
        .word \x, \y
        .endm
S_CLICK .macro
        .byte SC_DOWN, SC_UP
        .endm
S_WAIT  .macro n
        .byte SC_WAIT, \n
        .endm
S_TYPE  .macro s
        .byte SC_TYPE
        .word \s
        .endm
S_CALL  .macro r
        .byte SC_CALL
        .word \r
        .endm

script_step:
        lda sc_mode
        cmp #1
        beq _glide
        cmp #2
        beq _wait
        cmp #3
        bne _fetch
        jmp _type
_fetch: ldy #0
        lda (scp),y
        bne +
        lda #1                          ; the end: fade out
        sta pf_out
        jmp _idle
+       cmp #SC_MOVE
        bne _down
        iny
        lda (scp),y
        sta tx
        iny
        lda (scp),y
        sta tx+1
        iny
        lda (scp),y
        sta ty
        iny
        lda (scp),y
        sta ty+1
        lda #5
        jsr sc_skip
        lda #1
        sta sc_mode
        bra _glide
_down:  cmp #SC_DOWN
        bne _up
        lda #1
        sta sc_held
        jsr sc_skip1
        lda #EV_DOWN
        jmp sc_emit
_up:    cmp #SC_UP
        bne _wt
        lda #0
        sta sc_held
        jsr sc_skip1
        lda #EV_UP
        jmp sc_emit
_wt:    cmp #SC_WAIT
        bne _ty
        iny
        lda (scp),y
        sta sc_wait
        lda #2
        jsr sc_skip
        lda #2
        sta sc_mode
        jmp _idle
_ty:    cmp #SC_TYPE
        bne _call
        iny
        lda (scp),y
        sta sc_str
        iny
        lda (scp),y
        sta sc_str+1
        lda #3
        jsr sc_skip
        lda #3
        sta sc_mode
        lda #0
        sta sc_tc
        jmp _idle
_call:  iny
        lda (scp),y
        sta _jsr+1
        iny
        lda (scp),y
        sta _jsr+2
        lda #3
        jsr sc_skip
_jsr:   jsr $ffff
        jmp _idle
_glide: ldx #0
        jsr sc_approach
        ldx #2
        jsr sc_approach
        lda sx                          ; there?
        cmp tx
        bne +
        lda sx+1
        cmp tx+1
        bne +
        lda sy
        cmp ty
        bne +
        lda sy+1
        cmp ty+1
        bne +
        lda #0
        sta sc_mode
+       lda sc_held
        beq _idle
        lda #EV_MOVE
        jmp sc_emit
_wait:  dec sc_wait
        bne _idle
        lda #0
        sta sc_mode
_idle:  lda #EV_NONE
        jmp sc_emit
_type:  inc sc_tc                       ; a key every 6 frames
        lda sc_tc
        cmp #6
        bcc _idle
        lda #0
        sta sc_tc
        ldy #0
        lda (sc_str),y
        bne +
        sta sc_mode
        bra _idle
+       pha
        lda #0
        sta dbg_klen
        sta dbg_kpos
        pla
        sta dbg_keys
        lda #1
        sta dbg_klen
        inw sc_str
        lda #EV_KEY
        jmp sc_emit

sc_skip1:
        lda #1
sc_skip:
        clc
        adc scp
        sta scp
        bcc +
        inc scp+1
+       rts

; A = event type at the pointer (sx, sy): the frame's only event for gui_update
sc_emit:
        pha
        lda #0
        sta gui_dbg_evn
        sta gui_dbg_evp
        pla
        sta gui_dbg_ev
        lda sx
        sta gui_dbg_ev+1
        lda sx+1
        sta gui_dbg_ev+2
        lda sy
        sta gui_dbg_ev+3
        lda sy+1
        sta gui_dbg_ev+4
        lda #1
        sta gui_dbg_evn
        rts

; X = 0 (x) or 2 (y): an eighth of the way to the target, at least a pixel
sc_approach:
        sec
        lda tx,x
        sbc sx,x
        sta sc_d
        lda tx+1,x
        sbc sx+1,x
        sta sc_d+1
        ora sc_d
        beq _r
        lda sc_d+1
        sta sc_s+1
        lda sc_d
        sta sc_s
        ldy #3
-       lda sc_s+1
        cmp #$80
        ror sc_s+1
        ror sc_s
        dey
        bne -
        lda sc_s
        ora sc_s+1
        beq _one
        lda sc_s+1                      ; -1 after the shifts: also just a pixel
        and sc_s
        cmp #$ff
        bne _add
_one:   lda #1
        sta sc_s
        lda #0
        sta sc_s+1
        bit sc_d+1
        bpl _add
        lda #$ff
        sta sc_s
        sta sc_s+1
_add:   clc
        lda sx,x
        adc sc_s
        sta sx,x
        lda sx+1,x
        adc sc_s+1
        sta sx+1,x
_r:     rts

sx:             .word 0
sy:             .word 0
tx:             .word 0
ty:             .word 0
sc_d:           .word 0
sc_s:           .word 0
sc_mode:        .byte 0                 ; 0 next command, 1 gliding, 2 waiting, 3 typing
sc_held:        .byte 0
sc_wait:        .byte 0
sc_tc:          .byte 0
ev_buf:         .fill 64

; the story
W1TX    = W1X + 120                     ; a grip on W1's title bar
W1TY    = W1Y + 7
DRAGX   = 120                           ; W1 dragged by this much
DRAGY   = 90
MENU_X  = 28                            ; "Demo" on the bar
ITEM_X  = 60
ITEM_Y  .function r
        .endf 18 + 10 * r
script:
        #S_WAIT 50
        #S_MOVE W1X + CX + 140, W1Y + CY + 10   ; the name box
        #S_CLICK
        #S_WAIT 15
        #S_TYPE s_typed
        #S_WAIT 25
        #S_MOVE W1X + CX + 306, W1Y + CY + 10   ; Hello
        #S_WAIT 10
        #S_CLICK
        #S_WAIT 60
        #S_MOVE MENU_X, 5                       ; Demo > Greetings
        #S_CLICK
        #S_WAIT 30
        #S_MOVE ITEM_X, ITEM_Y(5)
        #S_WAIT 15
        #S_CLICK
        #S_WAIT 40
        #S_MOVE W2X + CX + 60, W2Y + CY + 4 + 3 + 9 * 3   ; a row of the list
        #S_WAIT 10
        #S_CLICK
        #S_WAIT 40
        #S_MOVE W2X + CX + 60, W2Y + CY + 4 + 3 + 9 * 6
        #S_WAIT 10
        #S_CLICK
        #S_WAIT 50
        #S_MOVE W1TX, W1TY                      ; drag W1 by its title
        #S_WAIT 10
        .byte SC_DOWN
        #S_MOVE W1TX + DRAGX, W1TY + DRAGY
        #S_WAIT 10
        .byte SC_UP
        #S_WAIT 50
        #S_MOVE MENU_X, 5                       ; Demo > Dark
        #S_CLICK
        #S_WAIT 30
        #S_MOVE ITEM_X, ITEM_Y(2)
        #S_WAIT 15
        #S_CLICK
        #S_WAIT 80
        #S_MOVE MENU_X, 5                       ; Demo > Pinstripe
        #S_CLICK
        #S_WAIT 30
        #S_MOVE ITEM_X, ITEM_Y(1)
        #S_WAIT 15
        #S_CLICK
        #S_WAIT 80
        #S_MOVE MENU_X, 5                       ; Demo > Toast
        #S_CLICK
        #S_WAIT 30
        #S_MOVE ITEM_X, ITEM_Y(4)
        #S_WAIT 15
        #S_CLICK
        #S_WAIT 100
        #S_MOVE MENU_X, 5                       ; Demo > Classic
        #S_CLICK
        #S_WAIT 30
        #S_MOVE ITEM_X, ITEM_Y(0)
        #S_WAIT 15
        #S_CLICK
        #S_WAIT 60
        #S_MOVE W2X + W2W - 28, W2Y + 7         ; minimize the greetings
        #S_WAIT 15
        #S_CLICK
        #S_WAIT 60
        #S_MOVE W1X + DRAGX + W1W - 10, W1Y + DRAGY + 7   ; close W1
        #S_WAIT 20
        #S_CLICK
        #S_WAIT 100
        .byte SC_END

mnu_id:         .byte M_DEMO, M_CLASSIC, M_PIN, M_DARK, 99, M_TOAST, M_GREET
mnu_par:        .byte 0, M_DEMO, M_DEMO, M_DEMO, M_DEMO, M_DEMO, M_DEMO
mnu_lo:         .byte <s_m_demo, <s_m_cl, <s_m_pin, <s_m_dark, <s_m_sep, <s_m_toast, <s_m_greet
mnu_hi:         .byte >s_m_demo, >s_m_cl, >s_m_pin, >s_m_dark, >s_m_sep, >s_m_toast, >s_m_greet
MNU_N           = * - mnu_hi
s_m_demo:       .null "Demo"
s_m_cl:         .null "Classic skin"
s_m_pin:        .null "Pinstripe skin"
s_m_dark:       .null "Dark skin"
s_m_sep:        .null "-"
s_m_toast:      .null "Make toast"
s_m_greet:      .null "Greetings..."
s_w1:           .null "NIBBLE SWAP OS/65"
s_w2:           .null "Greetings"
s_name:         .null "Your name:"
s_hello:        .null "Hello"
s_stat:         .null "Nobody is holding the mouse: a script is."
s_typed:        .null "Scener"
s_hi_a:         .null "Hello, "
s_hi_b:         .null "! Pull up a chair, it's 640x400 in here."
s_greets:       .null "Greets to "
s_pick0:        .null "Pick a group..."
s_toast:        .null "Toast at 640x400, no hands!"
vw0:            .null 5, "Welcome to NIBBLE SWAP OS/65", 6
vw1:            .null "Windows, menus, lists, skins and toasts: lib/gui on 640x400 in 16 colours (nibble colour mode)."
vw2:            .null "Every window here is drawn with ", 3, "draw640", 4, " into the same framebuffer as the moire before it."
vw3:            .null 1, " the pointer is two hardware sprites"
vw4:            .null 2, " this part was loaded from attic RAM as an ", 7, "overlay", 8
vw_lo:          .byte <vw0, <vw1, <vw2, <vw3, <vw4
vw_hi:          .byte >vw0, >vw1, >vw2, >vw3, >vw4
VW_N            = * - vw_hi
gr0:            .null "The Breadbin Brigade"
gr1:            .null "Raster Interrupt Crew"
gr2:            .null "DMA Dreamers"
gr3:            .null "Attic Rats"
gr4:            .null "Team Nybble"
gr5:            .null "The Sideborder Society"
gr6:            .null "Forty Meg Posse"
gr7:            .null "Dead Cycles"
gr8:            .null "you, the viewer"
gr_lo:          .byte <gr0, <gr1, <gr2, <gr3, <gr4, <gr5, <gr6, <gr7, <gr8
gr_hi:          .byte >gr0, >gr1, >gr2, >gr3, >gr4, >gr5, >gr6, >gr7, >gr8
GR_N            = * - gr_hi

        .include "lib/keyboard.asm"
        .include "lib/mouse.asm"
        .include "lib/gui/gui.asm"
        .include "lib/gui/grid.asm"
        .dsection bss                   ; the GUI's buffers (zeroed: attic is cleared at boot)
ovl1_end:
        .cerror * > OVL_END, "overlay 1 is too big"
        .endlogical
        .send ovl1
