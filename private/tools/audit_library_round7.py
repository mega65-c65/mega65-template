"""Seventh library audit: long console/help strings and offset framebuffer caches.

The cache_1000_* cases (FB0/FB1 = $41000/$51000) became one check that such a build is
refused: video_fcm now requires bank-aligned framebuffers (blit, vblit, fcm_text and
fcm_cache all address a buffer as fb_bank + offset)."""
import sys

import audit_library_round4 as runner
from audit_library_round2 import point
from audit_library_round5 import TUI_MODULES, TUI_DEFS
from audit_library_round3 import word

ROOT=runner.ROOT
OUT=ROOT/'private/temp/audit-round7'
CORE=runner.CORE
CASES={}

for count in (254,255):
    body='''        lda #40
        jsr text_init
        lda #1
        sta audit_started
''' + f'        #PRINT "{"A"*count}"\n'
    CASES[f'print_inline_{count}']=dict(modules=CORE+['video/text'],body=body,
        data='audit_started: .byte 0\n',checks=['expect @audit_started == 1'])

CASES['puts_255_control']=dict(modules=CORE+['video/text'],body='''
        lda #40
        jsr text_init
        lda #<audit_string
        ldx #>audit_string
        jsr puts
''',data='audit_string: .fill 255, $41\n        .byte 0\n',checks=[])

for count in (255,256):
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
        lda #1
        sta audit_started
        lda #<audit_topics
        ldx #>audit_topics
        ldy #0
        jsr tui_help
'''
    CASES[f'help_line_{count}']=dict(modules=TUI_MODULES+['tui/tui_help'],
        defines=TUI_DEFS,body=body,data=f'''audit_started: .byte 0
audit_topics: .word audit_title, audit_text
audit_title: .null "Audit"
audit_text: .fill {count}, $41
        .byte 0
''',checks=['expect @audit_started == 1'])

for offset in (0,):
    for back in (0,1):
        start=0x40000+offset+back*0x10000
        body='''        jsr fcm_init
''' + f'        lda #{back}\n        sta back_buf\n        jsr fcm_set_target\n'+'''
        lda #3
        jsr fcm_clear
        lda #7
        jsr cache_restore
        lda #0
        rol
        sta audit_miss
        jsr cache_save
        lda #0
        jsr fcm_clear
        lda #7
        jsr cache_restore
        lda #0
        rol
        sta audit_hit
        jsr fcm_present
'''
        checks=['expect @audit_miss == 1','expect @audit_hit == 0',
                f'expect mem ${start:x} 03',f'expect mem ${start+51200-1:x} 03']
        if offset:
            guard=start-offset
            def guard_value(value):
                return point('ptr0',f'${guard:x}')+f'        ldz #0\n        lda #${value:x}\n        sta [ptr0],z\n'
            body=body.replace('        lda #7\n        jsr cache_restore\n',
                              guard_value(0xaa)+'        lda #7\n        jsr cache_restore\n',1)
            body=body.replace('        jsr cache_save\n        lda #0\n        jsr fcm_clear\n',
                              '        jsr cache_save\n        lda #0\n        jsr fcm_clear\n'+guard_value(0xbb))
            checks.append(f'expect mem ${guard:x} bb')
        CASES[f'cache_{offset:x}_buffer{back}']=dict(
            modules=CORE+['video/video_fcm','draw/fcm_cache'],
            defines=f'FB_ROWS = 20\nFB0 = ${0x40000+offset:x}\nFB1 = ${0x50000+offset:x}\n',
            body=body,data='audit_miss: .byte 0\naudit_hit: .byte 1\n',
            checks=checks)

for driver in ('mouse','amouse'):
    for limit in (254,255):
        centre=(limit+1)//2
        CASES[f'{driver}_max_x_{limit}']=dict(modules=CORE+[f'input/{driver}'],
            defines=f'{driver.upper()}_MAX_X = {limit}\n',
            body=f'        jsr {driver}_init\n        jsr {driver}_poll\n',
            checks=[f'peek {driver}_x 2',f'expect @{driver}_x == ${centre&255:02x}',
                    f'expect @({driver}_x+1) == ${centre>>8:02x}'])

for limit in (254,255):
    centre=(limit+1)//2
    CASES[f'mouse_max_y_{limit}']=dict(modules=CORE+['input/mouse'],
        defines=f'MOUSE_MAX_Y = {limit}\n',body='        jsr mouse_init\n        jsr mouse_poll\n',
        checks=['peek mouse_y 2',f'expect @mouse_y == ${centre&255:02x}',
                f'expect @(mouse_y+1) == ${centre>>8:02x}'])


def offset_framebuffer_refused():
    """FB0/FB1 off a 64 KB bank must stop the assembly with video_fcm's message."""
    base=runner.base
    OUT.mkdir(parents=True,exist_ok=True)
    asm=OUT/'cache_1000_refused.asm'
    asm.write_text(base.HEADER+'FB_ROWS = 20\nFB0 = $41000\nFB1 = $51000\n'+base.INIT+base.DONE+
                   ''.join(f'        .include "lib/{m}.asm"\n'
                           for m in CORE+['video/video_fcm','draw/fcm_cache'])+
                   '        .dsection bss\n')
    result=base.run([ROOT/'64tass.exe','-C','-I',ROOT/'src','--cbm-prg',
                     '-o',OUT/'cache_1000_refused.prg',asm])
    out=result.stdout+result.stderr
    ok=result.returncode!=0 and 'must start on a 64 KB bank' in out
    print(f'cache_1000_refused: {"PASS" if ok else "FAIL"}: assembly '
          f'{"refused" if result.returncode else "accepted"}',flush=True)
    return 0 if ok else 1


if __name__=='__main__':
    runner.OUT=OUT
    runner.CASES=CASES
    named=[a for a in sys.argv[1:] if not a.startswith('-')]
    bad=0
    if not named or 'cache_1000_refused' in named:
        bad=offset_framebuffer_refused()
        if 'cache_1000_refused' in named:
            sys.argv.remove('cache_1000_refused')
            if len(named)==1:
                sys.exit(bad)
    sys.exit(runner.main() or bad)
