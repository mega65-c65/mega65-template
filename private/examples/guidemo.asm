;=======================================================================================
; guidemo.asm - lib/gui (src/lib/gui/README.md): a window with a label, a text box, a
; button, a text view and a list. Type a name and press Hello (or RETURN): the text view
; greets you. A list row clicked says which. The close box closes the window and opens it
; again.
;
; To build it, copy it over src/main.asm and run build.bat (keep the original first).
; The screen: 640x200 in 256 colours by default; set M65DEFS=-D GD_ROWS=50 for 640x400
; (a taller window, and a second one below line 256 with a list and a Toast button: a
; toast at the bottom right), and/or -D GD_NCM=1 for 16 colours (NCM: the ROM area stays
; free).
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

DW              = 1                     ; the window
G_NAME          = 2                     ; its gadgets
G_HELLO         = 3
G_VIEW          = 4
G_LIST          = 5
G_STATUS        = 6
DW2             = 2                     ; (640x400) the second window
G_TOAST         = 7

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
        jsr open_demo
        jsr gui_redraw

main_loop:
        jsr wait_frame
        jsr gui_update                  ; carry set: an event in ge_*
        bcc main_loop
        jsr on_event
        bra main_loop

;---------------------------------------------------------------------------------------
open_demo:
        #GUI_WIN DW, 60, GD_ROWS == 50 ? 20 : 30, 520, 156 + GD_EXTRA, GWF_CLOSE | GWF_MOVABLE, s_title
        #GUI_GAD DW, 1, GK_LABEL, 8, 5, 96, 12, 0, 0, s_name
        #GUI_GAD DW, G_NAME, GK_TEXT, 104, 4, 200, 12, 0, 20, 0
        #GUI_GAD DW, G_HELLO, GK_BUTTON, 316, 2, 80, 16, GGF_DEFAULT, 0, s_hello
        #GUI_GAD DW, G_VIEW, GK_VIEW, 8, 24, 300, 96 + GD_EXTRA, 0, 0, 0
        #GUI_GAD DW, G_LIST, GK_LIST, 316, 24, 188, 96 + GD_EXTRA, 0, 0, 0
        #GUI_GAD DW, G_STATUS, GK_LABEL, 8, 124 + GD_EXTRA, 496, 10, 0, 0, s_hint
        ldx #0                          ; the text view's first lines: the text marks
_line:  lda l_lines_lo,x
        sta txt_ptr
        lda l_lines_hi,x
        sta txt_ptr+1
        phx
        lda #DW
        ldx #G_VIEW
        jsr gui_view_append
        plx
        inx
        cpx #L_NLINES
        bne _line
        ldx #0                          ; the list's rows
_row:   stx gp_x
        lda #0
        sta gp_x+1
        lda l_rows_lo,x
        sta txt_ptr
        lda l_rows_hi,x
        sta txt_ptr+1
        lda #DW
        sta gp_win
        lda #G_LIST
        sta gp_gid
        phx
        jsr gui_list_row
        plx
        inx
        cpx #L_NROWS
        bne _row
        lda #DW
        sta gp_win
        lda #G_LIST
        sta gp_gid
        lda #L_NROWS
        sta gp_w
        lda #0
        sta gp_w+1
        jsr gui_list_total
        .if GD_ROWS == 50
        jsr open_low
        .endif
        lda #DW
        jsr gui_win_show
        lda #DW
        ldx #G_NAME
        jmp gui_focus

        .if GD_ROWS == 50
