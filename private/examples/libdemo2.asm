;=======================================================================================
; private/examples/libdemo2.asm - the second set of library modules (tested in Xemu):
; kfile (save + load + compare after #TAKEOVER), draw (filled rectangle + outline,
; disc, circle, lines), hwsprite + mouse (an arrow pointer following the mouse),
; rtc, palette fade out/in, math (hardware random seed), then the 80-column text
; console printing the results and waiting for a key from the hardware key queue.
;
; Build: copy over src/main.asm and run build.bat (no asset files needed; the program
; writes HISCORE1 to the disk, so the D81 must be writable).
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
entry:
        cld
        jsr kfile_capture
        #TAKEOVER
        jsr irq_install
        cli
        jsr fcm_init
        jsr rand_seed_hw
        ; ---- drawing ----
        lda #6
        jsr fcm_clear
        lda #2
        sta draw_col
        lda #<20
        sta draw_x0
        lda #0
        sta draw_x0+1
        sta draw_w+1
        lda #20
        sta draw_y0
        lda #100
        sta draw_w
        lda #60
        sta draw_h
        jsr draw_fill
        lda #7
        sta draw_col
        jsr draw_rect
        lda #5
        sta draw_col
        lda #<220
        sta draw_x0
        lda #100
        sta draw_y0
        lda #40
        sta draw_r
        jsr draw_disc
        lda #1
        sta draw_col
        lda #50
        sta draw_r
        jsr draw_circle
        lda #<300
        sta draw_x0
        lda #>300
        sta draw_x0+1
        lda #190
        sta draw_y0
        lda #<10
        sta draw_x1
        lda #0
        sta draw_x1+1
        lda #150
        sta draw_y1
        lda #14
        sta draw_col
        jsr draw_line
        lda #10
        sta draw_y0
        lda #<315
        sta draw_x0
        lda #>315
        sta draw_x0+1
        lda #13
        sta draw_col
        jsr draw_line
        jsr fcm_present
        ; ---- hardware sprite + mouse ----
        jsr hws_init
        ldx #0
        lda #<arrow_data
        ldy #>arrow_data
        jsr hws_shape
        lda #1
        jsr hws_colour
        jsr hws_on
        jsr mouse_init
        ; ---- clock, save/load ----
        jsr rtc_read
        lda #0
        rol
        sta rtc_bad
        ldx #63                         ; a pattern at $12000
        lda #0
        sta ptr0
        lda #$20
        sta ptr0+1
        lda #1
        sta ptr0+2
        lda #0
        sta ptr0+3
-       txa
        eor #$a5
        phx
        plz
        sta [ptr0],z
        dex
        bpl -
        lda #1
        sta kf_bank
        lda #<$2000
        sta kf_start
        lda #>$2000
        sta kf_start+1
        lda #<$2040
        sta kf_end
        lda #>$2040
        sta kf_end+1
        lda #8
        ldx #<savename
        ldy #>savename
        jsr kfile_save
        lda #0
        rol
        sta save_err
        lda #<$3000
        sta kf_start
        lda #>$3000
        sta kf_start+1
        lda #8
        ldx #<savename
        ldy #>savename
        jsr kfile_load
        lda #0
        rol
        sta load_err
        ; compare
        lda #0
        sta cmp_bad
        lda #$30
        sta ptr1+1
        lda #0
        sta ptr1
        lda #1
        sta ptr1+2
        lda #0
        sta ptr1+3
        ldz #63
-       lda [ptr0],z
        cmp [ptr1],z
        beq +
        inc cmp_bad
+       dez
        bpl -
        ; ---- 3 s of the drawing with the pointer, a fade out and in ----
        lda #150
        sta tmp7
-       jsr wait_frame
        jsr mouse_poll
        lda mouse_x
        sta hws_x
        lda mouse_x+1
        sta hws_x+1
        lda mouse_y
        sta hws_y
        lda mouse_y+1
        sta hws_y+1
        ldx #0
        jsr hws_place
        dec tmp7
        bne -
        lda #25
        jsr pal_fade_out
        lda #25
        jsr pal_fade_in
        lda #1
        sta phase
        ; ---- text console ----
        ldx #0
        jsr hws_off
        lda #80
        jsr text_init
        #PRINT "MEGA65 LIBRARY TEST", 13
        #PRINT "save err "
        lda save_err
        jsr put_dec
        #PRINT "  load err "
        lda load_err
        jsr put_dec
        #PRINT "  compare errors "
        lda cmp_bad
        jsr put_dec
        #PRINT 13, "rtc "
        lda rtc_bad
        jsr put_dec
        #PRINT ": "
        lda rtc_hour
        jsr put_dec
        lda #':'
        jsr putc
        lda rtc_min
        jsr put_dec
        #PRINT "  date "
        lda rtc_day
        jsr put_dec
        lda #'/'
        jsr putc
        lda rtc_month
        jsr put_dec
        #PRINT 13, "rand "
        jsr rand
        jsr put_hex
        jsr rand
        jsr put_hex
        #PRINT "  real hw "
        lda is_real_hw
        jsr put_dec
        #PRINT 13, "press a key: "
        jsr key_wait
        jsr putc
        #PRINT 13, "done"
        lda #2
        sta phase
-       bra -
arrow:
        .align 64
arrow_data:
        .byte $80,0,0, $c0,0,0, $e0,0,0, $f0,0,0, $f8,0,0, $fc,0,0, $fe,0,0, $ff,0,0
        .byte $f8,0,0, $d8,0,0, $8c,0,0, $0c,0,0, $06,0,0, $06,0,0
        .fill 64 - 42, 0
savename: .text "HISCORE1"
phase:  .byte 0
rtc_bad: .byte 0
save_err: .byte 0
load_err: .byte 0
cmp_bad: .byte 0
        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/input/input.asm"
        .include "lib/video/video_fcm.asm"
        .include "lib/draw/draw.asm"
        .include "lib/video/hwsprite.asm"
        .include "lib/input/mouse.asm"
        .include "lib/input/keyboard.asm"
        .include "lib/video/text.asm"
        .include "lib/core/rtc.asm"
        .include "lib/video/palette.asm"
        .include "lib/core/math.asm"
        .include "lib/files/kfile.asm"
