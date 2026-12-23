"""Further audit fixtures: tall RRB objects and PSID timing validation."""
import json
import struct
import sys

import audit_library_round4 as runner
from audit_library_round2 import point
from audit_library_round3 import word
from audit_library_round5 import TUI_MODULES, TUI_DEFS

ROOT=runner.ROOT
OUT=ROOT/'private/temp/audit-round8'
CORE=runner.CORE
CASES={}

for height in (16,17):
    body='''        jsr rom_unprotect
        jsr rrb_init
        lda #<rrb_irq
        sta irq_hook
        lda #>rrb_irq
        sta irq_hook+1
        lda #0
        sta $d103
        lda #$ff
        sta $d203
        sta $d303
''' + point('ptr0','audit_pixels')+point('ptr1','$20000')+f'        lda #{height}\n        sta rrb_obj_h\n'+'''
        jsr rrb_make_shifts
        jsr rrb_begin
''' + word('rrb_char','$20000 / 64')+word('rrb_x',16)+word('rrb_y',0)+'''
        jsr rrb_put_obj
        jsr rrb_present
'''
    row=height*8-1
    address=0x20000+(row//8)*2*64+(row%8)*8
    CASES[f'rrb_height_{height}']=dict(modules=CORE+['video/rrb'],body=body,
        data=f'audit_pixels: .fill {height*8*16}, 3\n',
        checks=['expect mem $20000 03 03 03 03 03 03 03 03',
                f'expect mem ${address:x} 03 03 03 03 03 03 03 03'])

# A row whose last slot holds an object: the VIC-IV shows each line only up to the last pixel
# painted, so without the row terminator the rest of the line is the background colour (black).
# Row 5's background cells are solid colour 3 (cyan); all 8 slots hold objects, the last at x 84.
body='''        jsr rom_unprotect
        jsr rrb_init
        lda #<rrb_irq
        sta irq_hook
        lda #>rrb_irq
        sta irq_hook+1
        lda #0
        sta $d021
        sta $d100
        sta $d200
        sta $d300
        sta $d103
        lda #$ff
        sta $d203
        sta $d303
''' + word('tmp4','$0000')+word('tmp5',128)+'''
        lda #3
        ldx #0
        ldy #2
        jsr dma_fill
''' + word('rrb_char','$20000 / 64')+'''
        lda #0
        sta rrb_cflags
        sta rrb_ccol
        ldx #39
-       ldy #5
        phx
        jsr rrb_bg_set
        plx
        dex
        bpl -
        jsr rrb_begin
        lda #5
        sta rrb_row
        lda #0
        sta rrb_x+1
        ldx #0
-       txa
        asl a
        asl a
        sta rrb_x
        txa
        asl a
        asl a
        asl a
        clc
        adc rrb_x
        sta rrb_x                       ; x = 12 * slot
        phx
        jsr rrb_put
        plx
        inx
        cpx #8
        bne -
        jsr rrb_present
'''
CASES['rrb_row_end']=dict(modules=CORE+['video/rrb'],body=body,
    checks=['expect pixel 360 190 00FFFF','expect pixel 680 190 00FFFF'])

for name,query,expected in [('file_dir_prefix','FOO',1),
                            ('file_dir_exact_control','FOO BAR',0),
                            ('file_dir_other_prefix_control','FOO B',1)]:
    body=point('ptr1','audit_entry')+point('ptr2','tfd_dir')+word('tmp5',21)+'''
        jsr dma_copy_far
''' + word('tfd_dir_count',1)+'''
        lda #<audit_query
        ldx #>audit_query
        jsr tfd_is_sub
        php
        pla
        and #1
        sta audit_carry
'''
    CASES[name]=dict(modules=TUI_MODULES+['files/kstream','tui/tui_file'],
        defines=TUI_DEFS,body=body,data=f'''audit_entry: .text "{'FOO BAR':16s}"
        .byte 32
        .text "CBM"
        .byte 0
audit_query: .null "{query}"
audit_carry: .byte 0
''',checks=['peek audit_carry 1',f'expect @audit_carry == {expected}'])


def psid_timing_cases():
    OUT.mkdir(parents=True,exist_ok=True)
    cases=[('sid_v2_song32_cia_control',2,32,0x80000000,4,True),
           ('sid_v2_song33_cia',2,33,0x80000000,4,True),
           ('sid_v2_song33_vbi_control',2,33,0,4,False),
           ('sid_specific_song33_cia',2,33,1,6,True),
           ('sid_v1_song33_cia',1,33,1,0,True)]
    summary={}
    for name,version,start,speed,flags,reject in cases:
        offset=0x76 if version==1 else 0x7c
        header=bytearray(offset)
        header[:4]=b'PSID'
        struct.pack_into('>HHHHHHHI',header,4,version,offset,0x1000,0x1000,
                         0x1001,33,start,speed)
        header[0x16:0x16+5]=b'AUDIT'
        if version>=2:
            struct.pack_into('>H',header,0x76,flags)
        # INIT returns. PLAY increments its own counter and writes SID frequency.
        body=bytes.fromhex('60 ee 0b 10 ad 0b 10 8d 00 d4 60 00')
        source=OUT/f'{name}.sid'
        source.write_bytes(header+body)
        result=runner.base.run([sys.executable,ROOT/'tools/sid_tune.py',source,
                                OUT/f'{name}.prg',OUT/f'{name}.asm'])
        log=result.stdout+result.stderr
        passed=(result.returncode!=0 and 'CIA timer' in log) if reject else result.returncode==0
        (OUT/f'{name}.log').write_text(log)
        print(f'{name}: {"PASS" if passed else "FAIL"}; expected {"CIA rejection" if reject else "acceptance"}, exit {result.returncode}',flush=True)
        summary[name]=0 if passed else 1
    (OUT/'psid-summary.json').write_text(json.dumps(summary,indent=2))
    return int(any(summary.values()))


if __name__=='__main__':
    runner.OUT=OUT
    runner.CASES=CASES
    named=sys.argv[1:]
    result=0
    if not named or named==['psid_timing']:
        result=psid_timing_cases()
    if named!=['psid_timing']:
        result=runner.main() or result
    sys.exit(result)
