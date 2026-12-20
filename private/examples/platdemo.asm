;=======================================================================================
; platdemo.asm - a small platform game that uses the platformer modules together:
;   lib/game/tilemap.asm   the level scrolls sideways under RRB objects (fine scroll + DMA rows)
;   lib/game/tilecoll.asm  solid ground, slopes, one-way platforms, spikes, coins, ? blocks
;   lib/game/actors.asm    the player and walking enemies (one that walks off ledges, one that
;                     turns at them), stomping, getting hurt
;   lib/game/plat.asm      running with acceleration, a jump as high as fire is held, coyote
;                     time and a jump buffer
;   lib/core/system.asm    tick50: the game runs at 50 ticks a second on PAL and NTSC
;   lib/sound/sid.asm       effects with priorities and a looping two-voice tune
; All graphics are made by the assembler from the functions below (no asset files), and
; the level is text (level_rows): a starting point for a real level format.
;
; Build: copy this over src/main.asm and run build.bat (no OVERLAYS). Controls: left /
; right, fire (or SPACE) to jump: hold it to jump higher. Stomp the walkers, collect the
; coins (top-row counter), bump the ? blocks from below, mind the spikes and the pits.
;
; Test hooks (private/tools/xemu_run.py): poke dbg_joy (joystick bits, e.g. 08 = right,
; 18 = right + fire), then peek act_xl / act_xh / act_yl (slot 0 = the player), coins,
; deaths, stomps, ticks, frames_drawn.
;=======================================================================================
        .cpu "45gs02"

        .include "platform.asm"
        .include "lib/core/zp.asm"
        .include "zp.asm"

;---------------------------------------------------------------------------------------
; settings for the library modules (their .weak defaults otherwise)
;---------------------------------------------------------------------------------------
RRB_COLS        = 41                    ; tilemap: 40 cells + 1 for the fine scroll
RRB_SLOTS       = 6                     ; objects a character row
TM_ROWS         = 24                    ; the level; row 24 is the status bar
TC_MAP          = $4C000                ; collision map (chip RAM)
TC_SLOPE_TAB    = slope_tab
SFX_TABLES_OWN  = 1
SFX_PRIO        = 1

;---------------------------------------------------------------------------------------
; the level and its graphics
;---------------------------------------------------------------------------------------
LV_W            = 128                   ; level size in 16x16 cells
LV_H            = 12
MAP_W           = LV_W * 2              ; ... in characters
TILE_GFX        = $44000                ; metatile characters (4 a tile)
TILE_CHAR       = TILE_GFX / 64
SPR_GFX         = $46000                ; rrb_make_shifts sets
SPR_SET         = 8 * (2 + 1) * 2       ; characters in a set (16x16 object)
CH_PLAYER       = SPR_GFX / 64          ; right, then left
CH_WALKER       = CH_PLAYER + 2 * SPR_SET ; two walking frames

T_GROUND        = 0                     ; metatiles
T_DIRT          = 1
T_BLOCK         = 2
T_USED          = 3
T_ONEWAY        = 4
T_SPIKE         = 5
T_SLOPE_R       = 6
T_SLOPE_L       = 7
T_COIN          = 8
T_HUDCOIN       = 9
T_NONE          = $ff

C_SPIKE         = $03                   ; collision values (lib/game/tilecoll.asm)
C_COIN          = $04
C_BLOCK         = $40
C_USED          = $41
C_SLOPE_R       = $80                   ; profile 0: rises to the right
C_SLOPE_L       = $81                   ; profile 1: rises to the left

TY_PLAYER       = 1                     ; actor types
TY_WALKER       = 2                     ; walks off ledges
TY_CAREFUL      = 3                     ; turns at ledges

FX_JUMP         = 0                     ; effects
FX_COIN         = 1
FX_STOMP        = 2
FX_BUMP         = 3
FX_HURT         = 4

WALK_SPEED      = $0060                 ; enemies: 0.375 pixels a tick
STOMP_BOUNCE    = $0400

        .virtual zp_end
