;=======================================================================================
; chaindemo.asm - lib/files/chain.asm: start a program from the disk AFTER #TAKEOVER.
; This program starts itself again: SPACE runs it once more from the disk (a KERNAL load
; over the running program, through chain's trampoline), and the new copy finds the run
; count the old one left at CD_MSG. F tries a file that isn't there: chain_run comes back
; with carry set and the program carries on as it was.
;
; Two different programs work the same way (an editor and its game: jumpmaker65's JMAKER
; and JMPLAY): give chain_run the other one's name and leave your message where both
; programs leave memory alone.
;
; To build it, copy it over src/main.asm and run build.bat (keep the original first). It
; runs itself by the disk name build.bat gives it (PROJECT, "mega-project": CD_NAME).
; Test build: set M65DEFS=-D CD_AUTO=1 (it restarts itself until the 3rd run, then tries
; the missing file: cd_done = 2 when chain_run came back; private/tests/chaindemo.txt).
;=======================================================================================
        .cpu "45gs02"

        .include "platform.asm"
        .include "lib/core/zp.asm"

        .weak
CD_AUTO         = 0                     ; 1: restart by itself (tests)
        .endweak
CD_MSG          = $1D80                 ; the message: "CD", the run count (both copies
                                        ; leave it alone: below $2000, clear of the
                                        ; trampolines at $1800 and $1900)

        * = $2001                       ; BASIC stub: BANK 0 : SYS 8210
        .word (+), 2026
        .byte $fe, $02, $30
        .byte ':'
        .byte $9e
        .text "8210"
        .byte 0
+       .word 0

        * = $2012                       ; (chain's default entry, ch_entry)
entry:
        cld
        jsr chain_capture               ; at boot, before #TAKEOVER: the boot $01 / $D030
        lda CD_MSG                      ; started by chain_run? (real RAM is random at
        cmp #'C'                        ; power-on, hence a magic number)
        bne _first
        lda CD_MSG+1
        cmp #'D'
        bne _first
        lda CD_MSG+2
        inc a
        bra _count
_first: lda #1
_count: sta cd_runs
        lda #0                          ; (the next program starting from power-on
        sta CD_MSG                      ; mustn't take the message for its own)
        sta cd_done
        #TAKEOVER
        jsr dma_init
        jsr irq_install
        cli
        lda #40
        jsr text_init
        jsr key_flush
        jsr show

main_loop:
        jsr wait_frame
        .if CD_AUTO
        inc cd_wait
        lda cd_wait
        cmp #50
        bne main_loop
        lda cd_runs
        cmp #3
        bcc again
        lda cd_done                     ; the 3rd run: the missing file, once
        bne main_loop
        lda #1
        sta cd_done
        jsr missing
        bra main_loop
        .else
        jsr key_get
        beq main_loop
        cmp #' '
        beq again
        ora #$20                        ; (either case)
        cmp #'f'
        bne main_loop
        jsr missing
        bra main_loop
        .endif

; start this program again, run count + 1
again:
        lda #'C'
        sta CD_MSG
        lda #'D'
        sta CD_MSG+1
        lda cd_runs
        sta CD_MSG+2
        #PRINT 13, "Loading..."
        lda #8
        sta ch_device
        lda #len(CD_NAME)
        ldx #<s_name
        ldy #>s_name
        jsr chain_run                   ; doesn't come back if the load works
        lda #0
        sta CD_MSG
        #PRINT " failed!", 13
        rts

; a file that isn't on the disk: back with carry set, nothing changed
missing:
        #PRINT 13, "Starting NO-SUCH-FILE... "
        lda #8
        sta ch_device
        lda #s_none_end - s_none
        ldx #<s_none
        ldy #>s_none
        jsr chain_run
        bcc _back
        #PRINT "not found:", 13, "carry set, still running.", 13
        lda #2
        sta cd_done
_back:  rts

show:
        lda #7
        sta text_colour
        #PRINT "lib/files/chain.asm demo", 13, 13
        lda #1
        sta text_colour
        #PRINT "Run number "
        lda cd_runs
        jsr put_dec
        lda cd_runs
        cmp #1
        bne _chained
        #PRINT " (from power-on or RUN)"
        bra _keys
_chained:
        #PRINT " (started by chain_run)"
_keys:  #PRINT 13, 13, "SPACE: start this program again from", 13
        #PRINT "       the disk (the count goes up)", 13
        #PRINT "F:     try a file that isn't there", 13
        rts

        .weak
CD_NAME         = "MEGA-PROJECT"        ; build.bat's PROJECT, upper case (c1541 PETSCII)
        .endweak
s_name:         .text CD_NAME
s_none:         .text "NO-SUCH-FILE"
s_none_end:
cd_runs:        .byte 0
cd_done:        .byte 0                 ; (CD_AUTO) 1 = tried the missing file, 2 = came back
cd_wait:        .byte 0

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/video/text.asm"
        .include "lib/input/keyboard.asm"
        .include "lib/files/chain.asm"

        .dsection bss
