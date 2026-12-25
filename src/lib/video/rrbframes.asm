;=======================================================================================
; lib/video/rrbframes.asm - RRB objects drawn from frames kept in attic, shifted to their
; pixel row by DMA as they are drawn: no pre-shifted copies (lib/video/rrb.asm's
; rrb_make_shifts keeps 8 of every picture), so a game can have hundreds of frames.
; (From jumpmaker65, where every actor is drawn this way.)
;
; A frame is RRB_W * 8 pixels wide and up to RF_ROWS * 8 tall, one byte a pixel (0 = see-
; through), stored column-major: each 8-pixel column is RF_ROWS * 64 bytes of 8-byte pixel
; rows, top to bottom, which is exactly the byte order of a stack of FCM characters. rf_unpack
; lays each column out in attic with 64 blank bytes above and below it. To draw a frame at
; pixel row y, one DMA a column copies (rows + 1) * 64 bytes starting 64 - (y & 7) * 8 bytes
; into the column: it arrives shifted by y & 7, the blank margins clearing the rest, in the
; object's slot characters (double-buffered: a set per RRB buffer). rrb_put draws them with
; rrb_cstep = RF_ROWS + 1 (a slot column's characters are consecutive).
;
;   rf_unpack    ptr1 = the packed frames (28-bit, RRB_W * RF_ROWS * 64 bytes each, one after
;                another), rf_count (word) = how many: unpacks them to RF_FRAMES (frame n is
;                at RF_FRAMES + n * RF_FRAME)
;   rf_draw      after rrb_begin: one frame as an RRB object. rf_frame (word), rf_slot (0 to
;                RF_SLOTS-1: whose characters, one per object drawn this frame), rf_x (word,
;                rrb_x: pixels from the text start), rf_y (signed word: the frame's top pixel
;                row), rf_rows (its height in character rows, 1-RF_ROWS), rf_flip (non-zero:
;                mirrored, by the RRB flip bit and the columns swapped). Rows above row 0 or
;                at RF_ROW_END and below are skipped. Keeps X.
;
; Settings (.weak): RF_FRAMES (attic, 64 KB aligned), RF_CHARS (chip RAM, 64-byte aligned:
; RF_SLOTS * 2 * RF_SLOT_BYTES), RF_SLOTS, RF_ROWS, RF_ROW_END (a status bar's first row).
; Uses ptr1, ptr2, tmp0-tmp3, tmp4, tmp5 and the hardware multiplier. Needs lib/core/dma.asm
; and lib/video/rrb.asm.
;=======================================================================================

        .weak
RF_FRAMES       = $8400000              ; unpacked frames (attic)
RF_CHARS        = $44000                ; slot characters (chip RAM)
RF_SLOTS        = 16                    ; objects drawn a frame
RF_ROWS         = 4                     ; character rows of the tallest frame
RF_ROW_END      = RRB_ROWS              ; rows from here down aren't drawn
        .endweak

RF_COL          = (RF_ROWS + 2) * 64    ; an unpacked column: 64 blank, the pixels, 64 blank
RF_FRAME        = RRB_W * RF_COL        ; an unpacked frame
RF_IN_FRAME     = RRB_W * RF_ROWS * 64  ; a packed frame
RF_COL_CHARS    = RF_ROWS + 1           ; characters a slot column (a frame shifted down)
RF_SLOT_BYTES   = RRB_W * RF_COL_CHARS * 64
        .cerror (RF_FRAMES & $ffff) != 0, "RF_FRAMES must start a 64 KB bank"
        .cerror (RF_CHARS & 63) != 0, "RF_CHARS must be 64-byte aligned"

rf_count:       .word 0
rf_frame:       .word 0
rf_slot:        .byte 0
rf_x:           .word 0
rf_y:           .word 0
rf_rows:        .byte 0
rf_flip:        .byte 0
l_rf_src:       .dword 0
l_rf_dst:       .dword 0
l_rf_n:         .word 0
l_rf_row0:      .word 0
l_rf_ch:        .word 0

;---------------------------------------------------------------------------------------
rf_unpack:
        ldx #3
-       lda ptr1,x
        sta l_rf_src,x
        dex
        bpl -
        lda #<RF_FRAMES
        sta l_rf_dst
        lda #>RF_FRAMES
        sta l_rf_dst+1
        lda #`RF_FRAMES
        sta l_rf_dst+2
        lda #RF_FRAMES >> 24
        sta l_rf_dst+3
l_rfu_loop:
        lda rf_count
        ora rf_count+1
        bne +
        rts
+       lda l_rf_dst                    ; clear the frame
        sta tmp4
        lda l_rf_dst+1
        sta tmp4+1
        lda #<RF_FRAME
        sta tmp5
        lda #>RF_FRAME
        sta tmp5+1
        lda l_rf_dst+3                  ; megabyte = address bits 20-27
        asl a
        asl a
        asl a
        asl a
        sta tmp0
        lda l_rf_dst+2
        lsr a
        lsr a
        lsr a
        lsr a
        ora tmp0
        tax
        lda l_rf_dst+2
        and #$0f
        tay
        lda #0
        jsr dma_fill
        ldx #0                          ; each column, 64 bytes into its place
l_rfu_col:
        phx
        ldy #3
-       lda l_rf_src,y
        sta ptr1,y
        dey
        bpl -
        clc
        lda l_rf_dst
        adc l_rfu_off_lo,x
        sta ptr2
        lda l_rf_dst+1
        adc l_rfu_off_hi,x
        sta ptr2+1
        lda l_rf_dst+2
        adc #0
        sta ptr2+2
        lda l_rf_dst+3
        sta ptr2+3
        lda #<(RF_ROWS * 64)
        sta tmp5
        lda #>(RF_ROWS * 64)
        sta tmp5+1
        jsr dma_copy_far
        clc                             ; the next packed column
        lda l_rf_src
        adc #<(RF_ROWS * 64)
        sta l_rf_src
        lda l_rf_src+1
        adc #>(RF_ROWS * 64)
        sta l_rf_src+1
        lda l_rf_src+2
        adc #0
        sta l_rf_src+2
        lda l_rf_src+3
        adc #0
        sta l_rf_src+3
        plx
        inx
        cpx #RRB_W
        bne l_rfu_col
        clc                             ; the next frame
        lda l_rf_dst
        adc #<RF_FRAME
        sta l_rf_dst
        lda l_rf_dst+1
        adc #>RF_FRAME
        sta l_rf_dst+1
        lda l_rf_dst+2
        adc #0
        sta l_rf_dst+2
        lda rf_count
        bne +
        dec rf_count+1
+       dec rf_count
        jmp l_rfu_loop
l_rfu_off_lo:   .byte <(64 + range(RRB_W) * RF_COL)
l_rfu_off_hi:   .byte >(64 + range(RRB_W) * RF_COL)

;---------------------------------------------------------------------------------------
rf_draw:
        phx
        lda rf_y                        ; first row = y >> 3 (arithmetic)
        sta tmp2
        lda rf_y+1
        cmp #$80
        ror a
        ror tmp2
        cmp #$80
        ror a
        ror tmp2
        cmp #$80
        ror a
        ror tmp2
        sta l_rf_row0+1
        lda tmp2
        sta l_rf_row0
        lda l_rf_row0+1                 ; far above or below the screen: nothing
        beq +
        cmp #$ff
        beq +
        plx
        rts
+       ; source: RF_FRAMES + frame * RF_FRAME + 64 - (y & 7) * 8
        lda rf_frame
        sta MULTINA
        lda rf_frame+1
        sta MULTINA+1
        lda #0
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+2
        sta MULTINB+3
        lda #<RF_FRAME
        sta MULTINB
        lda #>RF_FRAME
        sta MULTINB+1
        lda rf_y
        and #7
        asl a
        asl a
        asl a
        sta tmp0
        sec
        lda #64
        sbc tmp0
        clc
        adc MULTOUT
        sta l_rf_src
        lda MULTOUT+1
        adc #0
        sta l_rf_src+1
        lda MULTOUT+2
        adc #`RF_FRAMES
        sta l_rf_src+2
        lda #RF_FRAMES >> 24
        adc #0
        sta l_rf_src+3
        ; destination: RF_CHARS + (slot * 2 + buffer) * RF_SLOT_BYTES
        lda rf_slot
        asl a
        ora rrb_back
        sta MULTINA
        lda #0
        sta MULTINA+1
        lda #<RF_SLOT_BYTES
        sta MULTINB
        lda #>RF_SLOT_BYTES
        sta MULTINB+1
        clc
        lda MULTOUT
        adc #<RF_CHARS
        sta l_rf_dst
        lda MULTOUT+1
        adc #>RF_CHARS
        sta l_rf_dst+1
        lda MULTOUT+2
        adc #`RF_CHARS
        sta l_rf_dst+2
        lda #0
        sta l_rf_dst+3
        lda rf_rows                     ; bytes a column: (rows + 1) * 64
        inc a
        lsr a
        lsr a
        sta l_rf_n+1
        lda rf_rows
        inc a
        and #3
        lsr a
        ror a
        ror a
        sta l_rf_n
        ldy #0
l_rfd_col:
        phy
        tya                             ; source column: mirrored, the last first
        ldx rf_flip
        beq +
        eor #$ff
        clc
        adc #RRB_W
+       tax
        clc
        lda l_rf_src
        adc l_rfd_scol_lo,x
        sta ptr1
        lda l_rf_src+1
        adc l_rfd_scol_hi,x
        sta ptr1+1
        lda l_rf_src+2
        adc #0
        sta ptr1+2
        lda l_rf_src+3
        adc #0
        sta ptr1+3
        clc
        lda l_rf_dst
        adc l_rfd_dcol_lo,y
        sta ptr2
        lda l_rf_dst+1
        adc l_rfd_dcol_hi,y
        sta ptr2+1
        lda l_rf_dst+2
        adc #0
        sta ptr2+2
        lda #0
        sta ptr2+3
        lda l_rf_n
        sta tmp5
        lda l_rf_n+1
        sta tmp5+1
        jsr dma_copy_far
        ply
        iny
        cpy #RRB_W
        bne l_rfd_col
        ; the rows: rrb_put 0 .. rows, a slot column's characters RF_COL_CHARS apart
        lda rf_flip
        beq +
        lda #$40
+       sta rrb_cflags
        lda #0
        sta rrb_ccol
        lda #RF_COL_CHARS
        sta rrb_cstep
        lda rf_x
        sta rrb_x
        lda rf_x+1
        sta rrb_x+1
        lda l_rf_dst                    ; first character = destination / 64
        sta tmp0
        lda l_rf_dst+1
        sta tmp1
        lda l_rf_dst+2
        ldy #6
-       lsr a
        ror tmp1
        ror tmp0
        dey
        bne -
        lda tmp0
        sta l_rf_ch
        lda tmp1
        sta l_rf_ch+1
        ldy #0
l_rfd_row:
        clc
        tya
        adc l_rf_row0
        sta tmp2
        lda l_rf_row0+1
        adc #0
        bne l_rfd_next                  ; above the screen
        lda tmp2
        cmp #RF_ROW_END
        bcs l_rfd_next
        sta rrb_row
        clc
        tya
        adc l_rf_ch
        sta rrb_char
        lda l_rf_ch+1
        adc #0
        sta rrb_char+1
        phy
        jsr rrb_put
        ply
l_rfd_next:
        iny
        cpy rf_rows
        beq l_rfd_row
        bcc l_rfd_row
        lda #1
        sta rrb_cstep
        plx
        rts
l_rfd_scol_lo:  .byte <(range(RRB_W) * RF_COL)
l_rfd_scol_hi:  .byte >(range(RRB_W) * RF_COL)
l_rfd_dcol_lo:  .byte <(range(RRB_W) * RF_COL_CHARS * 64)
l_rfd_dcol_hi:  .byte >(range(RRB_W) * RF_COL_CHARS * 64)
