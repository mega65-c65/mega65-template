;=======================================================================================
; lib/files/tileset.asm - MCTS tilesets (docs/TILESET_FORMAT.md, tools/mcts.py) kept in attic:
; tiles found by ID, their characters copied out by DMA, the palette written to the VIC.
; Needs lib/core/dma.asm. From mega-simcity (src/tileset_load.asm).
;
; At boot, load the file into attic with load_to_attic (lib/files/loader.asm), ld_attic =
; TSET_ATTIC. The staging buffer takes LD_STAGE_MAX bytes ($F000 by default); for a
; bigger tileset (up to 65,534 bytes) define LD_STAGE_MAX = $FFFE: bank 5 is free at
; boot.
;
;   tset_open     Checks the file and indexes its tile table by ID. Carry set if it is
;                 not a version 1 MCTS tileset, or its data doesn't fit in 64 KB. Only
;                 tile IDs below TSET_ID_LIMIT (at most 256) are indexed.
;   tset_find     A = tile ID. Carry set if the tileset has no such tile. Otherwise
;                 tset_w / tset_h = its size in characters, tset_first = the number of
;                 its first character in the file, ptr1 = the attic address (dword) of
;                 its characters.
;   tset_copy     A = tile ID, ptr2 = 28-bit destination (dword, byte 3 = bits 24-27).
;                 Copies the tile's w x h characters there, 64 bytes each, left to
;                 right then top to bottom. Carry set if the tile is missing. Changes
;                 ptr1, ptr2 and tmp5 (dma_copy_far).
;   tset_palette  Writes the file's colours to the VIC palette from colour 0, in the
;                 bank $D070 MAPEDPAL selects; colours the file doesn't hold stay as
;                 they were. I/O must be visible at $D000.
;   tset_ncol     The colour count (0 = 256); tset_ntiles the tile count.
;
; Programs refer to tiles by ID, never by position, so a tileset edited elsewhere (tiles
; moved, added, renamed) still works. Check a tile's size with tset_find when the code
; depends on it, and report a missing ID rather than drawing something else.
; Uses ptr0 (lda [ptr0],z) and leaves Z = 0.
;=======================================================================================

        .weak
TSET_ATTIC      = $8300000              ; the file body (without its 2 PRG bytes)
TSET_ID_LIMIT   = 256                   ; IDs 0 .. TSET_ID_LIMIT-1 are indexed
        .endweak
        .cerror TSET_ID_LIMIT < 1 || TSET_ID_LIMIT > 256, "TSET_ID_LIMIT must be 1..256"
        .cerror (TSET_ATTIC & $FF) != 0, "TSET_ATTIC must be 256-byte aligned"

tset_ncol:      .byte 0
tset_ntiles:    .word 0
tset_w:         .byte 0
tset_h:         .byte 0
tset_first:     .word 0
l_ts_off:       .word 0                 ; header length, then the palette's offset
l_ts_chars:     .word 0                 ; the character data's offset
l_ts_left:      .word 0
l_ts_cnt:       .word 0                 ; colours (0 -> 256) as 16 bits
l_ts_magic:     .byte $4D, $43, $54, $53        ; "MCTS" (bytes: -a would shift .text)
l_tix_lo:       .fill TSET_ID_LIMIT     ; per ID: first character ($FFFF = missing),
l_tix_hi:       .fill TSET_ID_LIMIT     ;   width, height
l_tix_w:        .fill TSET_ID_LIMIT
l_tix_h:        .fill TSET_ID_LIMIT

; ptr0 = TSET_ATTIC + A:X (A = high byte of the offset, X = low)
l_ts_point:
        stx ptr0
        clc
        adc #>TSET_ATTIC
        sta ptr0+1
        lda #`TSET_ATTIC
        adc #0
        sta ptr0+2
        lda #TSET_ATTIC >> 24
        adc #0
        sta ptr0+3
        rts