lv_ptr:         .word ?                 ; build_level's level text pointer
        .endv

;---------------------------------------------------------------------------------------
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
        #TAKEOVER
        jsr dma_init
        lda #16                         ; sky
        sta BORDERCOL
        sta BACKCOL
        jsr set_palette
        jsr rrb_init
        jsr load_gfx
        jsr sid_init
        jsr build_level
        jsr tm_init
        lda #<irq_frame
        sta irq_hook
        lda #>irq_frame
        sta irq_hook+1
        jsr irq_install
        cli
        lda #<song
        ldx #>song
        jsr mus_play

main_loop:
        jsr wait_frame
        jsr read_input
        jsr pl_latch                    ; keep presses for a skipped (NTSC) frame
        jsr tick50
        bcs l_draw
        jsr game_tick
l_draw:
        jsr rrb_begin
        jsr tm_draw
        jsr act_draw_all
        jsr rrb_flip
        inc frames_drawn
        bne main_loop
        inc frames_drawn+1
        bra main_loop

irq_frame:
        jmp rrb_irq

game_tick:
        jsr act_update_all
        clc                             ; camera follows the player's centre
        lda act_xl
        adc #8
        sta tm_target
        lda act_xh
        adc #0
        sta tm_target+1
        jsr tm_follow
        jsr sfx_frame
        jsr mus_tick
        inc ticks
        bne +
        inc ticks+1
+       rts

ticks:          .word 0
frames_drawn:   .word 0
coins:          .byte 0
deaths:         .byte 0
stomps:         .byte 0
start_x:        .word 0
start_y:        .word 0

;---------------------------------------------------------------------------------------
; actors
;---------------------------------------------------------------------------------------
;                 -     player      walker      careful
act_t_w:        .byte 0, 16,         16,         16
act_t_h:        .byte 0, 16,         12,         12
act_t_flags:    .byte 0, 0,          ACTF_LEFT,  ACTF_LEFT | ACTF_EDGE
act_t_upd_lo:   .byte 0, <player_tick, <walker_tick, <walker_tick
act_t_upd_hi:   .byte 0, >player_tick, >walker_tick, >walker_tick
act_t_drw_lo:   .byte 0, 0,          0,          0
act_t_drw_hi:   .byte 0, 0,          0,          0
act_t_char_lo:  .byte 0, <CH_PLAYER, <CH_WALKER, <CH_WALKER
act_t_char_hi:  .byte 0, >CH_PLAYER, >CH_WALKER, >CH_WALKER
act_t_rows:     .byte 0, 2,          2,          2

player_tick:
        jsr pl_control
        bcc +
        lda #FX_JUMP
        jsr sfx_play
+       ldx act_cur
        lda act_flags,x                 ; picture: facing
        and #ACTF_LEFT
        beq +
        lda #SPR_SET
+       sta act_anim,x
        ; a ? block bumped from below becomes a used block and gives a coin
        lda act_flags,x
        and #ACTF_CEIL
        beq l_pt_middle
        lda act_hval,x
        cmp #C_BLOCK
        bne l_pt_middle
        lda act_hcxl,x
        sta tc_cx
        lda act_hcxh,x
        sta tc_cx+1
        lda act_hcy,x
        sta tc_cy
        lda #C_USED
        jsr tc_set
        lda #T_USED
        jsr put_tile
        jsr add_coin
        lda #FX_BUMP
        jsr sfx_play
        ldx act_cur
        ; the cell at the middle of the body: coins and spikes
l_pt_middle:
        clc
        lda act_xl,x
        adc #8
        sta tc_x
        lda act_xh,x
        adc #0
        sta tc_x+1
        sec
        lda act_yl,x
        sbc #8
        sta tc_y
        lda act_yh,x
        sbc #0
        sta tc_y+1
        jsr tc_cell
        cmp #C_COIN
        bne +
        lda #0
        jsr tc_set
        lda #T_NONE
        jsr put_tile
        jsr add_coin
        lda #FX_COIN
        jmp sfx_play
