;=======================================================================================
; lib/game/plat.asm - a platform-game player controller for a lib/game/actors.asm actor: run with
; acceleration, friction and skidding, a jump whose height depends on how long fire is
; held, coyote time (a jump still works a few ticks after running off a ledge) and a
; jump buffer (a press just before landing still jumps). These are what make a
; platformer feel responsive; the mega65-smb3 port had none of them (fixed 3-pixel steps,
; fixed jump), which is why they live here.
;
;   pl_latch     call every frame after read_input: keeps the frame's new presses for
;                the next pl_control (on NTSC, lib/core/system.asm tick50 skips a tick in six,
;                and a press in a skipped frame would be lost)
;   pl_control   X = slot, once a 50 Hz tick: steers from joy (held) and the latched
;                presses, then act_move. Carry set on the tick it jumped (play a sound).
;                Facing goes into ACTF_LEFT
;   pl_reset     forget buffered presses and the coyote / jump state (after a respawn)
;
; Settings (.weak, 8.8 fixed point pixels a tick at 50 Hz; ACT_GRAVITY is in
; lib/game/actors.asm): PL_ACCEL, PL_AIR_ACCEL, PL_FRICTION, PL_SKID, PL_MAX_RUN, PL_JUMP,
; PL_JUMP_CUT, PL_COYOTE and PL_BUFFER (ticks), PL_JUMP_KEY (joy bits that jump).
; With the defaults and ACT_GRAVITY = $40, a held jump rises about 52 pixels (3 cells),
; a tap about 15.
; Keeps X. Uses what act_move uses.
;=======================================================================================

        .weak
PL_ACCEL        = $0020                 ; on the ground
PL_AIR_ACCEL    = $0018                 ; in the air
PL_FRICTION     = $0028                 ; slowing down with no direction held
PL_SKID         = $0050                 ; pushing against the way it is running
PL_MAX_RUN      = $0200                 ; top speed: 2 pixels a tick
PL_JUMP         = $0540                 ; take-off speed
PL_JUMP_CUT     = $0200                 ; letting go of jump cuts a faster rise to this
PL_COYOTE       = 5
PL_BUFFER       = 5
PL_JUMP_KEY     = JOY_FIRE
        .endweak

pl_press:       .byte 0                 ; presses since the last pl_control
pl_coyote:      .byte 0
pl_buffer:      .byte 0
pl_jumping:     .byte 0                 ; rising from a jump, jump not yet let go
l_pl_acc:       .word 0
l_pl_jumped:    .byte 0

pl_latch:
        lda joy_new
        tsb pl_press
        rts

pl_reset:
        lda #0
        sta pl_press
        sta pl_coyote
        sta pl_buffer
        sta pl_jumping
        rts

pl_control:
        lda joy
        and #JOY_LEFT | JOY_RIGHT
        cmp #JOY_RIGHT
        beq l_pl_right
        cmp #JOY_LEFT
        bne +
        jmp l_pl_left
+       lda act_flags,x                 ; neither (or both): friction on the ground
        and #ACTF_GROUND
        beq l_pl_jump
        lda act_vxh,x
        bmi l_pl_fric_neg
        ora act_vxl,x
        beq l_pl_jump
        sec
        lda act_vxl,x
        sbc #<PL_FRICTION
        sta act_vxl,x
        lda act_vxh,x
        sbc #>PL_FRICTION
        sta act_vxh,x
        bpl l_pl_jump
        bra l_pl_stop
l_pl_fric_neg:
        clc
        lda act_vxl,x
        adc #<PL_FRICTION
        sta act_vxl,x
        lda act_vxh,x
        adc #>PL_FRICTION
        sta act_vxh,x
        bmi l_pl_jump
l_pl_stop:
        lda #0
        sta act_vxl,x
        sta act_vxh,x
        bra l_pl_jump

l_pl_right:
        lda act_flags,x
        and #~ACTF_LEFT & $ff
        sta act_flags,x
        lda act_vxh,x                   ; skid if running left on the ground
        bpl +
        jsr l_pl_skid_or_accel
        bra l_pl_addr
