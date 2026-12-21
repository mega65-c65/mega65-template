"""Regression tests for five more library defects, found by a second audit and fixed:
video_fcm's HUD overlapping the framebuffer (FB_ROWS 21-24), unpack across 64 KB lines,
overlays at an OVL_ATTIC off a megabyte (now refused at assembly), key_flush stopping at
a queued $FF, the audio stream ring skipping its last byte.

Run from the repository root with mega65-emu; every case should pass. Evidence is
written to private/temp/audit-round2/.
"""
import argparse
import json
import sys

import audit_library as first

ROOT = first.ROOT
OUT = ROOT / 'private/temp/audit-round2'
CORE = first.CORE


def point(pointer, address):
    return ''.join(f'        lda #(({address}) >> {8*i}) & $ff\n'
                   f'        sta {pointer}' + (f'+{i}' if i else '') + '\n'
                   for i in range(4))


CASES = {}
for name, src, dst in [('unpack_src_bank', 0x4fffe, 0x50010),
                       ('unpack_dst_bank', 0x50010, 0x4fffe),
                       ('unpack_no_wrap', 0x50010, 0x40010)]:
    body = point('ptr0', f'${src:07x}') + '''
        ldz #0
        lda #$41
        sta [ptr0],z
        inz
        lda #$42
        sta [ptr0],z
        inz
        lda #$43
        sta [ptr0],z
'''
    if src == 0x4fffe:
        body += point('ptr0', '$40000') + '''
        ldz #0
        lda #$44
        sta [ptr0],z
'''
    if dst == 0x4fffe:
        body += point('ptr0', '$50000') + '''
        ldz #0
        lda #$44
        sta [ptr0],z
'''
    body += point('ptr0', f'${src:07x}') + point('ptr1', f'${dst:07x}') + '''
        lda #3
        sta tmp6
        lda #0
        sta tmp6+1
        jsr unpack
'''
    CASES[name] = dict(modules=CORE + ['files/loader', 'files/unpack'], before=body, body='',
                      checks=[f'peek ${dst:x} 3', f'expect mem ${dst:x} 41 42 43'])

# overlay_offset (OVL_ATTIC = $8708000) loaded from $8700000; overlay.asm now refuses such an
# address when assembling (.cerror: OVL_ATTIC must be on a megabyte), so it can't be built.
for name, address in [('overlay_aligned', 0x8700000)]:
    body = ''
    if address & 0xffff:
        body += point('ptr0', f'${address & ~0xffff:07x}') + '''
        ldz #0
        lda #$99
        sta [ptr0],z
'''
    body += point('ptr0', 'OVL_ATTIC') + '''
        ldz #0
        lda #$42
        sta [ptr0],z
        jsr ovl_init
        lda #0
        jsr ovl_load
'''
    CASES[name] = dict(modules=CORE + ['files/loader', 'core/overlay'],
                      defines=f'OVL_ATTIC = ${address:07x}\n', body=body,
                      checks=['peek $8000 1', 'expect mem $8000 42'])

for name, rows in [('hud_overlap', 24), ('hud_clear_control', 20)]:
    CASES[name] = dict(modules=CORE + ['video/video_fcm'],
                      defines=f'FB_ROWS = {rows}\n', body='''
        jsr fcm_init
''' + point('ptr0', 'FB_STATIC') + '''
        ldz #0
        lda #$7e
        sta [ptr0],z
        lda #0
        jsr fcm_clear
''', checks=[f'peek ${0x40000 + rows * 2560:x} 1',      # FB_STATIC: FB0 + FB_ROWS * 2560
                f'expect mem ${0x40000 + rows * 2560:x} 7e'])

for name, use_alt in [('key_flush_ff', True), ('key_flush_plain', False)]:
    script = '''run 20
expect @audit_ready == 1
'''
    if use_alt:
        script += 'keydown RMenu\nkey Y 2\nkeyup RMenu\n'
    else:
        script += 'key Y 2\n'
    script += '''key A 2
peek $ffd3610 1
'''
    if use_alt:
        script += 'expect mem $ffd3610 ff\n'
    script += '''poke audit_go 01
run 5
expect @audit_done == $a5
peek audit_left 1
expect @audit_left == 0
'''
    CASES[name] = dict(modules=CORE + ['input/keyboard'], body='''
        jsr key_flush
        lda #1
        sta audit_ready
audit_wait:
        lda audit_go
        beq audit_wait
        jsr key_flush
        lda ASCIIKEY
        sta audit_left
''', data='audit_ready: .byte 0\naudit_go: .byte 0\naudit_left: .byte 0\n', script=script)

CASES['audio_ring_end'] = dict(modules=CORE + ['sound/audio'], body='''
        lda #<audit_sample
        sta str_src
        lda #>audit_sample
        sta str_src+1
        lda #0
        sta str_src+2
        sta str_src+3
        sta str_len+1
        sta str_len+2
        lda #1
        sta str_len
        jsr stream_start
''', data='audit_sample: .byte $80\n', checks=[
    'peek $ffd3721 12', 'expect mem $ffd3727 00 60'])


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('cases', nargs='*', metavar='CASE')
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    first.OUT = OUT
    summary = {}
    for name in args.cases or CASES:
        spec = CASES[name]
        source = (first.HEADER + spec.get('defines', '') + spec.get('before', '') + first.INIT
                  + spec['body'] + first.DONE + spec.get('data', '')
                  + ''.join(f'        .include "lib/{m}.asm"\n' for m in spec['modules']))
        asm = OUT / f'{name}.asm'
        asm.write_text(source)
        p = first.run([ROOT/'64tass.exe', '-C', '-I', ROOT/'src', '--cbm-prg',
                       '-l', OUT/f'{name}.lbl', '-L', OUT/f'{name}.lst',
                       '-o', OUT/f'{name}.prg', asm])
        if p.returncode:
            raise RuntimeError(p.stdout + p.stderr)
        script = (spec['script'] if 'script' in spec else
                  'run 20\nexpect @audit_done == $a5\n'
                  + '\n'.join(spec['checks']) + '\n')
        script += f'screenshot "{name}.png"\nmon r\n'
        (OUT/f'{name}.txt').write_text(script)
        sd = OUT/'sd-empty'
        sd.mkdir(exist_ok=True)
        p = first.run([first.EMU, '--script', OUT/f'{name}.txt',
                       '--prg', OUT/f'{name}.prg', '--labels', OUT/f'{name}.lbl',
                       '--deterministic', '--net', 'none', '--sd', sd,
                       '--rom', first.ROMDIR/'MEGA65.ROM',
                       '--charrom', first.ROMDIR/'CHARROM.M65'])
        log = p.stdout + p.stderr
        (OUT/f'{name}.log').write_text(log)
        print(f'--- {name}: exit {p.returncode} ---\n{log}', flush=True)
        summary[name] = p.returncode
    path = OUT/'summary.json'
    previous = {k:v for k,v in json.loads(path.read_text()).items() if k in CASES} if path.exists() else {}
    path.write_text(json.dumps({**previous, **summary}, indent=2))
    return int(any(summary.values()))


if __name__ == '__main__':
    sys.exit(main())
