;=======================================================================================
; lib/video/rrb.asm - RRB (raster rewrite buffer) software sprites: any number of objects drawn
; by the VIC-IV itself over a 16-bit character screen, at any pixel position, double-
; buffered. No framebuffer: each object costs a few screen and colour RAM bytes a row.
;
; Each screen row holds RRB_COLS background cells (FCM, NCM or plain text characters,
; built once in a template) and then RRB_SLOTS overlay slots. A slot is a GOTOX cell
; (move to pixel X, transparent background) and RRB_W characters drawn from there, over
; the background. An empty slot is a GOTOX past the right edge and blank characters. A fixed
; terminator (GOTOX past the right edge + a blank) ends every row.
;
;   rrb_init         set the mode (H320, CHR16, full-colour chars >= $100), build the
;                    template (background cells blank, every slot empty), copy it to both
;                    buffers and show buffer 0. Hot registers go off. Characters < $100
;                    are plain text from the charset at VIC4_CHARPTR (set it yourself).
;   rrb_bg_set       X = column, Y = row, rrb_char = character, rrb_cflags / rrb_ccol =
;                    its two colour RAM bytes: a background cell in the template (shown
;                    from the next rrb_begin on)
;   rrb_begin        start a frame: copy the template into the back buffer (2 DMA jobs),
;                    all slots free
;   rrb_put          one object row: rrb_row (0..RRB_ROWS-1, anything else is skipped),
;                    rrb_x (word, 0-1023 pixels from the text start; values past 320 are
;                    off screen), rrb_char (first of RRB_W consecutive characters),
;                    rrb_cflags / rrb_ccol (colour RAM bytes of those characters, e.g. 0 / 0
;                    for FCM, $08 / colour for NCM; $40 flips them horizontally).
;                    Carry set if the row had no free slot (the object row isn't drawn).
;                    The slot's characters are rrb_char + c * rrb_cstep (c = 0 .. RRB_W-1;
;                    rrb_cstep defaults to 1: consecutive). A column-major object (each
;                    8-pixel column's characters consecutive, so a column is one byte
;                    stream that one DMA can shift vertically) sets it to its rows.
;   rrb_put_obj      a whole object at a pixel position, from rrb_make_shifts' characters:
;                    rrb_x, rrb_y (signed word, pixels from the top: rows above or below
;                    the screen are skipped), rrb_char = the first character of the set,
;                    rrb_obj_h = the object's height in character rows, rrb_cflags/ccol
;   rrb_make_shifts  FCM characters for rrb_put_obj: the object drawn at the 8 pixel
;                    offsets within a character row. ptr0 = the source picture (28-bit,
;                    RRB_W*8 pixels wide, rrb_obj_h*8 rows, one byte a pixel, 0 = see-
;                    through), ptr1 = where the characters go (64-byte aligned, chip RAM):
;                    8 * (rrb_obj_h + 1) * RRB_W * 64 bytes. rrb_shift_add is added to
;                    every non-zero pixel (a palette offset for recoloured copies).
;                    Character (shift s, row p, column c) = ptr1 / 64 + (s * (h+1) + p) *
;                    RRB_W + c, which is what rrb_put_obj uses.
;   Under layer (RRB_UNDER > 0): each row starts with a GOTOX and RRB_UNDER more
;                    background cells (opaque: their colour 0 is the background colour),
;                    drawn first, then a transparent GOTOX and the RRB_COLS cells over them
;                    (their colour 0 shows the under layer), then the slots. Both layers
;                    and every object start RRB_XOFF (8) pixels left of the screen, under
;                    the left border, so a layer can be fine-scrolled on its own: its
;                    GOTOX (screen byte 0 of the row; RRB_UNDER_OFF and RRB_BG_OFF are the
;                    two layers' offsets in a row) moves it 0-15 pixels. rrb_x stays
;                    "pixels from the text start + RRB_XOFF", so callers don't change.
;                    lib/game/tilemap.asm draws a parallax layer into it (TM_UNDER).
;   rrb_flip         show the buffer just drawn at the next frame IRQ (doesn't wait); the
;                    next rrb_begin must come after that IRQ (wait_frame). rrb_textx (the
;                    text start, VIC4_TEXTXPOS, default $50) is shown with it: a fine
;                    horizontal scroll that changes in the same frame as the buffer
;                    (lib/game/tilemap.asm sets it)
;   rrb_present      rrb_flip and wait for it
;   rrb_irq          call once a frame from the frame IRQ hook (lib/core/system.asm): does a
;                    requested flip (screen and colour RAM pointers)
;
; Uses ptr0, ptr1, ptr2, tmp0-tmp3, tmp6, tmp7 (and the DMA routines' tmp4/tmp5); leaves Z = 0.
; Needs lib/core/dma.asm. The objects of one row overlap in slot order: later ones are on top.
; Limits: the VIC-IV draws a row's characters in the time of one raster line (2592 cycles at
; 81 MHz): about 16 cycles a full-colour cell (empty slots' GOTOX 320 included) and 8 for others,
; and on the first line of each text row 2 more a cell for the screen-row copy. A row that
; overruns shows on hardware as a black line across every text row (docs/MEGA65_NOTES.md, "Raster
; time"). The 128-cell limit below keeps even that line under ~2400 cycles; for longer rows set
; DBLRR with NORRDEL clear ($D051 = $40) and CHRYSCL ($D05B) = 0, which gives each render two
; lines. NORRDEL (bit 7) is set at reset, and then the render writes the buffer half the next line
; shows: slots painted late in a long row come after the beam on the left of the screen, and the
; sprites lose pixels there (stripes with DBLRR). The VIC-IV also shows each line only up to the
; last pixel painted, so every row ends with a fixed terminator after the slots (GOTOX
; RRB_OFFSCREEN + a blank, RRB_TERM_CELLS): without it, a row whose last slot holds an object
; would be the background colour from that object to the right edge. Mid-frame rrb_put without
; double buffering would tear: always draw into the back buffer between rrb_begin and rrb_flip.
;=======================================================================================

        .weak
RRB_ROWS        = 25
RRB_COLS        = 40                    ; background cells a row
RRB_SLOTS       = 8                     ; overlay slots a row
RRB_W           = 2                     ; characters per slot (2 = 16 pixels of FCM)
RRB_SCR0        = $40000                ; screen RAM of buffers 0 and 1 (chip RAM)
RRB_SCR1        = $41000
RRB_COL0        = $1000                 ; their colour RAM offsets ($FF80000 + offset)
RRB_COL1        = $2000
RRB_TPL         = $42000                ; template: screen bytes ...
RRB_TPL_COL     = $43000                ; ... and colour bytes (both chip RAM)
RRB_BLANK_ADDR  = $43FC0                ; a 64-byte all-zero FCM character
RRB_UNDER       = 0                     ; cells of an under layer (0: none; 41 to scroll)
RRB_ROLL        = 0                     ; 1: rrb_set_roll (the last rows shown at the top)
        .endweak

        .if RRB_UNDER > 0
RRB_XOFF        = 8                     ; layers and objects start this far left
RRB_LEAD        = RRB_UNDER + 2         ; cells before the background cells
        .else
RRB_XOFF        = 0
RRB_LEAD        = 0
        .endif
RRB_UNDER_OFF   = 2                     ; (bytes in a row) the under layer's first cell
RRB_BG_OFF      = RRB_LEAD * 2          ; the background cells (their GOTOX 2 before)
RRB_TEXTX0      = $50 - RRB_XOFF * 2    ; text start with no fine scroll

RRB_TERM_CELLS  = 2                     ; GOTOX RRB_OFFSCREEN + a blank, after the slots
RRB_CELLS       = RRB_LEAD + RRB_COLS + RRB_SLOTS * (RRB_W + 1) + RRB_TERM_CELLS
RRB_ROW_BYTES   = RRB_CELLS * 2
RRB_BUF_BYTES   = RRB_ROWS * RRB_ROW_BYTES
RRB_SLOT_BYTES  = (RRB_W + 1) * 2
RRB_BLANK       = RRB_BLANK_ADDR / 64
RRB_OFFSCREEN   = 320 + RRB_XOFF         ; GOTOX of an empty slot: the right border (the
                                         ; screen's 320, past RRB_XOFF). Its characters are
                                         ; blank (see-through). Further right, Xemu fills
                                         ; the gap from the border to the GOTOX with a blue
                                         ; stripe over the border. The terminator here
                                         ; makes every line paint up to the right edge even
                                         ; with the fine scroll (the text start up to 7
                                         ; pixels further left)
        .cerror RRB_ROW_BYTES > 256, "RRB rows over 128 cells (rrb_init indexes a row with Z)"
        .cerror RRB_SCR1 - RRB_SCR0 < RRB_BUF_BYTES || RRB_COL1 - RRB_COL0 < RRB_BUF_BYTES, "RRB buffers overlap"

rrb_row:        .byte 0
rrb_x:          .word 0
rrb_y:          .word 0
rrb_char:       .word 0
rrb_cflags:     .byte 0
rrb_ccol:       .byte 0
rrb_obj_h:      .byte 2
rrb_shift_add:  .byte 0
rrb_cstep:      .byte 1                 ; rrb_put: character step between a slot's columns
rrb_back:       .byte 0                 ; buffer being drawn (0/1)
rrb_textx:      .byte RRB_TEXTX0        ; text start for the buffer being drawn
l_rrb_req:      .byte 0                 ; 0 none, 1 show 0, 2 show 1
l_rrb_tx:       .byte RRB_TEXTX0        ; rrb_textx as it was at rrb_flip
l_rrb_used:     .fill RRB_ROWS
l_rrb_rowlo:    .byte <(range(RRB_ROWS) * RRB_ROW_BYTES + (RRB_LEAD + RRB_COLS) * 2)
l_rrb_rowhi:    .byte >(range(RRB_ROWS) * RRB_ROW_BYTES + (RRB_LEAD + RRB_COLS) * 2)
l_rrb_slotoff:  .byte range(RRB_SLOTS) * RRB_SLOT_BYTES
l_rrb_scr:      .dword RRB_SCR0, RRB_SCR1
l_rrb_col:      .word RRB_COL0, RRB_COL1

rrb_init:
        lda #$47
        sta VIC4_KEY
        lda #$53
        sta VIC4_KEY
        lda #$80
        trb VIC4_HOTREG                 ; hot registers off: the layout must stick
        lda VIC3_CTRL                   ; H320, V200, no ATTR (keep 40 MHz)
        and #%01010111
        sta VIC3_CTRL
        lda VIC4_CTRL                   ; CHR16 + FCLRHI (keep VFAST)
        and #%01000000
        ora #%00000101
        sta VIC4_CTRL
        lda #<RRB_ROW_BYTES
        sta VIC4_LINESTEP
        lda #>RRB_ROW_BYTES
        sta VIC4_LINESTEP+1
        lda #RRB_CELLS
        sta VIC4_CHRCOUNT
        lda #RRB_ROWS
        sta VIC4_DISPROWS
        lda #$50                        ; side border
        sta VIC4_SDBDRWD
        lda #RRB_TEXTX0                 ; text position
        sta VIC4_TEXTXPOS
        ; the blank character
        lda #<RRB_BLANK_ADDR
        sta tmp4
        lda #>RRB_BLANK_ADDR
        sta tmp4+1
        lda #64
        sta tmp5
        lda #0
        sta tmp5+1
        ldx #0
        ldy #`RRB_BLANK_ADDR
        jsr dma_fill
        ; the template, a row at a time: blank background cells, then empty slots
        lda #<RRB_TPL
        sta ptr0
        lda #>RRB_TPL
        sta ptr0+1
        lda #`RRB_TPL
        sta ptr0+2
        lda #0
        sta ptr0+3
        sta ptr1+3
        lda #<RRB_TPL_COL
        sta ptr1
        lda #>RRB_TPL_COL
        sta ptr1+1
        lda #`RRB_TPL_COL
        sta ptr1+2
        lda #RRB_ROWS
        sta tmp0
l_ri_row:
        ldz #0
        .if RRB_UNDER > 0
        lda #$10                        ; the under layer: GOTOX RRB_XOFF, opaque ...
        jsr l_rrb_gotox
        ldx #RRB_UNDER
-       jsr l_rrb_blank_cell
        dex
        bne -
        lda #$90                        ; ... then GOTOX RRB_XOFF, transparent
        jsr l_rrb_gotox
        .endif
        ldx #RRB_COLS
l_ri_bg:
        jsr l_rrb_blank_cell
        dex
        bne l_ri_bg
        ldx #RRB_SLOTS
l_ri_slot:
        lda #<RRB_OFFSCREEN             ; GOTOX past the right edge, transparent
        sta [ptr0],z
        lda #$90
        sta [ptr1],z
        inz
        lda #>RRB_OFFSCREEN
        sta [ptr0],z
        lda #0
        sta [ptr1],z
        inz
        ldy #RRB_W
-       jsr l_rrb_blank_cell
        dey
        bne -
        dex
        bne l_ri_slot
        ; the terminator: GOTOX RRB_OFFSCREEN + a blank, so the last pixel painted is always
        ; off the right edge (the VIC-IV shows each line only up to the last pixel painted;
        ; without it a row whose last slot holds an object is the background colour from
        ; that object to the right edge on hardware). rrb_put never writes it.
        lda #<RRB_OFFSCREEN
        sta [ptr0],z
        lda #$90
        sta [ptr1],z
        inz
        lda #>RRB_OFFSCREEN
        sta [ptr0],z
        lda #0
        sta [ptr1],z
        inz
        jsr l_rrb_blank_cell
        clc                             ; next row
        lda ptr0
        adc #<RRB_ROW_BYTES
        sta ptr0
        lda ptr0+1
        adc #>RRB_ROW_BYTES
        sta ptr0+1
        clc
        lda ptr1
        adc #<RRB_ROW_BYTES
        sta ptr1
        lda ptr1+1
        adc #>RRB_ROW_BYTES
        sta ptr1+1
        dec tmp0
        bne l_ri_row
        ldz #0
        ; both buffers from the template; show 0, draw 1
        lda #1
        sta rrb_back
        jsr rrb_begin
        lda #0
        sta rrb_back
        jsr rrb_begin
        lda #0
        sta l_rrb_req
        jsr l_rrb_show                  ; buffer 0 (A = 0)
        lda #1
        sta rrb_back
        rts

        .if RRB_UNDER > 0
; a GOTOX RRB_XOFF at [ptr0],z / [ptr1],z, A = its colour byte 0; Z += 2
l_rrb_gotox:
        sta [ptr1],z
        lda #RRB_XOFF
        sta [ptr0],z
        inz
        lda #0
        sta [ptr0],z
        sta [ptr1],z
        inz
        rts
        .endif

; one blank background cell at [ptr0],z / [ptr1],z; Z += 2
l_rrb_blank_cell:
        lda #<RRB_BLANK
        sta [ptr0],z
        lda #0
        sta [ptr1],z
        inz
        lda #>RRB_BLANK
        sta [ptr0],z
        lda #0
        sta [ptr1],z
        inz
        rts

; X = column, Y = row: the template cell gets rrb_char / rrb_cflags / rrb_ccol
rrb_bg_set:
        txa                             ; offset = row * RRB_ROW_BYTES + column * 2
        asl a
        clc
        adc l_rrb_tpl_lo,y
        sta ptr0
        sta ptr1
        lda l_rrb_tpl_hi,y
        adc #0
        sta tmp0
        clc
        adc #>RRB_TPL
        sta ptr0+1
        lda #`RRB_TPL
        adc #0
        sta ptr0+2
        lda tmp0
        clc
        adc #>RRB_TPL_COL
        sta ptr1+1
        lda #`RRB_TPL_COL
        adc #0
        sta ptr1+2
        lda #0
        sta ptr0+3
        sta ptr1+3
        ldz #0
        lda rrb_char
        sta [ptr0],z
        lda rrb_cflags
        sta [ptr1],z
        inz
        lda rrb_char+1
        sta [ptr0],z
        lda rrb_ccol
        sta [ptr1],z
        ldz #0
        rts
        .cerror (RRB_TPL & $ff) != 0 || (RRB_TPL_COL & $ff) != 0, "RRB templates must be page aligned"
l_rrb_tpl_lo:   .byte <(range(RRB_ROWS) * RRB_ROW_BYTES + RRB_BG_OFF)
l_rrb_tpl_hi:   .byte >(range(RRB_ROWS) * RRB_ROW_BYTES + RRB_BG_OFF)

        .if RRB_ROLL
; A = n: from now on row r is shown at row r + n, and the last n rows at the top (a status bar
; above the picture instead of under it). Every routine's rows stay the same, so what is past
; the last level row is still skipped, and so is what is above row 0. The template isn't
; moved: clear it and fill it again after this. rrb_roll_off = where row 0 is in a buffer
rrb_set_roll:
        sta rrb_roll
        lda #0
        sta tmp0                        ; the row's offset in a buffer
        sta tmp1
        ldx rrb_roll
        beq _first
-       clc
        lda tmp0
        adc #<RRB_ROW_BYTES
        sta tmp0
        lda tmp1
        adc #>RRB_ROW_BYTES
        sta tmp1
        dex
        bne -
_first: lda tmp0
        sta rrb_roll_off
        lda tmp1
        sta rrb_roll_off+1
        sec                             ; rows until the last one on the screen
        lda #RRB_ROWS
        sbc rrb_roll
        sta tmp2
_row:   clc
        lda tmp0
        adc #<RRB_BG_OFF
        sta l_rrb_tpl_lo,x
        lda tmp1
        adc #>RRB_BG_OFF
        sta l_rrb_tpl_hi,x
        clc
        lda tmp0
        adc #<((RRB_LEAD + RRB_COLS) * 2)
        sta l_rrb_rowlo,x
        lda tmp1
        adc #>((RRB_LEAD + RRB_COLS) * 2)
        sta l_rrb_rowhi,x
        clc
        lda tmp0
        adc #<RRB_ROW_BYTES
        sta tmp0
        lda tmp1
        adc #>RRB_ROW_BYTES
        sta tmp1
        dec tmp2
        bne +
        lda #0                          ; the rest: from the top
        sta tmp0
        sta tmp1
+       inx
        cpx #RRB_ROWS
        bne _row
        rts
rrb_roll:       .byte 0
rrb_roll_off:   .word 0
        .endif

rrb_begin:
        lda #<RRB_TPL
        sta ptr1
        lda #>RRB_TPL
        sta ptr1+1
        lda #`RRB_TPL
        sta ptr1+2
        lda #0
        sta ptr1+3
        lda rrb_back
        asl a
        asl a
        tax
        lda l_rrb_scr,x
        sta ptr2
        lda l_rrb_scr+1,x
        sta ptr2+1
        lda l_rrb_scr+2,x
        sta ptr2+2
        lda l_rrb_scr+3,x
        sta ptr2+3
        lda #<RRB_BUF_BYTES
        sta tmp5
        lda #>RRB_BUF_BYTES
        sta tmp5+1
        jsr dma_copy_far
        lda #<RRB_TPL_COL
        sta ptr1
        lda #>RRB_TPL_COL
        sta ptr1+1
        lda #`RRB_TPL_COL
        sta ptr1+2
        lda #0
        sta ptr1+3
        lda rrb_back
        asl a
        tax
        lda l_rrb_col,x
        sta ptr2
        lda l_rrb_col+1,x
        sta ptr2+1
        lda #$f8                        ; colour RAM: $FF80000 + offset
        sta ptr2+2
        lda #$0f
        sta ptr2+3
        lda #<RRB_BUF_BYTES
        sta tmp5
        lda #>RRB_BUF_BYTES
        sta tmp5+1
        jsr dma_copy_far
        lda #0
        ldx #RRB_ROWS - 1
-       sta l_rrb_used,x
        dex
        bpl -
        rts

rrb_put:
        ldx rrb_row
        cpx #RRB_ROWS
        bcs l_rp_skip                   ; off the screen: nothing to do (carry clear)
        ldy l_rrb_used,x
        cpy #RRB_SLOTS
        bcs l_rp_full
        inc l_rrb_used,x
        ; offset in the buffer = row start + background + slot
        clc
        lda l_rrb_rowlo,x
        adc l_rrb_slotoff,y
        sta tmp6
        lda l_rrb_rowhi,x
        adc #0
        sta tmp6+1
        lda rrb_back
        asl a
        asl a
        tax
        clc
        lda l_rrb_scr,x
        adc tmp6
        sta ptr0
        lda l_rrb_scr+1,x
        adc tmp6+1
        sta ptr0+1
        lda l_rrb_scr+2,x
        adc #0
        sta ptr0+2
        lda l_rrb_scr+3,x
        adc #0
        sta ptr0+3
        lda rrb_back
        asl a
        tax
        clc
        lda l_rrb_col,x
        adc tmp6
        sta ptr1
        lda l_rrb_col+1,x
        adc tmp6+1
        sta ptr1+1
        lda #$f8
        adc #0
        sta ptr1+2
        lda #$0f
        sta ptr1+3
        ldz #0
        clc                             ; GOTOX x (+ RRB_XOFF), transparent background
        lda rrb_x
        adc #RRB_XOFF
        sta [ptr0],z
        lda #$90
        sta [ptr1],z
        inz
        lda rrb_x+1
        adc #0
        and #3
        sta [ptr0],z
        lda #0
        sta [ptr1],z
        inz
        lda rrb_char
        sta tmp6
        lda rrb_char+1
        sta tmp6+1
        ldx #RRB_W
-       lda tmp6
        sta [ptr0],z
        lda rrb_cflags
        sta [ptr1],z
        inz
        lda tmp6+1
        sta [ptr0],z
        lda rrb_ccol
        sta [ptr1],z
        inz
        clc                             ; next character: + rrb_cstep
        lda tmp6
        adc rrb_cstep
        sta tmp6
        bcc +
        inc tmp6+1
+       dex
        bne -
        ldz #0
l_rp_skip:
        clc
        rts
l_rp_full:
        sec
        rts

rrb_put_obj:
        lda #1                          ; its sets are row-major (rrb_make_shifts)
        sta rrb_cstep
        ; row0 = y >> 3 (signed), shift = y & 7
        lda rrb_y
        and #7
        sta tmp1
        lda rrb_y+1
        sta tmp7+1
        lda rrb_y
        sta tmp7
        ldx #3
-       lda tmp7+1
        cmp #$80                        ; arithmetic shift right
        ror tmp7+1
        ror tmp7
        dex
        bne -
        ; first character = rrb_char + shift * (h + 1) * RRB_W
        lda rrb_obj_h
        inc a
        sta tmp0                        ; h + 1 rows
        lda rrb_char
        sta tmp2
        sta l_rpo_char
        lda rrb_char+1
        sta tmp3
        sta l_rpo_char+1
        ldx tmp1
        beq l_rpo_rows
-       ldy tmp0
-       clc
        lda tmp2
        adc #RRB_W
        sta tmp2
        bcc +
        inc tmp3
+       dey
        bne -
        dex
        bne --
l_rpo_rows:
        ; rows row0 .. row0 + h (only those on the screen)
        lda tmp7+1
        bne l_rpo_next                  ; above (negative) or far below: skip this row
        lda tmp7
        sta rrb_row
        lda tmp2
        sta rrb_char
        lda tmp3
        sta rrb_char+1
        jsr rrb_put
l_rpo_next:
        clc
        lda tmp2
        adc #RRB_W
        sta tmp2
        bcc +
        inc tmp3
+       inw tmp7
        dec tmp0
        bne l_rpo_rows
        lda l_rpo_char                  ; rrb_char back as the caller set it
        sta rrb_char
        lda l_rpo_char+1
        sta rrb_char+1
        rts
l_rpo_char:     .word 0

rrb_flip:
        lda rrb_textx
        sta l_rrb_tx
        lda rrb_back
        inc a
        sta l_rrb_req
        lda rrb_back
        eor #1
        sta rrb_back
        rts

rrb_present:
        jsr rrb_flip
-       lda l_rrb_req
        bne -
        rts

rrb_irq:
        lda l_rrb_req
        beq +
        dec a
        jsr l_rrb_show
        lda l_rrb_tx
        sta VIC4_TEXTXPOS
        lda #0
        sta l_rrb_req
+       rts

; A = buffer to show: screen and colour RAM pointers
l_rrb_show:
        asl a
        tax
        lda l_rrb_col,x
        sta VIC4_COLPTR
        lda l_rrb_col+1,x
        sta VIC4_COLPTR+1
        txa
        asl a
        tax
        lda l_rrb_scr,x
        sta VIC4_SCRNPTR
        lda l_rrb_scr+1,x
        sta VIC4_SCRNPTR+1
        lda l_rrb_scr+2,x
        sta VIC4_SCRNPTR+2
        lda l_rrb_scr+3,x
        and #$0f                        ; (bits 4-5 of $D063: CHRCOUNT bits 8-9 = 0)
        sta VIC4_SCRNPTR+3
        rts

rrb_make_shifts:
        ; for shift s, row p, column c, line y: 8 pixels from source row p*8+y-s (or 0)
        lda #0
        sta tmp1                        ; s
l_rms_s:
        lda #0
        sta tmp2                        ; p
l_rms_p:
        lda #0
        sta tmp3                        ; c
l_rms_c:
        ldy #0                          ; y
l_rms_y:
        ; source row tmp7 = p*8 + y - s, a word (objects over 15 rows reach row 128+)
        lda tmp2
        sta tmp7
        lda #0
        sta tmp7+1
        asl tmp7
        rol tmp7+1
        asl tmp7
        rol tmp7+1
        asl tmp7
        rol tmp7+1
        tya
        clc
        adc tmp7
        sta tmp7
        bcc +
        inc tmp7+1
+       sec
        lda tmp7
        sbc tmp1
        sta tmp7
        lda tmp7+1
        sbc #0
        sta tmp7+1
        bcc l_rms_zero                  ; row < 0: above the picture
        lda rrb_obj_h                   ; tmp6 = h*8
        sta tmp6
        lda #0
        sta tmp6+1
        asl tmp6
        rol tmp6+1
        asl tmp6
        rol tmp6+1
        asl tmp6
        rol tmp6+1
        lda tmp7+1
        cmp tmp6+1
        bcc l_rms_in
        bne l_rms_zero                  ; row >= h*8: below the picture
        lda tmp7
        cmp tmp6
        bcs l_rms_zero
l_rms_in:
        ; ptr2 = ptr0 + row * RRB_W * 8 + c * 8
        lda tmp7
        sta MULTINA
        lda tmp7+1
        sta MULTINA+1
        lda #0
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        lda #RRB_W * 8
        sta MULTINB
        lda tmp3
        asl a
        asl a
        asl a
        clc
        adc MULTOUT
        sta tmp6
        lda MULTOUT+1
        adc #0
        sta tmp6+1
        clc
        lda ptr0
        adc tmp6
        sta ptr2
        lda ptr0+1
        adc tmp6+1
        sta ptr2+1
        lda ptr0+2
        adc #0
        sta ptr2+2
        lda ptr0+3
        adc #0
        sta ptr2+3
        ldz #0
-       lda [ptr2],z
        beq +
        clc
        adc rrb_shift_add
+       sta [ptr1],z
        inz
        cpz #8
        bne -
        bra l_rms_line
l_rms_zero:
        ldz #0
        lda #0
-       sta [ptr1],z
        inz
        cpz #8
        bne -
l_rms_line:
        ldz #0
        clc                             ; next 8 bytes of the destination
        lda ptr1
        adc #8
        sta ptr1
        bcc +
        inc ptr1+1
        bne +
        inc ptr1+2
+       iny
        cpy #8
        bne l_rms_y
        inc tmp3
        lda tmp3
        cmp #RRB_W
        bne l_rms_c
        inc tmp2
        lda tmp2
        cmp rrb_obj_h
        beq +
        bcs l_rms_pend
+       jmp l_rms_p
l_rms_pend:
        inc tmp1
        lda tmp1
        cmp #8
        beq +
        jmp l_rms_s
+       ldz #0
        rts
