;=======================================================================================
; private/examples/streamdemo.asm - listen to lib/sound/audio.asm's streaming from attic
; through the chip-RAM ring. Needs no files: the sounds are made in attic at start-up.
;
; Keys:
;   1  689 Hz sine, 8-bit      (64 KB, a whole number of periods: the source loops
;   2  172 Hz sine, 8-bit       seamlessly, so any tick you hear comes from the ring)
;   3  689 Hz sine, packed 4-bit (two samples a byte: str_packed4)
;   4  a sweep, 200 Hz to 2 kHz over 6 s, then again
;   B  "old bug" on/off: the channel's end address one byte short of the ring, as
;      before commit 5ecd1d1. On a steady tone that skips a byte every 8192: a faint
;      tick about 1.3 times a second. Compare 1 with B off and on.
;   SPACE  mute / unmute
; The screen shows the channel's end address, the read position and the ring's loops.
; All at 11025 Hz on channel 0, to both speakers and the headphones.
;
; Build: copy over src/main.asm and run build.bat (or run.bat to play it in Xemu).
; Test hooks: dbg_keys (keyboard.asm) to press keys; sd_loops counts ring loops;
; -D SD_FIRST=n -D SD_BUG=1 to start with sound n, the old bug on.
;=======================================================================================
        .cpu "45gs02"
        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

SND_A           = $8000000              ; 689 Hz sine, 64 KB
SND_B           = $8010000              ; 172 Hz sine, 64 KB
SND_P           = $8020000              ; 689 Hz sine packed, 32 KB (64K samples)
SND_S           = $8030000              ; the sweep, 64 KB
RATE            = $0011d7               ; 11025 Hz: 11025 * 2^24 / 40.5 MHz
        .weak
SD_FIRST        = 0                     ; the sound at start (test builds: -D SD_FIRST=n)
SD_BUG          = 0                     ; 1: start with the old bug on
        .endweak

        * = $2001
        .word (+), 2026
        .byte $fe, $02, $30, ':', $9e
        .text "8210"
        .byte 0
+       .word 0
        * = $2012
entry:
        cld
        #TAKEOVER
        lda #<hook
        sta irq_hook
        lda #>hook
        sta irq_hook+1
        jsr irq_install
        cli
        lda #80
        jsr text_init
        jsr audio_init
        jsr key_flush
        #PRINT "STREAMDEMO: lib/sound/audio.asm streaming from attic through a ", 13
        #PRINT "chip-RAM ring, 11025 Hz, channel 0", 13, 13
        #PRINT "making the sounds in attic...", 13
        jsr make_sounds
        jsr text_clear
        #PRINT "STREAMDEMO: lib/sound/audio.asm streaming from attic through a ", 13
        #PRINT "chip-RAM ring, 11025 Hz, channel 0", 13, 13
        #PRINT "1  689 Hz sine, 8-bit        2  172 Hz sine, 8-bit", 13
        #PRINT "3  689 Hz sine, packed 4-bit 4  sweep 200 Hz - 2 kHz", 13
        #PRINT "B  old bug on/off (end address one short: a tick every ring loop)", 13
        #PRINT "SPACE  mute / unmute", 13, 13
        #PRINT "The steady tones loop seamlessly in attic: a tick is the ring's.", 13
        lda #SD_BUG
        sta sd_bug
        lda #SD_FIRST
        jsr play

main:
        jsr wait_frame
        lda AUD_CH0+$b                  ; the read position went back: a ring loop
        cmp sd_last
        sta sd_last
        bcs +
        inc sd_loops
        bne +
        inc sd_loops+1
+       jsr key_get
        beq show
        cmp #' '
        bne +
        lda sd_mute
        eor #1
        sta sd_mute
        jsr set_vol
        bra show
+       cmp #'1'
        bcc show
        cmp #'5'
        bcs +
        sec
        sbc #'1'
        jsr play
        bra show
+       and #$df                        ; (upper case)
        cmp #'B'
        bne +
        lda sd_bug
        eor #1
        sta sd_bug
        lda sd_snd
        jsr play

show:
        ldx #11
        ldy #0
        jsr text_goto
        #PRINT "playing: "
        lda sd_snd
        asl
        tax
        lda names,x
        pha
        lda names+1,x
        tax
        pla
        jsr puts
        lda sd_mute
        beq +
        #PRINT "  (muted)"
        bra ++
+       #PRINT "         "
+       ldx #13
        ldy #0
        jsr text_goto
        #PRINT "ring $"
        lda #`AUD_RING
        jsr put_hex
        lda #>AUD_RING
        jsr put_hex
        lda #<AUD_RING
        jsr put_hex
        #PRINT "-$"
        lda #`(AUD_RING + AUD_RING_SIZE - 1)
        jsr put_hex
        lda #>(AUD_RING + AUD_RING_SIZE - 1)
        jsr put_hex
        lda #<(AUD_RING + AUD_RING_SIZE - 1)
        jsr put_hex
        #PRINT "   end address (16 bits) $"
        lda AUD_CH0+8
        jsr put_hex
        lda AUD_CH0+7
        jsr put_hex
        ldx #14
        ldy #0
        jsr text_goto
        lda AUD_CH0+8                   ; the whole ring: end = ring + size
        cmp #>(AUD_RING + AUD_RING_SIZE)
        bne +
        lda AUD_CH0+7
        cmp #<(AUD_RING + AUD_RING_SIZE)
        bne +
        #PRINT "= the ring's end: every byte played (fixed)          "
        bra ++
+       #PRINT "= one short of the ring's end: a byte skipped a loop  "
+       ldx #16
        ldy #0
        jsr text_goto
        #PRINT "read position $"
        lda AUD_CH0+$c
        jsr put_hex
        lda AUD_CH0+$b
        jsr put_hex
        lda AUD_CH0+$a
        jsr put_hex
        #PRINT "   ring loops $"
        lda sd_loops+1
        jsr put_hex
        lda sd_loops
        jsr put_hex
        jmp main

