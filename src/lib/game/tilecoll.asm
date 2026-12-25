;=======================================================================================
; lib/game/tilecoll.asm - tile collision for platform games: a map of one byte per 16x16
; cell, point probes, and a swept floor probe that handles slopes and one-way platforms.
; (The methods come from the mega65-smb3 port: c2-terrain.asm, main.asm.)
;
; The map: tc_w cells a row, tc_h rows, row-major, at TC_MAP (28-bit: chip RAM is the
; fastest for the CPU, attic works). Cell values:
;   $00          empty
;   $01          solid
;   $02          one-way platform: a floor only for feet coming down onto its top row;
;                never a wall or a ceiling (bodies jump up through it). TC_ONEWAY2 can name
;                a second one-way value from $03-$3F (a ladder's top: a floor that is also
;                climbable), and tc_no_oneway non-zero makes one-way cells no floor at all
;                (a body climbing down through one, or dropping through)
;   $03-$3F      not solid; the game's meaning (hazard, coin, water, ladder, door ...)
;   $40-$7F      solid; the game's meaning (? blocks, bricks ...): wall, floor, ceiling
;   $80-$FF      slope, profile (value & $7F) in TC_SLOPE_TAB: 16 bytes a profile, one a
;                pixel column, each the row in the cell where the surface starts (0 = the
;                top row, 15 = the bottom row, 16 = no floor in that column). Feet stand
;                on the surface; it is never a wall (bodies walk up it); a head bumps the
;                whole cell. Put slopes on solid cells (no overhangs).
;
; Coordinates are pixels: x a word (0 = the map's left edge), y a signed word (negative =
; above the map). Left of 0 and right of the map read as TC_EDGE (solid by default);
; above and below the map are empty (a body can jump over the top and fall out the
; bottom).
;
;   tc_init       after setting tc_w (word) and tc_h (byte, at most TC_MAX_ROWS): builds
;                 the row table
;   tc_cell       tc_x, tc_y -> A = the cell's value (flags set from A), tc_cx (word) and
;                 tc_cy (byte) = its cell coordinates. If tc_override is non-zero it is
;                 called with each value read from the map (A, tc_cx, tc_cy) and returns
;                 the value to use in A, keeping X/Y: timed changes such as switch blocks,
;                 without writing the map
;   tc_set        A = value, tc_cx / tc_cy = a cell inside the map: write it (broken
;                 bricks, used blocks, collected coins)
;   tc_wall       A = value: carry set if it stops sideways movement ($01, $40-$7F)
;   tc_ceiling    A = value: carry set if it stops a head ($01, $40-$FF)
;   tc_floor_pt   tc_x, tc_y: carry set if pixel (x, y) is floor for feet that were at
;                 tc_y0 (a one-way top counts only at or below tc_y0); A = value
;   tc_ground     the swept floor probe at foot x tc_x: tests y = tc_y0 .. tc_y1 pixel by
;                 pixel, so a fast fall can't pass through a floor. With tc_snap non-zero
;                 (a body standing on the ground) it tests tc_y0 - TC_STEP_UP .. tc_y1 +
;                 TC_STEP_UP instead: the body follows a slope down and steps up small
;                 rises instead of hopping or sticking. Carry set if it found a floor:
;                 tc_hit_y = the floor's top pixel row (put the feet there), A = value.
;
; "Feet at y" means the body's lowest pixel row is y - 1 and row y is the floor it stands
; on. All routines keep X and Y. They use ptr0, tmp0-tmp3 (and Z).
;=======================================================================================

        .weak
TC_MAP          = $48000                ; the collision map
TC_MAX_ROWS     = 32                    ; rows the row table has room for
TC_STEP_UP      = 4                     ; tc_ground's window for a grounded body (pixels)
TC_EDGE         = $01                   ; what lies left and right of the map
TC_SLOPE_TAB    = 0                     ; slope profiles (0: none, slopes are solid)
TC_ONEWAY2      = $02                   ; a second one-way value ($02: none)
        .endweak

tc_w:           .word 0                 ; map width in cells
tc_h:           .byte 0                 ; map height in cells
tc_override:    .word 0                 ; routine that may change a cell value, or 0
tc_x:           .word 0                 ; probe point
tc_y:           .word 0
tc_y0:          .word 0                 ; tc_ground: feet before the move ...
tc_y1:          .word 0                 ; ... and after it
tc_snap:        .byte 0                 ; tc_ground: non-zero for a grounded body
tc_no_oneway:   .byte 0                 ; non-zero: one-way cells are no floor
tc_cx:          .word 0                 ; cell of the last probe
tc_cy:          .byte 0
tc_hit_y:       .word 0                 ; tc_ground: the floor row found

l_tc_rlo:       .fill TC_MAX_ROWS       ; row addresses, bits 0-7 ...
l_tc_rmd:       .fill TC_MAX_ROWS       ; ... 8-15
l_tc_rhi:       .fill TC_MAX_ROWS       ; ... 16-23
l_tc_rmb:       .fill TC_MAX_ROWS       ; ... 24-27
l_tc_acc:       .dword 0
l_tcg_end:      .word 0

tc_init:
        lda #<TC_MAP
        sta l_tc_acc
        lda #>TC_MAP
        sta l_tc_acc+1
        lda #`TC_MAP
        sta l_tc_acc+2
        lda #TC_MAP >> 24
        sta l_tc_acc+3
        ldx #0
-       lda l_tc_acc
        sta l_tc_rlo,x
        lda l_tc_acc+1
        sta l_tc_rmd,x
        lda l_tc_acc+2
        sta l_tc_rhi,x
        lda l_tc_acc+3
        sta l_tc_rmb,x
        clc
        lda l_tc_acc
        adc tc_w
        sta l_tc_acc
        lda l_tc_acc+1
        adc tc_w+1
        sta l_tc_acc+1
        lda l_tc_acc+2
        adc #0
        sta l_tc_acc+2
        lda l_tc_acc+3
        adc #0
        sta l_tc_acc+3
        inx
        cpx #TC_MAX_ROWS
        bne -
        rts