; (640x400) a window below line 256: the same list (its clicks say so in the first
; window's status line) and a Toast button
open_low:
        #GUI_WIN DW2, 100, 276, 440, 100, GWF_MOVABLE | GWF_MIN, s_title2
        #GUI_GAD DW2, G_LIST, GK_LIST, 8, 4, 200, 70, 0, 0, 0
        #GUI_GAD DW2, G_TOAST, GK_BUTTON, 220, 4, 100, 16, 0, 0, s_toast
        ldx #0
_row:   stx gp_x
        lda #0
        sta gp_x+1
        lda l_rows_lo,x
        sta txt_ptr
        lda l_rows_hi,x
        sta txt_ptr+1
        lda #DW2
        sta gp_win
        lda #G_LIST
        sta gp_gid
        phx
        jsr gui_list_row
        plx
        inx
        cpx #L_NROWS
        bne _row
        lda #DW2
        sta gp_win
        lda #G_LIST
        sta gp_gid
        lda #L_NROWS
        sta gp_w
        lda #0
        sta gp_w+1
        jsr gui_list_total
        lda #DW2
        jmp gui_win_show
s_title2:       .null "Below line 256"
s_toast:        .null "Toast"
s_toasted:      .null "A toast at the bottom right"
        .endif

;---------------------------------------------------------------------------------------
on_event:
        lda ge_type
        cmp #GE_CLOSE
        bne _click
        lda #DW                         ; closed: open it again, fresh
        jsr gui_win_close
        jmp open_demo
_click: cmp #GE_CLICK
        bne _select
        lda ge_gid
        .if GD_ROWS == 50
        cmp #G_TOAST
        bne +
        lda #<s_toasted
        sta txt_ptr
        lda #>s_toasted
        sta txt_ptr+1
        lda #3
        ldx #$ff
        jmp gui_toast
+
        .endif
        cmp #G_HELLO
        bne _out
        lda #DW                         ; "Hello, NAME!" into the text view
        ldx #G_NAME
        jsr gui_get_text
        sta ptr1
        stx ptr1+1
        ldx #0
-       lda s_hello_to,x                ; "Hello, "
        beq +
        sta l_buf,x
        inx
        bra -
+       ldy #0
-       lda (ptr1),y
        beq +
        sta l_buf,x
        inx
        iny
        cpy #20
        bne -
+       lda #'!'
        sta l_buf,x
        lda #0
        sta l_buf+1,x
        lda #<l_buf
        sta txt_ptr
        lda #>l_buf
        sta txt_ptr+1
        lda #DW
        ldx #G_VIEW
        jmp gui_view_append
_select:
        cmp #GE_SELECT
        bne _out
        lda ge_gid
        cmp #G_LIST
        bne _out
        lda ge_val                      ; "You picked row N" in the status line
        and #$0f
        ora #'0'
        sta s_picked_n
        lda #DW
        sta gp_win
        lda #G_STATUS
        sta gp_gid
        lda #<s_picked
        sta gp_text
        lda #>s_picked
        sta gp_text+1
        jmp gui_set_text
_out:   rts

s_title:        .null "lib/gui demo"
s_name:         .null "Your name:"
s_hello:        .null "Hello"
s_hint:         .null "Type a name, then Hello. Click a fruit. Drag the title."
s_hello_to:     .null "Hello, "
s_picked:       .text "You picked row "
s_picked_n:     .null "0"
; the text view: plain, a link (3 ... 4), bold (5 ... 6), a button (7 ... 8), status dots (1, 2)
l_line0:        .null "Text views wrap long lines at their width, like this one does."
l_line1:        .null "A ", 3, "link", 4, " is blue, ", 5, "bold", 6, " is thicker,"
l_line2:        .null "a ", 7, "[ button ]", 8, " is white on blue, and dots: ", 1, " ", 2
l_lines_lo:     .byte <l_line0, <l_line1, <l_line2
l_lines_hi:     .byte >l_line0, >l_line1, >l_line2
L_NLINES        = 3
l_row0:         .null "Apples"
l_row1:         .null "Bananas"
l_row2:         .null "Cherries"
l_row3:         .null "Dates"
l_rows_lo:      .byte <l_row0, <l_row1, <l_row2, <l_row3
l_rows_hi:      .byte >l_row0, >l_row1, >l_row2, >l_row3
L_NROWS         = 4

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
