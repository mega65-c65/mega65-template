;=======================================================================================
; ovldemo.asm - lib/core/overlay.asm test: copy over src/main.asm, set OVERLAYS=0 1 2 3 4 5 6 7
; 8 9 a in build.bat, build, then
;   python private\tools\xemu_run.py shot.png wait:4 peek:ov_res:12 peek:ov_done:1
; Expect ov_done = $5A and ov_res = 01 0c 02 0e 03 10 03 aa ff 00 a0 00 (tested in Xemu):
;   +0..+5  three calls 0 -> 1 -> 2 (nested): ovl1's count (kept in ovl1 across calls)
;           and (5 + count) * 2 from ovl2
;   +6      ovl2's own count after the three calls: 3
;   +7      overlay 10 (file OVLA) called from the resident part: $AA
;   +8      ovl_cur after that call, made with no overlay in the window: $ff
;   +9      ovl_cur after ovl0 returns: 0 (ovl0 was in the window)
;   +10     ovl0's own variable, kept across its FAR calls: $a0
;   +11     0: carry from ovl_boot_load (clear = every file loaded)
;=======================================================================================
        .cpu "45gs02"

        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

OVL_COUNT       = 11
OVL_MAIN        = 0
OVL_BUMP        = 1
OVL_TWICE       = 2
OVL_TEN         = 10

        * = $1fff
        .dsection res
        .cerror * > OVL_BASE, "the resident part runs into the overlay window"
        * = $100000
        .dsection ovl0
        * = $110000
        .dsection ovl1
        * = $120000
        .dsection ovl2
        * = $130000
        .dsection ovl3
        * = $140000
        .dsection ovl4
        * = $150000
        .dsection ovl5
        * = $160000
        .dsection ovl6
        * = $170000
        .dsection ovl7
        * = $180000
        .dsection ovl8
        * = $190000
        .dsection ovl9
        * = $1a0000
        .dsection ovla

        .section res
        .word $2001
        .word (+), 2026                 ; BASIC stub: BANK 0 : SYS 8210
        .byte $fe, $02, $30
        .byte ':'
        .byte $9e
        .text "8210"
        .byte 0
+       .word 0
        .fill $2012 - *
entry:
        cld
        jmp start
ov_done:        .byte 0
ov_res:         .fill 12

start:
        jsr dma_init
        jsr ovl_boot_load
        lda #0
        rol a
        sta ov_res+11
        #TAKEOVER
        jsr dma_init
        jsr ovl_init
        #FAR OVL_TEN, ten_id            ; nothing in the window
        sta ov_res+7
        lda ovl_cur
        sta ov_res+8
        lda #OVL_MAIN
        jsr ovl_load
        jsr main0
        lda ovl_cur
        sta ov_res+9
        lda #$5a
        sta ov_done
-       inc BORDERCOL
        bra -

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/files/loader.asm"
        .include "lib/core/overlay.asm"
        .send res

; ---- overlay 0: calls overlay 1 three times --------------------------------------------
        .section ovl0
        .word 0
        .logical OVL_BASE
main0:
        lda #$a0
        sta m0_keep
        ldx #0
m0_loop:
        stx m0_x
        lda #5
        #FAR OVL_BUMP, bump1            ; A = count, Y = (5 + count) * 2
        ldx m0_x
        sta ov_res,x
        tya
        sta ov_res+1,x
        inx
        inx
        cpx #6
        bne m0_loop
        #FAR OVL_TWICE, count2
        sta ov_res+6
        lda m0_keep
        sta ov_res+10
        rts
m0_x:           .byte 0
m0_keep:        .byte 0
        .cerror * > OVL_END, "overlay 0 is too big"
        .endlogical
        .send ovl0

; ---- overlay 1: its own counter, then a nested call into overlay 2 ---------------------
        .section ovl1
        .word 0
        .logical OVL_BASE
        .fill 100, $ea                  ; (bump1 at a different address from main0)
bump1:
        inc b1_count
        clc
        adc b1_count                    ; 5 + count
        #FAR OVL_TWICE, twice2
        tay
        lda b1_count
        rts
b1_count:       .byte 0
        .endlogical
        .send ovl1

; ---- overlay 2: A * 2, counting its calls ----------------------------------------------
        .section ovl2
        .word 0
        .logical OVL_BASE
        .fill 200, $ea
twice2:
        inc t2_count
        asl a
        rts
count2:
        lda t2_count
        rts
t2_count:       .byte 0
        .endlogical
        .send ovl2

; ---- overlays 3-9: fillers, so OVLA is overlay 10 ----------------------------------------
FILLER  .macro
        .word 0
        .byte \1
.endmacro
        .section ovl3
        #FILLER 3
        .send ovl3
        .section ovl4
        #FILLER 4
        .send ovl4
        .section ovl5
        #FILLER 5
        .send ovl5
        .section ovl6
        #FILLER 6
        .send ovl6
        .section ovl7
        #FILLER 7
        .send ovl7
        .section ovl8
        #FILLER 8
        .send ovl8
        .section ovl9
        #FILLER 9
        .send ovl9

        .section ovla
        .word 0
        .logical OVL_BASE
ten_id:
        lda #$aa
        rts
        .endlogical
        .send ovla
