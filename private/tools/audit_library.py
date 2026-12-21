"""Regression tests for six library defects found by an audit and fixed in 8c2f3a7:
#PRINT / puts across a console scroll, fades of 0-1 frames, full palette brightness,
rom_unprotect's write probe, #FAR passing flags in, draw_rect clipped at the bottom.

Runs the library with mega65-emu; every case should pass. A failure means one of those
defects is back.
All generated programs, screenshots, images and logs go in private/temp/audit/.
"""
from pathlib import Path
import argparse
import json
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'private/temp/audit'
EMU = ROOT.parent / 'mega65-emu/src/Mega65Emu/bin/Release/net8.0-windows/Mega65Emu.exe'
ROMDIR = Path('C:/Users/scott/AppData/Roaming/xemu-lgb/mega65')

HEADER = '''.cpu "45gs02"
        .include "platform.asm"
        .include "lib/core/zp.asm"
        * = $2001
        .word (+), 2026
        .byte $fe, $02, $30, ':', $9e
        .text "8210"
        .byte 0
+       .word 0
        * = $2012
entry:
        cld
'''
INIT = '''        #TAKEOVER
        lda #0
        ldx #0
-       sta $02,x
        inx
        cpx #$8e
        bne -
        jsr irq_install
        cli
'''
DONE = '''        lda #$a5
        sta audit_done
audit_idle:
        bra audit_idle
audit_done: .byte 0
'''
CORE = ['core/system', 'core/dma']

CASES = {
    'far_flags': dict(modules=CORE + ['files/loader', 'core/overlay'], body='''
        lda #0
        sta ovl_cur
        lda #$42
        ldx #$24
        ldy #$12
        clc
        #FAR 0, audit_callee
        sta audit_a
        stx audit_x
        sty audit_y
''', data='''
audit_callee:
        php
        sta audit_in_a
        pla
        sta audit_flags
        lda audit_in_a
        rts
audit_flags: .byte 0
audit_in_a: .byte 0
audit_a: .byte 0
audit_x: .byte 0
audit_y: .byte 0
''', checks=['expect @audit_in_a == $42', 'expect @audit_a == $42',
             'expect @audit_x == $24', 'expect @audit_y == $12',
             'expect (@audit_flags & 1) == 0', 'peek audit_flags 5']),
    'rom_probe': dict(modules=CORE, body='''
        jsr rom_unprotect
        lda #$ff
        sta ptr0
        sta ptr0+1
        lda #2
        sta ptr0+2
        lda #0
        sta ptr0+3
        ldz #0
        lda #$69
        sta [ptr0],z
        jsr rom_unprotect
        ldz #0
        lda [ptr0],z
        sta audit_result
''', data='audit_result: .byte 0\n', checks=['peek audit_result 1', 'expect @audit_result == $69']),
    'pal_fade_one': dict(modules=CORE + ['video/video_fcm', 'video/palette'], body='''
        lda #1
        jsr pal_fade_out
''', checks=['expect @pal_level == 0', 'peek tmp6 2']),
    'print_scroll': dict(modules=CORE + ['video/text'], body='''
        lda #40
        jsr text_init
        ldx #24
        ldy #39
        jsr text_goto
        #PRINT "AB"
''', checks=['expect mem $0bc0 42', 'peek tmp7 2']),
    'puts_scroll': dict(modules=CORE + ['video/text'], body='''
        lda #40
        jsr text_init
        ldx #24
        ldy #39
        jsr text_goto
        lda #<audit_string
        ldx #>audit_string
        jsr puts
''', data='audit_string: .null "AB"\n', checks=['expect mem $0bc0 42', 'peek tmp7 2']),
    'palette_full': dict(modules=CORE + ['video/video_fcm', 'video/palette'], body='''
        lda #255
        jsr pal_set_level
''', checks=['peek $ffd3101 1', 'expect mem $ffd3101 ff']),
    'rect_clip': dict(modules=CORE + ['video/video_fcm', 'draw/draw'], body='''
        jsr fcm_init
        lda #10
        sta draw_x0
        lda #0
        sta draw_x0+1
        lda #190
        sta draw_y0
        lda #20
        sta draw_w
        sta draw_h
        lda #0
        sta draw_w+1
        lda #1
        sta draw_col
        jsr draw_rect
''', checks=['peek $40c7f 1', 'expect mem $40c7f 00']),
    'kfile_video': dict(modules=CORE + ['files/kfile', 'video/video_fcm'], before='        jsr kfile_capture\n', body='''
        jsr fcm_init
        ldx #3
-       lda VIC4_SCRNPTR,x
        sta audit_before,x
        dex
        bpl -
        lda #0
        sta kf_start
        lda #$20
        sta kf_start+1
        lda #4
        ldx #<audit_name
        ldy #>audit_name
        jsr kfile_load
        php
        pla
        sta audit_flags
        ldx #3
-       lda VIC4_SCRNPTR,x
        sta audit_after,x
        dex
        bpl -
''', data='''
audit_name: .text "DATA"
audit_flags: .byte 0
audit_before: .fill 4
audit_after: .fill 4
''', checks=['peek audit_flags 9', 'expect (@audit_flags & 1) == 0',
             'expect @audit_after == @audit_before',
             'expect @(audit_after+1) == @(audit_before+1)',
             'expect @(audit_after+2) == @(audit_before+2)',
             'expect @(audit_after+3) == @(audit_before+3)']),
}

