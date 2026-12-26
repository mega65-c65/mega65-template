;=======================================================================================
; private/examples/iffdemo.asm - lib/files/iff.asm test: load, show, save, reload.
;
; Disk files: EARTH.IFF and TUT.IFF (320x200x8 ByteRun1 pictures from deluxepaint65).
;   1. EARTH.IFF -> video_fcm buffer A (IFF_FCM, iff_fcm_target), palette shown, shown.
;      Saved from buffer A as OUT1.IFF (ByteRun1). Reloaded into buffer B, shown;
;      A and B compared byte for byte, and the palette with the first load's.
;   2. (IFD_PHASE2 = 1) TUT.IFF -> attic $8100000, row-major (IFF_LINEAR, stride 320).
;      Saved from there as OUT2.IFF uncompressed. Reloaded into the FCM back buffer and
;      shown; compared with the attic copy pixel by pixel.
;   3. (with 2) the attic copy's top-left 300x150, 5 planes (pixel & 31), saved as
;      OUT3.IFF (ByteRun1), reloaded row-major into LIN_BUF2 (filled with $EE first):
;      must match inside 300x150 and stay $EE outside.
; Results (peek): ifd_err1..6 the iff_err of each step (0 = fine; $FF = open failed),
; ifd_cmp1 / ifd_cmp2 pixel mismatches (words), ifd_palbad palette mismatches,
; ifd_size1 / ifd_size2 the BODY sizes written, ifd_done = 1 at the end (2 = phase 1 only);
; phase 3: ifd_err7 / ifd_err8, ifd_hdr3 (0 = 300x150x5 read back), ifd_cmp3 mismatches.
;
; -D IFD_BUF=1 puts iff.asm's buffers at $B800 with IFF_BUF (instead of .section bss).
;
; Built by private/tests/iff_build.sh (not the template's build.bat), with any defines:
;   sh private/tests/iff_build.sh iffdemo -D IFD_PHASE2=0
; private/tests/iffdemo.txt runs it in mega65-emu and checks the results above.
;=======================================================================================
        .cpu "45gs02"
        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

        .weak
IFD_PHASE2      = 1
IFD_BUF         = 0                     ; 1: the iff buffers at $B800 (IFF_BUF)
        .endweak
        .if IFD_BUF
IFF_BUF         = $B800                 ; IFF_BUF_SIZE bytes (1448 at IFF_MAX_W 320)
        .endif

; kstream's trampoline is at $1600-$1D40, over video_fcm's default screen B ($1000-$17CF):
; screen RAMs up here instead (the program ends below $A000)
SCREEN_A        = $A000
SCREEN_B        = $A800
SCREEN_C        = $B000
LIN_BUF         = $8100000
LIN_BUF2        = $8120000

        * = $2001
        .word (+), 2026
        .byte $fe, $02, $30, ':', $9e
        .text "8210"
        .byte 0
+       .word 0
        * = $2012

entry:
        cld
        jsr kst_capture                 ; first: it records the SYS's stack
        lda #0
        ldx #0
-       sta ifd_vars,x
        inx
        cpx #ifd_vars_end - ifd_vars
        bne -
        #TAKEOVER
        jsr irq_install
        cli
        jsr fcm_init
        jsr colram_ff

        ;--- 1. EARTH.IFF into buffer A ---
        lda #<n_earth
        ldx #>n_earth
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err1
        jmp finish
+       jsr iff_fcm_target
        jsr iff_load
        php
        sta ifd_err1
        jsr kst_close
        plp
        bcc +
        jmp finish
+       jsr iff_pal_show
        ldx #0                          ; keep the palette to compare
-       lda iff_pal,x
        sta pal_copy,x
        lda iff_pal+256,x
        sta pal_copy+256,x
        lda iff_pal+512,x
        sta pal_copy+512,x
        inx
        bne -
        jsr fcm_present                 ; A shown, B is the back buffer

        ; save buffer A
        lda #<n_out1w
        ldx #>n_out1w
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err2
        jmp finish
+       lda #IFF_FCM
        sta iff_mode
        lda #<FB_COL_BYTES
        sta iff_stride
        lda #>FB_COL_BYTES
        sta iff_stride+1
        ldx #3
-       lda fb0_addr,x
        sta iff_addr,x
        dex
        bpl -
        lda #<320
        sta iff_width
        lda #>320
        sta iff_width+1
        lda #200
        sta iff_height
        lda #0
        sta iff_height+1
        lda #8
        sta iff_planes
        lda #1
        sta iff_compress
        jsr iff_save
        php
        sta ifd_err2
        ldx #3
-       lda iff_count,x
        sta ifd_size1,x
        dex
        bpl -
        jsr kst_close
        plp
        bcc +
        jmp finish
+
        ; reload into buffer B
        lda #<n_out1r
        ldx #>n_out1r
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err3
        jmp finish
+       jsr iff_fcm_target
        jsr iff_load
        php
        sta ifd_err3
        jsr kst_close
        plp
        bcc +
        jmp finish
+       jsr iff_pal_show
        jsr fcm_present                 ; B shown
        ; compare A and B, and the palettes
        ldx #3
-       lda fb0_addr,x
        sta ptr0,x
        lda fb1_addr,x
        sta ptr1,x
        dex
        bpl -
        jsr cmp_fb
        lda cmp_bad
        sta ifd_cmp1
        lda cmp_bad+1
        sta ifd_cmp1+1
        ldx #0
-       lda iff_pal,x
        cmp pal_copy,x
        beq +
        inc ifd_palbad
+       lda iff_pal+256,x
        cmp pal_copy+256,x
        beq +
        inc ifd_palbad
+       lda iff_pal+512,x
        cmp pal_copy+512,x
        beq +
        inc ifd_palbad
+       inx
        bne -

        .if IFD_PHASE2
        ;--- 2. TUT.IFF into attic, row-major ---
        lda #<n_tut
        ldx #>n_tut
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err4
        jmp finish
+       jsr set_linear
        jsr iff_load
        php
        sta ifd_err4
        jsr kst_close
        plp
        bcc +
        jmp finish
+
        ; save it uncompressed
        lda #<n_out2w
        ldx #>n_out2w
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err5
        jmp finish
+       jsr set_linear
        lda #0
        sta iff_compress
        jsr iff_save
        php
        sta ifd_err5
        ldx #3
-       lda iff_count,x
        sta ifd_size2,x
        dex
        bpl -
        jsr kst_close
        plp
        bcc +
        jmp finish
+
        ; reload into the FCM back buffer (A) and show it
        lda #<n_out2r
        ldx #>n_out2r
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err6
        jmp finish
+       jsr iff_fcm_target
        jsr iff_load
        php
        sta ifd_err6
        jsr kst_close
        plp
        bcc +
        jmp finish
+       jsr iff_pal_show
        jsr fcm_present
        jsr cmp_lin_fcm
        lda cmp_bad
        sta ifd_cmp2
        lda cmp_bad+1
        sta ifd_cmp2+1

        ;--- 3. a 300x150 5-plane crop of the attic copy, ByteRun1, reloaded to LIN_BUF2 ---
        lda #<n_out3w
        ldx #>n_out3w
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err7
        jmp finish
+       jsr set_linear
        lda #<300
        sta iff_width
        lda #>300
        sta iff_width+1
        lda #150
        sta iff_height
        lda #5
        sta iff_planes
        lda #1
        sta iff_compress
        jsr iff_save
        php
        sta ifd_err7
        jsr kst_close
        plp
        bcc +
        jmp finish
+       lda #<LIN_BUF2                  ; LIN_BUF2 = $EE, to see what's left alone
        sta tmp4
        lda #>LIN_BUF2
        sta tmp4+1
        lda #<64000
        sta tmp5
        lda #>64000
        sta tmp5+1
        lda #$ee
        ldx #LIN_BUF2 >> 20
        ldy #(LIN_BUF2 >> 16) & $0f
        jsr dma_fill
        lda #<n_out3r
        ldx #>n_out3r
        jsr open_name
        bcc +
        lda #$ff
        sta ifd_err8
        jmp finish
+       jsr set_linear
        ldx #3
-       lda lin2_addr,x
        sta iff_addr,x
        dex
        bpl -
        jsr iff_load
        php
        sta ifd_err8
        jsr kst_close
        plp
        bcc +
        jmp finish
+       lda iff_width                   ; header read back: 300 x 150, 5 planes
        eor #<300
        sta ifd_hdr3
        lda iff_width+1
        eor #>300
        ora ifd_hdr3
        sta ifd_hdr3
        lda iff_height
        eor #150
        ora iff_height+1
        ora ifd_hdr3
        sta ifd_hdr3
        lda iff_planes
        eor #5
        ora ifd_hdr3
        sta ifd_hdr3
        jsr cmp_crop
        lda cmp_bad
        sta ifd_cmp3
        lda cmp_bad+1
        sta ifd_cmp3+1
        lda #1
        .else
        lda #2
        .endif
        sta ifd_done
finish:
        jsr wait_frame
        bra finish

set_linear:
        lda #IFF_LINEAR
        sta iff_mode
        ldx #3
-       lda lin_addr,x
        sta iff_addr,x
        dex
        bpl -
        lda #<320
        sta iff_stride
        sta iff_clip_w
        sta iff_width
        lda #>320
        sta iff_stride+1
        sta iff_clip_w+1
        sta iff_width+1
        lda #200
        sta iff_clip_h
        sta iff_height
        lda #0
        sta iff_clip_h+1
        sta iff_height+1
        lda #8
        sta iff_planes
        rts

; A/X = name: open it. Carry set = failed
open_name:
        ldy #0
        jsr kst_name_put
        tya
        jmp kst_open

; colour RAM byte 1 of every cell = $FF, so pixel $FF shows palette entry 255
colram_ff:
        lda #$01
        sta ptr0
        lda #$00
        sta ptr0+1
        lda #$f8
        sta ptr0+2
        lda #$0f
        sta ptr0+3
        lda #<2000
        sta tmp4
        lda #>2000
        sta tmp4+1
        ldz #0
-       lda #$ff
        sta [ptr0],z
        inz
        inz
        bne +
        inc ptr0+1
+       jsr dec_tmp4
        bne -
        ldz #0
        rts

; tmp4 - 1, Z flag set when it reaches 0
dec_tmp4:
        lda tmp4
        bne +
        dec tmp4+1
+       dec tmp4
        lda tmp4
        ora tmp4+1
        rts

; compare 64000 bytes at ptr0 and ptr1: cmp_bad = mismatches (stops counting at $FFFF)
cmp_fb:
        lda #0
        sta cmp_bad
        sta cmp_bad+1
        lda #<64000
        sta tmp4
        lda #>64000
        sta tmp4+1
        ldz #0
-       lda [ptr0],z
        cmp [ptr1],z
        beq +
        jsr bad_inc
+       inz
        bne +
        inc ptr0+1
        inc ptr1+1
        bne +
        inc ptr0+2
        inc ptr1+2
+       jsr dec_tmp4
        bne -
        ldz #0
        rts

bad_inc:
        inc cmp_bad
        bne +
        inc cmp_bad+1
        bne +
        dec cmp_bad
        dec cmp_bad+1
+       rts

; compare the row-major attic copy with the FCM buffer just shown (the front buffer)
cmp_lin_fcm:
        lda #0
        sta cmp_bad
        sta cmp_bad+1
        sta cl_y
        ldx #3
-       lda lin_addr,x
        sta ptr1,x
        dex
        bpl -
cl_row:
        ; ptr0 = front buffer + y * 8
        ldx #3
-       lda fb0_addr,x
        ldy back_buf                    ; front = the other one
        bne +
        lda fb1_addr,x
+       sta ptr0,x
        dex
        bpl -
        lda cl_y
        sta tmp4
        lda #0
        sta tmp4+1
        asl tmp4
        rol tmp4+1
        asl tmp4
        rol tmp4+1
        asl tmp4
        rol tmp4+1
        clc
        lda ptr0
        adc tmp4
        sta ptr0
        lda ptr0+1
        adc tmp4+1
        sta ptr0+1
        lda #40
        sta cl_c
cl_col:
        ldz #0
-       lda [ptr0],z
        sta tmp0
        lda [ptr1],z
        cmp tmp0
        beq +
        jsr bad_inc
+       inz
        cpz #8
        bne -
        clc                             ; ptr1 += 8, ptr0 += FB_COL_BYTES
        lda ptr1
        adc #8
        sta ptr1
        bcc +
        inc ptr1+1
        bne +
        inc ptr1+2
+       clc
        lda ptr0
        adc #<FB_COL_BYTES
        sta ptr0
        lda ptr0+1
        adc #>FB_COL_BYTES
        sta ptr0+1
        lda ptr0+2
        adc #0
        sta ptr0+2
        dec cl_c
        bne cl_col
        inc cl_y
        lda cl_y
        cmp #200
        bne cl_row
        ldz #0
        rts

; LIN_BUF2 (y, x) must be LIN_BUF (y, x) & 31 inside 300 x 150, $EE outside
cmp_crop:
        lda #0
        sta cmp_bad
        sta cmp_bad+1
        sta cl_y
        ldx #3
-       lda lin_addr,x
        sta ptr0,x
        lda lin2_addr,x
        sta ptr1,x
        dex
        bpl -
        ldz #0
cc_row:
        lda #0
        sta cc_x
        sta cc_x+1
cc_px:
        lda [ptr0],z
        and #31
        sta tmp0
        lda cl_y
        cmp #150
        bcs cc_out
        lda cc_x+1
        cmp #>300
        bcc cc_in
        bne cc_out
        lda cc_x
        cmp #<300
        bcc cc_in
cc_out:
        lda #$ee
        sta tmp0
cc_in:
        lda [ptr1],z
        cmp tmp0
        beq +
        jsr bad_inc
+       inc ptr0                        ; both on one byte
        bne +
        inc ptr0+1
        bne +
        inc ptr0+2
+       inc ptr1
        bne +
        inc ptr1+1
        bne +
        inc ptr1+2
+       inc cc_x
        bne +
        inc cc_x+1
+       lda cc_x+1
        cmp #>320
        bne cc_px
        lda cc_x
        cmp #<320
        bne cc_px
        inc cl_y
        lda cl_y
        cmp #200
        bne cc_row
        rts

fb0_addr:       .dword FB0
fb1_addr:       .dword FB1
lin_addr:       .dword LIN_BUF
lin2_addr:      .dword LIN_BUF2
n_earth:        .null "EARTH.IFF,P,R"
n_out1w:        .null "@0:OUT1.IFF,P,W"
n_out1r:        .null "OUT1.IFF,P,R"
n_tut:          .null "TUT.IFF,P,R"
n_out2w:        .null "@0:OUT2.IFF,P,W"
n_out2r:        .null "OUT2.IFF,P,R"
n_out3w:        .null "@0:OUT3.IFF,P,W"
n_out3r:        .null "OUT3.IFF,P,R"

ifd_vars:
ifd_err1:       .byte 0
ifd_err2:       .byte 0
ifd_err3:       .byte 0
ifd_err4:       .byte 0
ifd_err5:       .byte 0
ifd_err6:       .byte 0
ifd_cmp1:       .word 0
ifd_cmp2:       .word 0
ifd_palbad:     .byte 0
ifd_size1:      .dword 0
ifd_size2:      .dword 0
ifd_done:       .byte 0
ifd_err7:       .byte 0
ifd_err8:       .byte 0
ifd_hdr3:       .byte 0
ifd_cmp3:       .word 0
cc_x:           .word 0
cmp_bad:        .word 0
cl_y:           .byte 0
cl_c:           .byte 0
ifd_vars_end:

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/video/video_fcm.asm"
        .include "lib/files/kstream.asm"
iff_start:
        .include "lib/files/iff.asm"
iff_end:

        .section bss
pal_copy:       .fill 768
        .send bss
bss_start:
        .dsection bss
prg_end:
        .cerror * > SCREEN_A, "program runs into the screen RAMs"
        .if IFD_BUF
        .cerror IFF_BUF < SCREEN_C + $800 || IFF_BUF + IFF_BUF_SIZE > $C000, "IFF_BUF misplaced"
        .endif