+       jsr l_pl_accel
l_pl_addr:
        clc
        lda act_vxl,x
        adc l_pl_acc
        sta act_vxl,x
        lda act_vxh,x
        adc l_pl_acc+1
        sta act_vxh,x
        bmi l_pl_jump
        cmp #>PL_MAX_RUN                ; at most PL_MAX_RUN
        bcc l_pl_jump
        bne +
        lda act_vxl,x
        cmp #<PL_MAX_RUN
        bcc l_pl_jump
+       lda #<PL_MAX_RUN
        sta act_vxl,x
        lda #>PL_MAX_RUN
        sta act_vxh,x
        ; ---- jump ----
l_pl_jump:
        lda act_flags,x
        and #ACTF_GROUND
        beq +
        lda #PL_COYOTE                  ; on the ground: coyote time full
        sta pl_coyote
        lda #0
        sta pl_jumping
        bra l_pl_buf
+       lda pl_coyote
        beq l_pl_buf
        dec pl_coyote
l_pl_buf:
        lda pl_press
        and #PL_JUMP_KEY
        beq +
        lda #PL_BUFFER
        sta pl_buffer
        bra l_pl_try
+       lda pl_buffer
        beq l_pl_try
        dec pl_buffer
l_pl_try:
        lda #0
        sta pl_press
        sta l_pl_jumped
        lda pl_buffer
        beq l_pl_cut
        lda pl_coyote
        beq l_pl_cut
        lda #<($10000 - PL_JUMP)        ; jump
        sta act_vyl,x
        lda #>($10000 - PL_JUMP)
        sta act_vyh,x
        lda #0
        sta pl_buffer
        sta pl_coyote
        lda act_flags,x
        and #~ACTF_GROUND & $ff
        sta act_flags,x
        lda #1
        sta pl_jumping
        sta l_pl_jumped
l_pl_cut:
        lda pl_jumping
        beq l_pl_move
        lda act_vyh,x
        bpl l_pl_cut_end                ; the rise is over
        lda joy
        and #PL_JUMP_KEY
        bne l_pl_move                   ; still held
        clc                             ; let go: vy = max(vy, -PL_JUMP_CUT)
        lda act_vyl,x
        adc #<PL_JUMP_CUT
        lda act_vyh,x
        adc #>PL_JUMP_CUT
        bpl l_pl_cut_end
        lda #<($10000 - PL_JUMP_CUT)
        sta act_vyl,x
        lda #>($10000 - PL_JUMP_CUT)
        sta act_vyh,x
l_pl_cut_end:
        lda #0
        sta pl_jumping
l_pl_move:
        jsr act_move
        lda l_pl_jumped
        cmp #1
        rts

l_pl_left:
        lda act_flags,x
        ora #ACTF_LEFT
        sta act_flags,x
        lda act_vxh,x                   ; skid if running right on the ground
        bmi +
        ora act_vxl,x
        beq +
        jsr l_pl_skid_or_accel
        bra l_pl_subl
+       jsr l_pl_accel
l_pl_subl:
        sec
        lda act_vxl,x
        sbc l_pl_acc
        sta act_vxl,x
        lda act_vxh,x
        sbc l_pl_acc+1
        sta act_vxh,x
        bpl +                           ; at least -PL_MAX_RUN
        clc
        lda act_vxl,x
        adc #<PL_MAX_RUN
        lda act_vxh,x
        adc #>PL_MAX_RUN
        bpl +
        lda #<($10000 - PL_MAX_RUN)
        sta act_vxl,x
        lda #>($10000 - PL_MAX_RUN)
        sta act_vxh,x
+       jmp l_pl_jump

; l_pl_acc = PL_ACCEL on the ground, PL_AIR_ACCEL in the air
l_pl_accel:
        lda act_flags,x
        and #ACTF_GROUND
        beq l_pl_air
        lda #<PL_ACCEL
        sta l_pl_acc
        lda #>PL_ACCEL
        sta l_pl_acc+1
        rts
l_pl_air:
        lda #<PL_AIR_ACCEL
        sta l_pl_acc
        lda #>PL_AIR_ACCEL
        sta l_pl_acc+1
        rts
; l_pl_acc = PL_SKID on the ground, PL_AIR_ACCEL in the air
l_pl_skid_or_accel:
        lda act_flags,x
        and #ACTF_GROUND
        beq l_pl_air
        lda #<PL_SKID
        sta l_pl_acc
        lda #>PL_SKID
        sta l_pl_acc+1
        rts
