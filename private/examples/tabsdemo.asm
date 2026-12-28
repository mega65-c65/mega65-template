;=======================================================================================
; tabsdemo.asm - lib/gui's tab strips (GK_TABS, src/lib/gui/tabs.asm). The upper window has a
; strip whose tabs all fit, with the page's frame and a button right of the tabs that greys
; them; each tab shows a page of its own. The lower one is too narrow for its eight tabs:
; arrow buttons at the right scroll them. Its Next button picks the next tab from the
; program (gui_set_value): it scrolls into view.
;
; To build it, copy it over src/main.asm and run build.bat (keep the original first).
; 640x200 in 256 colours by default; M65DEFS=-D GD_ROWS=50 for 640x400, -D GD_NCM=1 for 16
; colours, -D TD_SKIN=1 (or 2) for the GUI's other skins. Test: private/tests/tabsdemo.txt.
;=======================================================================================
        .cpu "45gs02"

        .include "platform.asm"
        .include "lib/core/zp.asm"
        .virtual LIB_ZP_END             ; (src/zp.asm's job in a project: lib/video/fcm640's own)
f640_ptr:       .dword ?
f640_pal_r:     .word ?
f640_pal_g:     .word ?
f640_pal_b:     .word ?
zp_end:
        .endv

        .weak
GD_ROWS         = 25                    ; 50: 640x400
GD_NCM          = 0                     ; 1: 16 colours
        .endweak
F640_ROWS       = GD_ROWS
F640_NCM        = GD_NCM
        .if GD_ROWS == 25 && !GD_NCM