+       cmp #C_SPIKE
        beq player_die
        lda act_yh,x                    ; fallen out of the bottom?
        bmi +
        bne player_die
        lda act_yl,x
        cmp #LV_H * 16 + 24
        bcs player_die
+       rts

player_die:
        ldx #0
        lda start_x
        sta act_xl
        lda start_x+1
        sta act_xh
        lda start_y
        sta act_yl
        sta act_pyl
        lda start_y+1
        sta act_yh
        sta act_pyh
        lda #0
        sta act_xf
        sta act_yf
        sta act_vxl
        sta act_vxh
        sta act_vyl
        sta act_vyh
        jsr pl_reset
        inc deaths
        lda #FX_HURT
        jsr sfx_play
        ldx act_cur
        rts

walker_tick:
        lda #<WALK_SPEED
        sta act_speed
        lda #>WALK_SPEED
        sta act_speed+1
        jsr act_walk
        lda frame_count                 ; two walking frames
        and #$10
        beq +
        lda #SPR_SET
+       sta act_anim,x
        lda act_yh,x                    ; fallen into a pit: gone
        bne l_wt_gone
        lda act_yl,x
        cmp #LV_H * 16 + 24
        bcs l_wt_gone
        ldy #0                          ; against the player
        jsr act_stomp
        cmp #1
        beq l_wt_stomped
        cmp #2
        beq player_die
        rts
l_wt_stomped:
        jsr act_free
        inc stomps
        lda #<($10000 - STOMP_BOUNCE)   ; the player bounces (higher with fire held)
        sta act_vyl
        lda #>($10000 - STOMP_BOUNCE)
        sta act_vyh
        lda act_flags
        and #~ACTF_GROUND & $ff
        sta act_flags
        lda #1
        sta pl_jumping
        lda #FX_STOMP
        jmp sfx_play
l_wt_gone:
        jmp act_free

; a coin: count it and show it in the status bar
add_coin:
        lda coins
        cmp #40
        bcs +
        tax
        ldy #24
        lda #<(TILE_CHAR + T_HUDCOIN * 4)
        sta rrb_char
        lda #>(TILE_CHAR + T_HUDCOIN * 4)
        sta rrb_char+1
        lda #0
        sta rrb_cflags
        sta rrb_ccol
        jsr rrb_bg_set
+       inc coins
        ldx act_cur
        rts

;---------------------------------------------------------------------------------------
; put_tile: A = metatile (T_NONE: empty) into the character map at cell tc_cx, tc_cy
;---------------------------------------------------------------------------------------
put_tile:
        sta tmp2
        lda tc_cx                       ; TM_MAP + cy * (MAP_W * 4) + cx * 4
        sta tmp0
        lda tc_cx+1
        sta tmp1
        asl tmp0
        rol tmp1
        asl tmp0
        rol tmp1
        lda tc_cy
        asl a
        asl a                           ; cy * 1024 = (cy * 4) << 8
        .cerror MAP_W * 4 != 1024, "put_tile assumes 256-character rows"
        clc
        adc tmp1
        sta tmp1
        clc
        lda #<TM_MAP
        adc tmp0
        sta ptr0
        lda #>TM_MAP
        adc tmp1
        sta ptr0+1
        lda #`TM_MAP
        adc #0
        sta ptr0+2
        lda #TM_MAP >> 24
        adc #0
        sta ptr0+3
        lda tmp2
        cmp #T_NONE
        bne +
        lda #<RRB_BLANK
        sta tmp0
        lda #>RRB_BLANK
        sta tmp1
        lda #0                          ; all four the blank character
        bra l_pt_write
+       asl a
        asl a
        clc
        adc #<TILE_CHAR
        sta tmp0
        lda #>TILE_CHAR
        adc #0
        sta tmp1
        lda #1                          ; four consecutive characters