; ptr0 = the address of cell (tc_cx, tc_cy); Z = 0
l_tc_ptr:
        phy
        ldy tc_cy
        clc
        lda l_tc_rlo,y
        adc tc_cx
        sta ptr0
        lda l_tc_rmd,y
        adc tc_cx+1
        sta ptr0+1
        lda l_tc_rhi,y
        adc #0
        sta ptr0+2
        lda l_tc_rmb,y
        adc #0
        sta ptr0+3
        ldz #0
        ply
        rts

tc_cell:
        phx
        phy
        lda tc_y+1
        bmi l_tc_empty                  ; above the map
        cmp #$10
        bcs l_tc_empty                  ; y >= 4096: below it
        sta tmp0
        lda tc_y                        ; row = y >> 4
        lsr tmp0
        ror a
        lsr tmp0
        ror a
        lsr tmp0
        ror a
        lsr tmp0
        ror a
        cmp tc_h
        bcs l_tc_empty                  ; below the map
        sta tc_cy
        lda tc_x+1                      ; column = x >> 4
        sta tc_cx+1
        lda tc_x
        lsr tc_cx+1
        ror a
        lsr tc_cx+1
        ror a
        lsr tc_cx+1
        ror a
        lsr tc_cx+1
        ror a
        sta tc_cx
        lda tc_cx+1                     ; past the right edge (or x "negative")?
        cmp tc_w+1
        bcc l_tc_in
        bne l_tc_edge
        lda tc_cx
        cmp tc_w
        bcs l_tc_edge
l_tc_in:
        jsr l_tc_ptr
        lda [ptr0],z
        ldx tc_override+1
        beq l_tc_done
        jsr l_tc_ovr
        bra l_tc_done
l_tc_edge:
        lda #TC_EDGE
        bra l_tc_done
l_tc_empty:
        lda #0
l_tc_done:
        ply
        plx
        cmp #0
        rts
l_tc_ovr:
        jmp (tc_override)

tc_set:
        pha
        jsr l_tc_ptr
        pla
        sta [ptr0],z
        rts

tc_wall:
        cmp #1
        beq l_tc_yes
        cmp #$40
        bcc l_tc_no
        cmp #$80
        bcs l_tc_no
l_tc_yes:
        sec
        rts
l_tc_no:
        clc
        rts

tc_ceiling:
        cmp #1
        beq l_tc_yes
        cmp #$40                        ; carry set for $40-$FF
        rts

tc_floor_pt:
        jsr tc_cell
        sta tmp1
        beq l_tcf_no
        cmp #1
        beq l_tcf_yes
        cmp #2
        beq l_tcf_oneway
        .if TC_ONEWAY2 != 2
        cmp #TC_ONEWAY2
        beq l_tcf_oneway
        .endif
        cmp #$40
        bcc l_tcf_no
        cmp #$80
        bcc l_tcf_yes
        .if TC_SLOPE_TAB == 0
        bra l_tcf_yes
        .else
        phy                             ; surface row = profile[(v & $7F) * 16 + (x & 15)]
        and #$7f
        sta tmp2
        lda #0
        sta tmp3
        asl tmp2
        rol tmp3
        asl tmp2
        rol tmp3
        asl tmp2
        rol tmp3
        asl tmp2
        rol tmp3
        lda tc_x
        and #15
        ora tmp2
        clc
        adc #<TC_SLOPE_TAB
        sta tmp2
        lda tmp3
        adc #>TC_SLOPE_TAB
        sta tmp3
        ldy #0
        lda (tmp2),y
        sta tmp2
        ply
        lda tc_y
        and #15
        cmp tmp2                        ; carry set: at or below the surface
        lda tmp1
        rts
        .endif
l_tcf_oneway:
        lda tc_no_oneway
        bne l_tcf_no
        lda tc_y                        ; only its top row ...
        and #15
        bne l_tcf_no
        lda tc_y                        ; ... and only at or below where the feet were
        cmp tc_y0
        lda tc_y+1
        sbc tc_y0+1
        bvc +
        eor #$80
+       bmi l_tcf_no
l_tcf_yes:
        lda tmp1
        sec
        rts
l_tcf_no:
        lda tmp1
        clc
        rts

tc_ground:
        lda tc_y0
        sta tc_y
        lda tc_y0+1
        sta tc_y+1
        lda tc_y1
        sta l_tcg_end
        lda tc_y1+1
        sta l_tcg_end+1
        lda tc_snap
        beq l_tcg_loop
        sec
        lda tc_y
        sbc #TC_STEP_UP
        sta tc_y
        lda tc_y+1
        sbc #0
        sta tc_y+1
        clc
        lda l_tcg_end
        adc #TC_STEP_UP
        sta l_tcg_end
        lda l_tcg_end+1
        adc #0
        sta l_tcg_end+1
l_tcg_loop:
        jsr tc_floor_pt
        bcs l_tcg_hit
        lda tc_y                        ; the last row tested?
        cmp l_tcg_end
        lda tc_y+1
        sbc l_tcg_end+1
        bvc +
        eor #$80
+       bpl l_tcg_miss
        inc tc_y
        bne l_tcg_loop
        inc tc_y+1
        bra l_tcg_loop
l_tcg_hit:
        pha
        lda tc_y
        sta tc_hit_y
        lda tc_y+1
        sta tc_hit_y+1
        pla
        sec
        rts
l_tcg_miss:
        lda #0
        clc
        rts
