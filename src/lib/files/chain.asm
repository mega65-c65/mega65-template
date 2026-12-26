;=======================================================================================
; lib/files/chain.asm - start another program from the disk AFTER #TAKEOVER: an editor
; starting its game to test it, a menu starting one of several games, a game going back to
; its editor. A small trampoline copied below $2000 (CH_LOW) puts back the boot state (the
; MAP, $01, $D030, the KERNAL's interrupt), KERNAL-loads the program over the one running and
; jumps to its entry, as RUN would. The program starts in the state it would have after
; RUN (so it can KERNAL-load its own files at boot, then take over as usual).
;
;   chain_capture  call ONCE at boot, before #TAKEOVER: records the boot $01 / $D030
;   chain_run      A = name length, X/Y = name (bank 0); ch_device = the drive, ch_load
;                  (default $2001) where the program goes, ch_entry (default $2012, after
;                  the template's BASIC stub) where it starts. Doesn't come back if the
;                  load works; carry set if it failed (the running program is then still
;                  there and in its own state again, but silence the sound first anyway).
;
; To tell the next program something, leave it in memory both leave alone (jumpmaker65
; uses 16 bytes at $1D80: a magic number, a mode, a drive). Interrupts are off and the
; screen keeps showing what it showed while the load runs (sprites go off). Needs nothing else; base page
; $90-$FF and $0200-$03FF are the KERNAL's again from here on.
;=======================================================================================

        .weak
CH_LOW          = $1900                 ; below $2000; not $1800 (lib/files/kfile.asm's)
        .endweak

ch_device:      .byte 8
ch_load:        .word $2001
ch_entry:       .word $2012

chain_capture:
        lda $01
        sta l_ch_boot01
        lda $d030
        sta l_ch_bootd030
        rts

chain_run:
        stx txt_ptr
        sty txt_ptr+1
        sta tmp1
        ldx #0                          ; the trampoline down (count up: over 128 bytes)
-       lda l_ch_src,x
        sta CH_LOW,x
        inx
        cpx #l_ch_size
        bne -
        ldy #0                          ; the name into it
-       cpy tmp1
        beq +
        lda (txt_ptr),y
        sta l_ch_t_name,y
        iny
        cpy #16
        bne -
+       sty l_ch_t_len
        lda ch_device
        sta l_ch_t_dev
        lda ch_load
        sta l_ch_t_load
        lda ch_load+1
        sta l_ch_t_load+1
        lda ch_entry
        sta l_ch_t_entry
        lda ch_entry+1
        sta l_ch_t_entry+1
        lda l_ch_boot01
        sta l_ch_t_b01
        lda l_ch_bootd030
        sta l_ch_t_bd030
        jsr CH_LOW
        lda #$ff                        ; (back: it failed) the CIA data directions again
        sta CIA1_DDRA
        lda #0
        sta CIA1_DDRB
        sec
        rts

l_ch_boot01:    .byte $27
l_ch_bootd030:  .byte $64

l_ch_src:
        .logical CH_LOW
        php
        sei
        lda $01
        sta l_ch_t_g01
        lda $d030
        sta l_ch_t_gd030
        lda VIC_IRQ_MASK
        sta l_ch_t_girq
        lda #0
        sta VIC_IRQ_MASK                ; no frame IRQ: the KERNAL's own from here
        sta $d015                       ; no sprites (a mouse pointer would stay up)
        lda #$ff
        sta VIC_IRQ_STATUS
        lda #$00                        ; the boot MAP: ROM at $2000-$BFFF and $E000-$FFFF
        ldx #$e3
        ldy #$00
        ldz #$b3
        map
        eom
        lda l_ch_t_b01
        sta $01
        lda l_ch_t_bd030
        sta $d030
        cli
        lda #0                          ; no "SEARCHING" / "LOADING" messages
        jsr KERNAL_SETMSG
        lda #0
        ldx #0
        jsr KERNAL_SETBNK
        lda #0
        ldx l_ch_t_dev
        ldy #0                          ; (secondary 0: to X/Y, the header skipped)
        jsr KERNAL_SETLFS
        lda l_ch_t_len
        ldx #<l_ch_t_name
        ldy #>l_ch_t_name
        jsr KERNAL_SETNAM
        lda #0
        ldx l_ch_t_load
        ldy l_ch_t_load+1
        jsr KERNAL_LOAD
        bcs l_ch_t_fail
        ldx #$ff                        ; loaded: start it as RUN would
        txs
        jmp (l_ch_t_entry)
l_ch_t_fail:                            ; not loaded: the program's own state again
        sei
        lda l_ch_t_gd030
        sta $d030
        lda l_ch_t_g01
        sta $01
        lda #0
        tax
        tay
        taz
        map
        eom
        lda #$ff
        sta VIC_IRQ_STATUS
        lda l_ch_t_girq
        sta VIC_IRQ_MASK
        plp
        rts
l_ch_t_dev:     .byte 8
l_ch_t_load:    .word 0
l_ch_t_entry:   .word 0
l_ch_t_b01:     .byte 0
l_ch_t_bd030:   .byte 0
l_ch_t_g01:     .byte 0
l_ch_t_gd030:   .byte 0
l_ch_t_girq:    .byte 0
l_ch_t_len:     .byte 0
l_ch_t_name:    .fill 16
        .endlogical
l_ch_size = * - l_ch_src
        .cerror l_ch_size > 255, "chain trampoline too big for the copy loop"
        .cerror CH_LOW + l_ch_size > $2000, "chain trampoline must stay below $2000"
