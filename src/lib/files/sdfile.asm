;=======================================================================================
; lib/files/sdfile.asm - reading the SD card's folders and files through HYPPO. No KERNAL, so
; it works before and after #TAKEOVER. Needs lib/core/dma.asm (sd_load).
;
;   sd_root        back to the root folder of the default drive. Carry set = ok.
;   sd_cd          X/Y = zero-terminated ASCII path of a folder from the root
;                  ("GAMES/SHOOTERS", any case; "" or "/" = the root). Carry set = there.
;   sd_opendir     opens the current folder for sd_readdir. Carry set = ok.
;   sd_readdir     the next entry -> SD_DIRENT (offsets SDE_*). Carry set = an entry,
;                  clear = no more. Volume labels, "." and ".." are skipped.
;   sd_closedir
;   sd_find        X/Y = a name, long or 8.3, any case ("Long Name.d81", "LONGNA~1.D81"):
;                  looks for it in the current folder. Carry set = found: its entry in
;                  SD_DIRENT and the folder still open (sd_chdir / sd_load_found act on
;                  it). Carry clear = not there, the folder closed.
;   sd_find_path   X/Y = the path of a file or folder from the root: as sd_find, in its
;                  folder. Not found: carry clear, back at the root.
;   sd_chdir       into the folder sd_find / sd_readdir just gave; closes the listing.
;   sd_load        X/Y = the path of a file, ptr2 = 28-bit destination (chip RAM or
;                  attic, dword, byte 3 = bits 24-27): loads the whole file. Carry set =
;                  ok, sd_size = its length. Back at the root afterwards, either way.
;   sd_load_found  the same for the file sd_find / sd_find_path just found.
;
; The entry (HYPPO's 87 bytes at SD_DIRENT): +$00 the long name, not terminated (its
; length at +$40); +$41 the 8.3 name, 11 bytes space padded; +$4E the first cluster;
; +$52 the size, 32 bits; +$56 the attributes ($10 a folder, $08 a volume label).
;
; HYPPO's rules this follows: readdir writes its entry to page Y (below $8000), not to
; the transfer area; chdir and openfile act on the entry readdir found, not on a name
; set with setname; the folder must stay open until the file has been read (closing it
; first leaves HYPPO with no current file, error $89). sd_load reads up to the size in
; the entry, because HYPPO's end-of-file answers differ between versions.
;
; HYPPO only reads files. Writing one means writing the card's sectors and its FAT
; yourself (the SD controller at $D680; MegaNet's client-src/sdwrite.asm does it).
; In Xemu, run with -hdosvirt -hdosdir <dir> so the calls see a host folder. Xemu's
; virtual chdir goes by the setname name rather than the entry (sd_chdir sets both), and
; its 8.3 names are made up ("LONG GAM.D81", not "LONGGA~1.D81" as on a FAT card).
; Changes tmp5-tmp7, ptr1, ptr2 (sd_load), txt_ptr and X/Y.
;=======================================================================================

        .weak
SD_DIRENT       = $1D00                 ; page aligned, below $8000 (HYPPO rule)
        .endweak
SDE_LEN         = $40                   ; offsets in SD_DIRENT
SDE_SHORT       = $41
SDE_CLUSTER     = $4E
SDE_SIZE        = $52
SDE_ATTR        = $56
SDA_DIR         = $10                   ; SDE_ATTR bits
SDA_LABEL       = $08

l_HY_DEFDRIVE   = $02                   ; HYPPO services (A, then a write to $D640)
l_HY_CHDIR      = $0C
l_HY_OPENDIR    = $12
l_HY_READDIR    = $14
l_HY_CLOSEDIR   = $16
l_HY_OPENFILE   = $18
l_HY_READFILE   = $1A
l_HY_CLOSEFILE  = $20
l_HY_CDROOT     = $3C
l_HY_SETNAME    = $2E

l_hyppo .macro n
        lda #\n
        sta HTRAP00
        clv                             ; (the trap returns here; carry set = ok)
        .endm

sd_size:        .dword 0
l_sd_dirfd:     .byte 0
l_sd_filefd:    .byte 0
l_sd_pi:        .byte 0                 ; where sd_find_path is in the path
l_sd_plen:      .byte 0
l_sd_part:      .fill 64                ; the name looked for, upper case
l_sd_short:     .fill 13                ; an entry's 8.3 name as NAME.EXT
l_sd_left:      .dword 0
l_sd_dst:       .dword 0

sd_root:
        #l_hyppo l_HY_DEFDRIVE
        bcc +
        tax
        #l_hyppo l_HY_CDROOT
+       rts

sd_opendir:
        #l_hyppo l_HY_OPENDIR
        bcc +
        sta l_sd_dirfd
+       rts

sd_readdir:
        ldx l_sd_dirfd
        ldy #>SD_DIRENT
        #l_hyppo l_HY_READDIR
        bcc +                           ; the end of the folder
        lda SD_DIRENT+SDE_ATTR
        and #SDA_LABEL
        bne sd_readdir
        lda SD_DIRENT+SDE_SHORT
        cmp #'.'
        beq sd_readdir
        sec
+       rts

sd_closedir:
        ldx l_sd_dirfd
        #l_hyppo l_HY_CLOSEDIR
        rts

sd_chdir:
        ldx SD_DIRENT+SDE_LEN           ; real HYPPO goes into the entry found; Xemu's
        cpx #SDE_LEN                    ; -hdosvirt goes by the setname name: give both
        bcs +                           ; (the long name, terminated in place)
        lda #0
        sta SD_DIRENT,x
        ldy #>SD_DIRENT
        #l_hyppo l_HY_SETNAME
+       #l_hyppo l_HY_CHDIR
        php
        jsr sd_closedir
        plp
        rts

sd_find:
        stx txt_ptr
        sty txt_ptr+1
        ldy #0
        jsr l_sd_take
        lda l_sd_plen
        bne l_sd_findpart
        clc
        rts

sd_cd:
        stx txt_ptr
        sty txt_ptr+1
        ldy #0
-       lda (txt_ptr),y                 ; nothing but slashes: the root
        beq sd_root
        cmp #'/'
        bne +
        iny
        bra -
+       ldx txt_ptr
        ldy txt_ptr+1
        jsr sd_find_path
        bcc l_cd_out
        lda SD_DIRENT+SDE_ATTR
        and #SDA_DIR
        bne sd_chdir
        jsr sd_closedir                 ; a file, not a folder
        jsr sd_root
        clc
l_cd_out:
        rts

sd_find_path:
        stx txt_ptr
        sty txt_ptr+1
        jsr sd_root
        bcc l_fp_out
        lda #0
        sta l_sd_pi
l_fp_part:
        ldy l_sd_pi
        lda (txt_ptr),y
        beq l_fp_fail                   ; no name after the last /
        jsr l_sd_take
        sty l_sd_pi
        lda l_sd_plen
        beq l_fp_part                   ; (a leading / or //)
        jsr l_sd_findpart
        bcc l_fp_fail
        ldy l_sd_pi
        lda (txt_ptr),y
        beq l_fp_found                  ; the last part
        lda SD_DIRENT+SDE_ATTR
        and #SDA_DIR
        beq l_fp_notdir
        jsr sd_chdir
        bcs l_fp_part
        bra l_fp_fail
l_fp_notdir:
        jsr sd_closedir
l_fp_fail:
        jsr sd_root
        clc
l_fp_out:
        rts
l_fp_found:
        sec
        rts

sd_load:
        jsr sd_find_path
        bcs sd_load_found
        rts

sd_load_found:
        lda SD_DIRENT+SDE_ATTR
        and #SDA_DIR
        bne l_lf_nofile
        ldx #3
-       lda SD_DIRENT+SDE_SIZE,x
        sta sd_size,x
        sta l_sd_left,x
        lda ptr2,x
        sta l_sd_dst,x
        dex
        bpl -
        #l_hyppo l_HY_OPENFILE          ; (the folder stays open until the file is read)
        bcc l_lf_nofile
        sta l_sd_filefd
l_lf_sector:
        lda l_sd_left
        ora l_sd_left+1
        ora l_sd_left+2
        ora l_sd_left+3
        beq l_lf_done
        ldx l_sd_filefd
        #l_hyppo l_HY_READFILE          ; 512 bytes (fewer at the end) -> $FFD6E00
        bcc l_lf_fail
        stx tmp5
        sty tmp5+1
        txa
        ora tmp5+1
        beq l_lf_fail                   ; nothing, before the size: a short file
        lda l_sd_left+3                 ; tmp5 = the smaller of it and what's left
        ora l_sd_left+2
        bne l_lf_n
        lda l_sd_left+1
        cmp tmp5+1
        bcc l_lf_clip
        bne l_lf_n
        lda l_sd_left
        cmp tmp5
        bcs l_lf_n
l_lf_clip:
        lda l_sd_left
        sta tmp5
        lda l_sd_left+1
        sta tmp5+1
l_lf_n:
        sec
        lda l_sd_left
        sbc tmp5
        sta l_sd_left
        lda l_sd_left+1
        sbc tmp5+1
        sta l_sd_left+1
        lda l_sd_left+2
        sbc #0
        sta l_sd_left+2
        lda l_sd_left+3
        sbc #0
        sta l_sd_left+3
        lda #$00                        ; from the SD card's sector buffer
        sta ptr1
        lda #$6e
        sta ptr1+1
        lda #$fd
        sta ptr1+2
        lda #$0f
        sta ptr1+3
        ldx #3                          ; to l_sd_dst, which moves on by tmp5 (our own
-       lda l_sd_dst,x                  ; copy: dma_copy_far may move ptr2 itself)
        sta ptr2,x
        dex
        bpl -
        clc
        lda l_sd_dst
        adc tmp5
        sta l_sd_dst
        lda l_sd_dst+1
        adc tmp5+1
        sta l_sd_dst+1
        lda l_sd_dst+2
        adc #0
        sta l_sd_dst+2
        lda l_sd_dst+3
        adc #0
        sta l_sd_dst+3
        lda $d689                       ; BUFSEL bit 7: $FFD6E00 shows the SD card's buffer,
        pha                             ; not the floppy controller's
        ora #$80
        sta $d689
        jsr dma_copy_far
        pla
        sta $d689
        bra l_lf_sector
l_lf_done:
        jsr l_lf_close
        sec
        rts
l_lf_fail:
        jsr l_lf_close
        clc
        rts
l_lf_nofile:
        jsr sd_closedir
        jsr sd_root
        clc
        rts
l_lf_close:
        ldx l_sd_filefd
        #l_hyppo l_HY_CLOSEFILE
        jsr sd_closedir
        jmp sd_root

; the next part of the path at (txt_ptr),y, up to a / or the end -> l_sd_part, upper case,
; l_sd_plen = its length; Y after it
l_sd_take:
        ldx #0
-       lda (txt_ptr),y
        beq l_tk_end
        iny
        cmp #'/'
        beq l_tk_end
        jsr l_sd_upper
        cpx #63                         ; (longer than any name: the rest is dropped, and
        bcs -                           ; then the length matches nothing)
        sta l_sd_part,x
        inx
        bra -
