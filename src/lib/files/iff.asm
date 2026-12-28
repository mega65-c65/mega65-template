;=======================================================================================
; lib/files/iff.asm - IFF ILBM pictures (Amiga / Deluxe Paint .iff, .lbm): load and save,
; 1-8 bitplanes, uncompressed or ByteRun1, any width up to IFF_MAX_W. Ported from
; deluxepaint65's ovr-iff.asm, without its UI, and generalised.
;
; Pixels are 8-bit chunky (one palette index a byte). They go to or come from a
; DESTINATION, chosen by iff_mode, one row at a time:
;   IFF_LINEAR  a row-major buffer anywhere in chip RAM or attic: pixel (x, y) at
;               iff_addr + y * iff_stride + x (28-bit; crosses 64 KB and megabytes)
;   IFF_FCM     a column-major Full Colour framebuffer (lib/video/video_fcm.asm's layout):
;               iff_addr + (x >> 3) * iff_stride + y * 8 + (x & 7), iff_stride = the
;               bytes in one 8-pixel column (FB_COL_BYTES). iff_fcm_target sets it all
;               up for video_fcm's back buffer.
;   IFF_HOOK    your routine at iff_hook, once a row, with iff_y = the row and iff_row
;               = its iff_width pixels (padded with zeros to 16). Loading: take them;
;               saving: put them there. It may change A/X/Y/Z, tmp*, ptr*. For other
;               screens (fcm640, NCM) or for decoding a part of a picture.
; Loading writes the top-left iff_clip_w x iff_clip_h of the picture (LINEAR, FCM), so
; a bigger picture is cropped; with a smaller one the rest of the buffer is untouched.
; Saving reads iff_width x iff_height pixels.
;
; The palette is iff_pal: 768 bytes, red[256], green[256], blue[256], 8 bits each:
; the layout lib/video/palette.asm reads, so "pal_src = iff_pal, pal_count = 0 (256)" fades
; it. iff_pal_show writes it to the VIC-IV; iff_pal_grab reads the VIC-IV's into it.
;
; Bytes go through lib/files/kstream.asm (after the takeover). The caller opens and closes the
; file; these routines only read or write it:
;       ldy #0 / lda #<name / ldx #>name / jsr kst_name_put   ; "PIC.IFF,P,R"
;       tya / jsr kst_open / bcs nofile                        ; or "@0:PIC.IFF,P,W"
;       jsr iff_load (or iff_save) / php / jsr kst_close / plp / bcs failed
; (PRG or SEQ files both work; a data channel reads the file from its first byte.)
; With IFF_KSTREAM = 0 the project defines IFF_GETC (A = next byte, carry set at the
; end or on an error), IFF_PUTC (write A; set iff_werr nonzero on an error) and
; IFF_FLUSH (end of the file), e.g. to decode from memory.
;
;   iff_load        iff_read_head + iff_read_body. Carry clear = done; carry set:
;                   A = iff_err = an IFF_ERR_* code.
;   iff_read_head   reads FORM ILBM and the chunks up to BODY: iff_width, iff_height,
;                   iff_planes, iff_masking, iff_compress (from BMHD), iff_pal and
;                   iff_ncolours (from CMAP, 0 if none; the entries it lacks are black).
;                   Look at them, set the destination, then iff_read_body.
;   iff_read_body   decodes the BODY into the destination (iff_mode, iff_addr,
;                   iff_stride, iff_clip_w/h or iff_hook). Stops after the last row it
;                   needs (the rest of the file isn't read).
;   iff_save        writes FORM ILBM: BMHD, CMAP (2^iff_planes entries of iff_pal),
;                   BODY from the destination, iff_width x iff_height, iff_planes (1-8;
;                   higher pixel bits are dropped), iff_compress 0 = none, 1 = ByteRun1.
;                   Reads the pixels twice (the first time counts the BODY's size: a
;                   stream can't go back to fill it in). iff_count = BODY bytes.
;   iff_pal_show    iff_pal -> VIC-IV palette, all 256 (and colours 0-15 from RAM)
;   iff_pal_grab    VIC-IV palette -> iff_pal
;   iff_fcm_target  (with lib/video/video_fcm.asm) destination = the back buffer, IFF_FCM,
;                   320 x FB_H clip
; The parts, usable on their own:
;   iff_unpack      A = n (1-254): ByteRun1-decode n bytes from IFF_GETC to iff_rl_ptr
;                   (bank 0). A run may go on into the next call (as some encoders
;                   write); iff_unpack_reset first, for a new stream. Carry set = error.
;   iff_pack        A = n (1-254): ByteRun1-encode n bytes at iff_rl_ptr (bank 0) to
;                   IFF_PUTC. iff_count (dword) counts the bytes; with iff_dry nonzero
;                   they are only counted.
;   iff_row_setup   iff_rowbytes (bytes in one plane row, even) from iff_width; call it
;                   (iff_read_head and iff_save do) before the two below
;   iff_planar_to_chunky   iff_planes plane rows, plane p at iff_planebuf + p * iff_rowbytes,
;   iff_chunky_to_planar   <-> iff_row (iff_rowbytes * 8 pixels)
;
; Limits and what's ignored:
;   - width 1..IFF_MAX_W (default 320, .weak; at most 2032), any height, 1-8 planes.
;     Bigger: IFF_ERR_UNSUP. Bank 0 buffers: about 2.2 x IFF_MAX_W + 800 bytes, in
;     .section bss, or from IFF_BUF on if the project sets it (IFF_BUF_SIZE bytes: an
;     overlay can keep them in its own window, after its code, in a .virtual).
;   - compression 0 or 1 (ByteRun1); others IFF_ERR_UNSUP. Masking 1 (a mask plane)
;     is read and dropped; masking 2/3 and transparentColor are ignored.
;   - Chunks other than BMHD, CMAP and BODY (CAMG, CRNG, DPPS, GRAB, ANNO, ...) are
;     skipped. HAM and EHB (CAMG) aren't interpreted: such a picture comes out as its
;     raw indices. A CMAP after the BODY isn't read. No ILBM inside LIST/CAT.
;   - FORM PBM (Deluxe Paint on the PC: a byte a pixel, 256 colours) loads too.
;   - Saving writes BMHD (masking 0, aspect 10:10, page = the picture's size), CMAP and
;     BODY only.
;   - FCM note: pixel value $FF shows the cell's colour-RAM colour, not palette entry
;     255. Set each cell's colour byte (colour RAM byte 1) to $FF so it shows 255.
;
; Changes A, X, Y, tmp4, tmp6, ptr0 (and Z ends 0). Loop counters are kept in memory.
;=======================================================================================

        .weak
IFF_MAX_W       = 320                   ; widest picture (pixels)
IFF_KSTREAM     = 1                     ; bytes through lib/files/kstream.asm
IFF_BUF         = 0                     ; 0: the buffers in .section bss; else their address
        .endweak
        .cerror IFF_MAX_W > 2032, "IFF_MAX_W is at most 2032"

IFF_LINEAR      = 0
IFF_FCM         = 1
IFF_HOOK        = 2

IFF_OK          = 0
IFF_ERR_IO      = 1                     ; read/write failed, or the file ended early
IFF_ERR_FORMAT  = 2                     ; not FORM ILBM, or a broken BMHD
IFF_ERR_UNSUP   = 3                     ; too wide, 0 or > 8 planes, unknown compression
IFF_ERR_NOBODY  = 4                     ; no BODY, or BODY before BMHD
IFF_ERR_ARGS    = 5                     ; iff_save: width / height / planes out of range

L_IFF_RBMAX     = ((IFF_MAX_W + 15) / 16) * 2   ; bytes in one plane row, widest
L_IFF_PADW      = L_IFF_RBMAX * 8

        .if IFF_KSTREAM
IFF_GETC        = kst_getc
IFF_PUTC        = l_iff_kput
IFF_FLUSH       = l_iff_kflush
        .endif

; picture (iff_read_head sets them; set them for iff_save)
iff_width:      .word 320
iff_height:     .word 200
iff_planes:     .byte 8
iff_compress:   .byte 1
iff_masking:    .byte 0
iff_ncolours:   .word 0
; destination
iff_mode:       .byte IFF_FCM
iff_addr:       .dword 0
iff_stride:     .word 0
iff_clip_w:     .word 320
iff_clip_h:     .word 200
iff_hook:       .word 0
iff_y:          .word 0                 ; the row being done
; results and the parts' arguments
iff_err:        .byte 0
iff_werr:       .byte 0                 ; nonzero: a write failed
iff_count:      .dword 0
iff_dry:        .byte 0
iff_rl_ptr:     .word 0

IFF_BUF_SIZE    = 768 + L_IFF_PADW + L_IFF_RBMAX * 9
        .if IFF_BUF
iff_pal         = IFF_BUF               ; (the same three, at IFF_BUF)
iff_row         = IFF_BUF + 768
iff_planebuf    = IFF_BUF + 768 + L_IFF_PADW
        .else
        .section bss
iff_pal:        .fill 768               ; red[256], green[256], blue[256]
iff_row:        .fill L_IFF_PADW        ; one row of chunky pixels
iff_planebuf:   .fill L_IFF_RBMAX * 9   ; one row of planes (+ a mask plane)
        .send bss
        .endif

;---------------------------------------------------------------------------------------
; loading
;---------------------------------------------------------------------------------------
iff_load:
        jsr iff_read_head
        bcc iff_read_body
        rts

iff_read_head:
        .if IFF_KSTREAM
        jsr kst_rewind
        .endif
        lda #0
        sta l_iff_have
        sta iff_ncolours
        sta iff_ncolours+1
        sta iff_masking
        sta iff_err
        tax
-       sta iff_pal,x
        sta iff_pal+256,x
        sta iff_pal+512,x
        inx
        bne -
        jsr l_iff_id
        bcs l_iff_io
        ldx #l_iff_id_form - l_iff_ids
        jsr l_iff_idcmp
        bne l_iff_fmt
        jsr l_iff_size                  ; the FORM's size: not needed
        bcs l_iff_io
        jsr l_iff_id
        bcs l_iff_io
        lda #0
        sta l_iff_pbm
        ldx #l_iff_id_ilbm - l_iff_ids
        jsr l_iff_idcmp
        beq l_iff_chunk
        inc l_iff_pbm
        ldx #l_iff_id_pbm - l_iff_ids
        jsr l_iff_idcmp
        bne l_iff_fmt
l_iff_chunk:
        jsr l_iff_id
        bcs l_iff_nobody                ; the file ended before a BODY
        jsr l_iff_size
        bcs l_iff_io
        ldx #l_iff_id_bmhd - l_iff_ids
        jsr l_iff_idcmp
        beq l_iff_c_bmhd
        ldx #l_iff_id_cmap - l_iff_ids
        jsr l_iff_idcmp
        beq l_iff_c_cmap
        ldx #l_iff_id_body - l_iff_ids
        jsr l_iff_idcmp
        beq l_iff_c_body
        jsr l_iff_skip
        bcs l_iff_io
        bra l_iff_chunk
l_iff_c_bmhd:
        jsr l_iff_bmhd
        bcc l_iff_chunk
        jmp l_iff_fail                  ; A = the error
l_iff_c_cmap:
        jsr l_iff_cmap
        bcs l_iff_io
        bra l_iff_chunk
l_iff_c_body:
        lda l_iff_have
        beq l_iff_nobody
        lda l_iff_pbm
        beq +
        lda iff_planes                  ; (a PBM has 8 bits a pixel)
        cmp #8
        beq +
        lda #IFF_ERR_UNSUP
        bra l_iff_fail
+       clc
        rts
l_iff_io:
        lda #IFF_ERR_IO
        bra l_iff_fail
l_iff_fmt:
        lda #IFF_ERR_FORMAT
        bra l_iff_fail
l_iff_nobody:
        lda #IFF_ERR_NOBODY
l_iff_fail:
        sta iff_err
        ldz #0
        sec
        rts

; BMHD: 20 bytes, big-endian. Carry set: A = error
l_iff_bmhd:
        lda l_iff_left+1                ; at least 20 bytes
        ora l_iff_left+2
        ora l_iff_left+3
        bne +
        lda l_iff_left
        cmp #20
        bcs +
        lda #IFF_ERR_FORMAT
        sec
        rts
+       lda #0
        sta l_iff_i
-       jsr l_iff_getb
        bcs l_iff_bm_io
        ldx l_iff_i
        sta l_iff_bm,x
        inc l_iff_i
        lda l_iff_i
        cmp #20
        bne -
        jsr l_iff_skip                  ; anything after the 20
        bcs l_iff_bm_io
        lda l_iff_bm+1
        sta iff_width
        lda l_iff_bm
        sta iff_width+1
        lda l_iff_bm+3
        sta iff_height
        lda l_iff_bm+2
        sta iff_height+1
        lda l_iff_bm+8
        sta iff_planes
        lda l_iff_bm+9
        sta iff_masking
        lda l_iff_bm+10
        sta iff_compress
        cmp #2
        bcs l_iff_bm_unsup
        lda iff_planes
        beq l_iff_bm_unsup
        cmp #9
        bcs l_iff_bm_unsup
        jsr l_iff_dims
        bcs l_iff_bm_unsup
        jsr iff_row_setup
        lda iff_planes                  ; planes in the file: + a mask plane
        ldx iff_masking
        cpx #1
        bne +
        inc a
+       sta l_iff_nread
        lda #1
        sta l_iff_have
        clc
        rts
l_iff_bm_io:
        lda #IFF_ERR_IO
        sec
        rts
l_iff_bm_unsup:
        lda #IFF_ERR_UNSUP
        sec
        rts

; carry set if iff_width isn't 1..IFF_MAX_W or iff_height is 0
l_iff_dims:
        lda iff_width
        ora iff_width+1
        beq l_iff_dims_bad
        lda iff_height
        ora iff_height+1
        beq l_iff_dims_bad
        lda iff_width+1                 ; high byte first
        cmp #>IFF_MAX_W
        bcc l_iff_dims_ok
        bne l_iff_dims_bad
        lda #<IFF_MAX_W                 ; same high byte: bad if width > max
        cmp iff_width
        bcc l_iff_dims_bad
l_iff_dims_ok:
        clc
        rts
l_iff_dims_bad:
        sec
        rts

; CMAP: up to 256 RGB entries; the rest skipped
l_iff_cmap:
        lda #0
        sta l_iff_i
l_iff_cm_next:
        lda l_iff_left+1                ; 3 bytes left?
        ora l_iff_left+2
        ora l_iff_left+3
        bne +
        lda l_iff_left
        cmp #3
        bcc l_iff_cm_end
+       jsr l_iff_getb
        bcs l_iff_cm_io
        ldx l_iff_i
        sta iff_pal,x
        jsr l_iff_getb
        bcs l_iff_cm_io
        ldx l_iff_i
        sta iff_pal+256,x
        jsr l_iff_getb
        bcs l_iff_cm_io
        ldx l_iff_i
        sta iff_pal+512,x
        inc iff_ncolours
        bne +
        inc iff_ncolours+1
+       inc l_iff_i
        bne l_iff_cm_next               ; 256 read
l_iff_cm_end:
        jmp l_iff_skip
l_iff_cm_io:
        sec
        rts

iff_read_body:
        lda l_iff_have
        bne +
        lda #IFF_ERR_NOBODY
        jmp l_iff_fail
+       jsr iff_unpack_reset
        jsr l_iff_rows_init
        lda iff_height                  ; rows to decode, pixels to keep
        sta l_iff_rows
        lda iff_height+1
        sta l_iff_rows+1
        lda iff_width
        sta l_iff_wcopy
        lda iff_width+1
        sta l_iff_wcopy+1
        lda iff_mode
        cmp #IFF_HOOK
        beq l_iff_rb_row
        lda iff_clip_h+1                ; rows = min(height, clip_h)
        cmp l_iff_rows+1
        bcc +
        bne ++
        lda iff_clip_h
        cmp l_iff_rows
        bcs ++
+       lda iff_clip_h
        sta l_iff_rows
        lda iff_clip_h+1
        sta l_iff_rows+1
+       lda iff_clip_w+1                ; pixels = min(width, clip_w)
        cmp l_iff_wcopy+1
        bcc +
        bne l_iff_rb_row
        lda iff_clip_w
        cmp l_iff_wcopy
        bcs l_iff_rb_row
+       lda iff_clip_w
        sta l_iff_wcopy
        lda iff_clip_w+1
        sta l_iff_wcopy+1
l_iff_rb_row:
        jsr l_iff_row_more
        bcs l_iff_rb_done
        lda l_iff_pbm
        beq +
        jsr l_iff_pbm_row
        bcc l_iff_rb_put
        jmp l_iff_io
+       lda #0
        sta l_iff_p
l_iff_rb_plane:
        ldx l_iff_p
        lda l_iff_pb_lo,x
        sta iff_rl_ptr
        lda l_iff_pb_hi,x
        sta iff_rl_ptr+1
        lda iff_rowbytes
        ldx iff_compress
        bne +
        jsr l_iff_raw
        bra ++
+       jsr iff_unpack
+       bcc +
        jmp l_iff_io
+       inc l_iff_p
        lda l_iff_p
        cmp l_iff_nread
        bne l_iff_rb_plane
        jsr iff_planar_to_chunky
l_iff_rb_put:
        jsr l_iff_put_row
        inc iff_y
        bne l_iff_rb_row
        inc iff_y+1
        bra l_iff_rb_row
l_iff_rb_done:
        lda #IFF_OK
        sta iff_err
        ldz #0
        clc
        rts

; a PBM's row: iff_width bytes (and one more if that is odd) -> iff_row, 254 at a time.
; Carry set = the stream failed
l_iff_pbm_row:
        lda #<iff_row
        sta iff_rl_ptr
        lda #>iff_row
        sta iff_rl_ptr+1
        clc
        lda iff_width
        adc #1
        and #$fe
        sta l_iff_pb_n
        lda iff_width+1
        adc #0
        sta l_iff_pb_n+1
_part:  lda #254
        ldx l_iff_pb_n+1
        bne +
        cmp l_iff_pb_n
        bcc +
        lda l_iff_pb_n
        beq _done
+       sta l_iff_p
        ldx iff_compress
        bne +
        jsr l_iff_raw
        bra ++
+       jsr iff_unpack
+       bcs _out
        lda iff_rl_ptr
        adc l_iff_p
        sta iff_rl_ptr
        bcc +
        inc iff_rl_ptr+1
+       sec
        lda l_iff_pb_n
        sbc l_iff_p
        sta l_iff_pb_n
        bcs _part
        dec l_iff_pb_n+1
        bra _part
_done:  clc
_out:   rts
l_iff_pb_n:     .word 0
l_iff_pbm:      .byte 0                 ; 1: FORM PBM

; carry clear while iff_y < l_iff_rows
l_iff_row_more:
        lda iff_y+1
        cmp l_iff_rows+1
        bcc +
        bne ++
        lda iff_y
        cmp l_iff_rows
        rts
+       clc
        rts
+       sec
        rts

; iff_y = 0, the row address = iff_addr
l_iff_rows_init:
        lda #0
        sta iff_y
        sta iff_y+1
        ldx #3
-       lda iff_addr,x
        sta l_iff_raddr,x
        dex
        bpl -
        rts

; A = n: n bytes, as they are, to iff_rl_ptr
l_iff_raw:
        sta l_iff_un_n
        lda #0
        sta l_iff_un_i
-       lda l_iff_un_i
        cmp l_iff_un_n
        beq +
        jsr IFF_GETC
        bcs ++
        jsr l_iff_store
        bra -
+       clc
+       rts

; A -> iff_rl_ptr + l_iff_un_i, which goes up one
l_iff_store:
        sta l_iff_b
        lda iff_rl_ptr
        sta tmp4
        lda iff_rl_ptr+1
        sta tmp4+1
        ldy l_iff_un_i
        lda l_iff_b
        sta (tmp4),y
        inc l_iff_un_i
        rts

;---------------------------------------------------------------------------------------
; ByteRun1
;---------------------------------------------------------------------------------------
iff_unpack_reset:
        lda #0
        sta l_iff_br_n
        rts

; A = n: decode n bytes to iff_rl_ptr. Carry set = the stream failed
iff_unpack:
        sta l_iff_un_n
        lda #0
        sta l_iff_un_i
l_iff_un_loop:
        lda l_iff_un_i
        cmp l_iff_un_n
        beq l_iff_un_ok
        lda l_iff_br_n
        bne l_iff_un_have
        jsr IFF_GETC                    ; a new packet
        bcs l_iff_un_fail
        cmp #$80
        beq l_iff_un_loop               ; no-op
        bcc l_iff_un_lit
        eor #$ff                        ; repeat 257 - n times
        clc
        adc #2
        sta l_iff_br_n
        jsr IFF_GETC
        bcs l_iff_un_fail
        sta l_iff_br_v
        lda #1
        sta l_iff_br_rep
        bra l_iff_un_have
l_iff_un_lit:
        inc a                           ; n + 1 literal bytes
        sta l_iff_br_n
        lda #0
        sta l_iff_br_rep
l_iff_un_have:
        dec l_iff_br_n
        lda l_iff_br_rep
        beq +
        lda l_iff_br_v
        bra ++
+       jsr IFF_GETC
        bcs l_iff_un_fail
+       jsr l_iff_store
        bra l_iff_un_loop
l_iff_un_ok:
        clc
        rts
l_iff_un_fail:
        sec
        rts

; A = n (1-254): encode n bytes at iff_rl_ptr
iff_pack:
        sta l_iff_pk_n
        lda #0
        sta l_iff_pk_i
l_iff_pk_loop:
        lda l_iff_pk_i
        cmp l_iff_pk_n
        bcc +
        rts
+       jsr l_iff_pk_setp
        ldy l_iff_pk_i                  ; how long is the run here?
        lda (tmp4),y
        sta l_iff_pk_v
        ldx #1
-       iny
        cpy l_iff_pk_n
        beq +
        cpx #128
        beq +
        lda (tmp4),y
        cmp l_iff_pk_v
        bne +
        inx
        bra -
+       cpx #2
        bcc l_iff_pk_lit
        stx l_iff_pk_cnt                ; a run: 1 - count, the byte
        lda #1
        sec
        sbc l_iff_pk_cnt
        jsr l_iff_put
        lda l_iff_pk_v
        jsr l_iff_put
        clc
        lda l_iff_pk_i
        adc l_iff_pk_cnt
        sta l_iff_pk_i
        bra l_iff_pk_loop
l_iff_pk_lit:
        ; literal bytes until the end, 128 of them, or three equal bytes start
        ldy l_iff_pk_i
        ldx #0
l_iff_pk_l1:
        cpy l_iff_pk_n
        beq l_iff_pk_lend
        cpx #128
        beq l_iff_pk_lend
        tya
        clc
        adc #2
        cmp l_iff_pk_n
        bcs l_iff_pk_lnext              ; no room for three
        lda (tmp4),y
        sta l_iff_pk_v
        iny
        lda (tmp4),y
        dey
        cmp l_iff_pk_v
        bne l_iff_pk_lnext
        iny
        iny
        lda (tmp4),y
        dey
        dey
        cmp l_iff_pk_v
        beq l_iff_pk_lend
l_iff_pk_lnext:
        iny
        inx
        bra l_iff_pk_l1
l_iff_pk_lend:
        stx l_iff_pk_cnt
        dex
        txa
        jsr l_iff_put                   ; count - 1, then the bytes
-       jsr l_iff_pk_setp
        ldy l_iff_pk_i
        lda (tmp4),y
        jsr l_iff_put
        inc l_iff_pk_i
        dec l_iff_pk_cnt
        bne -
        jmp l_iff_pk_loop
l_iff_pk_setp:
        lda iff_rl_ptr
        sta tmp4
        lda iff_rl_ptr+1
        sta tmp4+1
        rts

; A = n: n bytes at iff_rl_ptr as they are
l_iff_emit_raw:
        sta l_iff_pk_n
        lda #0
        sta l_iff_pk_i
-       jsr l_iff_pk_setp
        ldy l_iff_pk_i
        lda (tmp4),y
        jsr l_iff_put
        inc l_iff_pk_i
        lda l_iff_pk_i
        cmp l_iff_pk_n
        bne -
        rts

; count A, and write it unless iff_dry
l_iff_put:
        inc iff_count
        bne +
        inc iff_count+1
        bne +
        inc iff_count+2
        bne +
        inc iff_count+3
+       ldx iff_dry
        bne +
        jmp IFF_PUTC
+       rts

;---------------------------------------------------------------------------------------
; bitplanes <-> chunky
;---------------------------------------------------------------------------------------
; the row size from iff_width: iff_rowbytes (bytes per plane row, even), l_iff_padw, the
; plane rows' addresses
iff_row_setup:
        clc
        lda iff_width
        adc #15
        sta tmp4
        lda iff_width+1
        adc #0
        sta tmp4+1
        lsr tmp4+1
        ror tmp4
        lsr tmp4+1
        ror tmp4
        lsr tmp4+1
        ror tmp4
        lda tmp4
        and #$fe
        sta iff_rowbytes
        sta l_iff_padw
        lda #0
        sta l_iff_padw+1
        asl l_iff_padw
        rol l_iff_padw+1
        asl l_iff_padw
        rol l_iff_padw+1
        asl l_iff_padw
        rol l_iff_padw+1
        lda iff_planes
        sta l_iff_nread
        lda #<iff_planebuf
        sta tmp4
        lda #>iff_planebuf
        sta tmp4+1
        ldx #0
-       lda tmp4
        sta l_iff_pb_lo,x
        lda tmp4+1
        sta l_iff_pb_hi,x
        clc
        lda tmp4
        adc iff_rowbytes
        sta tmp4
        bcc +
        inc tmp4+1
+       inx
        cpx #9
        bne -
        rts

iff_planar_to_chunky:
        lda #<iff_row
        sta tmp6
        lda #>iff_row
        sta tmp6+1
        lda #0
        sta l_iff_xb
l_iff_p2c_byte:
        ldx #0                          ; this byte of every plane
-       lda l_iff_pb_lo,x
        sta tmp4
        lda l_iff_pb_hi,x
        sta tmp4+1
        ldy l_iff_xb
        lda (tmp4),y
        sta l_iff_bits,x
        inx
        cpx iff_planes
        bne -
        ldy #0
l_iff_p2c_pix:
        lda #0                          ; top bit of each plane, highest plane first
        ldx iff_planes
        dex
-       asl l_iff_bits,x
        rol a
        dex
        bpl -
        sta (tmp6),y
        iny
        cpy #8
        bne l_iff_p2c_pix
        clc
        lda tmp6
        adc #8
        sta tmp6
        bcc +
        inc tmp6+1
+       inc l_iff_xb
        lda l_iff_xb
        cmp iff_rowbytes
        bne l_iff_p2c_byte
        rts

iff_chunky_to_planar:
        lda #<iff_row
        sta tmp6
        lda #>iff_row
        sta tmp6+1
        lda #0
        sta l_iff_xb
l_iff_c2p_byte:
        ldy #0
l_iff_c2p_pix:
        lda (tmp6),y                    ; bit p of the pixel into plane p
        ldx #0
-       lsr a
        rol l_iff_bits,x
        inx
        cpx iff_planes
        bne -
        iny
        cpy #8
        bne l_iff_c2p_pix
        ldx #0
-       lda l_iff_pb_lo,x
        sta tmp4
        lda l_iff_pb_hi,x
        sta tmp4+1
        ldy l_iff_xb
        lda l_iff_bits,x
        sta (tmp4),y
        inx
        cpx iff_planes
        bne -
        clc
        lda tmp6
        adc #8
        sta tmp6
        bcc +
        inc tmp6+1
+       inc l_iff_xb
        lda l_iff_xb
        cmp iff_rowbytes
        bne l_iff_c2p_byte
        rts

;---------------------------------------------------------------------------------------
; the destination, a row at a time
;---------------------------------------------------------------------------------------
l_iff_callhook:
        jmp (iff_hook)

; iff_row (l_iff_wcopy pixels) -> the destination's row
l_iff_put_row:
        lda iff_mode
        cmp #IFF_HOOK
        bne +
        jsr l_iff_callhook
        ldz #0
        rts
+        jsr l_iff_xfer_init
        lda l_iff_wcopy
        sta l_iff_n
        lda l_iff_wcopy+1
        sta l_iff_n+1
        lda iff_mode
        cmp #IFF_FCM
        beq l_iff_pr_fcm
l_iff_pr_lin:
        jsr l_iff_n_zero
        beq l_iff_next_row
        lda (tmp6),y
        sta [ptr0],z
        jsr l_iff_step1
        bra l_iff_pr_lin
l_iff_pr_fcm:
        ldy #0
        ldz #0
-       jsr l_iff_n_zero
        beq l_iff_next_row
        lda (tmp6),y
        sta [ptr0],z
        jsr l_iff_n_dec
        iny
        inz
        cpy #8
        bne -
        jsr l_iff_next_col
        bra l_iff_pr_fcm

; the destination's row -> iff_row (iff_width pixels, then zeros to l_iff_padw)
l_iff_get_row:
        lda iff_mode
        cmp #IFF_HOOK
        bne +
        jsr l_iff_callhook
        bra l_iff_pad
+       jsr l_iff_xfer_init
        lda iff_width
        sta l_iff_n
        lda iff_width+1
        sta l_iff_n+1
        lda iff_mode
        cmp #IFF_FCM
        beq l_iff_gr_fcm
l_iff_gr_lin:
        jsr l_iff_n_zero
        beq l_iff_gr_end
        lda [ptr0],z
        sta (tmp6),y
        jsr l_iff_step1
        bra l_iff_gr_lin
l_iff_gr_fcm:
        ldy #0
        ldz #0
-       jsr l_iff_n_zero
        beq l_iff_gr_end
        lda [ptr0],z
        sta (tmp6),y
        jsr l_iff_n_dec
        iny
        inz
        cpy #8
        bne -
        jsr l_iff_next_col
        bra l_iff_gr_fcm
l_iff_gr_end:
        jsr l_iff_next_row
l_iff_pad:
        ; zeros from iff_width to l_iff_padw (under 16)
        clc
        lda #<iff_row
        adc iff_width
        sta tmp6
        lda #>iff_row
        adc iff_width+1
        sta tmp6+1
        sec
        lda l_iff_padw
        sbc iff_width
        beq +
        tax
        ldy #0
        lda #0
-       sta (tmp6),y
        iny
        dex
        bne -
+       ldz #0
        rts

; ptr0 = the row address, tmp6 = iff_row, Y = Z = 0
l_iff_xfer_init:
        ldx #3
-       lda l_iff_raddr,x
        sta ptr0,x
        dex
        bpl -
        lda #<iff_row
        sta tmp6
        lda #>iff_row
        sta tmp6+1
        ldy #0
        ldz #0
        rts

; Z flag set when l_iff_n is 0
l_iff_n_zero:
        lda l_iff_n
        ora l_iff_n+1
        rts

l_iff_n_dec:
        lda l_iff_n
        bne +
        dec l_iff_n+1
+       dec l_iff_n
        rts

; linear: one pixel on (Y = Z, both wrap together)
l_iff_step1:
        jsr l_iff_n_dec
        iny
        inz
        bne +
        inc tmp6+1
        inc ptr0+1
        bne +
        inc ptr0+2
        bne +
        inc ptr0+3
+       rts

; FCM: the next 8-pixel column: tmp6 += 8, ptr0 += iff_stride
l_iff_next_col:
        clc
        lda tmp6
        adc #8
        sta tmp6
        bcc +
        inc tmp6+1
+       clc
        lda ptr0
        adc iff_stride
        sta ptr0
        lda ptr0+1
        adc iff_stride+1
        sta ptr0+1
        lda ptr0+2
        adc #0
        sta ptr0+2
        lda ptr0+3
        adc #0
        sta ptr0+3
        rts

; the row address on one row: + iff_stride (linear) or + 8 (FCM)
l_iff_next_row:
        ldz #0
        lda iff_mode
        cmp #IFF_FCM
        bne +
        lda #8
        ldx #0
        bra ++
+       lda iff_stride
        ldx iff_stride+1
+       clc
        adc l_iff_raddr
        sta l_iff_raddr
        txa
        adc l_iff_raddr+1
        sta l_iff_raddr+1
        lda l_iff_raddr+2
        adc #0
        sta l_iff_raddr+2
        lda l_iff_raddr+3
        adc #0
        sta l_iff_raddr+3
        rts

;---------------------------------------------------------------------------------------
; saving
;---------------------------------------------------------------------------------------
iff_save:
        lda #0
        sta iff_err
        sta iff_werr
        jsr l_iff_dims
        bcs l_iff_sv_args
        lda iff_planes
        beq l_iff_sv_args
        cmp #9
        bcc +
l_iff_sv_args:
        lda #IFF_ERR_ARGS
        jmp l_iff_fail
+       jsr iff_row_setup
        lda #1                          ; first pass: the BODY's size
        sta iff_dry
        jsr l_iff_body
        ldx #3
-       lda iff_count,x
        sta l_iff_bsize,x
        dex
        bpl -
        ; CMAP size = 3 << planes
        lda #3
        sta l_iff_csize
        lda #0
        sta l_iff_csize+1
        ldx iff_planes
-       asl l_iff_csize
        rol l_iff_csize+1
        dex
        bne -
        ; FORM size = 4 + 28 + 8 + CMAP + 8 + BODY + pad = 48 + CMAP + BODY + (BODY & 1)
        lda l_iff_bsize
        and #1
        sta l_iff_odd
        clc
        lda l_iff_bsize
        adc #48
        sta l_iff_fsize
        lda l_iff_bsize+1
        adc #0
        sta l_iff_fsize+1
        lda l_iff_bsize+2
        adc #0
        sta l_iff_fsize+2
        lda l_iff_bsize+3
        adc #0
        sta l_iff_fsize+3
        clc
        lda l_iff_fsize
        adc l_iff_csize
        sta l_iff_fsize
        lda l_iff_fsize+1
        adc l_iff_csize+1
        sta l_iff_fsize+1
        lda l_iff_fsize+2
        adc #0
        sta l_iff_fsize+2
        lda l_iff_fsize+3
        adc #0
        sta l_iff_fsize+3
        clc
        lda l_iff_fsize
        adc l_iff_odd
        sta l_iff_fsize
        lda l_iff_fsize+1
        adc #0
        sta l_iff_fsize+1
        lda l_iff_fsize+2
        adc #0
        sta l_iff_fsize+2
        lda l_iff_fsize+3
        adc #0
        sta l_iff_fsize+3
        ; the header, patched (big-endian)
        ldx #3
        ldy #0
-       lda l_iff_fsize,y
        sta l_iff_h_form,x
        lda l_iff_bsize,y
        sta l_iff_h_body,x
        iny
        dex
        bpl -
        lda iff_width+1
        sta l_iff_h_w
        sta l_iff_h_pw
        lda iff_width
        sta l_iff_h_w+1
        sta l_iff_h_pw+1
        lda iff_height+1
        sta l_iff_h_h
        sta l_iff_h_ph
        lda iff_height
        sta l_iff_h_h+1
        sta l_iff_h_ph+1
        lda iff_planes
        sta l_iff_h_np
        lda iff_compress
        beq +
        lda #1
+       sta l_iff_h_cmp
        lda l_iff_csize+1
        sta l_iff_h_cs+2
        lda l_iff_csize
        sta l_iff_h_cs+3
        ; write it
        lda #0
        sta iff_dry
        .if IFF_KSTREAM
        sta l_iff_kn
        .endif
        sta l_iff_i
-       ldx l_iff_i
        lda l_iff_hdr,x
        jsr l_iff_put
        inc l_iff_i
        lda l_iff_i
        cmp #l_iff_hdr_end - l_iff_hdr
        bne -
        lda #0                          ; CMAP: 2^planes entries
        sta l_iff_i
-       ldx l_iff_i
        lda iff_pal,x
        jsr l_iff_put
        ldx l_iff_i
        lda iff_pal+256,x
        jsr l_iff_put
        ldx l_iff_i
        lda iff_pal+512,x
        jsr l_iff_put
        inc l_iff_i
        ldx iff_planes
        lda l_iff_ncol_tab,x            ; (8 planes: 256, i.e. 0)
        cmp l_iff_i
        bne -
        ldx #0                          ; "BODY" and its size
-       lda l_iff_h_bodyid,x
        phx
        jsr l_iff_put
        plx
        inx
        cpx #8
        bne -
        jsr l_iff_body
        lda l_iff_odd
        beq +
        lda #0
        jsr l_iff_put
+       jsr IFF_FLUSH
        ldx #3
-       lda l_iff_bsize,x
        sta iff_count,x
        dex
        bpl -
        lda iff_werr
        beq +
        lda #IFF_ERR_IO
        jmp l_iff_fail
+       lda #IFF_OK
        sta iff_err
        ldz #0
        clc
        rts
l_iff_ncol_tab: .byte 0, 2, 4, 8, 16, 32, 64, 128, 0

; every row: from the destination, to planes, then each plane (packed or not)
l_iff_body:
        lda #0
        sta iff_count
        sta iff_count+1
        sta iff_count+2
        sta iff_count+3
        jsr l_iff_rows_init
        lda iff_height
        sta l_iff_rows
        lda iff_height+1
        sta l_iff_rows+1
l_iff_bo_row:
        jsr l_iff_row_more
        bcs l_iff_bo_end
        lda iff_werr
        bne l_iff_bo_end
        jsr l_iff_get_row
        jsr iff_chunky_to_planar
        lda #0
        sta l_iff_p
-       ldx l_iff_p
        lda l_iff_pb_lo,x
        sta iff_rl_ptr
        lda l_iff_pb_hi,x
        sta iff_rl_ptr+1
        lda iff_rowbytes
        ldx iff_compress
        beq +
        jsr iff_pack
        bra ++
+       jsr l_iff_emit_raw
+       inc l_iff_p
        lda l_iff_p
        cmp iff_planes
        bne -
        inc iff_y
        bne l_iff_bo_row
        inc iff_y+1
        bra l_iff_bo_row
l_iff_bo_end:
        rts

;---------------------------------------------------------------------------------------
; palette
;---------------------------------------------------------------------------------------
iff_pal_show:
        lda #4
        tsb VIC3_ROMBANK                ; colours 0-15 from the RAM palette too
        ldx #0
-       lda iff_pal,x
        jsr l_iff_nswap
        sta $d100,x
        lda iff_pal+256,x
        jsr l_iff_nswap
        sta $d200,x
        lda iff_pal+512,x
        jsr l_iff_nswap
        sta $d300,x
        inx
        bne -
        rts

iff_pal_grab:
        ldx #0
-       lda $d100,x
        jsr l_iff_nswap
        sta iff_pal,x
        lda $d200,x
        jsr l_iff_nswap
        sta iff_pal+256,x
        lda $d300,x
        jsr l_iff_nswap
        sta iff_pal+512,x
        inx
        bne -
        rts

; swap A's nibbles (the VIC-IV's palette byte order)
l_iff_nswap:
        asl a
        adc #$80
        rol a
        asl a
        adc #$80
        rol a
        rts

        .weak
FB_COL_BYTES    = 0                     ; (lib/video/video_fcm.asm's, when it's included)
        .endweak
        .if FB_COL_BYTES != 0
; the destination = lib/video/video_fcm.asm's back buffer
iff_fcm_target:
        lda #IFF_FCM
        sta iff_mode
        lda #<FB_COL_BYTES
        sta iff_stride
        lda #>FB_COL_BYTES
        sta iff_stride+1
        lda #<FB_W
        sta iff_clip_w
        lda #>FB_W
        sta iff_clip_w+1
        lda #<FB_H
        sta iff_clip_h
        lda #>FB_H
        sta iff_clip_h+1
        ldx #0
        lda back_buf
        beq +
        ldx #4
+       ldy #0
-       lda l_iff_fbs,x
        sta iff_addr,y
        inx
        iny
        cpy #4
        bne -
        rts
l_iff_fbs:      .dword FB0, FB1
        .endif

;---------------------------------------------------------------------------------------
; chunk reading
;---------------------------------------------------------------------------------------
; 4 bytes -> l_iff_idb
l_iff_id:
        lda #0
        sta l_iff_i
-       jsr IFF_GETC
        bcs +
        ldx l_iff_i
        sta l_iff_idb,x
        inc l_iff_i
        lda l_iff_i
        cmp #4
        bne -
        clc
+       rts

; X = offset in l_iff_ids: Z flag set if l_iff_idb is that one
l_iff_idcmp:
        ldy #0
-       lda l_iff_ids,x
        cmp l_iff_idb,y
        bne +
        inx
        iny
        cpy #4
        bne -
+       rts

; a big-endian size -> l_iff_left, l_iff_odd
l_iff_size:
        lda #3
        sta l_iff_i
-       jsr IFF_GETC
        bcs +
        ldx l_iff_i
        sta l_iff_left,x
        dec l_iff_i
        bpl -
        lda l_iff_left
        and #1
        sta l_iff_odd
        clc
+       rts

; A = the chunk's next byte (l_iff_left goes down one)
l_iff_getb:
        jsr IFF_GETC
        bcs +
        pha
        lda l_iff_left
        bne l_iff_gb0
        lda l_iff_left+1
        bne l_iff_gb1
        lda l_iff_left+2
        bne l_iff_gb2
        dec l_iff_left+3
l_iff_gb2:
        dec l_iff_left+2
l_iff_gb1:
        dec l_iff_left+1
l_iff_gb0:
        dec l_iff_left
        pla
        clc
+       rts

; the rest of the chunk and its pad byte
l_iff_skip:
        lda l_iff_left
        ora l_iff_left+1
        ora l_iff_left+2
        ora l_iff_left+3
        beq +
        jsr l_iff_getb
        bcc l_iff_skip
        rts
+       lda l_iff_odd
        beq +
        jsr IFF_GETC
        bcs ++
        lda #0
        sta l_iff_odd
+       clc
+       rts

;---------------------------------------------------------------------------------------
; writing through kstream: KS_BUF filled, written 255 bytes at a time
;---------------------------------------------------------------------------------------
        .if IFF_KSTREAM
l_iff_kput:
        ldx l_iff_kn
        sta KS_BUF,x
        inx
        stx l_iff_kn
        cpx #255
        beq l_iff_kflush
        rts
l_iff_kflush:
        lda l_iff_kn
        beq +
        sta kst_count
        jsr kst_write
        lda kst_st
        and #$bf                        ; (bit 6 = end of file, not an error)
        beq +
        sta iff_werr
+       lda #0
        sta l_iff_kn
        rts
        .endif

;---------------------------------------------------------------------------------------
l_iff_ids:
l_iff_id_form:  .byte $46, $4f, $52, $4d     ; FORM (ASCII)
l_iff_id_ilbm:  .byte $49, $4c, $42, $4d     ; ILBM
l_iff_id_pbm:   .byte $50, $42, $4d, $20     ; "PBM "
l_iff_id_bmhd:  .byte $42, $4d, $48, $44     ; BMHD
l_iff_id_cmap:  .byte $43, $4d, $41, $50     ; CMAP
l_iff_id_body:  .byte $42, $4f, $44, $59     ; BODY

; what iff_save writes before the palette (sizes and fields patched)
l_iff_hdr:
        .byte $46, $4f, $52, $4d                ; FORM
l_iff_h_form:   .byte 0, 0, 0, 0
        .byte $49, $4c, $42, $4d                ; ILBM
        .byte $42, $4d, $48, $44, 0, 0, 0, 20   ; BMHD
l_iff_h_w:      .byte 0, 0
l_iff_h_h:      .byte 0, 0
        .byte 0, 0, 0, 0                        ; x, y
l_iff_h_np:     .byte 8
        .byte 0                                 ; masking
l_iff_h_cmp:    .byte 1
        .byte 0, 0, 0                           ; pad, transparentColor
        .byte 10, 10                            ; aspect
l_iff_h_pw:     .byte 0, 0
l_iff_h_ph:     .byte 0, 0
        .byte $43, $4d, $41, $50                ; CMAP
l_iff_h_cs:     .byte 0, 0, 0, 0
l_iff_hdr_end:
l_iff_h_bodyid: .byte $42, $4f, $44, $59        ; BODY
l_iff_h_body:   .byte 0, 0, 0, 0

l_iff_have:     .byte 0                 ; BMHD read
l_iff_nread:    .byte 0                 ; plane rows per row in the file
iff_rowbytes:   .byte 0                 ; bytes per plane row
l_iff_padw:     .word 0                 ; iff_rowbytes * 8
l_iff_pb_lo:    .fill 9
l_iff_pb_hi:    .fill 9
l_iff_bits:     .fill 8
l_iff_bm:       .fill 20
l_iff_idb:      .fill 4
l_iff_left:     .dword 0
l_iff_odd:      .byte 0
l_iff_i:        .byte 0
l_iff_p:        .byte 0
l_iff_xb:       .byte 0
l_iff_b:        .byte 0
l_iff_n:        .word 0
l_iff_rows:     .word 0
l_iff_wcopy:    .word 0
l_iff_raddr:    .dword 0
l_iff_un_n:     .byte 0
l_iff_un_i:     .byte 0
l_iff_br_n:     .byte 0
l_iff_br_v:     .byte 0
l_iff_br_rep:   .byte 0
l_iff_pk_n:     .byte 0
l_iff_pk_i:     .byte 0
l_iff_pk_v:     .byte 0
l_iff_pk_cnt:   .byte 0
l_iff_kn:       .byte 0
l_iff_bsize:    .dword 0
l_iff_fsize:    .dword 0
l_iff_csize:    .word 0