l_pt_write:
        sta tmp3
        ldz #0
        jsr l_pt_char                   ; top left, top right
        jsr l_pt_char
        clc
        lda ptr0
        adc #<(MAP_W * 2 - 4)
        sta ptr0
        lda ptr0+1
        adc #>(MAP_W * 2 - 4)
        sta ptr0+1
        lda ptr0+2
        adc #0
        sta ptr0+2
        jsr l_pt_char                   ; bottom left, bottom right
        jsr l_pt_char
        ldz #0
        rts
l_pt_char:
        lda tmp0
        sta [ptr0],z
        inz
        lda tmp1
        sta [ptr0],z
        inz
        lda tmp3
        beq +
        inc tmp0
+       rts

;---------------------------------------------------------------------------------------
; build_level: the level text into the collision map, the character map and actors
;---------------------------------------------------------------------------------------
build_level:
        lda #<LV_W
        sta tc_w
        lda #>LV_W
        sta tc_w+1
        lda #LV_H
        sta tc_h
        jsr tc_init
        lda #<MAP_W
        sta tm_w
        lda #>MAP_W
        sta tm_w+1
        jsr act_clear
        lda #TY_PLAYER                  ; first, so it is slot 0
        jsr act_spawn
        lda #<level_rows
        sta lv_ptr
        lda #>level_rows
        sta lv_ptr+1
        lda #0
        sta tc_cy
l_bl_row:
        lda #0
        sta tc_cx
        sta tc_cx+1
l_bl_cell:
        ldy #0
        lda (lv_ptr),y
        ldx #l_bl_n - 1
-       cmp l_bl_char,x
        beq +
        dex
        bpl -
        ldx #0                          ; anything else: empty
+       lda l_bl_tile,x
        cmp #T_GROUND                   ; ground under ground or a slope is dirt
        bne l_bl_put
        lda tc_cy
        beq l_bl_top
        sec
        lda lv_ptr
        sbc #<LV_W
        sta tmp6
        lda lv_ptr+1
        sbc #>LV_W
        sta tmp6+1
        lda (tmp6),y
        cmp #'#'
        beq l_bl_dirt
        cmp #'/'
        beq l_bl_dirt
        cmp #'\'
        bne l_bl_top
l_bl_dirt:
        lda #T_DIRT
        bra l_bl_put
l_bl_top:
        lda #T_GROUND
l_bl_put:
        pha
        lda l_bl_cell_v,x
        jsr tc_set
        pla
        jsr put_tile
        ldy #0
        lda (lv_ptr),y
        cmp #'P'
        beq l_bl_player
        cmp #'E'
        beq l_bl_walker
        cmp #'e'
        beq l_bl_careful
l_bl_next:
        inw lv_ptr
        inc tc_cx
        lda tc_cx
        cmp #LV_W
        bne l_bl_cell
        inc tc_cy
        lda tc_cy
        cmp #LV_H
        bne l_bl_row
        rts
l_bl_player:
        jsr l_bl_pos
        lda act_nx
        sta start_x
        sta act_xl
        lda act_nx+1
        sta start_x+1
        sta act_xh
        lda act_ny
        sta start_y
        sta act_yl
        sta act_pyl
        lda act_ny+1
        sta start_y+1
        sta act_yh
        sta act_pyh
        bra l_bl_next
l_bl_walker:
        jsr l_bl_pos
        lda #TY_WALKER
        jsr act_spawn
        bra l_bl_next
l_bl_careful:
        jsr l_bl_pos
        lda #TY_CAREFUL
        jsr act_spawn
        bra l_bl_next
