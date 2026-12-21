;=======================================================================================
; lib/video/palette.asm - palette brightness and fades (the scaling from little-mega-people).
;
;   pal_set_level  A = brightness 0 (black) .. 255 (full): writes entries 0..pal_count-1
;                  scaled from the master table pal_src_r/g/b (8-bit values)
;   pal_fade_out   fade to black over A frames (blocks; needs lib/core/system wait_frame)
;   pal_fade_in    fade up from black over A frames
;   pal_set        X = entry, A/Y/Z = red/green/blue (8-bit) - writes the hardware
;                  entry directly (nibble-swapped as the VIC-IV wants)
; Filling the master table (shown at the next pal_set_level):
;   pal_reset      copy the default palette (video_fcm's FCM_PALETTE: the C64's 16
;                  colours, then black) into it
;   pal_read       X = first entry, Y = count (0 = 256): the hardware's entries into it,
;                  for example colours another module set, so that they fade with the rest
;   pal_rainbow    X = first entry, Y = count (0 = 256): entry i gets colour
;                  pal_rb_phase + i * pal_rb_step of a smooth 256-colour rainbow (a
;                  colour cycle: change pal_rb_phase every frame). PAL_RAINBOW = 1 to
;                  include it (768 bytes of tables)
; The master table: set pal_src (pointer to 3 tables of 256: r, g, b) and pal_count.
; By default it points at lib/video/video_fcm.asm's palette (FB_PALETTE_N entries).
;=======================================================================================

pal_count:      .byte FB_PALETTE_N
pal_src:        .word l_pal_default     ; r table; g = +256, b = +512
pal_level:      .byte 255

pal_set:
        jsr l_pal_swap
        sta $d100,x
        tya
        jsr l_pal_swap
        sta $d200,x
        tza
        jsr l_pal_swap
        sta $d300,x
        rts

pal_set_level:
        sta pal_level
        lda #4
        tsb VIC3_ROMBANK                ; colours 0-15 from the RAM palette
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        lda pal_level
        sta MULTINB
        lda pal_src
        sta txt_ptr
        lda pal_src+1
        sta txt_ptr+1
        ldy #0
-       lda (txt_ptr),y                 ; red
        jsr l_pal_scale
        sta $d100,y
        inc txt_ptr+1
        lda (txt_ptr),y                 ; green
        jsr l_pal_scale
        sta $d200,y
        inc txt_ptr+1
        lda (txt_ptr),y                 ; blue
        jsr l_pal_scale
        sta $d300,y
        dec txt_ptr+1
        dec txt_ptr+1
        iny
        cpy pal_count
        bne -
        rts
; A * pal_level / 256 rounded up (so level 255 keeps every value), nibble-swapped
l_pal_scale:
        sta MULTINA
        lda MULTOUT
        clc
        adc #$ff
        lda MULTOUT+1
        adc #0
l_pal_swap:
        sta tmp0
        asl
        asl
        asl
        asl
        sta tmp1
        lda tmp0
        lsr
        lsr
        lsr
        lsr
        ora tmp1
        rts

pal_fade_out:
        jsr l_pal_step
-       jsr wait_frame
        sec
        lda pal_level
        sbc tmp6
        bcs +
        lda #0
+       jsr pal_set_level
        lda pal_level
        bne -
        rts

pal_fade_in:
        jsr l_pal_step
        lda #0
        jsr pal_set_level
-       jsr wait_frame
        clc
        lda pal_level
        adc tmp6
        bcc +
        lda #255
+       jsr pal_set_level
        lda pal_level
        cmp #255
        bne -
        rts
; tmp6 = 255 / frames (at least 1; 0 or 1 frames: all at once)
l_pal_step:
        cmp #2
        bcs +
        lda #255
        sta tmp6
        rts
+       sta tmp4
        lda #0
        sta tmp4+1
        tax
-       inx
        clc
        adc tmp4
        bcc -
        stx tmp6                        ; ~255 / frames
        rts

        .weak
PAL_RAINBOW     = 0
        .endweak

; txt_ptr = the master table's red part
l_pal_ptr:
        lda pal_src
        sta txt_ptr
        lda pal_src+1
        sta txt_ptr+1
        rts

pal_reset:
        jsr l_pal_ptr
        ldy #0
-       lda l_pal_default,y
        sta (txt_ptr),y
        inc txt_ptr+1
        lda l_pal_default+256,y
        sta (txt_ptr),y
        inc txt_ptr+1
        lda l_pal_default+512,y
        sta (txt_ptr),y
        dec txt_ptr+1
        dec txt_ptr+1
        iny
        bne -
        rts

pal_read:
        stx l_pal_e
        sty l_pal_n
        jsr l_pal_ptr
-       ldx l_pal_e
        ldy l_pal_e
        lda $d100,x
        jsr l_pal_swap
        sta (txt_ptr),y
        inc txt_ptr+1
        lda $d200,x
        jsr l_pal_swap
        sta (txt_ptr),y
        inc txt_ptr+1
        lda $d300,x
        jsr l_pal_swap
        sta (txt_ptr),y
        dec txt_ptr+1
        dec txt_ptr+1
        inc l_pal_e
        dec l_pal_n
        bne -
        rts
l_pal_e:        .byte 0
l_pal_n:        .byte 0

        .if PAL_RAINBOW
pal_rb_phase:   .byte 0
pal_rb_step:    .byte 1
pal_rainbow:
        stx l_pal_e
        sty l_pal_n
        lda pal_rb_phase
        sta l_pal_a
        jsr l_pal_ptr
-       ldx l_pal_a
        ldy l_pal_e
        lda l_pal_rb,x
        sta (txt_ptr),y
        inc txt_ptr+1
        lda l_pal_rb+256,x
        sta (txt_ptr),y
        inc txt_ptr+1
        lda l_pal_rb+512,x
        sta (txt_ptr),y
        dec txt_ptr+1
        dec txt_ptr+1
        clc
        lda l_pal_a
        adc pal_rb_step
        sta l_pal_a
        inc l_pal_e
        dec l_pal_n
        bne -
        rts
l_pal_a:        .byte 0
l_pal_rb:       .for i in range(256)    ; red, green, blue: sines 120 degrees apart
                .byte round(127.5 + 127.5 * sin(i * pi / 128))
                .next
                .for i in range(256)
                .byte round(127.5 + 127.5 * sin(i * pi / 128 + 2.0944))
                .next
                .for i in range(256)
                .byte round(127.5 + 127.5 * sin(i * pi / 128 + 4.1888))
                .next
        .endif

; the default master palette: lib/video/video_fcm.asm's FCM_PALETTE, unswapped
l_pal_default:
        .for c in FCM_PALETTE
        .byte c[0]
        .next
        .fill 256 - len(FCM_PALETTE)
        .for c in FCM_PALETTE
        .byte c[1]
        .next
        .fill 256 - len(FCM_PALETTE)
        .for c in FCM_PALETTE
        .byte c[2]
        .next
        .fill 256 - len(FCM_PALETTE)
