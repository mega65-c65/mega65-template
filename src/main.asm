;=======================================================================================
; MEGA65 project skeleton (from the MEGA65 project template)
;
; Include only the library modules the project needs (src/lib/, each documents its
; routines at the top):
;   system   #TAKEOVER, frame IRQ + hook, wait_frame, rom_unprotect   (always)
;   dma      DMA jobs, fill, 28-bit dma_copy_far                      (most others need it)
;   loader   KERNAL load_file / load_to_attic, HYPPO mount_d81         (before #TAKEOVER)
;   unpack   load packed files (tools/pack.py) into attic              (before #TAKEOVER)
;   manifest load every file in gen/manifest.asm (tools/build_assets.py) (before #TAKEOVER)
;   overlay  code overlays swapped from attic, #FAR calls (src/lib/README.md "Overlays")
;   kfile    save / load files after #TAKEOVER (kfile_capture at boot)
;   input    joysticks + keyboard as a joystick
;   keyboard typed keys from the hardware queue
;   mouse    1351 mouse
;   video_fcm  Full Colour Mode double-buffered framebuffers, palette, pictures
;   fcm640   640x200 or 640x400, 256 or 16 colours, two framebuffers
;   blit     DMA sprite blitter into the framebuffer
;   vblit    the same for sprites of any size
;   draw     lines, rectangles, circles into the framebuffer
;   palette  palette colours and fades
;   c64gfx   C64 sprite / charset / Koala -> Full Colour
;   hwsprite VIC-IV hardware sprites
;   rrb      RRB software sprites drawn by the VIC-IV over a character screen
;   tilemap  scrolling character map in attic under RRB objects       (platform games)
;   tilecoll tile collision: solid, one-way, slopes, swept floor probe
;   actors   actor pool: physics, patrol, overlap, stomp
;   plat     player controller: variable jump, coyote time, jump buffer
;   text     40 / 80 column text console
;   audio    audio DMA + mixer, samples, streaming from attic
;   sid      SID sound effects and a music sequencer
;   rtc      real-time clock
;   math     hardware multiply / divide, random numbers
;   fixed    16.16 fixed point on the Q register (+ lib/core/fixed_zp.asm in zp.asm)
;=======================================================================================
        .cpu "45gs02"

        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

        * = $2001                       ; BASIC stub: BANK 0 : SYS 8210
        .word (+), 2026
        .byte $fe, $02, $30
        .byte ':'
        .byte $9e
        .text "8210"
        .byte 0
+       .word 0

        * = $2012
entry:
        cld
        ; disk loading goes here, while the KERNAL still works (lib/files/loader.asm), e.g.
        ;   lda #<$0000 / sta ld_attic ... / lda #len / ldx #<name / ldy #>name
        ;   jsr load_to_attic / bcs error

        #TAKEOVER
        jsr irq_install
        cli

main_loop:
        jsr wait_frame
        jsr read_input
        lda joy_new
        and #JOY_FIRE                   ; fire: next border colour
        beq main_loop
        inc BORDERCOL
        bra main_loop

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/input/input.asm"

        ; the modules' buffers (for one, the TUI's ".section bss"): in the program file, zero-filled
        .dsection bss

        .cerror * > $cfff, "program overflows into I/O space at $D000"
