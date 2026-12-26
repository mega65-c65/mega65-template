"""Regression test for lib/video/rrb.asm: every row ends with a terminator past the right edge
(commit a4d5e48). Builds a test program, runs it in mega65-emu, checks screenshots and peeks.
Output goes to private/temp/rrb-terminator/.
  python private/tests/rrb_terminator.py
"""
from pathlib import Path
import json
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'private/tools'))
import audit_library as base
from audit_library_round2 import point
from audit_library_round3 import word

OUT = ROOT / 'private/temp/rrb-terminator'
OUT.mkdir(parents=True, exist_ok=True)
(OUT / 'sd-empty').mkdir(exist_ok=True)
body = '''        jsr rom_unprotect
        jsr rrb_init
        lda #<rrb_irq
        sta irq_hook
        lda #>rrb_irq
        sta irq_hook+1
        lda #0
        sta $d051
        sta $d020
        sta $d021
        sta $d100
        sta $d200
        sta $d300
        sta $d103
        sta $d204
        sta $d304
        lda #$ff
        sta $d203
        sta $d303
        sta $d104
'''
body += point('ptr1', 'audit_pixels') + point('ptr2', '$20000') + word('tmp5', 192)
body += '''        jsr dma_copy_far
'''
body += word('rrb_char', '$20000 / 64')
body += '''audit_bg_loop:
        ldx audit_col
        ldy #10
        jsr rrb_bg_set
        inc audit_col
        lda audit_col
        cmp #RRB_COLS
        bne audit_bg_loop
        jsr rrb_begin
'''
body += word('rrb_char', '$20040 / 64') + word('rrb_x', 64)
body += '''        lda #10
        sta rrb_row
audit_slot_loop:
        jsr rrb_put
        inc audit_slot
        lda audit_slot
        cmp #RRB_SLOTS
        bne audit_slot_loop
        jsr rrb_present
'''
data = '''audit_col: .byte 0
audit_slot: .byte 0
audit_pixels: .fill 64, 3
        .fill 128, 4
'''
source = base.HEADER + base.INIT + body + base.DONE + data
source += ''.join(f'        .include "lib/{m}.asm"\n' for m in base.CORE + ['video/rrb'])
source += '        .dsection bss\n'
(OUT / 'verify.asm').write_text(source)
assembled = base.run([ROOT / '64tass.exe', '-C', '-I', ROOT / 'src', '--cbm-prg',
                      '-l', OUT / 'verify.lbl', '-L', OUT / 'verify.lst',
                      '-o', OUT / 'verify.prg', OUT / 'verify.asm'])
if assembled.returncode:
    raise RuntimeError(assembled.stdout + assembled.stderr)

script = '''run 30
expect @audit_done == $a5
# Fixed row: the two appended cells are included.
expect pixel 480 272 00FFFF
screenshot "fixed.png"
# Omit both terminator cells, reproducing the committed layout.
poke $D05E $40
run 3
expect pixel 480 272 000000
screenshot "missing.png"
# A GOTOX alone does not advance the display limit.
poke $D05E $41
run 3
expect pixel 480 272 000000
screenshot "gotox-alone.png"
# Restore the transparent blank after GOTOX.
poke $D05E $42
run 3
expect pixel 480 272 00FFFF
screenshot "restored.png"
# Control: an empty final slot also advances the limit beyond the visible row.
poke $D05E $40
poke $415A2 $40 $01 $FF $10 $FF $10
run 3
expect pixel 480 272 00FFFF
screenshot "empty-last-slot.png"
'''
(OUT / 'verify.txt').write_text(script)
result = base.run([base.EMU, '--script', OUT / 'verify.txt', '--prg', OUT / 'verify.prg',
                   '--labels', OUT / 'verify.lbl', '--deterministic', '--net', 'none',
                   '--sd', OUT / 'sd-empty', '--rom', base.ROMDIR / 'MEGA65.ROM',
                   '--charrom', base.ROMDIR / 'CHARROM.M65'])
log = result.stdout + result.stderr
(OUT / 'verify.log').write_text(log)
for line in log.splitlines():
    if line.startswith(('PASS:', 'FAIL:', 'FAIL ', 'error')):
        print(line)
print('Emulator exit:', result.returncode)
sys.exit(result.returncode)
