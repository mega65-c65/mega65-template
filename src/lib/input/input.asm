;=======================================================================================
; lib/input/input.asm - joysticks in either port, plus keyboard. Call read_input once a frame.
;   joy = held, joy_new = pressed since the last call (lib/core/zp.asm), key_extra/key_new
;   for non-joystick keys. dbg_joy is OR'd in (the xemu_run.py test harness can poke it).
;   cursor keys / W A S D move, SPACE or RETURN fires, RUN/STOP pauses
;   key_extra / key_new bits: KEY_STOP, KEY_F1, KEY_F3, KEY_F5, KEY_F7
; joy bits (1 = pressed): 0 up, 1 down, 2 left, 3 right, 4 fire
; The sources are also kept apart, for two-player games: joy_port1, joy_port2, joy_keys
; (held, same bits; dbg_joy goes into joy_keys).
;
; On the C64-compatible matrix the MEGA65's cursor-left/up keys arrive as right SHIFT +
; cursor-right/down. $D60F bits 0/1 say whether those two keys are down: then they count as
; left/up, and the shift they bring doesn't turn the other cursor key round (holding up to
; jump made a held right go left). Without them, SHIFT + right/down is left/up, as on a C64.
;
; A joystick in port 1 shares the keyboard's row lines ($DC01): while it is pushed, every
; column scan sees its bits as pressed keys. The rows it holds are masked out of the
; keyboard scan (joy_key_mask), so it doesn't type phantom keys (from mega65-smb3).
;
; Test input (INPUT_SCRIPT = 1): dbg_script holds pairs (joystick bits, frames), ended by a
; 0 frame count. The test harness pokes the pairs, then dbg_scr_on = 1; call dbg_script_step
; once a frame before read_input and it plays them into dbg_joy, one frame a step, exactly
; (pokes take ~0.3 s each, so "hold right for 3 frames" can't be done with pokes). At the end
; it clears dbg_scr_on and dbg_joy. INPUT_SCRIPT_LEN bytes (default 128: 63 steps).
;=======================================================================================
        .weak
INPUT_SCRIPT    = 0
INPUT_SCRIPT_LEN = 128
        .endweak

JOY_UP          = $01
JOY_DOWN        = $02
JOY_LEFT        = $04
JOY_RIGHT       = $08
JOY_FIRE        = $10

KEY_STOP        = $02
KEY_F1          = $04
KEY_F5          = $08
KEY_F3          = $10
KEY_F7          = $20

read_input:
        lda joy
        sta joy_prev
        ; ---- joysticks ----
        lda #$ff
        sta CIA1_PRA
        lda CIA1_PRA                    ; port 2
        eor #$ff
        and #$1f
        sta joy_port2
        lda CIA1_PRB                    ; port 1
        eor #$ff
        and #$1f
        sta joy_port1
        eor #$ff
        sta joy_key_mask                ; port 1's held rows aren't keys
        lda #0
        sta tmp0                        ; keyboard bits
        ; ---- keyboard ----
        lda #0
        sta key_extra
        lda #%11111110                  ; column 0: RETURN (bit1), CRSR right (2), F7 (3),
        jsr l_scan                      ; F1 (4), F3 (5), F5 (6), CRSR down (7)
        sta tmp1
        and #$10
        beq +
        lda #KEY_F1
        tsb key_extra
+       lda tmp1
        and #$20
        beq +
        lda #KEY_F3
        tsb key_extra
+       lda tmp1
        and #$40
        beq +
        lda #KEY_F5
        tsb key_extra
+       lda tmp1
        and #$08
        beq +
        lda #KEY_F7
        tsb key_extra
+       lda #%10111111                  ; column 6: right shift (bit4)
        jsr l_scan
        and #$10
        sta tmp2
        lda #%11111101                  ; column 1: left shift (bit7), W (1), A (2), S (5)
        jsr l_scan
        sta tmp3
        and #$80
        ora tmp2
        sta tmp2                        ; nonzero = a shift key is down
        lda $D60F                       ; bit 0: the cursor-left key is down, bit 1: cursor-up
        and #$03
        sta l_in_dir
        beq +
        lda #0                          ; then the shift is theirs, not a shift key's
        sta tmp2
        lda l_in_dir
        and #$01
        beq +
        lda #JOY_LEFT
        tsb tmp0
+       lda l_in_dir
        and #$02
        beq +
        lda #JOY_UP
        tsb tmp0
+       lda tmp1
        and #$04                        ; CRSR right (or the left key)
        beq l_in_nr
        lda l_in_dir
        and #$01
        bne l_in_nr                     ; the left key's (counted above)
        lda tmp2
        beq l_right
        lda #JOY_LEFT                   ; SHIFT + right, as on a C64
        bra l_or1
l_right: lda #JOY_RIGHT
l_or1:   tsb tmp0
l_in_nr: lda tmp1
        and #$80                        ; CRSR down (or the up key)
        beq l_in_nd
        lda l_in_dir
        and #$02
        bne l_in_nd                     ; the up key's (counted above)
        lda tmp2
        beq l_down
        lda #JOY_UP                     ; SHIFT + down, as on a C64
        bra l_or2
l_down:  lda #JOY_DOWN
l_or2:   tsb tmp0
l_in_nd:
+       lda tmp1
        and #$02                        ; RETURN
        beq +
        lda #JOY_FIRE
        tsb tmp0
+       lda tmp3
        and #$02                        ; W
        beq +
        lda #JOY_UP
        tsb tmp0
+       lda tmp3
        and #$04                        ; A
        beq +
        lda #JOY_LEFT
        tsb tmp0
+       lda tmp3
        and #$20                        ; S
        beq +
        lda #JOY_DOWN
        tsb tmp0
+       lda #%11111011                  ; column 2: D (bit2)
        jsr l_scan
        and #$04
        beq +
        lda #JOY_RIGHT
        tsb tmp0
+       lda #%01111111                  ; column 7: SPACE (bit4), RUN/STOP (bit7)
        jsr l_scan
        sta tmp1
        and #$10
        beq +
        lda #JOY_FIRE
        tsb tmp0
+       lda tmp1
        and #$80
        beq +
        lda #KEY_STOP
        tsb key_extra
+       lda #$ff
        sta CIA1_PRA
        lda tmp0
        ora dbg_joy
        sta joy_keys
        ora joy_port1
        ora joy_port2
        sta joy
        lda joy_prev
        eor #$ff
        and joy
        sta joy_new
        lda key_extra
        and key_prev_inv
        sta key_new
        lda key_extra
        eor #$ff
        sta key_prev_inv
        rts

; select one keyboard column (A = column mask) and return pressed rows as 1 bits
l_scan:
        sta CIA1_PRA
        ldx #8
-       dex                             ; let the matrix settle at 40 MHz
        bne -
        lda CIA1_PRB
        eor #$ff
        and joy_key_mask
        rts

joy_key_mask:   .byte $ff
l_in_dir:       .byte 0                 ; $D60F bits 0-1: the cursor-left / up keys down
joy_port1:      .byte 0
joy_port2:      .byte 0
joy_keys:       .byte 0
key_extra:      .byte 0
key_new:        .byte 0
key_prev_inv:   .byte $ff
dbg_joy:        .byte 0                 ; injected by the test harness

        .if INPUT_SCRIPT
dbg_scr_on:     .byte 0
dbg_scr_pos:    .byte 0
dbg_scr_left:   .byte 0
dbg_script:     .fill INPUT_SCRIPT_LEN
        .cerror INPUT_SCRIPT_LEN > 256, "INPUT_SCRIPT_LEN is at most 256"

dbg_script_step:
        lda dbg_scr_on
        beq l_dss_out
        lda dbg_scr_left
        bne l_dss_run
        ldx dbg_scr_pos
        lda dbg_script+1,x
        beq l_dss_end
        sta dbg_scr_left
        lda dbg_script,x
        sta dbg_joy
        inx
        inx
        stx dbg_scr_pos
l_dss_run:
        dec dbg_scr_left
l_dss_out:
        rts
l_dss_end:
        lda #0
        sta dbg_scr_on
        sta dbg_scr_pos
        sta dbg_joy
        rts
        .endif
