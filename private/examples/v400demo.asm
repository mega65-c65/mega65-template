;=======================================================================================
; private/examples/v400demo.asm - the 640x400 modes (lib/video/v400.asm, lib/video/text.asm at 50
; rows), one screen each. Fire or SPACE: the next screen; it also moves on by itself
; every 5 seconds (V4D_AUTO = 0 stops that).
;
;   0  text      lib/video/text.asm at 80 x 50, printing 60 lines so it scrolls
;   1  chars     v4_chars_init: 16 full-colour characters made here, laid in a pattern
;                with v4_char_put (how tiles from lib/files/tileset.asm would be shown)
;   2  ncm       v4_ncm_init: every pixel plotted with v4_ncm_plot, 16 colours a cell,
;                the cells' palette banks set with v4_ncm_cellbank
;   3  fb        v4_fb_init: 256 colours, every pixel plotted with v4_plot (an XOR
;                pattern and a frame). Needs rom_unprotect: the framebuffer covers the
;                C65 ROM area, so the text screen uses a copy of the ROM font
;
; To build it: copy this file over src/main.asm and run build.bat. Test builds:
; set M65DEFS=-D V4D_FIRST=2 -D V4D_AUTO=0 starts on screen 2 and stays there.
; v4d_screen = the screen shown, v4d_ready = 1 once it is drawn.
;=======================================================================================
        .cpu "45gs02"
        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

        .weak
V4D_FIRST       = 0
V4D_AUTO        = 1
        .endweak
TEXT_FONT       = $16000                ; a copy of the ROM font (the framebuffer covers it)
TEXT_SCREEN     = $0800                 ; 80 x 50 = 4000 bytes, to $179F
V4_BLANK        = CHARS / 64            ; character 0 of the ones made here
CHARS           = $40000                ; the chars screen's 16 characters
HOLD_FRAMES     = 250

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
        jsr dma_init
        ; the ROM font -> TEXT_FONT, before anything writes over $20000-$3FFFF
        lda #<$29800
        sta ptr1
        lda #>$29800
        sta ptr1+1
        lda #`$29800
        sta ptr1+2
        lda #0
        sta ptr1+3
        lda #<TEXT_FONT
        sta ptr2
        lda #>TEXT_FONT
        sta ptr2+1
        lda #`TEXT_FONT
        sta ptr2+2
        lda #0
        sta ptr2+3
        lda #<2048
        sta tmp5
        lda #>2048
        sta tmp5+1
        jsr dma_copy_far
        lda #V4D_FIRST
        sta v4d_screen
show:
        lda #0
        sta v4d_ready
        lda v4d_screen
        asl
        tax
        jsr (screens,x)
        lda #1
        sta v4d_ready
        ldx #10                         ; 10 frames of reading the controls first, so a
-       phx                             ; key still down (the RETURN after RUN) isn't
        jsr wait_frame                  ; taken as a press
        jsr read_input
        plx
        dex
        bne -
        lda #<HOLD_FRAMES
        sta hold
        lda #>HOLD_FRAMES
        sta hold+1
wait:
        jsr wait_frame
        jsr read_input
        lda joy_new
        and #JOY_FIRE
        bne next
        .if V4D_AUTO
        lda hold
        bne +
        dec hold+1
+       dec hold
        lda hold
        ora hold+1
        beq next
        .endif
        bra wait
next:
        inc v4d_screen
        lda v4d_screen
        and #3
        sta v4d_screen
        bra show

screens:        .word scr_text, scr_chars, scr_ncm, scr_fb

;---------------------------------------------------------------------------------------
scr_text:
        ldx #15                         ; the C64 colours in entries 0-15 (the other
-       lda c64_r,x                     ; screens' palettes replace them)
        sta $d100,x
        lda c64_g,x
        sta $d200,x
        lda c64_b,x
        sta $d300,x
        dex
        bpl -
        lda #50
        sta text_rows
        lda #80
        jsr text_init
        lda #1
        sta text_colour
        #PRINT "80 x 50 text, 640x400 (lib/video/text.asm with text_rows = 50). "
        #PRINT "Sixty numbered lines follow, so the console has scrolled."
        lda #13
        jsr putc
        lda #1
        sta line