; act_nx = cx * 16, act_ny = (cy + 1) * 16 (feet on the cell's bottom)
l_bl_pos:
        lda tc_cx
        sta act_nx
        lda #0
        sta act_nx+1
        ldx #4
-       asl act_nx
        rol act_nx+1
        dex
        bne -
        lda tc_cy
        inc a
        sta act_ny
        lda #0
        sta act_ny+1
        ldx #4
-       asl act_ny
        rol act_ny+1
        dex
        bne -
        rts

l_bl_char:      .text " #B=/\^o"
l_bl_n          = * - l_bl_char
l_bl_cell_v:    .byte 0, 1, C_BLOCK, 2, C_SLOPE_R, C_SLOPE_L, C_SPIKE, C_COIN
l_bl_tile:      .byte T_NONE, T_GROUND, T_BLOCK, T_ONEWAY, T_SLOPE_R, T_SLOPE_L, T_SPIKE, T_COIN

; slope profiles: the surface's row in each pixel column (lib/game/tilecoll.asm)
slope_tab:
        .byte range(15, -1, -1)         ; profile 0 "/": 15 .. 0
        .byte range(16)                 ; profile 1 "\": 0 .. 15

;---------------------------------------------------------------------------------------
; graphics, palette, sound set-up
;---------------------------------------------------------------------------------------
load_gfx:
        lda #<tile_pix                  ; metatiles into chip RAM
        sta ptr1
        lda #>tile_pix
        sta ptr1+1
        lda #0
        sta ptr1+2
        sta ptr1+3
        sta ptr2+3
        lda #<TILE_GFX
        sta ptr2
        lda #>TILE_GFX
        sta ptr2+1
        lda #`TILE_GFX
        sta ptr2+2
        lda #<(tile_pix_end - tile_pix)
        sta tmp5
        lda #>(tile_pix_end - tile_pix)
        sta tmp5+1
        jsr dma_copy_far
        ldx #0                          ; four 16x16 pictures -> rrb_make_shifts sets
l_lg_obj:
        stx l_lg_i
        lda l_lg_src_lo,x
        sta ptr0
        lda l_lg_src_hi,x
        sta ptr0+1
        lda #0
        sta ptr0+2
        sta ptr0+3
        sta ptr1+3
        lda l_lg_dst_lo,x
        sta ptr1
        lda l_lg_dst_hi,x
        sta ptr1+1
        lda #`SPR_GFX
        sta ptr1+2
        lda #2
        sta rrb_obj_h
        lda #0
        sta rrb_shift_add
        jsr rrb_make_shifts
        ldx l_lg_i
        inx
        cpx #4
        bne l_lg_obj
        rts
l_lg_i:         .byte 0
l_lg_src_lo:    .byte <pic_player_r, <pic_player_l, <pic_walker_a, <pic_walker_b
l_lg_src_hi:    .byte >pic_player_r, >pic_player_l, >pic_walker_a, >pic_walker_b
l_lg_dst_lo:    .byte <(SPR_GFX + range(4) * SPR_SET * 64)
l_lg_dst_hi:    .byte >(SPR_GFX + range(4) * SPR_SET * 64)

set_palette:
        ldx #15
-       lda pal_r,x
        sta $d110,x
        lda pal_g,x
        sta $d210,x
        lda pal_b,x
        sta $d310,x
        dex
        bpl -
        rts
;               16 sky  17 grass 18 dkgrn 19 dirt 20 dkdirt 21 block 22 dkblk 23 wood
;               24 grey 25 white 26 red   27 dkred 28 blue  29 skin   30 black 31 gold
PAL_R = [110, 60, 30, 170, 120, 240, 180, 200, 150, 255, 210, 110, 40, 250, 10, 255]
PAL_G = [160, 200, 130, 110, 70, 190, 110, 150, 150, 255, 50, 40, 80, 200, 10, 220]
PAL_B = [255, 60, 40, 50, 30, 40, 20, 90, 160, 255, 40, 30, 220, 150, 10, 0]
NIB     .function v
        .endf ((v & 15) << 4) | (v >> 4)
pal_r:  .for v in PAL_R
        .byte NIB(v)
        .endfor
pal_g:  .for v in PAL_G
        .byte NIB(v)
        .endfor
pal_b:  .for v in PAL_B
        .byte NIB(v)
        .endfor

;                 jump  coin  stomp bump  hurt
sfx_voice:  .byte 0,    0,    0,    0,    0
sfx_wave:   .byte $41,  $11,  $81,  $81,  $21
sfx_fhi:    .byte $10,  $40,  $08,  $04,  $20
sfx_fstep:  .byte $02,  $00,  $ff,  $00,  $fe
sfx_len:    .byte 10,   12,   8,    6,    30
sfx_ad:     .byte $08,  $08,  $08,  $08,  $0a
sfx_sr:     .byte $80,  $a8,  $80,  $60,  $a8
sfx_prio:   .byte 0,    1,    1,    1,    2

; a looping two-voice tune (lib/sound/sid.asm song format): note = octave * 12 + semitone + 1
N_C2 = 25
N_F2 = 30
N_G2 = 32
N_A2 = 34
N_D4 = 51
N_E4 = 53
N_F4 = 54
N_G4 = 56
N_A4 = 58
N_B4 = 60
N_C5 = 61
song:
        .byte 2
        .byte $41, $09, $40, $08        ; lead: pulse, short pluck
        .byte $11, $08, $a0, $00        ; bass: triangle
        .word song_loop
song_loop:
        .byte 10, N_C5, N_C2,  10, N_G4, $ff,  10, N_E4, $ff,  10, N_G4, $ff
        .byte 10, N_A4, N_F2,  10, N_F4, $ff,  10, N_C5, $ff,  10, N_A4, $ff
        .byte 10, N_B4, N_G2,  10, N_G4, $ff,  10, N_D4, $ff,  10, N_G4, $ff
        .byte 10, N_C5, N_C2,  10, 0, $ff,     20, N_E4, N_A2, 20, 0, 0
        .byte 0

;---------------------------------------------------------------------------------------
; pictures, made by the assembler. Colour numbers are palette entries (0 = see-through).
;---------------------------------------------------------------------------------------
DIRT    .function x, y
        .endf ((x * 5 + y * 3) % 7 == 0) ? 20 : 19
F_GROUND .function x, y
        .endf (y < 2) ? 17 : ((y < 4) ? 18 : DIRT(x, y))
F_DIRT  .function x, y
        .endf DIRT(x, y)
F_BLOCK .function x, y
        .endf (x == 0 || y == 0 || x == 15 || y == 15) ? 30 : ((x == 1 || y == 1) ? 25 : (((x == 4 || x == 11) && (y == 4 || y == 11)) ? 22 : 21))
F_USED  .function x, y
        .endf (x == 0 || y == 0 || x == 15 || y == 15) ? 30 : 22
F_ONEWAY .function x, y
        .endf (y == 0) ? 25 : ((y < 3) ? 23 : ((y == 3) ? 20 : 0))
F_SPIKE .function x, y
        .endf (y >= 2 + 2 * abs(2 * (x % 8) - 7)) ? (((x % 8) < 4) ? 25 : 24) : 0
SLOPE   .function x, y, s
        .endf (y < s) ? 0 : ((y < s + 2) ? 17 : DIRT(x, y))
F_SLOPE_R .function x, y
        .endf SLOPE(x, y, 15 - x)
F_SLOPE_L .function x, y
        .endf SLOPE(x, y, x)
F_COIN  .function x, y
        .endf ((2 * x - 15) ** 2 + (2 * y - 15) ** 2 <= 100) ? 31 : (((2 * x - 15) ** 2 + (2 * y - 15) ** 2 <= 160) ? 22 : 0)
F_HUDCOIN .function x, y
        .endf (x > 7 || y > 7) ? 0 : (((2 * x - 7) ** 2 + (2 * y - 7) ** 2 <= 30) ? 31 : (((2 * x - 7) ** 2 + (2 * y - 7) ** 2 <= 49) ? 22 : 0))

; a 16x16 metatile as 4 FCM characters: top left, top right, bottom left, bottom right
METATILE .macro f
        .for c in range(4)
        .for y in range(8)
        .for x in range(8)
        .byte \f((c & 1) * 8 + x, (c >> 1) * 8 + y)
        .endfor
        .endfor
        .endfor
.endmacro

tile_pix:                               ; in T_* order
        #METATILE F_GROUND
        #METATILE F_DIRT
        #METATILE F_BLOCK
        #METATILE F_USED
        #METATILE F_ONEWAY
        #METATILE F_SPIKE
        #METATILE F_SLOPE_R
        #METATILE F_SLOPE_L
        #METATILE F_COIN
        #METATILE F_HUDCOIN
tile_pix_end:

P_PLAYER .function x, y
        .endf (y < 2) ? ((x >= 4 && x <= 11) ? 28 : 0) : ((y <= 6) ? ((x >= 4 && x <= 11) ? ((x == 9 && y >= 3 && y <= 4) ? 30 : 29) : 0) : ((y <= 12) ? ((x >= 3 && x <= 12) ? ((y == 10) ? 30 : 28) : 0) : (((x >= 4 && x <= 6) || (x >= 9 && x <= 11)) ? 30 : 0)))
BLOB    .function x, y
        .endf (y >= 3 && y <= 12 && ((2 * x - 15) / 15.0) ** 2 + ((y - 10) / 7.0) ** 2 <= 1)
EYE     .function x, y
        .endf (y == 7 || y == 8) && (x == 5 || x == 6 || x == 9 || x == 10)
P_WALKER .function x, y, f
        .endf EYE(x, y) ? ((x == 6 || x == 10) ? 30 : 25) : (BLOB(x, y) ? 26 : ((y >= 13) ? (((f == 0 && ((x >= 2 && x <= 6) || (x >= 9 && x <= 13))) || (f == 1 && ((x >= 1 && x <= 5) || (x >= 10 && x <= 14)))) ? 27 : 0) : 0))

PICTURE .macro expr
        .for y in range(16)
        .for x in range(16)
        .byte \expr
        .endfor
        .endfor
.endmacro

pic_player_r:   #PICTURE P_PLAYER(x, y)
pic_player_l:   #PICTURE P_PLAYER(15 - x, y)
pic_walker_a:   #PICTURE P_WALKER(x, y, 0)
pic_walker_b:   #PICTURE P_WALKER(x, y, 1)

;---------------------------------------------------------------------------------------
; the level: LV_H rows of LV_W cells
;   ' ' empty  '#' ground  'B' ? block  '=' one-way platform  '/' '\' slopes (on ground)
;   '^' spikes  'o' coin  'P' player start  'E' walker  'e' careful walker
;---------------------------------------------------------------------------------------
level_rows:
        .text "                                                                                                                               #"
        .text "                                                                                                                               #"
        .text "                                                                                                                               #"
        .text "                                                      oooo                                                                     #"
        .text "                                                     ======                                                                    #"
        .text "                                      ooo                              oo                                                      #"
        .text "                      oo          BBB          oooo                      e           oooo           B=B=                       #"
        .text "     ooo                                      ======                  ########    /########\                                   #"
        .text "                     /##\                                                        /##########\                                  #"
        .text "  P                 /####\                        E            ^^^              /############\     E      E           e        #"
        .text "######################################   #####################################################################   ###############"
        .text "######################################   #####################################################################   ###############"
        .cerror * - level_rows != LV_W * LV_H, "level_rows must be LV_H rows of LV_W characters"

;---------------------------------------------------------------------------------------
        .include "lib/core/system.asm"
        .include "lib/core/dma.asm"
        .include "lib/input/input.asm"
        .include "lib/video/rrb.asm"
        .include "lib/game/tilemap.asm"
        .include "lib/game/tilecoll.asm"
        .include "lib/game/actors.asm"
        .include "lib/game/plat.asm"
        .include "lib/sound/sid.asm"

        .dsection bss
        .cerror * > $cfff, "program overflows into I/O space at $D000"
