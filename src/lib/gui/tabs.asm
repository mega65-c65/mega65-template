;=======================================================================================
; lib/gui/tabs.asm - GK_TABS: a Windows 95 tab strip, with the page's frame under it. Part of
; the GUI when GUI_TABS = 1 (gui.asm includes it, unless GUI_TABS_FAR: then the project
; includes it in overlay GUI_TABS_OVL and gui.asm reaches it with #FAR).
;
; The gadget's text is the labels, "|" between them ("Home|Tiles|Sound"): at most
; GUI_TEXTMAX - 1 characters in all. Its value (gui_set_value) is the tab in front, 0 the
; first. A tab is its label + GUI_TAB_PAD pixels wide. The tabs take the gadget's top
; GUI_TAB_H rows, then comes the page's top line: a gadget GUI_TAB_H + 1 high is only the strip,
; a higher one draws the page's frame around the rest too (add it before the page's own
; gadgets: they go on top of it, and get their clicks).
;
; A press on a tab brings it to the front and gives GE_SELECT with ge_val = the tab: the
; program changes the page. Tabs that don't all fit get two arrow buttons at the right end;
; the tab in front is scrolled into view when it's set or clicked. With GGF_DISABLED every tab
; but the one in front is greyed, and clicks do nothing. When they all fit, nothing is drawn
; right of the last tab, so other gadgets may sit there, above the page.
;
; Per gadget: gg_val the tab in front, gg_scr the first one shown (scrolled), gg_cur nonzero:
; bring the one in front into view at the next drawing.
;=======================================================================================

L_TP_BTN        = 16                    ; an arrow button's width

; X = the gadget's slot, gr_* its rectangle: draw it (l_gui_draw_gad0 has set gt_*)
l_tp_draw:
        jsr l_tp_setup
        jsr l_tp_row                    ; the tabs' rows: plain, as far as they go (when they
        lda l_tp_sc                     ; scroll: right across)
        bne +
        lda l_tp_lim
        sta gr_x1
        lda l_tp_lim+1
        sta gr_x1+1
+       lda #GC_FACE
        jsr l_gd_fill

        jsr l_tp_rect                   ; the page's frame: its top line on the row under the
        jsr l_gd_clip                   ; tabs, the sides two pixels
        #L_YADD gr_y0, l_tp_r+2, GUI_TAB_H
        lda gr_y1
        cmp gr_y0
        bne +
        lda gr_y1+1
        cmp gr_y0+1
        bne +
        #L_YADD gr_y1, gr_y0, 4         ; (only a strip: the other edges are clipped away)
+       ldy gs+GS_RAISE+3
        lda gr_x1
        bne +
        dec gr_x1+1
+       dec gr_x1
        inc gr_x0
        bne +
        inc gr_x0+1
+       lda gs+GS_RAISE+2
        phy
        plx
        jsr l_gd_edges
        lda l_tp_r
        sta gr_x0
        lda l_tp_r+1
        sta gr_x0+1
        lda l_tp_r+4
        sta gr_x1
        lda l_tp_r+5
        sta gr_x1+1
        lda gs+GS_RAISE
        ldx gs+GS_RAISE+1
        jsr l_gd_edges

        lda l_tp_lim                    ; the tabs, clipped: first the others, above the
        sta d6_cx1                      ; page's line; then the one in front, over it
        lda l_tp_lim+1
        sta d6_cx1+1
        #L_YADD d6_cy1, l_tp_r+2, GUI_TAB_H - 1
        lda #0
        sta l_tp_front
_pass:  jsr l_tp_first
_tab:   ldx l_tp_gs
        lda l_tp_i
        eor gg_val,x                    ; 0: the one in front
        beq +
        lda #1
+       cmp l_tp_front
        beq _next
        jsr l_tp_tab
