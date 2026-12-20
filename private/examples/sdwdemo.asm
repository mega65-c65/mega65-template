;=======================================================================================
; private/examples/sdwdemo.asm - tests lib/files/sdwrite.asm (writing new files to the
; SD card) and reads them back with lib/files/sdfile.asm:
;   1. SDWTEST.BIN, 70000 bytes of a pattern from attic, in the root
;   2. the same again: must fail with SDW_ERR_EXISTS
;   3. HELLO.TXT (a short string from chip RAM) in the folder SDW_FOLDER
;   4. "TOOLONGNAME.TXT": SDW_ERR_NAME; "NOFOLDER/X.TXT": SDW_ERR_FOLDER; "BAD*.TXT":
;      SDW_ERR_NAME
;   5. both files loaded back through HYPPO (sd_load) and compared
; The files are dated by the real-time clock (SDW_RTC = 1).
; Results at sdw_res (peek it; 10 bytes):
;   +0 write 1 (1 = written, else the error)   +1 write 2 (3 expected: exists)
;   +2 write 3 (1)   +3 too long (4)   +4 no folder (5)   +5 bad character (4)
;   +6 SDWTEST.BIN compare errors (0; $FF = didn't load)  +7 its size from HYPPO right (1)
;   +8 HELLO.TXT compare errors (0; $FF = didn't load)
;   +9 done (1)
;
; WRITES TO THE SD CARD. Run it on an SD image, not your card:
;   mega65-emu --sdimg COPY.img: an image from private/tools/make_sdimg.py (64 MB, a GAMES
;   folder), then python private\tools\fat32img.py COPY.img ls  /  ... check
;   mega65-emu --sd DIR: DIR (with a GAMES folder) plays the card; the files appear in it
;   Both pass every result. Xemu -sdimg (64 MB or more): the raw writes are right, but
;   Xemu's HYPPO doesn't see the image's files, so the folder write and the read-backs
;   fail there (the duplicate is still refused: the writer checks the folder itself).
; -D SDW_FOLDER="..." to use another folder. Build: copy over src/main.asm, build.bat.
;=======================================================================================
        .cpu "45gs02"
        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

        .weak
SDW_FOLDER      = "GAMES"
        .endweak
SDW_RTC         = 1                     ; the files get the real-time clock's date
PAT_ATTIC       = $8300000              ; the pattern written
BACK_ATTIC      = $8400000              ; and read back
PAT_LEN         = 70000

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
        jsr irq_install
        cli
        lda #80
        jsr text_init
        ldx #9
        lda #0
-       sta sdw_res,x
        dex
        bpl -
        #PRINT "SDWRITE TEST", 13
        jsr make_pattern

        ; 1. the pattern, in the root
        lda #<PAT_ATTIC
        sta sdw_src
        lda #>PAT_ATTIC
        sta sdw_src+1
        lda #(PAT_ATTIC >> 16) & $ff
        sta sdw_src+2
        lda #PAT_ATTIC >> 24
        sta sdw_src+3
        lda #<PAT_LEN
        sta sdw_size
        lda #>PAT_LEN
        sta sdw_size+1
        lda #(PAT_LEN >> 16) & $ff
        sta sdw_size+2
        lda #0
        sta sdw_size+3
        ldx #<n_test
        ldy #>n_test
        lda #0
        jsr try
        ; 2. again
        ldx #<n_test
        ldy #>n_test
        lda #1
        jsr try
        ; 3. a short file in a folder, from chip RAM
        lda #<hello
        sta sdw_src
        lda #>hello
        sta sdw_src+1
        lda #0
        sta sdw_src+2
        sta sdw_src+3
        sta sdw_size+1
        sta sdw_size+2
        lda #HELLO_LEN
        sta sdw_size
        ldx #<n_hello
        ldy #>n_hello
        lda #2
        jsr try
        ; 4. three that mustn't be written
        ldx #<n_long
        ldy #>n_long
        lda #3
        jsr try
        ldx #<n_nofold
        ldy #>n_nofold
        lda #4
        jsr try
        ldx #<n_badch
        ldy #>n_badch
        lda #5
        jsr try

        ; 5. read back
        #PRINT 13, "read back SDWTEST.BIN: "
        lda #$ff
        sta sdw_res+6
        lda #<BACK_ATTIC
        sta ptr2
        lda #>BACK_ATTIC
        sta ptr2+1
        lda #(BACK_ATTIC >> 16) & $ff
        sta ptr2+2
        lda #BACK_ATTIC >> 24
        sta ptr2+3
        ldx #<n_test
        ldy #>n_test
        jsr sd_load
        bcc rb1_out
        jsr compare_big
        lda sd_size
        cmp #<PAT_LEN
        bne rb1_out
        lda sd_size+1
        cmp #>PAT_LEN
        bne rb1_out
        lda sd_size+2
        cmp #(PAT_LEN >> 16) & $ff
        bne rb1_out
        lda #1
        sta sdw_res+7
rb1_out:
        lda sdw_res+6
        jsr put_hex
        #PRINT " errors, size "
        lda sdw_res+7
        jsr put_hex
        #PRINT 13, "read back "
        lda #<n_hello
        ldx #>n_hello
        jsr puts
        #PRINT ": "
        lda #$ff
        sta sdw_res+8
        lda #<readbuf
        sta ptr2
        lda #>readbuf
        sta ptr2+1
        lda #0
        sta ptr2+2
        sta ptr2+3
        ldx #<n_hello
        ldy #>n_hello
        jsr sd_load
        bcc rb2_out
        ldx #0
        ldy #0
rb2_l:  lda readbuf,x
        cmp hello,x
        beq rb2_ok
        iny
rb2_ok: inx
        cpx #HELLO_LEN
        bne rb2_l
        sty sdw_res+8
rb2_out:
        lda sdw_res+8
        jsr put_hex
        #PRINT " errors", 13, "done"
        lda #1
        sta sdw_res+9
-       bra -

; X/Y = the path, A = the result slot: sd_write, print the outcome
try:
        sta t_slot
        stx t_name
        sty t_name+1
        lda t_name
        ldx t_name+1
        jsr puts
        #PRINT ": "
        ldx t_name
        ldy t_name+1
        jsr sd_write
        ldx t_slot
        bcc +
        lda #1                          ; written
        sta sdw_res,x
        #PRINT "written", 13
        rts
+       sta sdw_res,x
        pha
        #PRINT "error "
        pla
        jsr put_hex
        lda #13
        jmp putc
t_slot:         .byte 0
t_name:         .word 0

; PAT_LEN bytes at PAT_ATTIC: byte i = (i + i >> 8 * 3) & 255, so every page differs
make_pattern:
        lda #<PAT_ATTIC
        sta ptr0
        lda #>PAT_ATTIC
        sta ptr0+1
        lda #(PAT_ATTIC >> 16) & $ff
        sta ptr0+2
        lda #PAT_ATTIC >> 24
        sta ptr0+3
        lda #0
        sta pg
        sta pg+1
-       ldz #0
-       lda pg                          ; (pg * 3 + z)
        asl
        clc
        adc pg
        stz tmp0
        clc
        adc tmp0
        sta [ptr0],z
        inz
        bne -
        inc ptr0+1
        bne +
        inc ptr0+2
+       inc pg
        bne +
        inc pg+1
+
        lda pg+1                        ; 274 pages (70144 bytes) covers PAT_LEN
        cmp #>274
        bne --
        lda pg
        cmp #<274
        bne --
        ldz #0
        rts
pg:             .word 0

; compare PAT_LEN bytes at PAT_ATTIC and BACK_ATTIC -> sdw_res+6 (errors, at most 255)
compare_big:
        lda #0
        sta sdw_res+6
        ldx #3
-       lda pat_p,x
        sta ptr0,x
        lda back_p,x
        sta ptr1,x
        dex
        bpl -
        lda #<PAT_LEN
        sta cnt
        lda #>PAT_LEN
        sta cnt+1
        lda #(PAT_LEN >> 16) & $ff
        sta cnt+2
        ldz #0
cb_l:   lda [ptr0],z
        cmp [ptr1],z
        beq cb_same
        lda sdw_res+6
        cmp #$ff
        beq cb_same
        inc sdw_res+6
cb_same:
        inz
        bne cb_count
        inc ptr0+1                      ; a new page in both
        bne cb_p1
        inc ptr0+2
cb_p1:  inc ptr1+1
        bne cb_count
        inc ptr1+2
cb_count:
        lda cnt                         ; one fewer
        bne cb_d0
        lda cnt+1
        bne cb_d1
        dec cnt+2
cb_d1:  dec cnt+1
cb_d0:  dec cnt
        lda cnt
        ora cnt+1
        ora cnt+2
        bne cb_l
        rts
pat_p:          .dword PAT_ATTIC
back_p:         .dword BACK_ATTIC
cnt:            .fill 3

n_test:         .null "SDWTEST.BIN"
n_hello:        .null SDW_FOLDER, "/hello.txt"
n_long:         .null "TOOLONGNAME.TXT"
n_nofold:       .null "NOFOLDER/X.TXT"
n_badch:        .null "BAD*.TXT"
hello:          .text "Hello from lib/files/sdwrite.asm!", 13, 10
HELLO_LEN       = * - hello
sdw_res:        .fill 10
readbuf:        .fill 64

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/video/text.asm"
        .include "lib/files/sdfile.asm"
        .include "lib/core/rtc.asm"
        .include "lib/files/sdwrite.asm"
