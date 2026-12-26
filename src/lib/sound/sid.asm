;=======================================================================================
; lib/sound/sid.asm - simple SID sound effects (from mega-dust). One voice per effect class;
; each effect is a waveform, start pitch, per-frame pitch slide, length and envelope.
;
;   sid_init       SID 1 silent, full volume (and SID_MIRROR, and MUS_SID / MUS_MIRROR when
;                  the music has a SID of its own)
;   sfx_play       A = effect number (index into the sfx_* tables). With SFX_PRIO = 1 an
;                  effect doesn't cut off a playing one of higher sfx_prio on its voice
;                  (carry set: not played), so a 1-up jingle isn't lost under a jump
;   sfx_frame      call once a frame (from the IRQ hook), or once a lib/core/system.asm
;                  tick50 tick for the same length on PAL and NTSC
;
; Edit the tables for your game (or define SFX_TABLES_OWN = 1 and supply your own
; sfx_voice .. sfx_sr with SFX_COUNT entries, and sfx_prio with SFX_PRIO = 1).
;
; Music: a small sequencer for 1-3 voices (from the mega65-smb3 port's sound.asm).
;   mus_play       A/X = song address (low/high, bank 0): starts it
;   mus_stop       silence its voices (only the song's own: effects may use the rest)
;   mus_tick       call once a tick: once a frame on PAL, or on lib/core/system.asm tick50
;                  ticks so songs keep their tempo on NTSC
;   mus_live       non-zero while a song plays (a jingle without a loop ends by itself:
;                  wait for mus_live = 0 before going on)
; A song:
;   .byte voices                          1-3
;   .byte wave, ad, sr, pulse_hi          once per voice (wave with the gate bit, e.g. $41)
;   .word loop                            address to go on from after the end; 0 = stop
;   .byte frames, note, note ...          events: frames until the next event (1-255),
;                                         then a note per voice: 1-94 = semitones from C0
;                                         (note = octave * 12 + semitone + 1: C4 = 49,
;                                         A4 = 58), 0 = rest (gate off), $FF = hold
;   .byte 0                               end
; Voices are MUS_VOICE0, MUS_VOICE0 + 1 ... (0-2) of the SID at MUS_SID; keep effects off
; them (sfx_voice), or put the music on another SID (MUS_SID = $D420; SID 1 and 2 are
; panned to opposite speakers, so use MUS_MIRROR for both).
;=======================================================================================

        .weak
SFX_TABLES_OWN  = 0
SFX_PRIO        = 0                     ; 1: sfx_prio decides which effect keeps a voice
SID_MIRROR      = 0                     ; a second SID's address: every write goes there too
MUS_SID         = SID1                  ; (SID 1 and 2 are panned to opposite speakers)
MUS_MIRROR      = SID_MIRROR
MUS_VOICE0      = 1                     ; first music voice
SID_CLOCK       = 985248                ; SID clock for the note table (PAL C64 rate)
        .endweak

        .if !SFX_TABLES_OWN
SFX_SHOT        = 0
SFX_EXPLODE     = 1
SFX_BIGBOOM     = 2
SFX_PICKUP      = 3
SFX_HIT         = 4
SFX_CHARGE      = 5
SFX_DIE         = 6
;               shot  expl  big   pick  hit   charge die
sfx_voice:  .byte 0,    7,    7,    14,   14,   0,     7     ; voice register offset
sfx_wave:   .byte $41,  $81,  $81,  $11,  $21,  $41,   $81   ; waveform + gate
sfx_fhi:    .byte $30,  $10,  $08,  $20,  $40,  $08,   $0c   ; start pitch (high byte)
sfx_fstep:  .byte $fd,  $ff,  $00,  $02,  $f8,  $01,   $ff   ; signed slide per frame
sfx_len:    .byte 6,    20,   40,   16,   4,    30,    50    ; frames
sfx_ad:     .byte $08,  $09,  $0b,  $08,  $00,  $0a,   $0c
sfx_sr:     .byte $80,  $f9,  $fb,  $a8,  $a0,  $a8,   $fc
        .if SFX_PRIO
sfx_prio:   .byte 0,    1,    2,    1,    0,    0,     3     ; higher keeps its voice
        .endif
        .endif

l_sfx_timer: .fill 3
l_sfx_cur:   .fill 3
l_sfx_freq:  .fill 3
l_sfx_vidx:  .byte 0,0,0,0,0,0,0,1,0,0,0,0,0,0,2
l_sfx_voffs: .byte 0, 7, 14

L_SID_W .macro
        sta SID1+\1,x
        .if SID_MIRROR
        sta SID_MIRROR+\1,x
        .endif
.endmacro

sid_init:
        ldx #$18
        lda #0
-       sta SID1,x
        .if SID_MIRROR
        sta SID_MIRROR,x
        .endif
        dex
        bpl -
        lda #$0f
        sta SID1+$18
        .if SID_MIRROR
        sta SID_MIRROR+$18
        .endif
        .if MUS_SID != SID1 && MUS_SID != SID_MIRROR
        ldx #$18                        ; the music's own SID(s) too
        lda #0
-       sta MUS_SID,x
        .if MUS_MIRROR
        sta MUS_MIRROR,x
        .endif
        dex
        bpl -
        lda #$0f
        sta MUS_SID+$18
        .if MUS_MIRROR
        sta MUS_MIRROR+$18
        .endif
        .endif
        rts

; A = effect: play it (carry set if a higher-priority effect kept the voice). Keeps X.
sfx_play:
        phx
        jsr l_sfx_play
        plx
        rts
l_sfx_play:
        tay
        ldx sfx_voice,y
        lda l_sfx_vidx,x
        tax
        .if SFX_PRIO
        lda l_sfx_timer,x               ; a higher-priority effect still playing?
        beq +
        phx
        lda l_sfx_cur,x
        tax
        lda sfx_prio,x
        plx
        cmp sfx_prio,y
        beq +
        bcc +
        sec
        rts
+
        .endif
        tya
        sta l_sfx_cur,x
        lda sfx_len,y
        sta l_sfx_timer,x
        lda sfx_fhi,y
        sta l_sfx_freq,x
        ldx sfx_voice,y
        lda #0
        #L_SID_W 4                      ; gate off to retrigger
        #L_SID_W 0
        #L_SID_W 2
        lda sfx_fhi,y
        #L_SID_W 1
        lda #$08
        #L_SID_W 3                      ; pulse width
        lda sfx_ad,y
        #L_SID_W 5
        lda sfx_sr,y
        #L_SID_W 6
        lda sfx_wave,y
        #L_SID_W 4
        clc
        rts

sfx_frame:
        ldx #0
l_sf_v:
        lda l_sfx_timer,x
        beq l_sf_next
        dec l_sfx_timer,x
        ldy l_sfx_cur,x
        lda l_sfx_voffs,x
        taz
        lda l_sfx_timer,x
        bne +
        phx                             ; release
        tza
        tax
        lda sfx_wave,y
        and #$fe
        #L_SID_W 4
        plx
        bra l_sf_next
+       clc
        lda l_sfx_freq,x
        adc sfx_fstep,y
        sta l_sfx_freq,x
        phx
        pha
        tza
        tax
        pla
        #L_SID_W 1
        plx
l_sf_next:
        inx
        cpx #3
        bne l_sf_v
        rts

;---------------------------------------------------------------------------------------
; music
;---------------------------------------------------------------------------------------
mus_live:       .byte 0
l_mus_pos:      .word 0                 ; next event
l_mus_loop:     .word 0
l_mus_time:     .byte 0
l_mus_nv:       .byte 0                 ; voices
l_mus_wave:     .fill 3
l_mus_v:        .byte 0
        ; note n (1-94): pitch of semitone n - 1 above C0 (16.3516 Hz)
l_mus_flo:      .byte 0
        .for n in range(94)
        .byte <round(16.3516 * 2 ** (n / 12.0) * 16777216 / SID_CLOCK)
        .endfor
l_mus_fhi:      .byte 0
        .for n in range(94)
        .byte >round(16.3516 * 2 ** (n / 12.0) * 16777216 / SID_CLOCK)
        .endfor

L_MUS_W .macro
        sta MUS_SID+\1,x
        .if MUS_MIRROR
        sta MUS_MIRROR+\1,x
        .endif
.endmacro

; read the song byte at l_mus_pos into A and step on (keeps X, Y)
l_mus_byte:
        lda l_mus_pos
        sta l_mus_rd+1
        lda l_mus_pos+1
        sta l_mus_rd+2
l_mus_rd:
        lda $ffff
        inc l_mus_pos
        bne +
        inc l_mus_pos+1
+       rts

mus_play:
        sta l_mus_pos
        stx l_mus_pos+1
        jsr mus_stop
        jsr l_mus_byte
        sta l_mus_nv
        ldy #0
l_mp_voice:
        tya                             ; register offset = (MUS_VOICE0 + voice) * 7
        clc
        adc #MUS_VOICE0
        sta l_mus_v
        asl a
        asl a
        asl a
        sec
        sbc l_mus_v
        tax
        jsr l_mus_byte
        sta l_mus_wave,y
        jsr l_mus_byte
        #L_MUS_W 5
        jsr l_mus_byte
        #L_MUS_W 6
        jsr l_mus_byte
        #L_MUS_W 3
        lda #0
        #L_MUS_W 2
        iny
        cpy l_mus_nv
        bne l_mp_voice
        jsr l_mus_byte
        sta l_mus_loop
        jsr l_mus_byte
        sta l_mus_loop+1
        lda #1
        sta l_mus_time
        sta mus_live
        rts

mus_stop:                               ; gate off the song's own voices only
        lda #0
        sta mus_live
        ldy l_mus_nv
        beq l_ms_done                   ; no song yet
        ldy #0
-       tya
        clc
        adc #MUS_VOICE0
        sta l_mus_v
        asl a
        asl a
        asl a
        sec
        sbc l_mus_v
        tax
        lda #0
        #L_MUS_W 4
        iny
        cpy l_mus_nv
        bne -
l_ms_done:
        rts

mus_tick:
        lda mus_live
        beq l_mt_done
        dec l_mus_time
        bne l_mt_done
l_mt_event:
        jsr l_mus_byte
        cmp #0
        bne l_mt_notes
        lda l_mus_loop+1                ; the end: loop or stop
        beq mus_stop
        sta l_mus_pos+1
        lda l_mus_loop
        sta l_mus_pos
        bra l_mt_event
l_mt_notes:
        sta l_mus_time
        ldy #0
l_mt_voice:
        tya
        clc
        adc #MUS_VOICE0
        sta l_mus_v
        asl a
        asl a
        asl a
        sec
        sbc l_mus_v
        tax
        jsr l_mus_byte
        cmp #$ff
        beq l_mt_next                   ; hold
        cmp #0
        bne +
        lda l_mus_wave,y                ; rest: gate off
        and #$fe
        #L_MUS_W 4
        bra l_mt_next
+       phy
        tay
        lda l_mus_flo,y
        #L_MUS_W 0
        lda l_mus_fhi,y
        #L_MUS_W 1
        ply
        lda l_mus_wave,y                ; retrigger: gate off, then on
        and #$fe
        #L_MUS_W 4
        lda l_mus_wave,y
        #L_MUS_W 4
l_mt_next:
        iny
        cpy l_mus_nv
        bne l_mt_voice
l_mt_done:
        rts
