;=======================================================================================
; lib/game/tilemap.asm - a horizontally scrolling character map, wider than the screen, kept
; in attic RAM and drawn into lib/video/rrb.asm's back buffer each frame, so RRB objects move
; over it. (The method comes from the mega65-smb3 port: main.asm "refresh".)
;
; The map is a 16-bit character screen (the same cells the VIC-IV shows: FCM characters
; at address / 64), tm_w characters a row (tm_w * 2 bytes), TM_ROWS rows, at TM_MAP. Each
; frame tm_draw copies the visible 41 cells of each row by DMA (40 cells plus one for the
; fine scroll) into the rows of the RRB back buffer, and sets rrb_textx for the fine
; scroll (the text start moves left 0-7 pixels: it slides under the left border), which
; rrb_flip shows in the same frame as the buffer, so nothing tears.
; Rows TM_ROWS .. RRB_ROWS-1 keep the RRB template (rrb_bg_set): a status bar. It moves
; with the fine scroll (up to 7 pixels), because the text start is one register for the
; whole screen and Xemu ignores mid-frame changes of it.
;
;   tm_init      after rrb_init, with tm_w set: works out the camera's limit, camera at 0
;   tm_follow    tm_target = the world x to keep in view (the player's centre): moves the
;                camera only when the target leaves the dead zone (screen pixels TM_DZ_L to
;                TM_DZ_R), then keeps it inside the map
;   tm_clamp     keeps tm_cam_x inside the map (after setting it yourself)
;   tm_draw      after rrb_begin: the map rows into the back buffer, rrb_textx, tm_origin
;   tm_origin    (word) the world x of the screen's first cell: an object at world x is at
;                rrb_x = x - tm_origin (lib/game/actors.asm does this)
;
; Settings (.weak): RRB_COLS must be 41 or more (RRB_COLS = 41 is enough). TM_MAP is any
; 28-bit address (DMA reads attic), TM_ROWS at most RRB_ROWS. Maps up to 4095 cells wide
; (32760 pixels). There is no vertical scrolling: the map is as high as the screen.
; Uses ptr1, ptr2, tmp0, tmp1, tmp5 (dma_copy_far). Needs lib/core/dma.asm and lib/video/rrb.asm.
;=======================================================================================

        .weak
TM_MAP          = $8200000              ; the map (attic; $8100000 is fcm_cache's)
TM_ROWS         = 24                    ; map rows on the screen (the rest: status bar)
TM_DZ_L         = 120                   ; dead zone, screen pixels
TM_DZ_R         = 184
        .endweak

TM_VIS          = 41                    ; cells drawn a row
        .cerror RRB_COLS < TM_VIS, "lib/game/tilemap.asm needs RRB_COLS = 41 or more"
        .cerror TM_ROWS > RRB_ROWS, "TM_ROWS is more than RRB_ROWS"

tm_w:           .word 0                 ; map width in characters
tm_cam_x:       .word 0                 ; camera: world x of the screen's left edge
tm_origin:      .word 0                 ; tm_cam_x & ~7
tm_target:      .word 0                 ; tm_follow's target
l_tm_max:       .word 0                 ; largest camera x
l_tm_stride:    .word 0
l_tm_src:       .dword 0
l_tm_dst:       .dword 0
l_tm_n:         .byte 0

tm_init:
        lda tm_w                        ; a row is tm_w * 2 bytes
        asl a
        sta l_tm_stride
        lda tm_w+1
        rol a
        sta l_tm_stride+1
        lda l_tm_stride                 ; limit = tm_w * 8 - 320 (0 if the map is narrow)
        sta l_tm_max
        lda l_tm_stride+1
        sta l_tm_max+1
        asl l_tm_max
        rol l_tm_max+1
        asl l_tm_max
        rol l_tm_max+1
        sec
        lda l_tm_max
        sbc #<320
        sta l_tm_max
        lda l_tm_max+1
        sbc #>320
        sta l_tm_max+1
        bcs +
        lda #0
        sta l_tm_max
        sta l_tm_max+1
+       lda #0
        sta tm_cam_x
        sta tm_cam_x+1
        sta tm_origin
        sta tm_origin+1
        rts

tm_follow:
        sec                             ; screen x of the target
        lda tm_target
        sbc tm_cam_x
        sta tmp0
        lda tm_target+1
        sbc tm_cam_x+1
        sta tmp1
        lda tmp0                        ; left of the dead zone?
        cmp #<TM_DZ_L
        lda tmp1
        sbc #>TM_DZ_L
        bvc +
        eor #$80
+       bpl l_tmf_right
        sec
        lda tm_target
        sbc #<TM_DZ_L
        sta tm_cam_x
        lda tm_target+1
        sbc #>TM_DZ_L
        sta tm_cam_x+1
        bra tm_clamp
l_tmf_right:
        lda #<TM_DZ_R                   ; right of it?
        cmp tmp0
        lda #>TM_DZ_R
        sbc tmp1
        bvc +
        eor #$80
+       bpl tm_clamp
        sec
        lda tm_target
        sbc #<TM_DZ_R
        sta tm_cam_x
        lda tm_target+1
        sbc #>TM_DZ_R
        sta tm_cam_x+1
tm_clamp:
        lda tm_cam_x+1
        bpl +
        lda #0                          ; left of the map
        sta tm_cam_x
        sta tm_cam_x+1
        rts
+       lda l_tm_max
        cmp tm_cam_x
        lda l_tm_max+1
        sbc tm_cam_x+1
        bcs +
        lda l_tm_max                    ; right of it
        sta tm_cam_x
        lda l_tm_max+1
        sta tm_cam_x+1
+       rts

tm_draw:
        lda tm_cam_x
        and #$f8
        sta tm_origin
        lda tm_cam_x+1
        sta tm_origin+1
        sta tmp1                        ; source column offset = (cam >> 3) * 2
        lda tm_origin
        lsr tmp1
        ror a
        lsr tmp1
        ror a
        clc
        adc #<TM_MAP
        sta l_tm_src
        lda tmp1
        adc #>TM_MAP
        sta l_tm_src+1
        lda #`TM_MAP
        adc #0
        sta l_tm_src+2
        lda #TM_MAP >> 24
        adc #0
        sta l_tm_src+3
        lda rrb_back                    ; destination: the back buffer's first row
        bne +
        lda #<RRB_SCR0
        sta l_tm_dst
        lda #>RRB_SCR0
        sta l_tm_dst+1
        lda #`RRB_SCR0
        sta l_tm_dst+2
        lda #RRB_SCR0 >> 24
        sta l_tm_dst+3
        bra l_tmd_rows
+       lda #<RRB_SCR1
        sta l_tm_dst
        lda #>RRB_SCR1
        sta l_tm_dst+1
        lda #`RRB_SCR1
        sta l_tm_dst+2
        lda #RRB_SCR1 >> 24
        sta l_tm_dst+3
l_tmd_rows:
        lda #TM_ROWS
        sta l_tm_n
l_tmd_row:
        ldx #3
-       lda l_tm_src,x
        sta ptr1,x
        lda l_tm_dst,x
        sta ptr2,x
        dex
        bpl -
        lda #<(TM_VIS * 2)
        sta tmp5
        lda #>(TM_VIS * 2)
        sta tmp5+1
        jsr dma_copy_far
        clc
        lda l_tm_src
        adc l_tm_stride
        sta l_tm_src
        lda l_tm_src+1
        adc l_tm_stride+1
        sta l_tm_src+1
        lda l_tm_src+2
        adc #0
        sta l_tm_src+2
        lda l_tm_src+3
        adc #0
        sta l_tm_src+3
        clc
        lda l_tm_dst
        adc #<RRB_ROW_BYTES
        sta l_tm_dst
        lda l_tm_dst+1
        adc #>RRB_ROW_BYTES
        sta l_tm_dst+1
        lda l_tm_dst+2
        adc #0
        sta l_tm_dst+2
        dec l_tm_n
        bne l_tmd_row
        lda tm_cam_x                    ; fine scroll, shown with this buffer
        and #7
        asl a
        sta tmp0
        sec
        lda #$50
        sbc tmp0
        sta rrb_textx
        rts
