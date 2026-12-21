;=======================================================================================
; lib/input/amouse.asm - an Amiga mouse read directly from its quadrature lines.
;
;   amouse_init    raw lines on the port ($D61B: the core's 1351 emulation off for it),
;                  pointer centred
;   amouse_sample  OFTEN (in wait loops, many times a frame): reads the lines and counts
;                  the edges. An edge missed between two samples is a step lost, or a
;                  step the wrong way, so call it at least every 200 us or so
;   amouse_poll    once a frame: amouse_x (0..AMOUSE_MAX_X, word), amouse_y
;                  (0..AMOUSE_MAX_Y), amouse_buttons (MOUSE_BUTTON_LEFT/RIGHT bits) and
;                  one-frame edges amouse_left_click / _release, amouse_right_click / _release
;   amouse_done    the core's 1351 emulation back on (HYPPO's default $D61B = AMOUSE_D61B)
;
; An Amiga mouse puts two quadrature pairs on the direction lines: X on right/down, Y on
; left/up (as the core's mouse_input.vhdl decodes them), the left button on fire and the
; right button on the POTX pin (pressed reads low). Two edges make one pixel, the same
; scale as a 1351. The MEGA65 core can do all this itself and show an Amiga mouse as a
; 1351 ($D61B bits 0/1, on for port 1 by default): then use lib/input/mouse.asm instead. This
; module is for reading the mouse raw. On real hardware the right button needs a pull-up
; on pin 9 (mouse_input.vhdl): neither the Amiga mouse nor the MEGA65 has one.
;=======================================================================================

        .weak
AMOUSE_PORT     = 1                     ; 1 or 2
AMOUSE_MAX_X    = 319
AMOUSE_MAX_Y    = 199
AMOUSE_D61B     = $01                   ; $D61B to put back (HYPPO's default)
        .endweak
        .cerror AMOUSE_MAX_Y > 255, "AMOUSE_MAX_Y is at most 255 (amouse_y is a byte)"

        .if AMOUSE_PORT == 2
l_am_lines      = CIA1_PRA
l_am_potx       = POT_P2X
l_am_d61b       = AMOUSE_D61B & ~$02
        .else
l_am_lines      = CIA1_PRB
l_am_potx       = POT_P1X
l_am_d61b       = AMOUSE_D61B & ~$01
        .endif

amouse_x:             .word 0
amouse_y:             .byte 0
amouse_buttons:       .byte 0
amouse_left_click:    .byte 0
amouse_left_release:  .byte 0
amouse_right_click:   .byte 0
amouse_right_release: .byte 0
l_am_accx:            .byte 0           ; edges counted since the last poll (signed)
l_am_accy:            .byte 0
l_am_oldx:            .byte 0           ; last (right, down) and (left, up), 2 bits each
l_am_oldy:            .byte 0
l_am_t:               .word 0
l_am_ldown:           .byte 0
l_am_rdown:           .byte 0

; (new << 2 | old) -> step: +1 = right (X) or down (Y). The Y pair runs the other way
; round to X (moving up counts up in the core), so one table serves both.
l_am_qtab:      .char 0, -1, 1, 0, 1, 0, 0, -1, -1, 0, 0, 1, 0, 1, -1, 0

amouse_init:
        lda #l_am_d61b
        sta $d61b
        lda #0
        ldx #l_am_rdown - amouse_buttons
-       sta amouse_buttons,x
        dex
        bpl -
        lda #<((AMOUSE_MAX_X + 1) / 2)
        sta amouse_x
        lda #>((AMOUSE_MAX_X + 1) / 2)
        sta amouse_x+1
        lda #(AMOUSE_MAX_Y + 1) / 2
        sta amouse_y
        jsr l_am_read
        stx l_am_oldx
        sty l_am_oldy
        rts

amouse_done:
        lda #AMOUSE_D61B
        sta $d61b
        rts

; the lines -> X = (right, down), Y = (left, up), A = the raw byte
l_am_read:
        lda #$ff                        ; no keyboard column selected
        sta CIA1_PRA
        lda l_am_lines
        pha
        and #$08                        ; right -> bit 1
        lsr a
        lsr a
        sta l_am_t
        pla
        pha
        and #$02                        ; down -> bit 0
        lsr a
        ora l_am_t
        tax
        pla
        pha
        and #$04                        ; left -> bit 1
        lsr a
        sta l_am_t
        pla
        pha
        and #$01                        ; up -> bit 0
        ora l_am_t
        tay
        pla
        rts

amouse_sample:
        pha
        phx
        phy
        jsr l_am_read
        sty l_am_t+1
        txa
        asl a
        asl a
        ora l_am_oldx
        stx l_am_oldx
        tax
        lda l_am_qtab,x
        clc
        adc l_am_accx
        sta l_am_accx
        lda l_am_t+1
        asl a
        asl a
        ora l_am_oldy
        ldx l_am_t+1
        stx l_am_oldy
        tax
        lda l_am_qtab,x
        clc
        adc l_am_accy
        sta l_am_accy
        ply
        plx
        pla
        rts

amouse_poll:
        jsr amouse_sample
        lda #0
        sta amouse_left_click
        sta amouse_left_release
        sta amouse_right_click
        sta amouse_right_release
        ; two edges a pixel: move by accx / 2, keep the odd edge for next time
        php
        sei
        lda l_am_accx
        asr a
        pha
        lda l_am_accx
        and #1
        sta l_am_accx
        lda l_am_accy
        asr a
        tay
        lda l_am_accy
        and #1
        sta l_am_accy
        plx
        plp
        ; x += X (signed)
        txa
        ldx #0
        cmp #$80
        bcc +
        ldx #$ff
+       clc
        adc amouse_x
        sta l_am_t
        txa
        adc amouse_x+1
        bmi _x0
        sta l_am_t+1
        cmp #>AMOUSE_MAX_X
        bcc _xok
        bne _xmax
        lda #<AMOUSE_MAX_X              ; same high byte: fine while low <= max's
        cmp l_am_t
        bcs _xok
_xmax:  lda #<AMOUSE_MAX_X
        sta amouse_x
        lda #>AMOUSE_MAX_X
        sta amouse_x+1
        bra _y
_x0:    lda #0
        sta amouse_x
        sta amouse_x+1
        bra _y
_xok:   lda l_am_t
        sta amouse_x
        lda l_am_t+1
        sta amouse_x+1
        ; y += Y (signed)
_y:     tya
        ldx #0
        cmp #$80
        bcc +
        ldx #$ff
+       clc
        adc amouse_y
        sta l_am_t
        txa
        adc #0
        bmi _y0
        bne _ymax
        lda #AMOUSE_MAX_Y               ; (255 allowed)
        cmp l_am_t
        bcc _ymax
        lda l_am_t
        sta amouse_y
        bra _btn
_ymax:  lda #AMOUSE_MAX_Y
        sta amouse_y
        bra _btn
_y0:    lda #0
        sta amouse_y
        ; buttons: left on fire, right on POTX (low when pressed)
_btn:   lda #0
        sta l_am_t
        lda #$ff
        sta CIA1_PRA
        lda l_am_lines
        and #$10
        bne +
        lda #MOUSE_BUTTON_LEFT
        sta l_am_t
+       lda l_am_potx
        bmi +
        lda l_am_t
        ora #MOUSE_BUTTON_RIGHT
        sta l_am_t
+       lda l_am_t
        sta amouse_buttons
        ; edges
        and #MOUSE_BUTTON_LEFT
        beq _lup
        lda l_am_ldown
        bne _right
        lda #1
        sta amouse_left_click
        sta l_am_ldown
        bra _right
_lup:   lda l_am_ldown
        beq _right
        lda #1
        sta amouse_left_release
        lda #0
        sta l_am_ldown
_right: lda amouse_buttons
        and #MOUSE_BUTTON_RIGHT
        beq _rup
        lda l_am_rdown
        bne _done
        lda #1
        sta amouse_right_click
        sta l_am_rdown
_done:  rts
_rup:   lda l_am_rdown
        beq _done
        lda #1
        sta amouse_right_release
        lda #0
        sta l_am_rdown
        rts

        .weak
MOUSE_BUTTON_LEFT  = $10
MOUSE_BUTTON_RIGHT = $01
        .endweak
