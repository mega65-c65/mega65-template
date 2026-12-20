;=======================================================================================
; private/examples/libdemo3.asm - the modules added by archon65 (tested in Xemu):
;   fcm_text   text at pixel positions with a shadow, centred lines, numbers; the font
;              is copied out of the MEGA65 ROM ($29000: the C64 upper-case set, screen codes)
;   fcm_cache  a background drawn once (a grid of boxes), restored by DMA every frame
;   unpack     a zero-run packed block (made like tools/pack.py) unpacked and checked
;   input      the three sources shown apart: port 1, port 2, keyboard
;   sprite_touch  two one-pixel sprites: touching at one offset, not at the next
;
; Build: copy over src/main.asm and run build.bat (no asset files needed).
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
        jsr copy_rom_font               ; (before the ROM area becomes sprite RAM)
        jsr rom_unprotect
        jsr fcm_init
        jsr touch_test
        ; ---- unpack: 4 literals, 300 zeros (as two runs), 2 literals ----
        lda #<packed
        sta ptr0
        lda #>packed
        sta ptr0+1
        lda #0
        sta ptr0+2
        sta ptr0+3
        sta ptr1+2
        sta ptr1+3
        lda #<unpacked
        sta ptr1
        lda #>unpacked
        sta ptr1+1
        lda #<306
        sta tmp6
        lda #>306
        sta tmp6+1
        jsr unpack
        lda #0
        sta unpack_bad
        lda unpacked                    ; check a few bytes
        cmp #1
        bne +
        lda unpacked+3
        cmp #4
        bne +
        lda unpacked+150
        bne +
        lda unpacked+305
        cmp #6
        beq ++
+       inc unpack_bad
+
main_loop:
        lda #1                          ; the cached background: key 1
        jsr cache_restore
        bcc +
        jsr draw_background
        jsr cache_save
+       lda #24
        sta ftext_y
        lda #1
        sta ftext_col
        lda #11
        sta ftext_shadow
        lda #<str_title
        ldx #>str_title
        jsr ftext_centre
        ; a line that moves one pixel per frame
        lda frame_count
        lsr
        sta ftext_x
        lda #0
        sta ftext_x+1
        lda #80
        sta ftext_y
        lda #7
        sta ftext_col
        lda #<str_moving
        ldx #>str_moving
        jsr ftext_draw
        ; the input sources and the unpack check
        lda #120
        sta ftext_y
        lda #16
        sta ftext_x
        lda #0
        sta ftext_x+1
        lda #5
        sta ftext_col
        lda #<str_input
        ldx #>str_input
        jsr ftext_draw
        lda joy_port1
        jsr ftext_dec
        lda #' '
        jsr ftext_char
        lda joy_port2
        jsr ftext_dec
        lda #' '
        jsr ftext_char
        lda joy_keys
        jsr ftext_dec
        lda #140
        sta ftext_y
        lda #16
        sta ftext_x
        lda #<str_unpack
        ldx #>str_unpack
        jsr ftext_draw
        lda unpack_bad
        jsr ftext_dec
        lda #<str_touch
        ldx #>str_touch
        jsr ftext_draw
        lda touch_ok
        jsr ftext_dec
        jsr fcm_present
        jsr read_input
        jmp main_loop

; a grid of coloured boxes (drawn once, then cached)
draw_background:
        lda #6
        jsr fcm_clear
        lda #0
        sta bg_i
-       lda bg_i
        and #15
        tax
        lda bg_x,x
        sta draw_x0
        lda #0
        sta draw_x0+1
        sta draw_w+1
        lda bg_i
        lsr
        lsr
        lsr
        lsr
        tax
        lda bg_y,x
        sta draw_y0
        lda #14
        sta draw_w
        lda #14
        sta draw_h
        lda bg_i
        and #7
        ora #8
        sta draw_col
        jsr draw_fill
        inc bg_i
        lda bg_i
        cmp #16 * 3
        bne -
        rts
bg_i:   .byte 0
bg_x:   .byte 8 + range(16) * 16
bg_y:   .byte 152, 168, 184

; the C64 upper-case font (screen codes 0-63) from the ROM ($29000) into font8
copy_rom_font:
        lda #<$9000
        sta ptr0
        lda #>$9000
        sta ptr0+1
        lda #$02
        sta ptr0+2
        lda #0
        sta ptr0+3
        ldz #0
        ldx #0
-       lda [ptr0],z
        sta font8,x
        inw ptr0
        inx
        bne -
-       lda [ptr0],z
        sta font8+256,x
        inw ptr0
        inx
        bne -
        rts

str_title:      .null "LIBDEMO3: FCM TEXT", 13, "CENTRED ON EVERY LINE"
str_moving:     .null "MOVING TEXT"
str_input:      .null "PORT1 PORT2 KEYS: "
str_unpack:     .null "UNPACK ERRORS: "
str_touch:      .null "  TOUCH OK: "
unpack_bad:     .byte 0
touch_ok:       .byte 0                 ; 2 = both cases right

; sprite 0: one pixel at (3, 3); sprite 1: one pixel at (0, 0). With B at (+3, +3) the
; pixels meet; at (+4, +3) they don't.
touch_test:
        lda #0                          ; clear both sprites
        tax
        ldy #`SPR_BASE
        sta tmp4
        sta tmp4+1
        lda #<1024
        sta tmp5
        lda #>1024
        sta tmp5+1
        lda #0
        ldx #0
        jsr dma_fill
        lda #<(SPR_BASE + 3 * SPR_H + 3)
        sta ptr0
        lda #>(SPR_BASE + 3 * SPR_H + 3)
        sta ptr0+1
        lda #`SPR_BASE
        sta ptr0+2
        lda #0
        sta ptr0+3
        ldz #0
        lda #1
        sta [ptr0],z
        lda #<(SPR_BASE + 512)
        sta ptr0
        lda #>(SPR_BASE + 512)
        sta ptr0+1
        lda #1
        sta [ptr0],z
        lda #3                          ; the boxes
        sta spr_x0
        sta spr_x1
        sta spr_y0
        sta spr_y1
        lda #0
        sta spr_x0+1
        sta spr_x1+1
        sta spr_y0+1
        sta spr_y1+1
        sta touch_a
        lda #1
        sta touch_b
        lda #3
        sta touch_dx
        sta touch_dy
        jsr sprite_touch
        bcc +
        inc touch_ok
+       lda #4
        sta touch_dx
        jsr sprite_touch
        bcs +
        inc touch_ok
+       rts
; 1 2 3 4, 300 zeros, 5 6
packed:         .byte 1, 2, 3, 4, 0, 255, 0, 45, 5, 6
unpacked:       .fill 306
font8:          .fill 512
FTEXT_FONT      = font8

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/input/input.asm"
        .include "lib/video/video_fcm.asm"
        .include "lib/draw/draw.asm"
        .include "lib/draw/blit.asm"
        .include "lib/draw/sprite_touch.asm"
        .include "lib/draw/fcm_text.asm"
        .include "lib/draw/fcm_cache.asm"
        .include "lib/files/loader.asm"
        .include "lib/files/unpack.asm"