_next:  jsr l_tp_step
        bcc _tab
        lda l_tp_front
        bne _btns
        inc l_tp_front
        inc d6_cy1
        bne _pass
        inc d6_cy1+1
        bra _pass

_btns:  lda l_tp_sc
        beq _done
        jsr d6_clip_all
        jsr l_tp_row                    ; the arrows: left, then right (at the end)
        #L_YADD gr_x0, l_tp_r+4, $10000 - (2 * L_TP_BTN - 1)
        #L_YADD gr_x1, l_tp_r+4, $10000 - L_TP_BTN
        ldx l_tp_gs
        lda gg_scr,x
        ldx #0
        jsr l_tp_btn
        jsr l_tp_more
        lda #0
        rol
        pha
        jsr l_tp_row
        #L_YADD gr_x0, l_tp_r+4, $10000 - (L_TP_BTN - 1)
        pla
        ldx #1
        jsr l_tp_btn
_done:  jmp d6_clip_all

; the tab l_tp_i (l_tp_x, l_tp_w, its label at txt_ptr). l_tp_front = 1: the one in front, two
; pixels wider at each side and a row higher
l_tp_tab:
        lda l_tp_front
        asl
        sta l_tp_t
        sec
        lda l_tp_x
        sbc l_tp_t
        sta gr_x0
        lda l_tp_x+1
        sbc #0
        sta gr_x0+1
        clc                             ; x1 = x + w - 1, + 2
        lda l_tp_x
        adc l_tp_w
        sta gr_x1
        lda l_tp_x+1
        adc l_tp_w+1
        sta gr_x1+1
        clc
        lda l_tp_t
        adc #$ff                        ; (2 - 1, or 0 - 1: signed)
        ldx #0
        cmp #$ff
        bne +
        ldx #$ff
+       clc
        adc gr_x1
        sta gr_x1
        txa
        adc gr_x1+1
        sta gr_x1+1
        #L_YADD gr_y0, l_tp_r+2, 1
        lda l_tp_front
        beq +
        #L_YADD gr_y0, l_tp_r+2, 0
+       #L_YADD gr_y1, gr_y0, 2 * GUI_TAB_H     ; (its bottom edge is clipped away)
        jsr l_gd_raised                 ; (gr is inside it now, two in from each edge)
        lda #GC_FACE
        jsr l_gd_fill
        #L_YADD d6_y, gr_y0, $10000 - 2 ; the top corners cut off: two pixels each
        lda d6_y
        sta d6_y1
        lda d6_y+1
        sta d6_y1+1
        #L_YADD d6_x, gr_x0, $10000 - 2
        #L_YADD d6_x1, gr_x0, $10000 - 1
        jsr d6_fill
        #L_YADD d6_x, gr_x1, 1
        #L_YADD d6_x1, gr_x1, 2
        jsr d6_fill
        #L_YADD gt_x, l_tp_x, GUI_TAB_PAD / 2
        lda gr_y0
        sta gt_y
        lda gr_y0+1
        sta gt_y+1
        lda l_tp_front                  ; (greyed gadget: not the one in front)
        beq +
        lda gs+GS_INK
        sta gt_fg
+       lda l_tp_len
        sta gt_n
        jmp gui_text

; an arrow button in gr: A = 0 nothing that way (grey), X = 0 left, 1 right
l_tp_btn:
        sta l_tp_t
        stx l_tp_dir
        jsr l_gd_raised
        lda gs+GS_BFACE
        jsr l_gd_fill
        lda gs+GS_INK
        ldy l_tp_t
        bne +
        lda #GC_SHADOW
+       sta d6_col
        ldx #0                          ; column k (two pixels wide): 1, 3 and 5 rows high
_col:   stx l_tp_k
        lda l_tp_dir
        beq +
        lda #2
        sec
        sbc l_tp_k
        bra ++
