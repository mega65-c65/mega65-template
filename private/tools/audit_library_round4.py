"""Additional library audit reproducers. Results: private/temp/audit-round4/."""
import argparse
import json
import sys

import audit_library as base
from audit_library_round2 import point
from audit_library_round3 import word, fcm_pixel

ROOT=base.ROOT
OUT=ROOT/'private/temp/audit-round4'
CORE=base.CORE
CASES={}

for name,voice,stop in [('music_start_sfx_voice2',2,False),
                        ('music_stop_sfx_voice2',2,True),
                        ('music_start_voice0_control',0,False),
                        ('music_stop_voice0_control',0,True)]:
    play='        lda #<audit_song\n        ldx #>audit_song\n        jsr mus_play\n'
    effect=f'        lda #{3 if voice==2 else 0}\n        jsr sfx_play\n'
    body='        jsr sid_init\n'
    body+=play+effect+'        jsr mus_stop\n' if stop else effect+play
    CASES[name]=dict(modules=CORE+['sound/sid'],body=body,
        defines='SID_MIRROR = $9000\nMUS_MIRROR = SID_MIRROR\nMUS_VOICE0 = 1\n',
        data='audit_song: .byte 1, $41, $08, $80, $08\n        .word 0\n        .byte 10, 49, 0\n',
        checks=[f'expect mem ${0x9004+voice*7:x} {0x11 if voice==2 else 0x41:02x}',
                f'expect @(l_sfx_timer+${voice:x}) == ${16 if voice==2 else 6:02x}'])

for name,scale,centre in [('bigtext_scale32_centre',32,True),
                          ('bigtext_scale32_advance',32,False),
                          ('bigtext_scale31_control',31,True)]:
    left=(320-scale*8)//2 if centre else 0
    after=left+scale*8
    body='''
        jsr fcm_init
        lda #1
        sta ftext_bsy
''' + f'        lda #{scale}\n        sta ftext_bsx\n' + '''
        lda #<audit_string
        ldx #>audit_string
''' + f'        jsr {"ftext_big_centre" if centre else "ftext_big"}\n        jsr fcm_present\n'
    CASES[name]=dict(modules=CORE+['video/video_fcm','draw/draw','draw/fcm_text'],
        defines='FTEXT_BIG = 1\nFTEXT_FONT = audit_font\n',body=body,
        data='audit_string: .null "A"\naudit_font: .fill 64*8, $ff\n',
        checks=[f'expect @ftext_bx == ${after&255:02x}',
                f'expect @(ftext_bx+1) == ${after>>8:02x}',
                f'expect mem ${fcm_pixel(left,0):x} 01',
                f'expect mem ${fcm_pixel(left+scale*8-1,0):x} 01'])

IFF_DEFS='''IFF_KSTREAM = 0
IFF_GETC = audit_get
IFF_PUTC = audit_put
IFF_FLUSH = audit_flush
'''
IFF_IO='''
audit_get:
        sec
        rts
audit_put:
audit_flush:
        rts
audit_hook:
        lda #1
        ldy #0
-       sta iff_row,y
        .if IFF_MAX_W > 255
        sta iff_row+256,y
        .endif
        iny
        bne -
        rts
audit_carry: .byte 0
'''
for limit in (255,254,511,512):
    body=word('iff_width',16 if limit<256 else 320)+word('iff_height',1)+'''
        lda #1
        sta iff_planes
        lda #0
        sta iff_compress
        lda #IFF_HOOK
        sta iff_mode
        lda #<audit_hook
        sta iff_hook
        lda #>audit_hook
        sta iff_hook+1
        jsr iff_save
        php
        pla
        and #1
        sta audit_carry
'''
    CASES[f'iff_max_width_{limit}']=dict(modules=CORE+['files/iff'],
        defines=IFF_DEFS+f'IFF_MAX_W = {limit}\n',body=body,data=IFF_IO,
        checks=['expect @iff_err == 0','expect @audit_carry == 0'])

for name,addr in [('vblit_mb_cross',0x80ffff0),('vblit_bank_control',0x800fff0)]:
    body='''
        jsr fcm_init
''' + point('ptr0','$8000000')+'''
        ldz #0
        lda #7
-       sta [ptr0],z
        inz
        cpz #32
        bne -
''' + point('ptr1','audit_pixels')+point('ptr2',f'${addr:x}')+word('tmp5',32)+'''
        jsr dma_copy_far
        lda #0
        sta MULTINA+1
        sta MULTINA+2
        sta MULTINA+3
        sta MULTINB+1
        sta MULTINB+2
        sta MULTINB+3
        jsr vblit_sprite
        jsr fcm_present
'''
    CASES[name]=dict(modules=CORE+['video/video_fcm','draw/vblit'],body=body,
        data=f'''audit_pixels: .fill 16, 3
        .fill 16, 4
vs_lo: .byte <${addr:x}
vs_hi: .byte >${addr:x}
vs_bank: .byte ${(addr>>16)&15:x}
vs_mb: .byte ${addr>>20:x}
vs_w: .byte 1
vs_h: .byte 32
vs_ox: .byte 0
vs_oy: .byte 0
''',checks=[f'expect mem ${fcm_pixel(0,y):x} {3 if y<16 else 4:02x}' for y in range(32)])


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('cases',nargs='*')
    args=ap.parse_args()
    OUT.mkdir(parents=True,exist_ok=True)
    (OUT/'sd-empty').mkdir(exist_ok=True)
    summary={}
    for name in args.cases or CASES:
        spec=CASES[name]
        source=base.HEADER+spec.get('defines','')+base.INIT+spec['body']+base.DONE
        source+=spec.get('data','')+''.join(f'        .include "lib/{m}.asm"\n' for m in spec['modules'])
        source+='        .dsection bss\n'
        asm=OUT/f'{name}.asm'
        asm.write_text(source)
        result=base.run([ROOT/'64tass.exe','-C','-I',ROOT/'src','--cbm-prg',
                         '-l',OUT/f'{name}.lbl','-L',OUT/f'{name}.lst',
                         '-o',OUT/f'{name}.prg',asm])
        if result.returncode:
            raise RuntimeError(result.stdout+result.stderr)
        script='run 30\nexpect @audit_done == $a5\n'+'\n'.join(spec['checks'])
        script+=f'\nscreenshot "{name}.png"\nmon r\n'
        (OUT/f'{name}.txt').write_text(script)
        result=base.run([base.EMU,'--script',OUT/f'{name}.txt',
                         '--prg',OUT/f'{name}.prg','--labels',OUT/f'{name}.lbl',
                         '--deterministic','--net','none','--sd',OUT/'sd-empty',
                         '--rom',base.ROMDIR/'MEGA65.ROM',
                         '--charrom',base.ROMDIR/'CHARROM.M65'])
        log=result.stdout+result.stderr
        (OUT/f'{name}.log').write_text(log)
        lines=[l for l in log.splitlines() if l.startswith(('PASS:','FAIL:','FAIL ','error'))]
        print(f'{name}: exit {result.returncode}; '+ '; '.join(lines[:8]),flush=True)
        summary[name]=result.returncode
    path=OUT/'summary.json'
    previous=json.loads(path.read_text()) if path.exists() else {}
    path.write_text(json.dumps({**previous,**summary},indent=2))
    return int(any(summary.values()))


if __name__=='__main__':
    sys.exit(main())
