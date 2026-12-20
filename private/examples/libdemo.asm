;=======================================================================================
; private/examples/libdemo.asm - every library module in one program (tested in Xemu).
;
; Boot: load_file puts a Koala picture in chip RAM (2000), load_to_attic puts an
; 8-bit sound in attic (010000). Then: #TAKEOVER, frame IRQ with a hook (buffer
; flips + audio streaming + SID effects), rom_unprotect, Full Colour framebuffers, the
; picture shown full screen for 2 s, the sound streamed from attic in a loop, a C64
; multicolour sprite converted and blitted moving across a cleared screen, fire = SID
; effect, a hardware division.
;
; To build it: copy this file over src/main.asm, put a Koala picture ("TESTKOA",
; 10003 bytes with load address) and an 8-bit unsigned 11025 Hz sound ("TESTSND")
; on the disk, and provide src/shipdata.asm with "ship_c64: .byte ..." (63 bytes of a
; C64 sprite).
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
        ; load a koala to chip RAM ($58000), a sound to attic ($8010000)
        lda #<$2000
        sta ld_dest
        lda #>$2000
        sta ld_dest+1
        lda #$01
        sta ld_dest+2
        lda #7
        ldx #<n_koa
        ldy #>n_koa
        jsr load_file
        bcs fail
        lda #0
        sta ld_attic
        sta ld_attic+1
        lda #$01
        sta ld_attic+2
        lda #$08
        sta ld_attic+3
        lda #7
        ldx #<n_snd
        ldy #>n_snd
        jsr load_to_attic
        bcs fail
        #TAKEOVER
        lda #<hook
        sta irq_hook
        lda #>hook
        sta irq_hook+1
        jsr irq_install
        cli
        jsr rom_unprotect
        jsr fcm_init
        jsr audio_init
        jsr sid_init
        ; picture
        lda #$00
        sta ptr0
        lda #$20
        sta ptr0+1
        lda #$01
        sta ptr0+2
        lda #0
        sta ptr0+3
        jsr c64_koala
        jsr fcm_show_full
        ; stream the sine from attic, looping
        lda #0
        sta str_src
        sta str_src+1
        lda #$01
        sta str_src+2
        lda #$08
        sta str_src+3
        lda #<11025
        sta str_len
        lda #>11025
        sta str_len+1
        lda #0
        sta str_len+2
        sta str_packed4
        lda #$d7
        sta str_rate
        lda #$11
        sta str_rate+1
        lda #0
        sta str_rate+2
        lda #1
        sta str_loop
        jsr stream_start
        ; the ship as sprite 0
        lda #<ship_c64
        sta ptr0
        lda #>ship_c64
        sta ptr0+1
        lda #0
        sta ptr0+2
        sta ptr0+3
        lda #$8e
        sta gfx_col
        lda #0
        jsr c64_sprite
        ; 100 frames of picture, then the game screen
        ldx #100
-       jsr wait_frame
        dex
        bne -
        jsr fcm_show_game
        lda #<1234
        sta tmp4
        lda #>1234
        sta tmp4+1
        lda #<10
        sta tmp5
        lda #0
        sta tmp5+1
        jsr div16
        lda tmp6
        sta test_div
        lda #0
        sta xpos
loop:
        lda #6
        jsr fcm_clear
        lda xpos
        sta bs_x
        lda #0
        sta bs_x+1
        sta bs_y+1
        lda #80
        sta bs_y
        lda #0
        sta bs_id
        jsr blit_sprite
        jsr fcm_present
        inc xpos
        jsr read_input
        lda joy_new
        and #JOY_FIRE
        beq loop
        lda #SFX_SHOT
        jsr sfx_play
        bra loop
fail:
        inc BORDERCOL
        bra fail
hook:
        jsr fcm_irq
        jsr stream_frame
        jmp sfx_frame
xpos:   .byte 0
test_div: .byte 0
n_koa:  .text "TESTKOA"
n_snd:  .text "TESTSND"
        .include "shipdata.asm"
        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/files/loader.asm"
        .include "lib/input/input.asm"
        .include "lib/video/video_fcm.asm"
        .include "lib/draw/blit.asm"
        .include "lib/draw/c64gfx.asm"
        .include "lib/sound/audio.asm"
        .include "lib/sound/sid.asm"
        .include "lib/core/math.asm"