+       txa
+       asl
        clc
        adc #3
        clc
        adc gr_x0
        sta d6_x
        lda gr_x0+1
        adc #0
        sta d6_x+1
        #L_YADD d6_x1, d6_x, 1
        sec
        lda #3
        sbc l_tp_k
        clc
        adc gr_y0
        sta d6_y
        lda gr_y0+1
        adc #0
        sta d6_y+1
        clc
        lda #3
        adc l_tp_k
        adc gr_y0
        sta d6_y1
        lda gr_y0+1
        adc #0
        sta d6_y1+1
        jsr d6_fill
        ldx l_tp_k
        inx
        cpx #3
        bne _col
        rts

; a press on tab gadget X (gr_* its rectangle, ev_* the pointer). Carry set: GE_SELECT
l_tp_click:
        jsr l_tp_setup
        jsr l_tp_row                    ; (the page's frame isn't a tab)
        jsr l_pt_in
        bcc _no
        lda l_tp_sc
        beq _tabs
        lda l_tp_lim                    ; right of the tabs: the arrows
        cmp ev_x
        lda l_tp_lim+1
        sbc ev_x+1
        bcs _tabs
        #L_YADD gr_x0, l_tp_r+4, $10000 - (L_TP_BTN - 1)
        jsr l_pt_in
        bcc _left
        jsr l_tp_more
        bcc _no
        ldx l_tp_gs
        inc gg_scr,x
        bra _draw
_left:  #L_YADD gr_x0, l_tp_r+4, $10000 - (2 * L_TP_BTN - 1)
        jsr l_pt_in
        bcc _no
        ldx l_tp_gs
        lda gg_scr,x
        beq _no
        dec gg_scr,x
_draw:  jsr l_gui_draw_gad
_no:    clc
        rts
_tabs:  jsr l_tp_first
_tab:   jsr l_tp_edge                   ; left of this one's right edge?
        lda ev_x
        cmp l_tp_e
        lda ev_x+1
        sbc l_tp_e+1
        bcc _hit
        jsr l_tp_step
        bcc _tab
        bra _no                         ; (right of the last)
_hit:   ldx l_tp_gs
        lda l_tp_i
        sta gg_val,x
        sta ge_val
        lda #0
        sta ge_val+1
        lda #1
        sta gg_cur,x                    ; (half out of view: scrolled in)
        lda gg_id,x
        sta ge_gid
        ldy gg_win,x
        lda gw_id,y
        sta ge_win
        lda #GE_SELECT
        sta ge_type
        jsr l_gui_draw_gad
        sec
        rts

; X = the slot, gr_* its rectangle: kept in l_tp_r; do the tabs all fit (l_tp_sc = 0) or
; scroll (1), l_tp_lim = the last x they're drawn at; the one in front brought into view
; if gg_cur asks for it
l_tp_setup:
        stx l_tp_gs
        ldy #7
-       lda gr_x0,y
        sta l_tp_r,y
        dey
        bpl -
        lda #0
        sta l_tp_sc
        jsr l_tp_from                   ; x after the last, every tab counted
-       jsr l_tp_step
        bcc -
        #L_YADD l_tp_lim, l_tp_x, 1     ; (the last one in front: two pixels wider)
        ldx l_tp_gs
        lda l_tp_r+4
        cmp l_tp_lim
        lda l_tp_r+5
        sbc l_tp_lim+1
        bcc _scr
        lda #0
        sta gg_scr,x
        sta gg_cur,x
        rts
_scr:   inc l_tp_sc
        #L_YADD l_tp_lim, l_tp_r+4, $10000 - 2 * L_TP_BTN - 2
        lda gg_cur,x
        beq _out
        lda #0
        sta gg_cur,x
        lda gg_val,x
        cmp gg_scr,x
        bcs _fit
        sta gg_scr,x                    ; left of the first shown: it's the first
        rts
_fit:   jsr l_tp_first                  ; scrolled on until its right edge shows
-       ldx l_tp_gs
        lda l_tp_i
        cmp gg_val,x
        beq _at
        jsr l_tp_step
        bcc -
        rts                             ; (no such tab)
