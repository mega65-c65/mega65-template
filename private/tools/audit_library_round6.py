"""Sixth library audit: map-edge patrols, help topics and documented audio formats.

audio_documented_signed reads the signed looping control byte from audio.asm's header."""
import sys

import audit_library_round4 as runner
from audit_library_round2 import point
from audit_library_round3 import word
from audit_library_round5 import TUI_MODULES, TUI_DEFS

ROOT=runner.ROOT
OUT=ROOT/'private/temp/audit-round6'
CORE=runner.CORE
CASES={}

for topic in (63,64):
    body='''        jsr tui_init
        jsr tui_event_init
        lda #1
        sta tui_dbg_q
        lda #$1b
        sta tui_dbg_q+1
        lda #0
        sta tui_dbg_q+2
        sta tui_dbg_pos
        lda #3
        sta tui_dbg_len
        lda #<audit_topics
        ldx #>audit_topics
''' + f'        ldy #{topic}\n        jsr tui_help\n'
    data='''audit_topics:
        .for audit_topic = 0, audit_topic < 63, audit_topic += 1
        .word audit_first, audit_text
        .next
        .word audit_63, audit_text
        .word audit_64, audit_text
audit_first: .null "FIRST"
audit_63: .null "TOPIC63"
audit_64: .null "TOPIC64"
audit_text: .null "Help text"
'''
    CASES[f'help_topic_{topic}']=dict(modules=TUI_MODULES+['tui/tui_help'],
        defines=TUI_DEFS,body=body,data=data,
        checks=['peek l_hp_title 8',f'expect @(l_hp_title+6) == ${ord(str(topic)[-1]):02x}',
                f'expect @l_hp_topic == ${topic:02x}'])

ACTOR_TYPES='''act_t_w: .byte 0, 12
act_t_h: .byte 0, 16
act_t_flags: .byte 0, ACTF_GROUND | ACTF_LEFT
act_t_upd_lo: .byte 0, 0
act_t_upd_hi: .byte 0, 0
act_t_drw_lo: .byte 0, 0
act_t_drw_hi: .byte 0, 0
act_t_char_lo: .byte 0, 0
act_t_char_hi: .byte 0, 0
act_t_rows: .byte 0, 2
audit_facing: .byte $ff
'''
for wall in (False,True):
    body=word('tc_w',4)+'''        lda #4
        sta tc_h
        jsr tc_init
''' + point('ptr1','audit_map')+point('ptr2','TC_MAP')+word('tmp5',16)+'''
        jsr dma_copy_far
        jsr act_clear
''' + word('act_nx',16 if wall else 0)+word('act_ny',48)+'''
        lda #1
        jsr act_spawn
''' + word('act_speed',256)+'''
        jsr act_walk
        lda act_flags,x
        and #ACTF_LEFT
        sta audit_facing
'''
    data=ACTOR_TYPES+f'audit_map: .fill 8, 0\n        .byte {1 if wall else 0}, 0, 0, 0\n        .fill 4, 1\n'
    CASES['patrol_internal_wall_control' if wall else 'patrol_left_edge']=dict(
        modules=CORE+['video/rrb','game/tilemap','game/tilecoll','game/actors'],
        defines='RRB_COLS = 41\nTC_MAX_ROWS = 4\n',body=body,data=data,
        checks=['peek act_flags 1','peek act_vxh 1',
                'expect @audit_facing == 0','expect @act_vxl == 0',
                'expect @act_vxh == 0'])

left=CASES['patrol_left_edge']
CASES['patrol_right_edge_control']={**left,
    'body':left['body'].replace(word('act_nx',0),word('act_nx',52)),
    'data':left['data'].replace('ACTF_GROUND | ACTF_LEFT','ACTF_GROUND'),
    'checks':['expect @audit_facing == $10','expect @act_vxl == 0','expect @act_vxh == 0']}

# The signed looping control byte as audio.asm's header documents it (was $E2, which is
# unsigned: this case failed until the header was corrected to $C2).
import re
_doc=(ROOT/'src/lib/sound/audio.asm').read_text(encoding='utf-8')
DOC_SIGNED_LOOP=int(re.search(r'\$([0-9A-Fa-f]{2}) looping signed',_doc).group(1),16)

for name,control,silence in [('audio_documented_signed',DOC_SIGNED_LOOP,0),
                            ('audio_signed_control',0xc2,0),
                            ('audio_unsigned_control',0xe2,128)]:
    body='''        jsr audio_init
        lda #<audit_silence
        sta aud_addr
        lda #>audit_silence
        sta aud_addr+1
        lda #0
        sta aud_addr+2
''' + word('aud_len',64)+'''
        lda #$d7
        sta aud_rate
        lda #$11
        sta aud_rate+1
        lda #0
        sta aud_rate+2
''' + f'        lda #${control:02x}\n        sta aud_ctrl\n'+'''
        ldx #0
        jsr audio_play
        jsr wait_frame
        jsr wait_frame
        jsr wait_frame
        lda #8
        sta MIX_SEL                     ; digital left, before output DC filtering
        ldy #40
-       lda frame_count                 ; idle memory reads also let audio DMA run
        dey
        bne -
        lda $d6fc
        sta audit_sample
        lda $d6fd
        sta audit_sample+1
'''
    CASES[name]=dict(modules=CORE+['sound/audio'],body=body,
        data=f'audit_sample: .word 0\naudit_silence: .fill 64, {silence}\n',
        checks=['peek audit_sample 2','expect @audit_sample == 0',
                'expect @(audit_sample+1) == 0'])


if __name__=='__main__':
    runner.OUT=OUT
    runner.CASES=CASES
    sys.exit(runner.main())
