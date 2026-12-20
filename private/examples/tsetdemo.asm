;=======================================================================================
; private/examples/tsetdemo.asm - lib/files/tileset.asm test (MCTS tilesets).
;
; Boot: load_to_attic puts "TILESET" (an MCTS file, e.g. from tools/mcts.py) at
; TSET_ATTIC. Then #TAKEOVER, video_fcm, tset_open, tset_palette, and every tile with
; an ID 1..255 drawn on the 40x25 screen in ID order, packed in rows (one DMA per
; character, through tset_find), until the screen is full. tset_copy also copies the
; lowest-numbered tile to COPY_DEST for a byte-exact check.
;
; To build it: copy this file over src/main.asm and put the tileset on the disk as
; "tileset" (c1541 -write FILE tileset). Results for the harness:
;   ts_ok      1 = tset_open accepted the file, 2 = it refused it
;   ts_first   the ID copied to COPY_DEST, ts_fw / ts_fh its size
;   ts_drawn   tiles drawn
;   ts_missing 1 if tset_find reported ID 0 missing (it must)
;   ts_done    1 when finished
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

COPY_DEST       = $12000                ; bank 1, clear of colour RAM ($1F800)

entry:
        cld
        lda #0
        ldx #ts_vars_end - ts_vars - 1
-       sta ts_vars,x
        dex
        bpl -
        ldx #3
-       lda tset_attic_addr,x
        sta ld_attic,x
        dex
        bpl -
        lda #7
        ldx #<n_tileset
        ldy #>n_tileset
        jsr load_to_attic
        bcs fail
        #TAKEOVER
        lda #<fcm_irq
        sta irq_hook
        lda #>fcm_irq
        sta irq_hook+1
        jsr irq_install
        cli
        jsr fcm_init

        jsr tset_open
        lda #1
        bcc +
        lda #2
+       sta ts_ok
        cmp #1
        bne fail
        jsr tset_palette
        lda #0                          ; ID 0 is never a tile
        jsr tset_find
        lda #0
        rol
        sta ts_missing

        ; the first tile there is -> COPY_DEST
        lda #1
        sta id
-       lda id
        jsr tset_find
        bcc +
        inc id
        bne -
        bra fail
+       lda id
        sta ts_first
        lda tset_w
        sta ts_fw
        lda tset_h
        sta ts_fh
        lda #<COPY_DEST
        sta ptr2
        lda #>COPY_DEST
        sta ptr2+1
        lda #`COPY_DEST
        sta ptr2+2
        lda #0
        sta ptr2+3
        lda id
        jsr tset_copy

        ; every tile, packed in rows
        lda #0
        jsr fcm_clear
        lda #0
        sta cx
        sta cy
        sta rowh
        lda #1
        sta id
next_id:
        lda id
        jsr tset_find
        bcs skip
        lda cx                          ; doesn't fit on this row: next row
        clc
        adc tset_w
        cmp #41
        bcc +
        lda #0
        sta cx
        lda cy
        clc
        adc rowh
        sta cy
        lda #0
        sta rowh
+       lda cx
        clc
        adc tset_w
        cmp #41
        bcs skip                        ; wider than the screen
        lda cy
        clc
        adc tset_h
        cmp #26
        bcs show                        ; screen full
        jsr draw_tile
        inc ts_drawn
        lda cx
        clc
        adc tset_w
        sta cx
        lda tset_h
        cmp rowh
        bcc skip
        sta rowh
skip:
        inc id
        bne next_id
show:
        jsr fcm_present
        lda #1
        sta ts_done
park:
        bra park
fail:
        inc BORDERCOL
        bra fail

; the tile tset_find just found -> the back buffer, its top-left cell at cx, cy
draw_tile:
        lda #0
        sta trow
dt_row:
        lda #0
        sta tcol
dt_col:
        lda cx                          ; ptr2 = fb_bank : fbcol(cx + c) + (cy + r) * 64
        clc
        adc tcol
        tax
        lda cy
        clc
        adc trow
        sta tmp0
        lda #0
        sta tmp1
        ldy #6
-       asl tmp0
        rol tmp1
        dey
        bne -
        clc
        lda fbcol_lo,x
        adc tmp0
        sta ptr2
        lda fbcol_hi,x
        adc tmp1
        sta ptr2+1
        lda fb_bank
        sta ptr2+2
        lda #0
        sta ptr2+3
        lda #64
        sta tmp5
        lda #0
        sta tmp5+1
        jsr dma_copy_far
        clc                             ; next character of the tile
        lda ptr1
        adc #64
        sta ptr1
        bcc +
        inc ptr1+1
        bne +
        inc ptr1+2
+       inc tcol
        lda tcol
        cmp tset_w
        bne dt_col
        inc trow
        lda trow
        cmp tset_h
        bne dt_row
        rts

tset_attic_addr: .dword TSET_ATTIC
n_tileset:      .text "TILESET"
ts_vars:
ts_ok:          .byte 0
ts_first:       .byte 0
ts_fw:          .byte 0
ts_fh:          .byte 0
ts_drawn:       .byte 0
ts_missing:     .byte 0
ts_done:        .byte 0
id:             .byte 0
cx:             .byte 0
cy:             .byte 0
rowh:           .byte 0
trow:           .byte 0
tcol:           .byte 0
ts_vars_end:
        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/files/loader.asm"
        .include "lib/video/video_fcm.asm"
        .include "lib/files/tileset.asm"
