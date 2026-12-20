;=======================================================================================
; lib/files/sdwrite.asm - writing a NEW file to the SD card's FAT32 partition, with raw
; sector writes through the SD controller ($D680): HYPPO can only read files (its mkfile
; and writefile are "not implemented"). From MegaNet's client-src/sdwrite.asm, which
; saves downloaded D64 / D81 images. No KERNAL: works before and after #TAKEOVER.
; Needs lib/files/sdfile.asm (it finds the folder and checks the name with it) and
; lib/core/dma.asm.
;
;   sd_write       X/Y = zero-terminated ASCII path of the new file from the root
;                  ("SAVES/SLOT1.SAV", "HISCORE.DAT"; any case). The folders must exist;
;                  the name must be 8.3 (it is written in upper case). sdw_src = where
;                  the data is (28-bit dword: chip RAM or attic), sdw_size = its length
;                  (dword, under 16 MB; 0 is allowed). Carry set = written; carry clear
;                  = not, A = SDW_ERR_*. Back at the root folder afterwards, either way.
;   sdw_date / sdw_time   the FAT date and time the entry gets (words; defaults below).
;                  With SDW_RTC = 1 (and lib/core/rtc.asm), sd_write sets them from the
;                  real-time clock when it reads sensibly.
;
; Errors (A): SDW_ERR_IO (the card, or a partition / FAT it won't touch), SDW_ERR_FULL
; (no run of free clusters long enough, or the folder's clusters are full: folders
; aren't grown), SDW_ERR_EXISTS (a file or folder of that name is there: files are
; never overwritten), SDW_ERR_NAME (not a valid 8.3 name), SDW_ERR_FOLDER (a folder
; on the path isn't there), SDW_ERR_SIZE (16 MB or more).
;
; The steps, safest order first:
;   1. the MBR and HYPPO's current partition's boot sector (anything unexpected is
;      refused: not 512-byte sectors, not two mirrored FATs, missing signatures)
;   1b. the folder's own entries, for the name (as well as HYPPO's look: Xemu's HYPPO,
;      for one, may not see a card image's files)
;   2. a run of free clusters for the whole file, contiguous, so that HYPPO can mount a
;      D81 written this way
;   3. the data sectors
;   4. the chain, in both FATs (the top 4 bits of each entry kept)
;   5. an 8.3 entry in the folder's first free slot
;   6. FSInfo's free count set to "unknown" (the spec allows it; the OS recounts)
; Every sector of 4-6 is read back and compared. A failure part-way leaves at worst lost
; clusters (marked used, in no file), never a damaged file or folder. Sector 0 (the MBR)
; is only ever read.
;
; Test on an SD image, not your card: mega65-emu --sdimg FILE (or --sd DIR: the files
; appear in DIR), Xemu -sdimg FILE (64 MB or more; Xemu's HYPPO may not see the files).
; private/tools/make_sdimg.py makes an image, fat32img.py lists and checks one. With Xemu's -hdosvirt, HYPPO
; sees a host folder while the sectors go to the image: the two don't match, so don't
; write with it on.
; Changes tmp4-tmp7, ptr0-ptr2, txt_ptr, A/X/Y/Z. The 512-byte read-back copy is kept at
; SDW_COPY in attic.
; (45GS02: ldq loads X and Y too, so no Q loads in X-counted loops.)
;=======================================================================================

        .weak
SDW_COPY        = $8140000              ; attic: a sector's copy, compared after writing
SDW_RTC         = 0                     ; 1: the date and time from lib/core/rtc.asm
        .endweak

SDW_ERR_IO      = 1
SDW_ERR_FULL    = 2
SDW_ERR_EXISTS  = 3
SDW_ERR_NAME    = 4
SDW_ERR_FOLDER  = 5
SDW_ERR_SIZE    = 6

l_SW_CMD        = $d680                 ; write: $02 read, $03 write, $57 open the write gate
l_SW_SECTOR     = $d681                 ; 4 bytes
l_SW_BUFSEL     = $d689                 ; bit 7: $FFD6E00 is the SD card's buffer
l_SW_BUF        = $FFD6E00

sdw_src:        .dword 0
sdw_size:       .dword 0
sdw_date:       .word (46 << 9) | (1 << 5) | 1  ; (year - 1980) << 9 | month << 5 | day
sdw_time:       .word 12 << 11          ; hour << 11 | minute << 5 | second / 2

l_sw_part:      .dword 0                ; the partition's first sector
l_sw_fat:       .dword 0                ; FAT 1's first sector
l_sw_fatsz:     .dword 0                ; sectors in a FAT
l_sw_data:      .dword 0                ; cluster 2's first sector
l_sw_root:      .dword 0
l_sw_end:       .dword 0                ; the last cluster + 1
l_sw_fsinfo:    .dword 0
l_sw_shift:     .byte 0                 ; log2 of the sectors a cluster
l_sw_lba:       .dword 0
l_sw_c:         .dword 0                ; a cluster
l_sw_t:         .dword 0                ; (scratch: l_sw_entry_at and l_sw_dword use it)
l_sw_v:         .dword 0                ; a FAT entry's new value
l_sw_need:      .dword 0                ; clusters for the file
l_sw_run:       .dword 0                ; the first of the run
l_sw_len:       .dword 0                ; its length so far
l_sw_left:      .dword 0
l_sw_pos:       .fill 3                 ; bytes of the file written
l_sw_n:         .word 0                 ; this sector's bytes
l_sw_dircl:     .dword 0                ; the folder's first cluster (0 = the root)
l_sw_k:         .byte 0
l_sw_i:         .byte 0
l_sw_wait:      .fill 3
l_sw_path:      .fill 80                ; the path, split at its last /
l_sw_leaf:      .byte 0                 ; where the name starts in it
l_sw_name:      .fill 13                ; NAME.EXT, upper case

l_sw_lsrm .macro addr                   ; a dword in memory >>= 1 (LSRQ abs)
        .byte $42, $42, $4e
        .word \addr
        .endm
l_sw_aslm .macro addr                   ; <<= 1 (ASLQ abs)
        .byte $42, $42, $0e
        .word \addr
        .endm
; carry set if dword a >= dword b
l_sw_cmp32 .macro a, b
        lda \a
        cmp \b
        lda \a+1
        sbc \b+1
        lda \a+2
        sbc \b+2
        lda \a+3
        sbc \b+3
        .endm
; dword a += 1
l_sw_inc32 .macro a
        inc \a
        bne _x
        inc \a+1
        bne _x
        inc \a+2
        bne _x
        inc \a+3
_x:
        .endm
; Z set if dword a = 0
l_sw_zero32 .macro a
        lda \a
        ora \a+1
        ora \a+2
        ora \a+3
        .endm

;---------------------------------------------------------------------------------------
; the call
;---------------------------------------------------------------------------------------
sd_write:
        stx txt_ptr
        sty txt_ptr+1
        lda sdw_size+3                  ; under 16 MB
        beq +
        lda #SDW_ERR_SIZE
        clc
        rts
+       jsr l_sw_split                  ; the folder and the name
        bcs l_sw_fail
        jsr l_sw_folder                 ; the folder's cluster; the name isn't there
        bcs l_sw_fail
        .if SDW_RTC
        jsr l_sw_clock
        .endif
        lda l_SW_BUFSEL
        pha
        ora #$80
        sta l_SW_BUFSEL
        jsr l_sw_steps
        sta l_sw_err
        lda #0
        rol
        sta l_sw_cf                     ; 1: failed
        pla
        sta l_SW_BUFSEL
        jsr sd_root                     ; (HYPPO's view: back to a known state)
        lda l_sw_cf
        bne +
        sec
        rts
+       lda l_sw_err
l_sw_fail:
        clc                             ; (A = the error)
        rts
l_sw_err:       .byte 0
l_sw_cf:        .byte 0

; the path -> l_sw_path, the folder part terminated at its last /, l_sw_leaf = the
; name's start; the name checked and put in l_sw_name. Carry set = bad (A = the error).
l_sw_split:
        ldy #0
        ldx #$ff                        ; the last /
-       lda (txt_ptr),y
        sta l_sw_path,y
        beq +
        cmp #'/'
        bne l_sw_sp1
        tya
        tax
l_sw_sp1:
        iny
        cpy #80
        bne -
        bra l_sw_badname                ; too long
+       inx                             ; the name: after the /, or from 0
        stx l_sw_leaf
        cpx #0
        beq +
        lda #0                          ; the folder part ends at the /
        sta l_sw_path-1,x
+       ldy #0                          ; NAME: 1-8 characters
l_sw_nm:
        lda l_sw_path,x
        beq l_sw_nend
        cmp #'.'
        beq l_sw_ndot
        jsr l_sw_char
        bcs l_sw_badname
        sta l_sw_name,y
        inx
        iny
        cpy #9
        bne l_sw_nm
        bra l_sw_badname
l_sw_ndot:
        cpy #0
        beq l_sw_badname
        sta l_sw_name,y
        inx
        iny
        lda #3
        sta l_sw_k                      ; EXT: 1-3 characters
l_sw_ext:
        lda l_sw_path,x
        beq l_sw_eend
        jsr l_sw_char
        bcs l_sw_badname
        sta l_sw_name,y
        inx
        iny
        dec l_sw_k
        bpl l_sw_ext
        bra l_sw_badname
l_sw_eend:
        lda l_sw_k
        cmp #3
        beq l_sw_badname                ; "NAME." with nothing after
l_sw_nend:
        cpy #0
        beq l_sw_badname
        lda #0
        sta l_sw_name,y
        clc
        rts
l_sw_badname:
        lda #SDW_ERR_NAME
        sec
        rts

; A = a character of an 8.3 name -> upper case; carry set if it isn't allowed
l_sw_char:
        jsr l_sd_upper
        cmp #'A'
        bcc +
        cmp #'Z'+1
        bcc l_sw_cok
+       cmp #'0'
        bcc +
        cmp #'9'+1
        bcc l_sw_cok
+       phx
        ldx #l_sw_chars_n - 1
-       cmp l_sw_chars,x
        beq +
        dex
        bpl -
        plx
        sec
        rts
+       plx
l_sw_cok:
        clc
        rts
l_sw_chars:     .text "!#$%&'()-@^_`{}~"
l_sw_chars_n    = * - l_sw_chars

; l_sw_dircl = the folder's first cluster (0 = the root), through HYPPO; the name
; mustn't be in it. Carry set = no (A = the error).
l_sw_folder:
        lda #0
        sta l_sw_dircl
        sta l_sw_dircl+1
        sta l_sw_dircl+2
        sta l_sw_dircl+3
        lda l_sw_leaf
        beq l_sw_inroot
        lda l_sw_path                   ; ("/NAME": the root too)
        beq l_sw_inroot
        ldx #<l_sw_path
        ldy #>l_sw_path
        jsr sd_find_path
        bcc l_sw_nofolder
        lda SD_DIRENT+SDE_ATTR
        and #SDA_DIR
        beq l_sw_notdir
        ldx #3
-       lda SD_DIRENT+SDE_CLUSTER,x
        sta l_sw_dircl,x
        dex
        bpl -
        jsr sd_chdir
        bcc l_sw_nofolder
        bra l_sw_look
l_sw_inroot:
        jsr sd_root
        bcc l_sw_fio
l_sw_look:
        ldx #<l_sw_name
        ldy #>l_sw_name
        jsr sd_find
        bcc +
        jsr sd_closedir                 ; it's there
        jsr sd_root
        lda #SDW_ERR_EXISTS
        sec
        rts
+       jsr sd_root
        clc
        rts
l_sw_notdir:
        jsr sd_closedir
        jsr sd_root
l_sw_nofolder:
        lda #SDW_ERR_FOLDER
        sec
        rts
l_sw_fio:
        lda #SDW_ERR_IO
        sec
        rts

        .if SDW_RTC
; sdw_date / sdw_time from the RTC, if it reads sensibly
l_sw_clock:
        jsr rtc_read
        bcs l_sw_ck_out
        lda rtc_year                    ; 20yy - 1980 = yy + 20
        clc
        adc #20
        asl
        sta sdw_date+1                  ; year << 9: bits 1-7 of the high byte
        lda rtc_month
        lsr
        lsr
        lsr                             ; month bit 3 -> the high byte's bit 0
        ora sdw_date+1
        sta sdw_date+1
        lda rtc_month
        asl
        asl
        asl
        asl
        asl                             ; month bits 0-2 -> bits 5-7
        ora rtc_day
        sta sdw_date
        lda rtc_hour                    ; hour << 11 | minute << 5 | second >> 1
        asl
        asl
        asl
        sta sdw_time+1
        lda rtc_min
        lsr
        lsr
        lsr
        ora sdw_time+1
        sta sdw_time+1
        lda rtc_min
        asl
        asl
        asl
        asl
        asl
        sta sdw_time
        lda rtc_sec
        lsr
        ora sdw_time
        sta sdw_time
l_sw_ck_out:
        rts
        .endif

;---------------------------------------------------------------------------------------
; the card: sector l_sw_lba <-> the buffer at $FFD6E00 (BUFSEL set by sd_write)
;---------------------------------------------------------------------------------------
l_sw_busy:                              ; carry set if it stays busy (2-3 s: an SDXC card
        lda #0                          ; may take half a second over a write; one pass
        sta l_sw_wait                   ; is ~16 cycles, so $60 x 65536 of them at 40 MHz)
        sta l_sw_wait+1
        lda #$60
        sta l_sw_wait+2
-       lda l_SW_CMD
        and #$03
        beq +
        dec l_sw_wait
        bne -
        dec l_sw_wait+1
        bne -
        dec l_sw_wait+2
        bne -
        sec
        rts
+       clc
        rts

l_sw_setlba:
        ldx #3
-       lda l_sw_lba,x
        sta l_SW_SECTOR,x
        dex
        bpl -
        rts

; read sector l_sw_lba; carry set = failed
l_sw_read:
        jsr l_sw_busy
        bcs l_sw_rfail
        jsr l_sw_setlba
        lda #$02
        sta l_SW_CMD
l_sw_rdone:
        jsr l_sw_busy
        bcs l_sw_rfail
        lda l_SW_CMD
        and #$40                        ; error
        bne l_sw_rfail
        clc
        rts
l_sw_rfail:
        sec
        rts

; write the buffer to sector l_sw_lba (never sector 0); carry set = failed
l_sw_write:
        #l_sw_zero32 l_sw_lba
        beq l_sw_rfail
        jsr l_sw_busy
        bcs l_sw_rfail
        jsr l_sw_setlba
        lda #$57                        ; the write gate, then the write at once
        sta l_SW_CMD
        lda #$03
        sta l_SW_CMD
        bra l_sw_rdone

; ptr1 = the buffer, ptr2 = SDW_COPY
l_sw_ptrs:
        lda #<l_SW_BUF
        sta ptr1
        lda #>l_SW_BUF
        sta ptr1+1
        lda #(l_SW_BUF >> 16) & $ff
        sta ptr1+2
        lda #l_SW_BUF >> 24
        sta ptr1+3
        lda #<SDW_COPY
        sta ptr2
        lda #>SDW_COPY
        sta ptr2+1
        lda #(SDW_COPY >> 16) & $ff
        sta ptr2+2
        lda #SDW_COPY >> 24
        sta ptr2+3
        rts

; write the buffer to l_sw_lba, read it back and compare: carry set = failed
l_sw_write_check:
        jsr l_sw_ptrs                   ; keep a copy
        lda #0
        sta tmp5
        lda #2
        sta tmp5+1
        jsr dma_copy_far
        jsr l_sw_write
        bcs _out
        jsr l_sw_read
        bcs _out
        jsr l_sw_ptrs                   ; and compare
        ldx #2
_page:  ldz #0
-       lda [ptr1],z
        cmp [ptr2],z
        bne _bad
        inz
        bne -
        inc ptr1+1
        inc ptr2+1
        dex
        bne _page
        clc
_out:   ldz #0
        rts
_bad:   ldz #0
        sec
        rts

; ptr0 -> the buffer + A/X (an offset 0-511), Z = 0
l_sw_at:
        sta ptr0
        txa
        clc
        adc #>l_SW_BUF
        sta ptr0+1
        lda #(l_SW_BUF >> 16) & $ff
        sta ptr0+2
        lda #l_SW_BUF >> 24
        sta ptr0+3
        ldz #0
        rts

; l_sw_t = the dword at buffer offset A/X
l_sw_dword:
        jsr l_sw_at
        lda [ptr0],z
        sta l_sw_t
        inz
        lda [ptr0],z
        sta l_sw_t+1
        inz
        lda [ptr0],z
        sta l_sw_t+2
        inz
        lda [ptr0],z
        sta l_sw_t+3
        ldz #0
        rts

; l_sw_lba = l_sw_data + (l_sw_c - 2) << shift: cluster l_sw_c's first sector
l_sw_csect:
        ldq l_sw_c
        sec
        sbq l_sw_two
        stq l_sw_t
        ldx l_sw_shift
        beq +
-       #l_sw_aslm l_sw_t
        dex
        bne -
+       ldq l_sw_t
        clc
        adq l_sw_data
        stq l_sw_lba
        rts
l_sw_two:       .dword 2
l_sw_one:       .dword 1

;---------------------------------------------------------------------------------------
; 1. the partition
;---------------------------------------------------------------------------------------
l_sw_open:
        lda #0
        ldx #3
-       sta l_sw_lba,x
        dex
        bpl -
        jsr l_sw_read                   ; the MBR
        bcs _io
        jsr l_sw_sig
        bne _io
        #l_hyppo l_HY_DEFDRIVE          ; HYPPO's drive n = the n-th FAT32 partition: the
        bcc _io                         ; one its folders (and l_sw_dircl) belong to
        sta l_sw_i
        lda #0                          ; (type $0B or $0C)
        sta l_sw_k
_p:     lda l_sw_k
        asl
        asl
        asl
        asl
        clc
        adc #<(446 + 4)
        ldx #>(446 + 4)
        jsr l_sw_at
        lda [ptr0],z
        cmp #$0b
        beq _fat32
        cmp #$0c
        bne _np
_fat32: lda l_sw_i
        beq _found
        dec l_sw_i
_np:    inc l_sw_k
        lda l_sw_k
        cmp #4
        bne _p
_io:    lda #SDW_ERR_IO
        sec
        rts
_found: ldz #4                          ; its first sector
        ldx #0
-       lda [ptr0],z
        sta l_sw_part,x
        sta l_sw_lba,x
        inz
        inx
        cpx #4
        bne -
        ldz #0
        jsr l_sw_read                   ; its boot sector
        bcs _io
        jsr l_sw_sig
        bne _io
        lda #11                         ; 512 bytes a sector, two FATs
        ldx #0
        jsr l_sw_at
        lda [ptr0],z
        bne _io
        inz
        lda [ptr0],z
        cmp #2
        bne _io
        ldz #5
        lda [ptr0],z
        cmp #2
        bne _io
        ldz #11                         ; FATSz16 (22) = 0: really FAT32
        lda [ptr0],z
        inz
        ora [ptr0],z
        bne _io
        ldz #29                         ; ExtFlags (40) bit 7: the FATs aren't mirrored
        lda [ptr0],z                    ; (one is active, maybe not the first): refused,
        bmi _io                         ; as the free clusters come from FAT 1
        ldz #2                          ; sectors a cluster: a power of two
        lda [ptr0],z
        ldz #0
        cmp #0
        beq _io
        ldx #0
-       lsr a
        bcs +
        inx
        bra -
+       cmp #0                          ; (another bit set: not a power of two)
        bne _io
        stx l_sw_shift
        lda #36                         ; the FAT size
        ldx #0
        jsr l_sw_dword
        ldq l_sw_t
        stq l_sw_fatsz
        #l_sw_zero32 l_sw_fatsz
        bne +
        jmp _iox
+       lda #44                         ; the root's cluster
        ldx #0
        jsr l_sw_dword
        ldq l_sw_t
        stq l_sw_root
        lda #48                         ; FSInfo's sector (16 bits, in the partition)
        ldx #0
        jsr l_sw_dword
        lda #0
        sta l_sw_t+2
        sta l_sw_t+3
        ldq l_sw_t
        clc
        adq l_sw_part
        stq l_sw_fsinfo
        lda #14                         ; the reserved sectors (16 bits)
        ldx #0
        jsr l_sw_dword
        lda #0
        sta l_sw_t+2
        sta l_sw_t+3
        ldq l_sw_part                   ; FAT 1 = partition + reserved
        clc
        adq l_sw_t
        stq l_sw_fat
        clc                             ; data = FAT 1 + two FATs
        adq l_sw_fatsz
        clc
        adq l_sw_fatsz
        stq l_sw_data
        lda #32                         ; clusters = (total - (data - partition)) >> shift
        ldx #0
        jsr l_sw_dword
        ldq l_sw_t
        sec
        sbq l_sw_data
        clc
        adq l_sw_part
        stq l_sw_t
        ldx l_sw_shift
        beq +
-       #l_sw_lsrm l_sw_t
        dex
        bne -
+       ldq l_sw_t                      ; (and the last cluster + 1 = that + 2)
        clc
        adq l_sw_two
        stq l_sw_end
        ldq l_sw_fatsz                  ; a FAT has an entry for every cluster: 128 a
        stq l_sw_v                      ; sector (l_sw_v is free until the chain)
        ldx #7
-       #l_sw_aslm l_sw_v
        dex
        bne -
        ldq l_sw_v
        clc
        adq l_sw_two
        stq l_sw_v
        #l_sw_cmp32 l_sw_v, l_sw_end    ; carry clear: more clusters than entries
        bcc _iox
        #l_sw_cmp32 l_sw_root, l_sw_end ; the root is one of the clusters (2 and up)
        bcs _iox
        lda l_sw_root+3
        ora l_sw_root+2
        ora l_sw_root+1
        bne +
        lda l_sw_root
        cmp #2
        bcc _iox
+       clc
        rts
_iox:   lda #SDW_ERR_IO
        sec
        rts

; Z clear if the buffer doesn't end in $55 $AA
l_sw_sig:
        lda #<510
        ldx #>510
        jsr l_sw_at
        lda [ptr0],z
        cmp #$55
        bne +
        inz
        lda [ptr0],z
        ldz #0
        cmp #$aa
+       rts

;---------------------------------------------------------------------------------------
; FAT entries
;---------------------------------------------------------------------------------------
; l_sw_c -> l_sw_lba = its FAT sector in FAT l_sw_k (0 or 1); ptr0 = its entry in the
; buffer
l_sw_entry_at:
        lda l_sw_c                      ; c >> 7 = the bytes of c << 1, one up
        asl
        lda l_sw_c+1
        rol
        sta l_sw_t
        lda l_sw_c+2
        rol
        sta l_sw_t+1
        lda l_sw_c+3
        rol
        sta l_sw_t+2
        lda #0
        rol
        sta l_sw_t+3
        ldq l_sw_t
        clc
        adq l_sw_fat
        stq l_sw_lba
        lda l_sw_k
        beq +
        ldq l_sw_lba
        clc
        adq l_sw_fatsz
        stq l_sw_lba
+       lda l_sw_c                      ; (c & 127) * 4
        and #$7f
        asl
        asl
        sta l_sw_i
        lda #0
        rol
        tax
        lda l_sw_i
        jmp l_sw_at

; the entry at ptr0 = l_sw_v (its top 4 bits kept)
l_sw_put_entry:
        lda l_sw_v
        sta [ptr0],z
        inz
        lda l_sw_v+1
        sta [ptr0],z
        inz
        lda l_sw_v+2
        sta [ptr0],z
        inz
        lda [ptr0],z
        and #$f0
        ora l_sw_v+3
        sta [ptr0],z
        ldz #0
        rts

;---------------------------------------------------------------------------------------
; 2. a run of l_sw_need free clusters -> l_sw_run
;---------------------------------------------------------------------------------------
l_sw_find_run:
        lda #2
        sta l_sw_c
        lda #0
        sta l_sw_c+1
        sta l_sw_c+2
        sta l_sw_c+3
        sta l_sw_k
        sta l_sw_len
        sta l_sw_len+1
        sta l_sw_len+2
        sta l_sw_len+3
_sect:  jsr l_sw_entry_at               ; a new FAT sector
        jsr l_sw_read
        bcc _scan
        lda #SDW_ERR_IO
        rts
_scan:  #l_sw_cmp32 l_sw_c, l_sw_end    ; past the last cluster: no room
        bcs _full
        jsr l_sw_entry_at               ; (ptr0 only: the sector is in)
        ldz #3
        lda [ptr0],z
        and #$0f
        dez
        ora [ptr0],z
        dez
        ora [ptr0],z
        dez
        ora [ptr0],z
        ldz #0
        cmp #0
        bne _used
        #l_sw_zero32 l_sw_len           ; free: a run starts or goes on
        bne +
        ldq l_sw_c
        stq l_sw_run
+       #l_sw_inc32 l_sw_len
        #l_sw_cmp32 l_sw_len, l_sw_need
        bcs _got
        bra _next
_used:  lda #0
        sta l_sw_len
        sta l_sw_len+1
        sta l_sw_len+2
        sta l_sw_len+3
_next:  #l_sw_inc32 l_sw_c
        lda l_sw_c
        and #$7f
        bne _scan
        bra _sect
_got:   clc
        rts
_full:  lda #SDW_ERR_FULL
        sec
        rts

;---------------------------------------------------------------------------------------
; the whole file: A = the error, carry set = failed
;---------------------------------------------------------------------------------------
l_sw_steps:
        jsr l_sw_open
        bcs _out
        clc                             ; sectors = (size + 511) >> 9
        lda sdw_size
        adc #<511
        lda sdw_size+1
        adc #>511
        sta l_sw_need
        lda sdw_size+2
        adc #0
        sta l_sw_need+1
        lda #0
        adc #0
        sta l_sw_need+2
        lda #0
        sta l_sw_need+3
        #l_sw_lsrm l_sw_need
        lda #1                          ; clusters = (sectors + spc - 1) >> shift
        ldx l_sw_shift
        beq +
-       asl a
        dex
        bne -
+       sec
        sbc #1
        clc
        adc l_sw_need
        sta l_sw_need
        bcc +
        inc l_sw_need+1
        bne +
        inc l_sw_need+2
+       ldx l_sw_shift
        beq +
-       #l_sw_lsrm l_sw_need
        dex
        bne -
+       #l_sw_zero32 l_sw_need
        bne +
        inc l_sw_need                   ; (an empty file still gets a cluster)
+       jsr l_sw_make83                 ; the name mustn't be in the folder
        lda #1
        sta l_sw_scan
        jsr l_sw_put_dir_entry
        ldx #0
        stx l_sw_scan
        bcs _out
        jsr l_sw_find_run
        bcs _out
        jsr l_sw_put_data
        bcs _out
        jsr l_sw_put_chain
        bcs _out
        jsr l_sw_put_dir_entry
        bcs _out
        jmp l_sw_put_fsinfo
_out:   rts

;---------------------------------------------------------------------------------------
; 3. the data: sectors from cluster l_sw_run on
;---------------------------------------------------------------------------------------
l_sw_put_data:
        ldq l_sw_run
        stq l_sw_c
        jsr l_sw_csect
        lda #0
        sta l_sw_pos
        sta l_sw_pos+1
        sta l_sw_pos+2
_sect:  sec                             ; what's left
        lda sdw_size
        sbc l_sw_pos
        sta l_sw_left
        lda sdw_size+1
        sbc l_sw_pos+1
        sta l_sw_left+1
        lda sdw_size+2
        sbc l_sw_pos+2
        sta l_sw_left+2
        ora l_sw_left+1
        ora l_sw_left
        bne +
        clc
        rts
+       lda #0                          ; a sector of zeros, then up to 512 bytes over them
        sta tmp4
        lda #>l_SW_BUF
        sta tmp4+1
        lda #0
        sta tmp5
        lda #2
        sta tmp5+1
        lda #0
        ldx #l_SW_BUF >> 20
        ldy #(l_SW_BUF >> 16) & $0f
        jsr dma_fill
        lda #0
        sta l_sw_n
        lda #2
        sta l_sw_n+1
        lda l_sw_left+2
        bne +
        lda l_sw_left+1
        cmp #2
        bcs +
        lda l_sw_left                   ; (the last, short one)
        sta l_sw_n
        lda l_sw_left+1
        sta l_sw_n+1
+       clc                             ; ptr1 = sdw_src + pos
        lda sdw_src
        adc l_sw_pos
        sta ptr1
        lda sdw_src+1
        adc l_sw_pos+1
        sta ptr1+1
        lda sdw_src+2
        adc l_sw_pos+2
        sta ptr1+2
        lda sdw_src+3
        adc #0
        sta ptr1+3
        lda #<l_SW_BUF
        sta ptr2
        lda #>l_SW_BUF
        sta ptr2+1
        lda #(l_SW_BUF >> 16) & $ff
        sta ptr2+2
        lda #l_SW_BUF >> 24
        sta ptr2+3
        lda l_sw_n
        sta tmp5
        lda l_sw_n+1
        sta tmp5+1
        jsr dma_copy_far
        jsr l_sw_write
        bcs _bad
        clc                             ; pos += n
        lda l_sw_pos
        adc l_sw_n
        sta l_sw_pos
        lda l_sw_pos+1
        adc l_sw_n+1
        sta l_sw_pos+1
        lda l_sw_pos+2
        adc #0
        sta l_sw_pos+2
        #l_sw_inc32 l_sw_lba
        jmp _sect
_bad:   lda #SDW_ERR_IO
        rts

;---------------------------------------------------------------------------------------
; 4. the chain: run -> run+1 -> ... -> the end; in FAT 1, then the same in FAT 2
;---------------------------------------------------------------------------------------
l_sw_put_chain:
        lda #0
        sta l_sw_k
_fat:   ldq l_sw_run
        stq l_sw_c
        ldq l_sw_need
        stq l_sw_left
_sect:  jsr l_sw_entry_at               ; the sector with l_sw_c's entry
        jsr l_sw_read
        bcs _bad
_ent:   lda l_sw_left                   ; the last one: the end of the chain
        cmp #1
        bne _next
        lda l_sw_left+1
        ora l_sw_left+2
        ora l_sw_left+3
        bne _next
        lda #$ff
        sta l_sw_v
        sta l_sw_v+1
        sta l_sw_v+2
        lda #$0f
        sta l_sw_v+3
        bra +
_next:  ldq l_sw_c                      ; otherwise the next cluster
        clc
        adq l_sw_one
        stq l_sw_v
+       jsr l_sw_entry_at               ; (ptr0 for l_sw_c)
        jsr l_sw_put_entry
        ldq l_sw_left
        sec
        sbq l_sw_one
        stq l_sw_left
        #l_sw_zero32 l_sw_left
        beq _write                      ; all done: write this sector
        #l_sw_inc32 l_sw_c
        lda l_sw_c                      ; still in this sector?
        and #$7f
        bne _ent
        jsr l_sw_back                   ; no: write it (l_sw_lba of l_sw_c - 1), on
        bcs _bad
        #l_sw_inc32 l_sw_c
        bra _sect
_write: #l_sw_inc32 l_sw_c
        jsr l_sw_back
        bcs _bad
        inc l_sw_k
        lda l_sw_k
        cmp #2
        bne _fat
        clc
        rts
_bad:   lda #SDW_ERR_IO
        sec
        rts
; write and check the FAT sector holding l_sw_c - 1
l_sw_back:
        ldq l_sw_c
        sec
        sbq l_sw_one
        stq l_sw_c
        jsr l_sw_entry_at
        jmp l_sw_write_check

;---------------------------------------------------------------------------------------
; 5. the folder entry: the first free slot in the folder's clusters. With l_sw_scan = 1
; it only looks: carry set and SDW_ERR_EXISTS if the name is in the folder already
; (read from the card itself, so it doesn't rest on what HYPPO sees)
;---------------------------------------------------------------------------------------
l_sw_scan:      .byte 0
l_sw_n83:       .fill 11                ; the name as in a folder entry: "NAME    EXT"

; l_sw_name -> l_sw_n83
l_sw_make83:
        ldx #10
        lda #' '
-       sta l_sw_n83,x
        dex
        bpl -
        ldx #0
        ldy #0
-       lda l_sw_name,x
        beq l_sw_m83x
        cmp #'.'
        beq +
        sta l_sw_n83,y
        inx
        iny
        bra -
+       inx
        ldy #8
-       lda l_sw_name,x
        beq l_sw_m83x
        sta l_sw_n83,y
        inx
        iny
        bra -
l_sw_m83x:
        rts

l_sw_put_dir_entry:
        ldq l_sw_dircl
        stq l_sw_c
        #l_sw_zero32 l_sw_c
        bne _sub
        ldq l_sw_root
        stq l_sw_c
        bra _clus
_sub:   jsr l_sw_self                   ; (a folder of this partition, or write nothing)
        bcs _bad
_clus:  jsr l_sw_csect                  ; its first sector
        lda #1                          ; sectors in a cluster
        ldx l_sw_shift
        beq +
-       asl a
        dex
        bne -
+       sta l_sw_len
_sect:  jsr l_sw_read
        bcs _bad
        lda #0
        sta l_sw_i                      ; slot 0-15
_slot:  lda l_sw_i
        asl
        asl
        asl
        asl
        asl                             ; * 32: carry = bit 8
        ldx #0
        bcc +
        inx
+       jsr l_sw_at
        lda l_sw_scan
        bne _look
        lda [ptr0],z
        beq _here
        cmp #$e5
        beq _here
_nslot: inc l_sw_i
        lda l_sw_i
        cmp #16
        bne _slot
        #l_sw_inc32 l_sw_lba
        dec l_sw_len
        bne _sect
        lda #0                          ; the cluster is full: the folder's next one
        sta l_sw_k
        jsr l_sw_entry_at
        jsr l_sw_read
        bcs _bad
        jsr l_sw_entry_at
        lda [ptr0],z
        sta l_sw_c
        inz
        lda [ptr0],z
        sta l_sw_c+1
        inz
        lda [ptr0],z
        sta l_sw_c+2
        inz
        lda [ptr0],z
        and #$0f
        sta l_sw_c+3
        ldz #0
        cmp #$0f                        ; the end of the chain: no free slot
        beq _full
        lda l_sw_c+3                    ; (0 or 1: not a chain at all)
        ora l_sw_c+2
        ora l_sw_c+1
        bne _chain
        lda l_sw_c
        cmp #2
        bcc _full
_chain: #l_sw_cmp32 l_sw_c, l_sw_end    ; past the last cluster: a damaged chain, and no
        bcs _bad                        ; writing to wherever it points
        jmp _clus
_full:  lda l_sw_scan                   ; (looking: the end of the folder, not there)
        bne _nf
        lda #SDW_ERR_FULL
        sec
        rts
_bad:   lda #SDW_ERR_IO
        sec
        rts
_look:  lda [ptr0],z                    ; 0: the end of the folder
        beq _nf
        cmp #$e5                        ; deleted
        beq _nslot
        ldz #11                         ; a long name's part
        lda [ptr0],z
        ldz #0
        cmp #$0f
        beq _nslot
        ldx #0                          ; the same 11 bytes?
-       txa
        taz
        lda [ptr0],z
        cmp l_sw_n83,x
        bne +
        inx
        cpx #11
        bne -
        ldz #0
        lda #SDW_ERR_EXISTS
        sec
        rts
+       ldz #0
        jmp _nslot
_nf:    clc
        rts
_here:  ldx #0                          ; 32 bytes: the name, archive, the date, the
-       txa                             ; cluster, the size
        taz
        lda l_sw_n83,x
        sta [ptr0],z
        inx
        cpx #11
        bne -
        ldz #11
        lda #0
-       sta [ptr0],z
        inz
        cpz #32
        bne -
        ldz #11
        lda #$20                        ; archive
        sta [ptr0],z
        lda sdw_time                    ; created and written: the time (+14, +22) and
        ldz #14                         ; the date (+16, +24; accessed +18)
        sta [ptr0],z
        ldz #22
        sta [ptr0],z
        lda sdw_time+1
        ldz #15
        sta [ptr0],z
        ldz #23
        sta [ptr0],z
        lda sdw_date
        ldz #16
        sta [ptr0],z
        ldz #18
        sta [ptr0],z
        ldz #24
        sta [ptr0],z
        lda sdw_date+1
        ldz #17
        sta [ptr0],z
        ldz #19
        sta [ptr0],z
        ldz #25
        sta [ptr0],z
        ldz #20                         ; the first cluster: high word at +20, low at +26
        lda l_sw_run+2
        sta [ptr0],z
        inz
        lda l_sw_run+3
        sta [ptr0],z
        ldz #26
        lda l_sw_run
        sta [ptr0],z
        inz
        lda l_sw_run+1
        sta [ptr0],z
        ldz #28                         ; the size
        lda sdw_size
        sta [ptr0],z
        inz
        lda sdw_size+1
        sta [ptr0],z
        inz
        lda sdw_size+2
        sta [ptr0],z
        ldz #0
        jsr l_sw_write_check
        bcs _bad
        clc
        rts

; carry clear if cluster l_sw_c starts a folder of this partition: its first entry is "."
; pointing at itself
l_sw_self:
        jsr l_sw_csect
        jsr l_sw_read
        bcs _no
        lda #0
        tax
        jsr l_sw_at
        lda [ptr0],z
        cmp #'.'
        bne _no
        inz
        lda [ptr0],z
        cmp #' '
        bne _no
        ldz #11
        lda [ptr0],z
        and #$10
        beq _no
        ldz #26
        lda [ptr0],z
        cmp l_sw_c
        bne _no
        inz
        lda [ptr0],z
        cmp l_sw_c+1
        bne _no
        ldz #20
        lda [ptr0],z
        cmp l_sw_c+2
        bne _no
        inz
        lda [ptr0],z
        cmp l_sw_c+3
        bne _no
        ldz #0
        clc
        rts
_no:    ldz #0
        sec
        rts

;---------------------------------------------------------------------------------------
; 6. FSInfo: the free count becomes "unknown" ($FFFFFFFF), as the spec allows
;---------------------------------------------------------------------------------------
l_sw_put_fsinfo:
        ldq l_sw_fsinfo
        stq l_sw_lba
        jsr l_sw_read
        bcs _skip
        lda #0                          ; its signatures, or leave it alone
        ldx #0
        jsr l_sw_dword
        ldx #3
-       lda l_sw_t,x
        cmp l_sw_fsi1,x
        bne _skip
        dex
        bpl -
        lda #<484
        ldx #>484
        jsr l_sw_dword
        ldx #3
-       lda l_sw_t,x
        cmp l_sw_fsi2,x
        bne _skip
        dex
        bpl -
        lda #<488
        ldx #>488
        jsr l_sw_at
        lda #$ff
        ldz #3
-       sta [ptr0],z
        dez
        bpl -
        ldz #0
        jsr l_sw_write_check
        bcs _bad
_skip:  clc
        rts
_bad:   lda #SDW_ERR_IO
        sec
        rts
l_sw_fsi1:      .dword $41615252
l_sw_fsi2:      .dword $61417272
