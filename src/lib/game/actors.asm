;=======================================================================================
; lib/game/actors.asm - a pool of game objects (player, enemies, items, shots) for platform
; and action games: one table per field, an update and a draw routine for each type,
; physics against lib/game/tilecoll.asm, patrol walking, box overlap and the stomp test.
; (The methods come from the mega65-smb3 port's cast1.asm and main.asm, made generic.)
;
; An actor is a box w x h pixels: x = its left edge, y = its feet (rows y-h .. y-1; see
; lib/game/tilecoll.asm). Positions are 16.8 fixed point (act_xh:act_xl.act_xf, y signed),
; velocities 8.8 signed (act_vxh:act_vxl, pixels a tick). Run game logic at 50 Hz
; (lib/core/system.asm tick50) so the speeds are the same on PAL and NTSC.
;
; The project supplies these tables, indexed by type (type 0 = a free slot, unused):
;   act_t_w, act_t_h         box size (h at most 32)
;   act_t_flags              starting act_flags (ACTF_EDGE, ACTF_NOGRAV, ACTF_LEFT ...)
;   act_t_upd_lo / _hi       update routine (X = slot), or 0
;   act_t_drw_lo / _hi       draw routine (X = slot), or 0 for act_draw
;   act_t_char_lo / _hi      act_draw: first character of the object's rrb_make_shifts set
;   act_t_rows               act_draw: the picture's height in character rows (its bottom
;                            is drawn at the feet)
;
;   act_clear        all slots free
;   act_spawn        A = type, act_nx / act_ny = left edge and feet (words): X = the slot
;                    (the first free one, so the first spawn gets slot 0), carry clear; carry
;                    set if the pool is full. Fields from the type tables, the rest 0
;   act_free         X = slot: free it
;   act_update_all   calls each actor's update routine (X = slot, act_cur = slot). Slot 0
;                    (the player) always; others only within ACT_MARGIN pixels of the
;                    screen, so actors wake up as the camera reaches them and wait while
;                    it is away
;   act_draw_all     calls each on-screen actor's draw routine, last slot first (RRB puts
;                    later objects on top, so slot 0 is drawn over the rest)
;   act_draw         X = slot: rrb_put_obj at its place, characters act_t_char + act_anim
;                    (act_anim: a character offset, for frames / facing). An object left of
;                    the screen's first cell isn't drawn (RRB can't clip on the left)
;   act_move         X = slot: gravity (act_gravity, at most act_max_fall; words that start
;                    as ACT_GRAVITY / ACT_MAX_FALL and may change at run time, e.g. in
;                    water or from a game's settings; unless ACTF_NOGRAV), then x += vx with walls, then
;                    y += vy with the swept floor probe (feet at the centre and both sides:
;                    a slope under the centre decides) or the ceiling probe (centre first).
;                    Sets ACTF_GROUND / WALL_L / WALL_R / CEIL and act_gval (floor value),
;                    act_wval (wall value), act_hval / act_hcxl / act_hcxh / act_hcy (the
;                    ceiling cell, for bumping blocks); a blocked axis's speed becomes 0.
;                    ACTF_NOCOLL: moves without tile collision
;   act_walk         X = slot, act_speed = speed (8.8): walk the way it faces, turn round at
;                    walls, and at ledges too with ACTF_EDGE (a careful walker)
;   act_overlap      X, Y = slots: carry set if their boxes overlap
;   act_stomp        X = the enemy, Y = the stomper (player): A = 0 no contact, 1 stomped
;                    (Y falling and its feet were above X's top last tick, within
;                    ACT_STOMP_SLACK), 2 touched (hurt the player)
;   act_in_window    X = slot: carry set if it is within ACT_MARGIN pixels of the screen
;
; Uses tmp0-tmp3, ptr0 (lib/game/tilecoll.asm) and whatever rrb_put_obj uses; routines given X
; keep it. Needs lib/game/tilecoll.asm, lib/game/tilemap.asm (tm_cam_x, tm_origin), lib/video/rrb.asm.
;=======================================================================================

        .weak
ACT_MAX         = 16                    ; slots
ACT_GRAVITY     = $0040                 ; added to vy every tick (8.8)
ACT_MAX_FALL    = $0600                 ; fastest fall (8.8)
ACT_MARGIN      = 64                    ; actors this far off the screen still update
ACT_INSET       = 2                     ; feet / head probes this far in from the sides
ACT_STOMP_SLACK = 4                     ; how far below an enemy's top a stomp still counts
        .endweak
        .cerror ACT_MAX > 128, "ACT_MAX over 128"

ACTF_GROUND     = $01                   ; standing on a floor (act_move)
ACTF_WALL_L     = $02                   ; stopped by a wall on the left this tick
ACTF_WALL_R     = $04                   ; ... on the right
ACTF_CEIL       = $08                   ; bumped a ceiling this tick
ACTF_LEFT       = $10                   ; faces left
ACTF_EDGE       = $20                   ; act_walk turns at ledges
ACTF_NOGRAV     = $40                   ; no gravity (flyers, shots)
ACTF_NOCOLL     = $80                   ; no tile collision

act_type:       .fill ACT_MAX           ; 0 = free
act_flags:      .fill ACT_MAX
act_state:      .fill ACT_MAX           ; the game's
act_timer:      .fill ACT_MAX           ; the game's
act_anim:       .fill ACT_MAX           ; act_draw's character offset
act_xf:         .fill ACT_MAX           ; x: fraction, low, high
act_xl:         .fill ACT_MAX
act_xh:         .fill ACT_MAX
act_yf:         .fill ACT_MAX           ; y (feet, signed)
act_yl:         .fill ACT_MAX
act_yh:         .fill ACT_MAX
act_vxl:        .fill ACT_MAX           ; vx (8.8 signed)
act_vxh:        .fill ACT_MAX
act_vyl:        .fill ACT_MAX           ; vy
act_vyh:        .fill ACT_MAX
act_pyl:        .fill ACT_MAX           ; feet y before the last act_move
act_pyh:        .fill ACT_MAX
act_w:          .fill ACT_MAX
act_h:          .fill ACT_MAX
act_gval:       .fill ACT_MAX           ; floor cell value
act_wval:       .fill ACT_MAX           ; wall cell value
act_hval:       .fill ACT_MAX           ; ceiling cell value ...
act_hcxl:       .fill ACT_MAX           ; ... and its cell
act_hcxh:       .fill ACT_MAX
act_hcy:        .fill ACT_MAX
act_cur:        .byte 0                 ; slot being updated / drawn
act_nx:         .word 0                 ; act_spawn position
act_ny:         .word 0
act_speed:      .word 0                 ; act_walk speed
act_gravity:    .word ACT_GRAVITY       ; act_move: added to vy every tick (change it at run time)
act_max_fall:   .word ACT_MAX_FALL      ; act_move: fastest fall
l_act_vec:      .word 0
l_act_best:     .word 0
l_act_bval:     .byte 0
l_act_have:     .byte 0
l_act_t:        .byte 0

act_clear:
        ldx #ACT_MAX - 1
        lda #0
-       sta act_type,x
        dex
        bpl -
        rts

act_spawn:
        sta l_act_t
        ldx #0
-       lda act_type,x
        beq l_asp_found
        inx
        cpx #ACT_MAX
        bne -
        sec
        rts
l_asp_found:
        ldy l_act_t
        tya
        sta act_type,x
        lda act_t_w,y
        sta act_w,x
        lda act_t_h,y
        sta act_h,x
        lda act_t_flags,y
        sta act_flags,x
        lda #0
        sta act_state,x
        sta act_timer,x
        sta act_anim,x
        sta act_xf,x
        sta act_yf,x
        sta act_vxl,x
        sta act_vxh,x
        sta act_vyl,x
        sta act_vyh,x
        sta act_gval,x
        sta act_wval,x
        sta act_hval,x
        lda act_nx
        sta act_xl,x
        lda act_nx+1
        sta act_xh,x
        lda act_ny
        sta act_yl,x
        sta act_pyl,x
        lda act_ny+1
        sta act_yh,x
        sta act_pyh,x
        clc
        rts

act_free:
        lda #0
        sta act_type,x
        rts

act_update_all:
        ldx #0
l_au_loop:
        lda act_type,x
        beq l_au_next
        cpx #0
        beq l_au_run
        jsr act_in_window
        bcc l_au_next
l_au_run:
        stx act_cur
        ldy act_type,x
        lda act_t_upd_lo,y
        sta l_act_vec
        lda act_t_upd_hi,y
        sta l_act_vec+1
        ora l_act_vec
        beq +
        jsr l_act_call
+       ldx act_cur
l_au_next:
        inx
        cpx #ACT_MAX
        bne l_au_loop
        rts
l_act_call:
        jmp (l_act_vec)

act_draw_all:
        ldx #ACT_MAX - 1
l_ad_loop:
        lda act_type,x
        beq l_ad_next
        jsr act_in_window
        bcc l_ad_next
        stx act_cur
        ldy act_type,x
        lda act_t_drw_lo,y
        sta l_act_vec
        lda act_t_drw_hi,y
        sta l_act_vec+1
        ora l_act_vec
        beq +
        jsr l_act_call
        bra l_ad_done
+       jsr act_draw
l_ad_done:
        ldx act_cur
l_ad_next:
        dex
        bpl l_ad_loop
        rts

act_in_window:
        sec                             ; x - camera + margin + 32, unsigned, below
        lda act_xl,x                    ; 320 + 2 * margin + 32
        sbc tm_cam_x
        sta tmp0
        lda act_xh,x
        sbc tm_cam_x+1
        sta tmp1
        clc
        lda tmp0
        adc #<(ACT_MARGIN + 32)
        sta tmp0
        lda tmp1
        adc #>(ACT_MARGIN + 32)
        cmp #>(320 + 2 * ACT_MARGIN + 32)
        bcc l_aiw_in
        bne l_aiw_out
        lda tmp0
        cmp #<(320 + 2 * ACT_MARGIN + 32)
        bcc l_aiw_in
l_aiw_out:
        clc
        rts
l_aiw_in:
        sec
        rts

act_draw:
        phx
        sec
        lda act_xl,x
        sbc tm_origin
        sta rrb_x
        lda act_xh,x
        sbc tm_origin+1
        sta rrb_x+1
        bmi l_adr_skip                  ; left of the screen
        beq l_adr_on
        cmp #1
        bne l_adr_skip
        lda rrb_x
        cmp #<(328 - 256)
        bcs l_adr_skip                  ; right of it
l_adr_on:
        ldy act_type,x
        lda act_t_rows,y
        sta rrb_obj_h
        asl a
        asl a
        asl a
        sta tmp0
        sec
        lda act_yl,x
        sbc tmp0
        sta rrb_y
        lda act_yh,x
        sbc #0
        sta rrb_y+1
        clc
        lda act_t_char_lo,y
        adc act_anim,x
        sta rrb_char
        lda act_t_char_hi,y
        adc #0
        sta rrb_char+1
        lda #0
        sta rrb_cflags
        sta rrb_ccol
        jsr rrb_put_obj
l_adr_skip:
        plx
        rts

act_move:
        lda act_yl,x
        sta act_pyl,x
        lda act_yh,x
        sta act_pyh,x
        lda act_flags,x
        and #~(ACTF_WALL_L | ACTF_WALL_R | ACTF_CEIL) & $ff
        sta act_flags,x
        ; ---- gravity ----
        and #ACTF_NOGRAV
        bne l_am_x
        clc
        lda act_vyl,x
        adc act_gravity
        sta act_vyl,x
        lda act_vyh,x
        adc act_gravity+1
        sta act_vyh,x
        bmi l_am_x                      ; rising
        cmp act_max_fall+1
        bcc l_am_x
        bne +
        lda act_vyl,x
        cmp act_max_fall
        bcc l_am_x
+       lda act_max_fall
        sta act_vyl,x
        lda act_max_fall+1
        sta act_vyh,x
        ; ---- horizontal ----
l_am_x:
        ldy #0
        lda act_vxh,x
        bpl +
        dey
+       clc
        lda act_xf,x
        adc act_vxl,x
        sta act_xf,x
        lda act_xl,x
        adc act_vxh,x
        sta act_xl,x
        tya
        adc act_xh,x
        sta act_xh,x
        bpl +
        lda #0                          ; not left of the map
        sta act_xl,x
        sta act_xh,x
        sta act_xf,x
        lda act_flags,x
        bmi l_am_y                      ; ACTF_NOCOLL: just held there
        lda #ACTF_WALL_L                ; else the map's edge is a wall (patrols turn)
        bra l_am_wall
+       lda act_flags,x
        bmi l_am_y                      ; ACTF_NOCOLL
        lda act_vxh,x
        bmi l_am_left
        ora act_vxl,x
        beq l_am_y
        clc                             ; moving right: leading column x + w - 1
        lda act_xl,x
        adc act_w,x
        sta tc_x
        lda act_xh,x
        adc #0
        sta tc_x+1
        lda tc_x
        bne +
        dec tc_x+1
+       dec tc_x
        jsr l_am_side
        bcc l_am_y
        lda tc_x                        ; against the wall cell's left side
        and #$f0
        sec
        sbc act_w,x
        sta act_xl,x
        lda tc_x+1
        sbc #0
        sta act_xh,x
        lda #ACTF_WALL_R
        bra l_am_wall
l_am_left:
        lda act_xl,x
        sta tc_x
        lda act_xh,x
        sta tc_x+1
        jsr l_am_side
        bcc l_am_y
        lda tc_x                        ; against its right side
        and #$f0
        clc
        adc #16
        sta act_xl,x
        lda tc_x+1
        adc #0
        sta act_xh,x
        lda #ACTF_WALL_L
l_am_wall:
        ora act_flags,x
        sta act_flags,x
        lda #0
        sta act_xf,x
        sta act_vxl,x
        sta act_vxh,x
        ; ---- vertical ----
l_am_y:
        ldy #0
        lda act_vyh,x
        bpl +
        dey
+       clc
        lda act_yf,x
        adc act_vyl,x
        sta act_yf,x
        lda act_yl,x
        adc act_vyh,x
        sta act_yl,x
        tya
        adc act_yh,x
        sta act_yh,x
        lda act_flags,x
        bmi l_am_done                   ; ACTF_NOCOLL
        lda act_vyh,x
        bmi l_am_up
        jsr l_am_feet
        bcc l_am_air
        lda l_act_bval
        sta act_gval,x
        lda l_act_best
        sta act_yl,x
        lda l_act_best+1
        sta act_yh,x
        lda #0
        sta act_yf,x
        sta act_vyl,x
        sta act_vyh,x
        lda act_flags,x
        ora #ACTF_GROUND
        sta act_flags,x
l_am_done:
        rts
l_am_air:
        lda act_flags,x
        and #~ACTF_GROUND & $ff
        sta act_flags,x
        rts
l_am_up:
        lda act_flags,x
        and #~ACTF_GROUND & $ff
        sta act_flags,x
        sec                             ; head row y - h
        lda act_yl,x
        sbc act_h,x
        sta tc_y
        lda act_yh,x
        sbc #0
        sta tc_y+1
        lda act_w,x                     ; centre, then left, then right
        lsr a
        jsr l_am_px
        jsr tc_cell
        jsr tc_ceiling
        bcs l_am_bump
        lda #ACT_INSET
        jsr l_am_px
        jsr tc_cell
        jsr tc_ceiling
        bcs l_am_bump
        lda act_w,x
        sec
        sbc #ACT_INSET + 1
        jsr l_am_px
        jsr tc_cell
        jsr tc_ceiling
        bcc l_am_done
l_am_bump:
        sta act_hval,x
        lda tc_cx
        sta act_hcxl,x
        lda tc_cx+1
        sta act_hcxh,x
        lda tc_cy
        sta act_hcy,x
        lda #0                          ; head just under the cell: y = (cy + 1) * 16 + h
        sta tmp1
        lda tc_cy
        inc a
        asl a
        rol tmp1
        asl a
        rol tmp1
        asl a
        rol tmp1
        asl a
        rol tmp1
        clc
        adc act_h,x
        sta act_yl,x
        lda tmp1
        adc #0
        sta act_yh,x
        lda #0
        sta act_yf,x
        sta act_vyl,x
        sta act_vyh,x
        lda act_flags,x
        ora #ACTF_CEIL
        sta act_flags,x
        rts

; tc_x = x + A
l_am_px:
        clc
        adc act_xl,x
        sta tc_x
        lda act_xh,x
        adc #0
        sta tc_x+1
        rts

; column tc_x: carry set if a wall is at the box's top row or half way down (the lower
; half is left to the feet, so bodies walk up slopes and onto steps); A = its value
l_am_side:
        sec
        lda act_yl,x
        sbc act_h,x
        sta tc_y
        lda act_yh,x
        sbc #0
        sta tc_y+1
        jsr tc_cell
        jsr tc_wall
        bcs l_ams_hit
        lda act_h,x
        lsr a
        cmp #TC_STEP_UP + 1
        bcs +
        lda #TC_STEP_UP + 1
+       sta l_act_t
        sec
        lda act_yl,x
        sbc l_act_t
        sta tc_y
        lda act_yh,x
        sbc #0
        sta tc_y+1
        jsr tc_cell
        jsr tc_wall
        bcc l_ams_done
l_ams_hit:
        sta act_wval,x
l_ams_done:
        rts

; the swept floor probe at three feet: carry set if found, l_act_best = the floor row,
; l_act_bval = its value. A slope under the centre decides; the side feet ignore slopes.
l_am_feet:
        lda act_pyl,x
        sta tc_y0
        lda act_pyh,x
        sta tc_y0+1
        lda act_yl,x
        sta tc_y1
        lda act_yh,x
        sta tc_y1+1
        lda act_flags,x
        and #ACTF_GROUND
        sta tc_snap
        lda #0
        sta l_act_have
        lda act_w,x                     ; centre
        lsr a
        jsr l_am_px
        jsr tc_ground
        bcc +
        cmp #$80
        bcs l_amf_slope
        jsr l_amf_keep
+       lda #ACT_INSET                  ; left
        jsr l_am_px
        jsr tc_ground
        bcc +
        cmp #$80
        bcs +
        jsr l_amf_keep
+       lda act_w,x                     ; right
        sec
        sbc #ACT_INSET + 1
        jsr l_am_px
        jsr tc_ground
        bcc +
        cmp #$80
        bcs +
        jsr l_amf_keep
+       lda l_act_have
        cmp #1                          ; carry set if any foot found a floor
        rts
l_amf_slope:
        sta l_act_bval
        lda tc_hit_y
        sta l_act_best
        lda tc_hit_y+1
        sta l_act_best+1
        sec
        rts
; keep tc_hit_y / A if it is the highest floor yet
l_amf_keep:
        ldy l_act_have
        beq l_amfk_take
        pha
        lda tc_hit_y
        cmp l_act_best
        lda tc_hit_y+1
        sbc l_act_best+1
        bvc +
        eor #$80
+       bmi +
        pla                             ; not higher
        rts
+       pla
l_amfk_take:
        sta l_act_bval
        lda tc_hit_y
        sta l_act_best
        lda tc_hit_y+1
        sta l_act_best+1
        lda #1
        sta l_act_have
        rts

act_walk:
        lda act_flags,x
        and #ACTF_LEFT
        bne +
        lda act_speed
        sta act_vxl,x
        lda act_speed+1
        sta act_vxh,x
        bra l_aw_move
+       sec
        lda #0
        sbc act_speed
        sta act_vxl,x
        lda #0
        sbc act_speed+1
        sta act_vxh,x
l_aw_move:
        jsr act_move
        lda act_flags,x
        and #ACTF_WALL_L | ACTF_WALL_R
        bne l_aw_turn
        lda act_flags,x
        and #ACTF_EDGE | ACTF_GROUND
        cmp #ACTF_EDGE | ACTF_GROUND
        bne l_aw_done
        lda act_flags,x                 ; floor just past the leading edge?
        and #ACTF_LEFT
        bne +
        lda act_w,x
        jsr l_am_px
        bra l_aw_probe
+       sec
        lda act_xl,x
        sbc #1
        sta tc_x
        lda act_xh,x
        sbc #0
        sta tc_x+1
l_aw_probe:
        lda act_yl,x
        sta tc_y0
        sta tc_y1
        lda act_yh,x
        sta tc_y0+1
        sta tc_y1+1
        lda #1
        sta tc_snap
        jsr tc_ground
        bcs l_aw_done
l_aw_turn:
        lda act_flags,x
        eor #ACTF_LEFT
        sta act_flags,x
l_aw_done:
        rts

act_overlap:
        clc                             ; X left < Y right
        lda act_xl,y
        adc act_w,y
        sta tmp0
        lda act_xh,y
        adc #0
        sta tmp1
        lda act_xl,x
        cmp tmp0
        lda act_xh,x
        sbc tmp1
        bcs l_ao_no
        clc                             ; Y left < X right
        lda act_xl,x
        adc act_w,x
        sta tmp0
        lda act_xh,x
        adc #0
        sta tmp1
        lda act_xl,y
        cmp tmp0
        lda act_xh,y
        sbc tmp1
        bcs l_ao_no
        sec                             ; X top < Y feet
        lda act_yl,x
        sbc act_h,x
        sta tmp0
        lda act_yh,x
        sbc #0
        sta tmp1
        lda tmp0
        cmp act_yl,y
        lda tmp1
        sbc act_yh,y
        bvc +
        eor #$80
+       bpl l_ao_no
        sec                             ; Y top < X feet
        lda act_yl,y
        sbc act_h,y
        sta tmp0
        lda act_yh,y
        sbc #0
        sta tmp1
        lda tmp0
        cmp act_yl,x
        lda tmp1
        sbc act_yh,x
        bvc +
        eor #$80
+       bpl l_ao_no
        sec
        rts
l_ao_no:
        clc
        rts

act_stomp:
        jsr act_overlap
        bcs +
        lda #0
        rts
+       lda act_vyh,y
        bmi l_as_touch                  ; rising into it
        sec                             ; X's top + slack
        lda act_yl,x
        sbc act_h,x
        sta tmp0
        lda act_yh,x
        sbc #0
        sta tmp1
        clc
        lda tmp0
        adc #ACT_STOMP_SLACK
        sta tmp0
        lda tmp1
        adc #0
        sta tmp1
        lda tmp0                        ; Y's feet last tick at or above it?
        cmp act_pyl,y
        lda tmp1
        sbc act_pyh,y
        bvc +
        eor #$80
+       bmi l_as_touch
        lda #1
        rts
l_as_touch:
        lda #2
        rts