_at:    cmp gg_scr,x
        beq _out                        ; (wider than the strip: its start)
        jsr l_tp_edge
        clc                             ; (lim > e: in front it's two pixels wider)
        lda l_tp_lim
        sbc l_tp_e
        lda l_tp_lim+1
        sbc l_tp_e+1
        bcs _out
        inc gg_scr,x
        bra _fit
_out:   rts

; carry set: the last tab isn't all in view (from the first one shown)
l_tp_more:
        jsr l_tp_first
-       jsr l_tp_step
        bcc -
        clc
        lda l_tp_lim
        sbc l_tp_x
        lda l_tp_lim+1
        sbc l_tp_x+1
        lda #0
        rol
        eor #1
        lsr
        rts

; l_tp_e = the x after this tab
l_tp_edge:
        clc
        lda l_tp_x
        adc l_tp_w
        sta l_tp_e
        lda l_tp_x+1
        adc l_tp_w+1
        sta l_tp_e+1
        rts

; the walk along the tabs: l_tp_i, l_tp_x (its left edge), l_tp_w, l_tp_len, txt_ptr (its label).
; l_tp_first: at the first one shown; l_tp_from: at tab A
l_tp_first:
        ldx l_tp_gs
        lda gg_scr,x
l_tp_from:
        sta l_tp_t
        ldx l_tp_gs
        lda l_gtb_lo,x
        sta txt_ptr
        lda l_gtb_hi,x
        sta txt_ptr+1
        lda #0
        sta l_tp_i
        jsr l_tp_meas
-       lda l_tp_i
        cmp l_tp_t
        bcs +
        jsr l_tp_step
        bcc -
+       #L_YADD l_tp_x, l_tp_r, 2       ; (room for the one in front to be wider)
        rts

; the next tab. Carry set: that was the last (l_tp_x is after it)
l_tp_step:
        jsr l_tp_edge
        lda l_tp_e
        sta l_tp_x
        lda l_tp_e+1
        sta l_tp_x+1
        ldy l_tp_len
        lda (txt_ptr),y
        bne +
        sec
        rts
+       tya                             ; past the label and its "|"
        sec
        adc txt_ptr
        sta txt_ptr
        bcc +
        inc txt_ptr+1
+       inc l_tp_i
; the label at txt_ptr: its length, the tab's width. Carry clear
l_tp_meas:
        ldy #0
-       lda (txt_ptr),y
        beq +
        cmp #'|'
        beq +
        iny
        bra -
+       sty l_tp_len
        tya                             ; (at most 255 characters: 16 bits)
        ldx #0
        stx l_tp_w+1
        asl
        rol l_tp_w+1
        asl
        rol l_tp_w+1
        asl
        rol l_tp_w+1
        clc
        adc #GUI_TAB_PAD
        sta l_tp_w
        bcc +
        inc l_tp_w+1
+       clc
        rts

; gr = the gadget; l_tp_row: only the tabs' rows
l_tp_rect:
        ldx #7
-       lda l_tp_r,x
        sta gr_x0,x
        dex
        bpl -
        rts
l_tp_row:
        jsr l_tp_rect
        #L_YADD gr_y1, l_tp_r+2, GUI_TAB_H - 1
        rts

l_tp_gs:        .byte 0
l_tp_r:         .fill 8                 ; the gadget: x0, y0, x1, y1
l_tp_sc:        .byte 0
l_tp_lim:       .word 0
l_tp_front:     .byte 0                 ; drawing: 0 the others, 1 the one in front
l_tp_i:         .byte 0
l_tp_x:         .word 0
l_tp_w:         .word 0
l_tp_e:         .word 0
l_tp_len:       .byte 0
l_tp_t:         .byte 0
l_tp_dir:       .byte 0
l_tp_k:         .byte 0