-       lda line
        and #7
        clc
        adc #2
        sta text_colour
        #PRINT "Line "
        lda line
        jsr put_dec
        #PRINT ": the quick brown fox jumps over the lazy dog. 0123456789 !@#$%&*()"
        lda #13
        jsr putc
        inc line
        lda line
        cmp #61
        bne -
        lda #1
        sta text_colour
        #PRINT "Fire or SPACE: next screen."
        rts

;---------------------------------------------------------------------------------------
; 16 characters, number k a diamond in palette entries k*16 .. k*16+14, then every cell
; character (column xor row) & 15
scr_chars:
        jsr palette_rainbow
        lda #<CHARS
        sta ptr0
        lda #>CHARS
        sta ptr0+1
        lda #`CHARS
        sta ptr0+2
        lda #0
        sta ptr0+3
        lda #0
        sta k
mc_char:
        ldz #0
mc_pix:
        tza                             ; row j = z >> 3, column i = z & 7
        lsr
        lsr
        lsr
        jsr dist                        ; |2j - 7|
        sta tmp0
        tza
        and #7
        jsr dist                        ; + |2i - 7|
        clc
        adc tmp0
        lsr                             ; 1..7
        sta tmp0
        lda k
        asl
        asl
        asl
        asl
        ora tmp0
        sta [ptr0],z
        inz
        cpz #64
        bne mc_pix
        ldz #0
        clc
        lda ptr0
        adc #64
        sta ptr0
        bcc +
        inc ptr0+1
+       inc k
        lda k
        cmp #16
        bne mc_char
        jsr v4_chars_init
        lda #0
        sta cy
mc_row:
        lda #0
        sta cx
mc_col:
        lda cx
        eor cy
        and #15
        clc
        adc #<(CHARS / 64)
        sta tmp4
        lda #>(CHARS / 64)
        adc #0
        sta tmp4+1
        ldx cx
        ldy cy
        jsr v4_char_put
        inc cx
        lda cx
        cmp #80
        bne mc_col
        inc cy
        lda cy
        cmp #50
        bne mc_row
        rts

; A = 0..7 -> |2A - 7| (1, 3, 5 or 7)
dist:
        asl
        sec
        sbc #7
        bpl +
        eor #$ff
        clc
        adc #1
+       rts

;---------------------------------------------------------------------------------------
; NCM: cell banks (column + row) & 15, pixels ((x + y) / 4) & 15
scr_ncm:
        jsr palette_banks
        lda #0
        sta v4_ncm_bank
        jsr v4_ncm_init
        lda #0
        sta cy
mn_row:
        lda #0
        sta cx
mn_col:
        lda cx
        clc
        adc cy
        and #15
        ldx cx
        ldy cy
        jsr v4_ncm_cellbank
        inc cx
        lda cx
        cmp #40
        bne mn_col
        inc cy
        lda cy
        cmp #50
        bne mn_row
        jsr zero_y
mn_y:
        jsr zero_x
mn_x:
        clc                             ; colour = ((x + y) >> 2) & 15
        lda v4_x
        adc v4_y
        sta tmp4
        lda v4_x+1
        adc v4_y+1
        lsr
        ror tmp4
        lsr
        ror tmp4
        lda tmp4
        jsr v4_ncm_plot
        jsr next_x
        bne mn_x
        jsr next_y
        bne mn_y
        rts

;---------------------------------------------------------------------------------------
; 256 colours: (x xor y) & 255, with a frame in colour 1 two pixels in
scr_fb:
        jsr rom_unprotect
        jsr palette_rainbow
        jsr v4_fb_init
        lda #0
        jsr v4_fb_clear
        jsr zero_y
mf_y:
        jsr zero_x
mf_x:
        lda v4_x
        eor v4_y
        cmp #$ff                        ; $FF would show the colour-RAM colour
        bne +
        lda #$fe
+       jsr v4_plot
        jsr next_x
        bne mf_x
        jsr next_y
        bne mf_y
        ; the frame: rows 2 and 397, columns 2 and 637
        lda #<2
        sta fy
        jsr frame_row
        lda #<397
        sta fy
        lda #>397
        sta fy+1
        jsr frame_row
        lda #<2
        sta fx
        lda #0
        sta fx+1
        jsr frame_col
        lda #<637
        sta fx
        lda #>637
        sta fx+1
        jmp frame_col
