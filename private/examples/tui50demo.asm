;=======================================================================================
; private/examples/tui50demo.asm - the DOS-style TUI (lib/tui) on an 80x50 screen
; (640x400: H640 + V400). A menu bar, a desktop with every row numbered down the left
; edge, a window, text in the bottom rows and a status line showing the cell under the
; mouse. The menus open a dialog (text field, check box, radio buttons, a list), a
; message box and the help viewer.
;
; Controls: ALT (tapped) or a click on row 0 opens the menus; MEGA+F/D/H the menu with
; that hotkey. ESC closes menus and dialogs.
;
; To build it: copy this file over src/main.asm and run build.bat, or assemble it alone:
;   .\64tass.exe -C -I src --cbm-prg private\examples\tui50demo.asm -l t.lbl -o T50
; then a D81 whose first file is autoboot.c65 (python tools\autoboot.py T50 autoboot.c65).
; -D TUI50D_ROWS=25 builds the same demo at 80x25 (the library's default layout).
;
; Test hooks: t5d_cmd = 1 drops the File menu, 2 the dialog, 3 a message box, 4 help,
; 5 drops the Dialogs menu (the main loop takes it and sets it back to 0). Poke mouse_y
; (a word, 0-399 at 50 rows) and the status line shows the row: 392 = row 49.
;=======================================================================================
        .cpu "45gs02"

        .weak
TUI50D_ROWS     = 50
        .endweak
TUI_ROWS        = TUI50D_ROWS           ; 50: the 80x50 TUI (V400)
MOUSE_MAX_Y     = TUI_ROWS * 8 - 1      ; 399: a mouse count per 400-line row

        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "lib/tui/tui_zp.asm"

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
        ldx #$02                        ; real hardware doesn't clear RAM
        lda #0
-       sta $00,x
        inx
        cpx #TUI_ZP_END
        bne -
        lda #<bss_start                 ; the modules' buffers aren't in the file: clear them
        sta ptr0
        lda #>bss_start
        sta ptr0+1
        ldy #0
-       lda #0
        sta (ptr0),y
        inw ptr0
        lda ptr0+1
        cmp #>bss_end
        bne -
        lda ptr0
        cmp #<bss_end
        bne -
        jsr irq_install
        cli
        jsr dma_init
        jsr tui_init
        jsr tui_event_init
        lda #<menus
        ldx #>menus
        jsr tui_menu_init
        lda #<help_topics
        sta help_tbl
        lda #>help_topics
        sta help_tbl+1
        jsr draw_desktop
        lda #1
        sta t5d_ready

main_loop:
        lda t5d_cmd
        beq +
        ldx #0
        stx t5d_cmd
        jsr do_test_cmd
+       jsr tui_poll_event
        cmp #EV_KEY
        bne +
        jsr on_key
        bra main_status
+       cmp #EV_DOWN
        bne main_status
        lda tui_mrow
        bne main_status
        lda tui_mcol
        jsr tui_menu_hit
        bcs main_status
        ldy #2
        jsr tui_menu_run
        jsr do_command
main_status:
        lda tui_mrow
        cmp last_row
        bne +
        lda tui_mcol
        cmp last_col
        beq main_loop
+       jsr draw_status
        bra main_loop

on_key:
        lda tui_ev_key
        cmp #TK_ALT
        bne +
        lda #0
        ldy #0
        jsr tui_menu_run
        jmp do_command
+       lda tui_ev_mods
        and #KM_MEGA
        beq +
        jsr tui_menu_key
        bcs +
        ldy #1
        jsr tui_menu_run
        jmp do_command
+       rts

do_test_cmd:
        cmp #1
        bne +
        lda #0
        ldy #1
        jsr tui_menu_run
        jmp do_command
+       cmp #5
        bne +
        lda #1
        ldy #1
        jsr tui_menu_run
        jmp do_command
+       cmp #2
        bne +
        lda #CMD_DIALOG
        jmp do_command
+       cmp #3
        bne +
        lda #CMD_MSG
        jmp do_command
+       cmp #4
        bne +
        lda #CMD_HELP
        jmp do_command
+       rts

CMD_DIALOG      = 1
CMD_MSG         = 2
CMD_HELP        = 3
CMD_ABOUT       = 4
CMD_FILL        = 5

; A = command id (0 = nothing)
do_command:
        cmp #CMD_DIALOG
        bne +
        lda #<demo_dlg
        ldx #>demo_dlg
        jsr tui_dialog
        rts
+       cmp #CMD_MSG
        bne +
        lda #<msg_text
        ldx #>msg_text
        ldy #MB_YESNOCANCEL
        jmp tui_msgbox
+       cmp #CMD_ABOUT
        bne +
        lda #<about_text
        ldx #>about_text
        ldy #MB_OK
        jmp tui_msgbox
+       cmp #CMD_HELP
        bne +
        lda help_tbl
        ldx help_tbl+1
        ldy #0
        jmp tui_help
+       cmp #CMD_FILL
        bne +
        inc fill_attr
        jmp draw_desktop
+       rts

; the whole screen: menu bar, numbered rows, a window, bottom text, status line
draw_desktop:
        lda fill_attr
        and #$07
        asl
        asl
        asl
        asl
        ora #TUI_LGREY_FG
        jsr tui_setattr
        lda #1
        sta tui_r
        lda #0
        sta tui_c
        lda #TUI_ROWS - 2
        sta tui_h
        lda #TUI_COLS
        sta tui_w
        lda #TG_SHADE
        jsr tui_rect
        ; row numbers down the left edge
        lda #$70
        jsr tui_setattr
        lda #1
        sta row_i
-       ldx row_i
        ldy #0
        jsr tui_goto
        lda row_i
        jsr dec2
        inc row_i
        lda row_i
        cmp #TUI_ROWS - 1
        bne -
        ; a window
        lda #$1F
        jsr tui_setattr
        lda #WIN_TOP
        sta tui_r
        lda #10
        sta tui_c
        lda #WIN_H
        sta tui_h
        lda #60
        sta tui_w
        lda #<win_title
        ldx #>win_title
        jsr tui_box
        jsr tui_shadow
        lda #$1F
        jsr tui_setattr
        ldx #0
-       phx
        txa
        clc
        adc #WIN_TOP + 2
        tax
        ldy #13
        jsr tui_goto
        plx
        phx
        lda win_lines_lo,x
        pha
        lda win_lines_hi,x
        tax
        pla
        jsr tui_puts
        plx
        inx
        cpx #WIN_NLINES
        bne -
        ; text in the bottom rows
        lda #$4E
        jsr tui_setattr
        ldx #TUI_ROWS - 3
        ldy #4
        jsr tui_goto
        lda #<bottom1
        ldx #>bottom1
        jsr tui_puts
        lda #$2F
        jsr tui_setattr
        ldx #TUI_ROWS - 2
        ldy #4
        jsr tui_goto
        lda #<bottom2
        ldx #>bottom2
        jsr tui_puts
        jsr tui_menu_draw
        lda #$ff
        sta last_row
        ; fall through
draw_status:
        lda tui_mrow
        sta last_row
        lda tui_mcol
        sta last_col
        lda #$30
        jsr tui_setattr
        ldx #TUI_ROWS - 1
        ldy #0
        jsr tui_goto
        lda #32
        ldx #TUI_COLS
        jsr tui_rep
        ldx #TUI_ROWS - 1
        ldy #1
        jsr tui_goto
        lda #<status1
        ldx #>status1
        jsr tui_puts
        lda last_row
        jsr dec2
        lda #<status2
        ldx #>status2
        jsr tui_puts
        lda last_col
        jsr dec2
        lda #<status3
        ldx #>status3
        jsr tui_puts
        lda mouse_y
        ldx mouse_y+1
        jsr tui_dec16
        lda #32
        jsr tui_putc
        jsr tui_putc
        ldx #TUI_ROWS - 1
        ldy #TUI_COLS - 1
        jsr tui_goto
        lda #<status_r
        ldx #>status_r
        jmp tui_rtext

; A = 0-99: two digits
dec2:
        ldx #'0'
-       cmp #10
        bcc +
        sbc #10
        inx
        bra -
+       pha
        txa
        jsr tui_putc
        pla
        ora #'0'
        jmp tui_putc

; the dialog's list: A/X = item -> A/X = string
list_item:
        ldy #0
-       cmp #10
        bcc +
        sbc #10
        iny
        bra -
+       ora #'0'
        sta list_buf + 6
        tya
        ora #'0'
        sta list_buf + 5
        lda #<list_buf
        ldx #>list_buf
        rts

TUI_LGREY_FG    = TUI_DGREY
WIN_TOP         = TUI_ROWS == 50 ? 8 : 4
WIN_NLINES      = 6
WIN_H           = WIN_NLINES + 4 + (TUI_ROWS == 50 ? 10 : 0)
DLG_XH          = TUI_ROWS == 50 ? 14 : 0       ; the dialog's list is taller at 50 rows

menus:
        .word m_file_t
        .byte 2
        .word m_file
        .byte 1
        .word m_dlg_t
        .byte 9
        .word m_dlg
        .byte 8
        .word m_help_t
        .byte 19
        .word m_help
        .byte 18
        .word 0
m_file_t:       .null "&File"
m_dlg_t:        .null "&Dialogs"
m_help_t:       .null "&Help"
m_file:
        .word mi_colour, 0, 0
        .byte CMD_FILL
        .word 1, 0, 0
        .byte 0
        .word mi_about, 0, 0
        .byte CMD_ABOUT
        .word 0
m_dlg:
        .word mi_dialog, 0, 0
        .byte CMD_DIALOG
        .word mi_msg, 0, 0
        .byte CMD_MSG
        .word 0
m_help:
        .word mi_help, mi_f1, 0
        .byte CMD_HELP
        .word 0
mi_colour:      .null "&Change colour"
mi_about:       .null "&About..."
mi_dialog:      .null "&Dialog..."
mi_msg:         .null "&Message box..."
mi_help:        .null "&Contents"
mi_f1:          .null "F1"

demo_dlg:
        #DLG 18 + DLG_XH, 52, dlg_title, 0
        #DLG_LABEL 2, 2, dl_name
        #DLG_TEXT 2, 10, 30, name_buf, 28
        #DLG_CHECK 4, 2, dl_check, opt_check
        #DLG_RADIO 6, 2, dl_r1, opt_radio, 0
        #DLG_RADIO 7, 2, dl_r2, opt_radio, 1
        #DLG_RADIO 8, 2, dl_r3, opt_radio, 2
        #DLG_LIST 4, 24, 20, 8 + DLG_XH, list_item, list_state
        #DLG_HLINE 14 + DLG_XH
        #DLG_BUTTON 15 + DLG_XH, DLG_AUTO, dl_ok, ID_OK, 1
        #DLG_BUTTON 15 + DLG_XH, DLG_AUTO, dl_cancel, 0
        #DLG_END
dlg_title:      .null "A dialog"
dl_name:        .null "Name:"
dl_check:       .null "A check box"
dl_r1:          .null "First"
dl_r2:          .null "Second"
dl_r3:          .null "Third"
dl_ok:          .null "OK"
dl_cancel:      .null "Cancel"
list_state:     .word 40, 0, 0          ; count, top, selected
list_buf:       .null "Item 00"
name_buf:       .null "80 x 50"
                .fill 24
opt_check:      .byte 1
opt_radio:      .byte 1

msg_text:       .null "A message box, centred on the 50-row screen."
about_text:     .null "tui50demo: lib/tui at 80 x 50 (640 x 400)."
win_title:      .null "A window"
        .if TUI_ROWS == 50
win_l1:         .null "lib/tui with TUI_ROWS = 50: H640 + V400, 80 x 50 cells."
win_l2:         .null "Each cell is 8 x 8 pixels, half as tall as at 25 rows."
        .else
win_l1:         .null "lib/tui with TUI_ROWS = 25 (the default): 80 x 25 cells."
win_l2:         .null "Build without -D TUI50D_ROWS=25 for the 80 x 50 screen."
        .endif
win_l3:         .null "Menus, dialogs and help use the whole height."
win_l4:         .null "Open the menus with ALT or a click on the top row."
win_l5:         .null "The status line shows the cell under the mouse."
win_l6:         .null "The left column numbers every row."
win_lines_lo:   .byte <win_l1, <win_l2, <win_l3, <win_l4, <win_l5, <win_l6
win_lines_hi:   .byte >win_l1, >win_l2, >win_l3, >win_l4, >win_l5, >win_l6
bottom1:        .null " Text on the third row from the bottom "
bottom2:        .null " Text on the second row from the bottom "
status1:        .null "Mouse: row "
status2:        .null "  col "
status3:        .null "  y "
        .if TUI_ROWS == 50
status_r:       .null "80 x 50 "
        .else
status_r:       .null "80 x 25 "
        .endif

help_topics:
        .word h_t0, h_x0
        .word h_t1, h_x1
h_t0:   .null "Contents"
h_t1:   .null "Rows"
h_x0:   .text "The help viewer on the 80x50 screen. Its panel is TUI_HELP_ROWS tall:", 13
        .text "44 rows at 50 rows, 19 at 25.", 13, 13
        #HLINK 1, "How rows work"
        .text 13, 13
        .for l_i = 1, l_i <= 60, l_i += 1
        .text format("Line %2d of the contents topic.", l_i), 13
        .next
        .byte 0
h_x1:   .text "TUI_ROWS = 50 before the includes, and MOUSE_MAX_Y = 399.", 13
        .text "The mouse row is mouse_y / 8.", 13, 13
        #HLINK HLINK_BACK, "Back"
        .byte 13, 0

help_tbl:       .word 0
fill_attr:      .byte 1
row_i:          .byte 0
last_row:       .byte $ff
last_col:       .byte $ff
t5d_cmd:        .byte 0
t5d_ready:      .byte 0

        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/input/mouse.asm"
        .include "lib/video/hwsprite.asm"
        .include "lib/tui/tui_screen.asm"
        .include "lib/tui/tui_event.asm"
        .include "lib/tui/tui_menu.asm"
        .include "lib/tui/tui_dialog.asm"
        .include "lib/tui/tui_help.asm"
        .include "lib/tui/tui_font.asm"

bss_start:
        .dsection bss
bss_end:
        .cerror * > $C800, "program too long"