; A = sound 0-3: stream it (with the old bug if sd_bug)
play:
        sta sd_snd
        asl
        asl
        tax
        ldy #0
-       lda srcs,x
        sta str_src,y
        inx
        iny
        cpy #4
        bne -
        ldx sd_snd
        lda lens_lo,x
        sta str_len
        lda lens_mid,x
        sta str_len+1
        lda lens_hi,x
        sta str_len+2
        lda packed,x
        sta str_packed4
        lda #<RATE
        sta str_rate
        lda #>RATE
        sta str_rate+1
        lda #`RATE
        sta str_rate+2
        lda #1
        sta str_loop
        jsr set_vol_value
        jsr stream_start
        lda sd_bug
        beq +
        lda #<(AUD_RING + AUD_RING_SIZE - 1)    ; as before the fix: one short
        sta AUD_CH0+7
        lda #>(AUD_RING + AUD_RING_SIZE - 1)
        sta AUD_CH0+8
+       lda #0
        sta sd_loops
        sta sd_loops+1
        lda AUD_CH0+$b
        sta sd_last
        rts

; mute by volume (on hardware clearing the enable bit doesn't stop a looping channel)
set_vol_value:
        lda #$c0
        ldx sd_mute
        beq +
        lda #0
+       sta aud_vol
        rts
set_vol:
        jsr set_vol_value
        sta AUD_CH0+9
        sta AUD_RVOL
        rts

hook:
        jmp stream_frame

;---------------------------------------------------------------------------------------
; the sounds
;---------------------------------------------------------------------------------------
make_sounds:
        lda #16                         ; 689 Hz: 16 samples a period
        ldx #(SND_A >> 16) & $ff
        jsr gen_tone
        lda #4                          ; 172 Hz: 64 samples a period
        ldx #(SND_B >> 16) & $ff
        jsr gen_tone
        jsr gen_packed
        jmp gen_sweep

; ptr0 = attic bank X (64 KB aligned)
at_bank:
        lda #0
        sta ptr0
        sta ptr0+1
        stx ptr0+2
        lda #SND_A >> 24
        sta ptr0+3
        rts

; A = sine table step a sample, X = the bank: 64 KB of sine
gen_tone:
        sta g_step
        jsr at_bank
        ldy #0
        ldx #0                          ; 256 pages
gt_page:
        ldz #0
gt_byte:
        lda sine,y
        sta [ptr0],z
        tya
        clc
        adc g_step
        tay
        inz
        bne gt_byte
        inc ptr0+1
        inx
        bne gt_page
        ldz #0
        rts

; 689 Hz packed: each byte two samples, the first in the low nibble
gen_packed:
        ldx #(SND_P >> 16) & $ff
        jsr at_bank
        ldy #0
        ldx #128                        ; 128 pages = 64K samples
gp_page:
        ldz #0
gp_byte:
        lda sine,y
        lsr
        lsr
        lsr
        lsr
        sta g_tmp
        tya
        clc
        adc #16
        tay
        lda sine,y
        and #$f0
        ora g_tmp
        sta [ptr0],z
        tya
        clc
        adc #16
        tay
        inz
        bne gp_byte
        inc ptr0+1
        dex
        bne gp_page
        ldz #0
        rts

; 64K samples: phase (24-bit, the table index its top byte) += inc; inc grows from
; 200 Hz (304348 = 200 * 2^24 / 11025) by 42 a sample (to ~2 kHz)
gen_sweep:
        ldx #(SND_S >> 16) & $ff
        jsr at_bank
        lda #0
        sta g_ph
        sta g_ph+1
        sta g_ph+2
        lda #<304348
        sta g_inc
        lda #>304348
        sta g_inc+1
        lda #`304348
        sta g_inc+2
        ldx #0
gs_page:
        ldz #0
gs_byte:
        ldy g_ph+2
        lda sine,y
        sta [ptr0],z
        clc
        lda g_ph
        adc g_inc
        sta g_ph
        lda g_ph+1
        adc g_inc+1
        sta g_ph+1
        lda g_ph+2
        adc g_inc+2
        sta g_ph+2
        clc
        lda g_inc
        adc #42
        sta g_inc
        bcc +
        inc g_inc+1
        bne +
        inc g_inc+2
+       inz
        bne gs_byte
        inc ptr0+1
        inx
        bne gs_page
        ldz #0
        rts

g_step:         .byte 0
g_tmp:          .byte 0
g_ph:           .fill 3
g_inc:          .fill 3

sine:           .for i in range(256)    ; unsigned 8-bit
                .byte round(128 + 112 * sin(i * pi / 128))
                .next

srcs:           .dword SND_A, SND_B, SND_P, SND_S
lens_lo:        .byte 0, 0, 0, 0        ; source bytes: 64 KB, 64 KB, 32 KB, 64 KB
lens_mid:       .byte 0, 0, $80, 0
lens_hi:        .byte 1, 1, 0, 1
packed:         .byte 0, 0, 1, 0
names:          .word n1, n2, n3, n4
n1:             .null "1  689 Hz sine, 8-bit        "
n2:             .null "2  172 Hz sine, 8-bit        "
n3:             .null "3  689 Hz sine, packed 4-bit "
n4:             .null "4  sweep 200 Hz - 2 kHz      "

sd_snd:         .byte 0
sd_bug:         .byte 0
sd_mute:        .byte 0
sd_last:        .byte 0
sd_loops:       .word 0

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/video/text.asm"
        .include "lib/input/keyboard.asm"
        .include "lib/sound/audio.asm"