frame_row:
        jsr zero_x
-       lda fy
        sta v4_y
        lda fy+1
        sta v4_y+1
        lda #1
        jsr v4_plot
        jsr next_x
        bne -
        lda #0
        sta fy+1
        rts
frame_col:
        jsr zero_y
-       lda fx
        sta v4_x
        lda fx+1
        sta v4_x+1
        lda #1
        jsr v4_plot
        jsr next_y_only
        bne -
        rts

;---------------------------------------------------------------------------------------
; pixel loops: x 0..639, y 0..399 (next_x / next_y: Z flag clear while more remain)
zero_x:
        lda #0
        sta v4_x
        sta v4_x+1
        rts
zero_y:
        lda #0
        sta v4_y
        sta v4_y+1
        rts
next_x:
        inc v4_x
        bne +
        inc v4_x+1
+       lda v4_x+1
        cmp #>640
        bne +
        lda v4_x
        cmp #<640
+       rts
next_y:
next_y_only:
        inc v4_y
        bne +
        inc v4_y+1
+       lda v4_y+1
        cmp #>400
        bne +
        lda v4_y
        cmp #<400
+       rts

;---------------------------------------------------------------------------------------
palette_rainbow:
        ldx #0
-       lda rb_r,x
        sta $d100,x
        lda rb_g,x
        sta $d200,x
        lda rb_b,x
        sta $d300,x
        inx
        bne -
        rts
palette_banks:
        ldx #0
-       lda bk_r,x
        sta $d100,x
        lda bk_g,x
        sta $d200,x
        lda bk_b,x
        sta $d300,x
        inx
        bne -
        rts

; rainbow: entry 0 black, 1 white, then hues all the way round (nibble-swapped bytes)
SWAP    .function v
        .endf ((v & 15) << 4) | (v >> 4)
HUE     .function i, ph
        .endf int(127.5 + 127.5 * sin(2 * 3.14159265 * i / 256.0 + ph))
rb_r:   .byte 0, $ff
        .for l_i = 2, l_i < 256, l_i += 1
        .byte SWAP(HUE(l_i, 0))
        .next
rb_g:   .byte 0, $ff
        .for l_i = 2, l_i < 256, l_i += 1
        .byte SWAP(HUE(l_i, 2.0944))
        .next
rb_b:   .byte 0, $ff
        .for l_i = 2, l_i < 256, l_i += 1
        .byte SWAP(HUE(l_i, 4.18879))
        .next
C64 = [$000000, $ffffff, $ab3126, $66daff, $bb3fb8, $55ce58, $1d0e97, $eaf57c, $b97418, $785300, $dd9387, $5b5b5b, $8b8b8b, $b0f4ac, $aa9def, $b8b8b8]
c64_r:  .for l_c in C64
        .byte SWAP(l_c >> 16)
        .next
c64_g:  .for l_c in C64
        .byte SWAP((l_c >> 8) & $ff)
        .next
c64_b:  .for l_c in C64
        .byte SWAP(l_c & $ff)
        .next
; 16 banks: bank b is hue b * 16, entry v at brightness (v + 1) / 16
bk_r:
        .for l_i = 0, l_i < 256, l_i += 1
        .byte SWAP(HUE((l_i >> 4) * 16, 0) * ((l_i & 15) + 1) / 16)
        .next
bk_g:
        .for l_i = 0, l_i < 256, l_i += 1
        .byte SWAP(HUE((l_i >> 4) * 16, 2.0944) * ((l_i & 15) + 1) / 16)
        .next
bk_b:
        .for l_i = 0, l_i < 256, l_i += 1
        .byte SWAP(HUE((l_i >> 4) * 16, 4.18879) * ((l_i & 15) + 1) / 16)
        .next

v4d_screen:     .byte 0
v4d_ready:      .byte 0
hold:           .word 0
line:           .byte 0
k:              .byte 0
cx:             .byte 0
cy:             .byte 0
fx:             .word 0
fy:             .word 0

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/input/input.asm"
        .include "lib/video/text.asm"
        .include "lib/video/v400.asm"