l_tk_end:
        lda #0
        sta l_sd_part,x
        stx l_sd_plen
        rts

l_sd_upper:
        cmp #'a'
        bcc +
        cmp #'z'+1
        bcs +
        and #$df
+       rts

; l_sd_part in the current folder, by its long name or its 8.3 name: carry set = found
; (the folder still open), clear = not there (the folder closed)
l_sd_findpart:
        jsr sd_opendir
        bcc l_fd_no
l_fd_next:
        jsr sd_readdir
        bcc l_fd_end
        lda SD_DIRENT+SDE_LEN           ; the long name, any case
        cmp l_sd_plen
        bne l_fd_short
        ldx #0
-       cpx l_sd_plen
        beq l_fd_yes
        lda SD_DIRENT,x
        jsr l_sd_upper
        cmp l_sd_part,x
        bne l_fd_short
        inx
        bra -
l_fd_short:
        jsr l_sd_fmt83                  ; the 8.3 name as NAME.EXT
        ldx #0
-       lda l_sd_short,x
        cmp l_sd_part,x
        bne l_fd_next
        inx
        cmp #0
        bne -
l_fd_yes:
        sec
        rts
l_fd_end:
        jsr sd_closedir
l_fd_no:
        clc
        rts

; the entry's 8.3 name -> l_sd_short: NAME.EXT without the padding, zero-terminated
l_sd_fmt83:
        ldx #0
        ldy #0
-       lda SD_DIRENT+SDE_SHORT,x
        cmp #' '
        beq +
        sta l_sd_short,y
        iny
+       inx
        cpx #8
        bne -
        lda SD_DIRENT+SDE_SHORT+8
        cmp #' '
        beq l_f83_end
        lda #'.'
        sta l_sd_short,y
        iny
-       lda SD_DIRENT+SDE_SHORT,x
        cmp #' '
        beq +
        sta l_sd_short,y
        iny
+       inx
        cpx #11
        bne -
l_f83_end:
        lda #0
        sta l_sd_short,y
        rts