# Neighboring cases exercise the same paths without each defect's trigger.
CASES['print_no_scroll'] = {**CASES['print_scroll'],
    'body': CASES['print_scroll']['body'].replace('ldx #24', 'ldx #23')}
CASES['puts_no_scroll'] = {**CASES['puts_scroll'],
    'body': CASES['puts_scroll']['body'].replace('ldx #24', 'ldx #23')}
CASES['pal_fade_two'] = {**CASES['pal_fade_one'],
    'body': CASES['pal_fade_one']['body'].replace('lda #1', 'lda #2')}
CASES['rect_inside'] = {**CASES['rect_clip'],
    'body': CASES['rect_clip']['body'].replace('sta draw_h', 'lda #10\n        sta draw_h'),
    'checks': ['expect mem $40c7f 01']}


def run(cmd, **kw):
    p = subprocess.run([str(x) for x in cmd], cwd=ROOT, text=True,
                       capture_output=True, timeout=90, **kw)
    return p


def assemble(name, spec):
    source = HEADER + spec.get('before', '') + INIT + spec['body'] + DONE
    source += spec.get('data', '')
    source += ''.join(f'        .include "lib/{m}.asm"\n' for m in spec['modules'])
    asm = OUT / f'{name}.asm'
    asm.write_text(source)
    p = run([ROOT / '64tass.exe', '-C', '-I', ROOT / 'src', '--cbm-prg',
             '-l', OUT / f'{name}.lbl', '-L', OUT / f'{name}.lst',
             '-o', OUT / f'{name}.prg', asm])
    if p.returncode:
        raise RuntimeError(p.stdout + p.stderr)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('cases', nargs='*')
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    summaries = {}
    for name in args.cases or CASES:
        spec = CASES[name]
        assemble(name, spec)
        script = OUT / f'{name}.txt'
        script.write_text('run 20\npeek audit_done 1\nexpect @audit_done == $a5\n'
                          + '\n'.join(spec['checks'])
                          + f'\nscreenshot "{name}.png"\nmon r\n')
        cmd = [EMU, '--script', script, '--prg', OUT / f'{name}.prg',
               '--labels', OUT / f'{name}.lbl', '--deterministic', '--net', 'none',
               '--sd', OUT, '--rom', ROMDIR / 'MEGA65.ROM',
               '--charrom', ROMDIR / 'CHARROM.M65']
        if name == 'kfile_video':
            env = os.environ.copy()
            env['USERPROFILE'] = str(OUT / 'profile')
            env['APPDATA'] = str(OUT / 'profile/AppData/Roaming')
            Path(env['APPDATA']).mkdir(parents=True, exist_ok=True)
            (OUT / 'data').write_bytes(b'\x00\x20DATA')
            disk = OUT / 'kfile.d81'
            for c in [[ROOT / 'c1541.exe', '-format', 'AUDIT,01', 'd81', disk],
                      [ROOT / 'c1541.exe', '-attach', disk, '-write', OUT / 'data', 'data']]:
                p = run(c, env=env)
                if p.returncode:
                    raise RuntimeError(p.stdout + p.stderr)
            cmd += ['-8', disk]
        p = run(cmd)
        output = p.stdout + p.stderr
        (OUT / f'{name}.log').write_text(output)
        print(f'--- {name}: exit {p.returncode} ---\n{output}', flush=True)
        summaries[name] = {'returncode': p.returncode, 'log': str(OUT / f'{name}.log')}
    summary_path = OUT / 'summary.json'
    previous = json.loads(summary_path.read_text()) if summary_path.exists() else {}
    summary_path.write_text(json.dumps({**previous, **summaries}, indent=2))
    return int(any(s['returncode'] for s in summaries.values()))


if __name__ == '__main__':
    sys.exit(main())