;---------------------------------------------------------------------------------------
tset_open:
        lda #0
        tax
        jsr l_ts_point
        ldy #3                          ; "MCTS"
l_to_id:
        tya
        taz
        lda [ptr0],z
        cmp l_ts_magic,y
        bne l_to_bad
        dey
        bpl l_to_id
        ldz #4                          ; version 1
        lda [ptr0],z
        cmp #1
        bne l_to_bad
        ldz #7                          ; character format 0 (full colour)
        lda [ptr0],z
        bne l_to_bad
        ldz #5                          ; header length
        lda [ptr0],z
        sta l_ts_off
        inz
        lda [ptr0],z
        sta l_ts_off+1
        ldz #20                         ; colour count
        lda [ptr0],z
        sta tset_ncol
        ldz #21                         ; tile count
        lda [ptr0],z
        sta tset_ntiles
        inz
        lda [ptr0],z
        sta tset_ntiles+1
        cmp #$10                        ; 4096+ entries can't fit in 64 KB
        bcs l_to_bad

        ldx #0                          ; every ID missing until the table says otherwise
        lda #$FF
l_to_clr:
        sta l_tix_lo,x
        sta l_tix_hi,x
        inx
        cpx #<TSET_ID_LIMIT             ; (256 -> 0: the whole page)
        bne l_to_clr

        ; walk the table: each tile's first character is the count so far
        lda #0
        sta tset_first
        sta tset_first+1
        lda tset_ntiles
        sta l_ts_left
        lda tset_ntiles+1
        sta l_ts_left+1
        lda l_ts_off+1
        ldx l_ts_off
        jsr l_ts_point
l_to_tile:
        lda l_ts_left
        ora l_ts_left+1
        beq l_to_walked
        ldz #2                          ; a tile 0 characters wide or tall is broken
        lda [ptr0],z
        beq l_to_bad
        inz
        lda [ptr0],z
        beq l_to_bad
        ldz #1                          ; ID: only IDs below the limit are indexed
        lda [ptr0],z
        bne l_to_skip
        dez
        lda [ptr0],z
        .if TSET_ID_LIMIT < 256
        cmp #TSET_ID_LIMIT
        bcs l_to_skip
        .endif
        tax
        lda tset_first
        sta l_tix_lo,x
        lda tset_first+1
        sta l_tix_hi,x
        ldz #2
        lda [ptr0],z
        sta l_tix_w,x
        inz
        lda [ptr0],z
        sta l_tix_h,x
l_to_skip:
        ldz #2                          ; first += w * h
        lda [ptr0],z
        tax
        inz
        lda [ptr0],z
        tay
l_to_add:
        txa
        clc
        adc tset_first
        sta tset_first
        bcc +
        inc tset_first+1
+       dey
        bne l_to_add
        lda tset_first+1                ; 1024+ characters can't fit in 64 KB
        cmp #4
        bcs l_to_bad
        clc                             ; next entry (+16)
        lda ptr0
        adc #16
        sta ptr0
        bcc +
        inc ptr0+1
        bne +
        inc ptr0+2
+       lda l_ts_left
        bne +
        dec l_ts_left+1
+       dec l_ts_left
        bra l_to_tile

l_to_bad:
        ldz #0
        sec
        rts

l_to_walked:
        ; palette = header + 16 * tiles; characters = palette + 3 * colours
        lda tset_ntiles
        sta l_ts_chars
        lda tset_ntiles+1
        sta l_ts_chars+1
        ldx #4
-       asl l_ts_chars
        rol l_ts_chars+1
        dex
        bne -
        clc
        lda l_ts_off
        adc l_ts_chars
        sta l_ts_off
        lda l_ts_off+1
        adc l_ts_chars+1
        sta l_ts_off+1
        bcs l_to_bad
        lda #0                          ; colours as 16 bits: 0 -> $0100, else $00nn
        ldx tset_ncol
        stx l_ts_cnt
        bne +
        lda #1
+       sta l_ts_cnt+1
        lda l_ts_off
        sta l_ts_chars
        lda l_ts_off+1
        sta l_ts_chars+1
        ldy #3