F640_BUF0       = $20000                ; the framebuffer: the ROM area (rom_unprotect)
F640_BUF1       = $40000
        .endif                          ; (otherwise lib/video/fcm640's defaults)
MOUSE_MAX_X     = 639
MOUSE_MAX_Y     = GD_ROWS * 8 - 1
GD_EXTRA        = GD_ROWS == 50 ? 80 : 0        ; 640x400: the window this much taller
GUI_SHAPES_OUT  = 1                     ; the pointer's sprites just after entry (below)

GUI_TABS        = 1
        .weak
TD_SKIN         = 0
        .endweak

DW              = 1                     ; the windows
DW2             = 2
G_TABS          = 1                     ; gadgets
G_GREY          = 2
G_LINE          = 3                     ; 3, 4: the page
G_CHK           = 5
G_NEXT          = 6
G_WHICH         = 7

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
        jmp boot
        .include "lib/gui/shapes.asm"   ; (64-byte aligned: here their padding never moves)
boot:
        cld
        #TAKEOVER
        jsr dma_init
        jsr irq_install
        .if F640_BUF0 < $40000
        jsr rom_unprotect               ; (the framebuffer is in the ROM area)
        .endif
        lda #GC_BLACK
        sta f640_fill
        lda #0
        jsr f640_clear
        jsr f640_init
        cli
        jsr gui_init                    ; (after f640_init)
        lda #TD_SKIN
        jsr gui_set_skin
        jsr open_top
        jsr open_low
        jsr gui_redraw
        lda #1
        sta td_ready

main_loop:
        jsr wait_frame
        jsr gui_update                  ; carry set: an event in ge_*
        bcc main_loop
        jsr on_event
        bra main_loop

;---------------------------------------------------------------------------------------
; the upper window, on page td_page: opened again with that page's gadgets
open_top:
        #GUI_WIN DW, 60, 14, 520, 90, GWF_MOVABLE, s_title
        #GUI_GAD DW, G_TABS, GK_TABS, 6, 4, 500, 64, 0, 0, s_tabs
        lda td_page
        sta gp_x
        lda #0
        sta gp_x+1
        lda #DW
        ldx #G_TABS
        jsr gui_set_value
        lda td_grey
        sta gp_flags
        lda #DW
        ldx #G_TABS
        jsr gui_set_flags
        #GUI_GAD DW, G_GREY, GK_BUTTON, 436, 3, 70, 12, 0, 0, s_grey
        ldx td_page
        lda l_page_lo,x
        sta l_text
        lda l_page_hi,x
        sta l_text+1
        #GUI_GAD DW, G_LINE, GK_LABEL, 18, 24, 470, 10, 0, 0, s_none
        lda l_text
        sta gp_text
        lda l_text+1
        sta gp_text+1
        jsr gui_set_text
        lda td_page
        bne +
        #GUI_GAD DW, G_CHK, GK_CHECK, 18, 42, 200, 10, 0, 0, s_chk
+       lda #DW
        jmp gui_win_show

open_low:
        #GUI_WIN DW2, 60, 112, 300, 74, GWF_MOVABLE, s_title2
        #GUI_GAD DW2, G_TABS, GK_TABS, 6, 4, 280, 13, 0, 0, s_many
        #GUI_GAD DW2, G_NEXT, GK_BUTTON, 6, 30, 60, 16, 0, 0, s_next
        #GUI_GAD DW2, G_WHICH, GK_LABEL, 80, 33, 200, 10, 0, 0, s_which
        lda #DW2
        jmp gui_win_show

;---------------------------------------------------------------------------------------
on_event:
        lda ge_type
        cmp #GE_SELECT
        bne _click
        lda ge_gid
        cmp #G_TABS
        bne _out
        inc td_nsel
        lda ge_win
        cmp #DW
        bne +
        lda ge_val                      ; the page changes
        sta td_page
        jmp open_top
+       lda ge_val
        sta td_low
        jmp l_say
_click: cmp #GE_CLICK
        bne _out
        lda ge_gid
        cmp #G_GREY
        bne +
        lda td_grey
        eor #GGF_DISABLED
        sta td_grey
        jmp open_top
+       cmp #G_NEXT
        bne _out
        lda td_low
        inc a
        and #7
        sta td_low
        sta gp_x
        lda #0
        sta gp_x+1
        lda #DW2
        ldx #G_TABS
        jsr gui_set_value
        jmp l_say
_out:   rts

l_say:  lda td_low                      ; "Tab n"
        clc
        adc #'1'
        sta s_which+4
        lda #DW2
        sta gp_win
        lda #G_WHICH
        sta gp_gid
        lda #<s_which
        sta gp_text
        lda #>s_which
        sta gp_text+1
        jmp gui_set_text

td_ready:       .byte 0
td_page:        .byte 0
td_low:         .byte 0
td_grey:        .byte 0
td_nsel:        .byte 0                 ; GE_SELECT events from tabs (the test counts them)
l_text:         .word 0
s_title:        .null "Tabs that fit"
s_title2:       .null "Tabs that scroll"
s_tabs:         .null "General|Colours|Sound|Keys|About"
s_many:         .null "One|Second|Third|Fourth|Fifth|Six|Seventh|Last"
s_grey:         .null "Grey"
s_next:         .null "Next"
s_which:        .null "Tab 1"
s_none:         .null " "
s_chk:          .null "A gadget on the page"
s_p0:           .null "The first page: click the tabs."
s_p1:           .null "Colours: the tab in front joins its page."
s_p2:           .null "Sound: the program opens the window again with each page."
s_p3:           .null "Keys: Grey greys every tab but this one."
s_p4:           .null "About: lib/gui/tabs.asm, GK_TABS."
l_page_lo:      .byte <s_p0, <s_p1, <s_p2, <s_p3, <s_p4
l_page_hi:      .byte >s_p0, >s_p1, >s_p2, >s_p3, >s_p4

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/video/fcm640.asm"
        .include "lib/draw/draw640.asm"
        .include "lib/draw/font8.asm"
        .include "lib/input/keyboard.asm"
        .include "lib/input/mouse.asm"
        .include "lib/video/hwsprite.asm"
        .include "lib/gui/gui.asm"
        .include "lib/gui/grid.asm"

        .section bss
l_buf:          .fill 32
        .send

        ; the modules' buffers (lib/gui's text, menus, titles): in the program file, zero-filled
        .dsection bss

        .cerror * > $cfff, "program overflows into I/O space at $D000"
