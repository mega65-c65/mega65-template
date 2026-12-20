;=======================================================================================
; lib/gui/autopilot.asm - drive lib/gui from a script: the pointer glides to places,
; clicks, drags and types, through the same injected-event hook the tests use
; (gui_dbg_ev). For attract modes, guided tours, demos and repeatable tests.
; From megademo's self-driving desktop.
;
;   ap_start   A/X = script. The pointer starts at (ap_x, ap_y): set them first
;   ap_step    once a frame, BEFORE gui_update: gives gui_update the frame's event.
;              When the script ends, ap_done = 1 and ap_step does nothing more (the
;              real mouse works again)
;
; A script is bytes, written with these macros:
;   #AP_MOVE x, y   glide to (x, y): an eighth of the way each frame (AP_GLIDE_SHIFT),
;                   at least a pixel; with the button held this is a drag
;   #AP_DOWN        press the button        #AP_UP     release it
;   #AP_CLICK       press and release (one frame each)
;   #AP_WAIT n      do nothing for n frames (1-255)
;   #AP_TYPE s      type the zero-terminated string s, a key every ap_type_rate frames
;                   (as keys from the keyboard, through lib/input/keyboard.asm's dbg_keys)
;   #AP_CALL r      jsr r (for things the script can't do with the mouse)
;   #AP_END         the end
;
; The script's pointers are kept in ordinary memory and read through txt_ptr, so the
; module needs no base page of its own. Needs gui.asm and lib/input/keyboard.asm.
; The GUI's own pointer follows the events, so it shows where the autopilot is.
;=======================================================================================

        .weak
AP_GLIDE_SHIFT  = 3                     ; glide 1 / 2^n of the way a frame
        .endweak

AP_OP_END       = 0
AP_OP_MOVE      = 1
AP_OP_DOWN      = 2
AP_OP_UP        = 3
AP_OP_WAIT      = 4
AP_OP_TYPE      = 5
AP_OP_CALL      = 6

AP_MOVE .macro x, y
        .byte AP_OP_MOVE
        .word \x, \y
        .endm
AP_DOWN .macro
        .byte AP_OP_DOWN
        .endm
AP_UP   .macro
        .byte AP_OP_UP
        .endm
AP_CLICK .macro
        .byte AP_OP_DOWN, AP_OP_UP
        .endm
AP_WAIT .macro n
        .byte AP_OP_WAIT, \n
        .endm
AP_TYPE .macro s
        .byte AP_OP_TYPE
        .word \s
        .endm
AP_CALL .macro r
        .byte AP_OP_CALL
        .word \r
        .endm
AP_END  .macro
        .byte AP_OP_END
        .endm

ap_x:           .word 320               ; the pointer
ap_y:           .word 200
ap_done:        .byte 1                 ; 1: no script running
ap_type_rate:   .byte 6                 ; frames a key

ap_start:
        sta l_ap_pc
        stx l_ap_pc+1
        lda #0
        sta l_ap_mode
        sta l_ap_held
        sta ap_done
        rts

ap_step:
        lda ap_done
        beq +
        rts
+       lda l_ap_mode
        cmp #1
        bne +
        jmp l_ap_glide
+       cmp #2
        bne +
        jmp l_ap_wait
+       cmp #3
        bne l_ap_fetch
        jmp l_ap_type
l_ap_fetch:
        lda l_ap_pc
        sta txt_ptr
        lda l_ap_pc+1
        sta txt_ptr+1
        ldy #0
        lda (txt_ptr),y
        bne l_ap_move
        lda #1                          ; the end
        sta ap_done
        rts
l_ap_move:
        cmp #AP_OP_MOVE
        bne l_ap_down
        iny
        lda (txt_ptr),y
        sta l_ap_tx
        iny
        lda (txt_ptr),y
        sta l_ap_tx+1
        iny
        lda (txt_ptr),y
        sta l_ap_ty
        iny
        lda (txt_ptr),y
        sta l_ap_ty+1
        lda #5
        jsr l_ap_skip
        lda #1
        sta l_ap_mode
        jmp l_ap_glide
l_ap_down:
        cmp #AP_OP_DOWN
        bne l_ap_up
        lda #1
        sta l_ap_held
        jsr l_ap_skip1
        lda #EV_DOWN
        jmp l_ap_emit
l_ap_up:
        cmp #AP_OP_UP
        bne l_ap_wt
        lda #0
        sta l_ap_held
        jsr l_ap_skip1
        lda #EV_UP
        jmp l_ap_emit
l_ap_wt:
        cmp #AP_OP_WAIT
        bne l_ap_tyo
        iny
        lda (txt_ptr),y
        sta l_ap_wcount
        lda #2
        jsr l_ap_skip
        lda #2
        sta l_ap_mode
        jmp l_ap_idle
l_ap_tyo:
        cmp #AP_OP_TYPE
        bne l_ap_call
        iny
        lda (txt_ptr),y
        sta l_ap_str
        iny
        lda (txt_ptr),y
        sta l_ap_str+1
        lda #3
        jsr l_ap_skip
        lda #3
        sta l_ap_mode
        lda #0
        sta l_ap_tc
        jmp l_ap_idle
l_ap_call:
        iny
        lda (txt_ptr),y
        sta l_ap_jsr+1
        iny
        lda (txt_ptr),y
        sta l_ap_jsr+2
        lda #3
        jsr l_ap_skip
l_ap_jsr:
        jsr $ffff
        jmp l_ap_idle
l_ap_glide:
        ldx #0
        jsr l_ap_approach
        ldx #2
        jsr l_ap_approach
        lda ap_x                        ; there?
        cmp l_ap_tx
        bne l_ap_g1
        lda ap_x+1
        cmp l_ap_tx+1
        bne l_ap_g1
        lda ap_y
        cmp l_ap_ty
        bne l_ap_g1
        lda ap_y+1
        cmp l_ap_ty+1
        bne l_ap_g1
        lda #0
        sta l_ap_mode
l_ap_g1:
        lda l_ap_held
        beq l_ap_idle
        lda #EV_MOVE
        jmp l_ap_emit
l_ap_wait:
        dec l_ap_wcount
        bne l_ap_idle
        lda #0
        sta l_ap_mode
l_ap_idle:
        lda #EV_NONE
        jmp l_ap_emit
l_ap_type:
        inc l_ap_tc
        lda l_ap_tc
        cmp ap_type_rate
        bcc l_ap_idle
        lda #0
        sta l_ap_tc
        lda l_ap_str
        sta txt_ptr
        lda l_ap_str+1
        sta txt_ptr+1
        ldy #0
        lda (txt_ptr),y
        bne +
        sta l_ap_mode                   ; the string's end
        bra l_ap_idle
+       pha
        lda #0
        sta dbg_klen
        sta dbg_kpos
        pla
        sta dbg_keys
        lda #1
        sta dbg_klen
        inc l_ap_str
        bne +
        inc l_ap_str+1
+       lda #EV_KEY
        jmp l_ap_emit

l_ap_skip1:
        lda #1
l_ap_skip:
        clc
        adc l_ap_pc
        sta l_ap_pc
        bcc +
        inc l_ap_pc+1
+       rts

; A = the event type at the pointer: the frame's only event for gui_update
l_ap_emit:
        pha
        lda #0
        sta gui_dbg_evn
        sta gui_dbg_evp
        pla
        sta gui_dbg_ev
        lda ap_x
        sta gui_dbg_ev+1
        lda ap_x+1
        sta gui_dbg_ev+2
        lda ap_y
        sta gui_dbg_ev+3
        lda ap_y+1
        sta gui_dbg_ev+4
        lda #1
        sta gui_dbg_evn
        rts

; X = 0 (x) or 2 (y): 1 / 2^AP_GLIDE_SHIFT of the way to the target, at least a pixel
l_ap_approach:
        sec
        lda l_ap_tx,x
        sbc ap_x,x
        sta l_ap_d
        lda l_ap_tx+1,x
        sbc ap_x+1,x
        sta l_ap_d+1
        ora l_ap_d
        beq l_ap_ar
        lda l_ap_d+1
        sta l_ap_s+1
        lda l_ap_d
        sta l_ap_s
        ldy #AP_GLIDE_SHIFT
l_ap_sh:
        lda l_ap_s+1
        cmp #$80
        ror l_ap_s+1
        ror l_ap_s
        dey
        bne l_ap_sh
        lda l_ap_s
        ora l_ap_s+1
        beq l_ap_one
        lda l_ap_s+1                    ; -1 after the shifts: also just a pixel
        and l_ap_s
        cmp #$ff
        bne l_ap_add
l_ap_one:
        lda #1
        sta l_ap_s
        lda #0
        sta l_ap_s+1
        bit l_ap_d+1
        bpl l_ap_add
        lda #$ff
        sta l_ap_s
        sta l_ap_s+1
l_ap_add:
        clc
        lda ap_x,x
        adc l_ap_s
        sta ap_x,x
        lda ap_x+1,x
        adc l_ap_s+1
        sta ap_x+1,x
l_ap_ar:
        rts

l_ap_pc:        .word 0                 ; the next command
l_ap_str:       .word 0                 ; the string being typed
l_ap_tx:        .word 0                 ; the glide's target (y follows x)
l_ap_ty:        .word 0
l_ap_d:         .word 0
l_ap_s:         .word 0
l_ap_mode:      .byte 0                 ; 0 next command, 1 gliding, 2 waiting, 3 typing
l_ap_held:      .byte 0
l_ap_wcount:    .byte 0
l_ap_tc:        .byte 0