-       clc
        lda l_ts_chars
        adc l_ts_cnt
        sta l_ts_chars
        lda l_ts_chars+1
        adc l_ts_cnt+1
        sta l_ts_chars+1
        bcs l_to_bad
        dey
        bne -
        ; every character inside 64 KB: characters + 64 * count <= $FFFF
        lda tset_first                  ; 64 * count = count << 6, as 24 bits in tmp0-2
        sta tmp0
        lda tset_first+1
        sta tmp1
        lda #0
        sta tmp2
        ldx #6
-       asl tmp0
        rol tmp1
        rol tmp2
        dex
        bne -
        clc
        lda tmp0
        adc l_ts_chars
        lda tmp1
        adc l_ts_chars+1
        lda tmp2
        adc #0
        bne l_to_bad
        ldz #0
        clc
        rts

;---------------------------------------------------------------------------------------
tset_find:
        .if TSET_ID_LIMIT < 256
        cmp #TSET_ID_LIMIT
        bcs l_tf_out                    ; (carry set: missing)
        .endif
        tax
        lda l_tix_lo,x
        and l_tix_hi,x
        cmp #$FF
        beq l_tf_none
        lda l_tix_w,x
        sta tset_w
        lda l_tix_h,x
        sta tset_h
        lda l_tix_lo,x
        sta tset_first
        sta ptr1
        lda l_tix_hi,x
        sta tset_first+1
        sta ptr1+1
        lda #0
        sta ptr1+2
        ldx #6                          ; ptr1 = first * 64
-       asl ptr1
        rol ptr1+1
        rol ptr1+2
        dex
        bne -
        clc                             ; + the character data's offset
        lda ptr1
        adc l_ts_chars
        sta ptr1
        lda ptr1+1
        adc l_ts_chars+1
        sta ptr1+1
        lda ptr1+2
        adc #0
        sta ptr1+2
        clc                             ; + TSET_ATTIC (its low byte is 0)
        lda ptr1+1
        adc #>TSET_ATTIC
        sta ptr1+1
        lda ptr1+2
        adc #`TSET_ATTIC
        sta ptr1+2
        lda #TSET_ATTIC >> 24
        adc #0
        sta ptr1+3
        clc
l_tf_out:
        rts
l_tf_none:
        sec
        rts

;---------------------------------------------------------------------------------------
tset_copy:
        jsr tset_find
        bcs l_tc_out
        lda #0                          ; tmp5 = w * h * 64 (under 64 KB: tset_open checked)
        sta tmp5
        sta tmp5+1
        ldy tset_h
-       clc
        lda tmp5
        adc tset_w
        sta tmp5
        bcc +
        inc tmp5+1
+       dey
        bne -
        ldx #6
-       asl tmp5
        rol tmp5+1
        dex
        bne -
        jsr dma_copy_far
        clc
l_tc_out:
        rts

;---------------------------------------------------------------------------------------
tset_palette:
        lda l_ts_off+1
        ldx l_ts_off
        jsr l_ts_point                  ; ptr0 = the reds
        lda #>$D100
        sta l_tp_sta+2
l_tp_block:
        ldx #0
l_tp_col:
        txa
        taz
        lda [ptr0],z
l_tp_sta:
        sta $D100,x
        inx
        cpx tset_ncol                   ; (0: all 256)
        bne l_tp_col
        clc                             ; next block: ptr0 += the colour count
        lda ptr0
        adc l_ts_cnt
        sta ptr0
        lda ptr0+1
        adc l_ts_cnt+1
        sta ptr0+1
        lda ptr0+2
        adc #0
        sta ptr0+2
        lda ptr0+3
        adc #0
        sta ptr0+3
        inc l_tp_sta+2                  ; $D100 red, $D200 green, $D300 blue
        lda l_tp_sta+2
        cmp #>$D400
        bne l_tp_block
        ldz #0
        rts
