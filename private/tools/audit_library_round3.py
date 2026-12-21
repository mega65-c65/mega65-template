"""Regression checks for the third library audit, in mega65-emu."""
import argparse
import json
import re
import sys
from unittest.mock import patch

import audit_library as base
from audit_library_round2 import point

ROOT = base.ROOT
OUT = ROOT/'private/temp/audit-round3'
CORE = base.CORE


def word(label, value):
    return (f'        lda #<{value}\n        sta {label}\n'
            f'        lda #>{value}\n        sta {label}+1\n')


def fcm_pixel(x, y, start=0x40000):
    return start + (x//8)*1600 + y*8 + x%8


def wide_pixel(x, y, start=0x40000):
    return start + (y//8)*5120 + (x//8)*64 + (y%8)*8 + x%8


F640_DEFS = '''f640_ptr = ptr0
f640_pal_r = tmp4
f640_pal_g = tmp5
f640_pal_b = tmp6
'''
F640_MODULES = CORE + ['video/fcm640', 'draw/draw640', 'draw/font8']
CASES = {}


def asset_cases():
    """Run the actual asset builder, redirecting only its input/output paths."""
    sys.path.insert(0,str(ROOT/'tools'))
    import m65assets as m
    import build_assets as build
    from pack import unpack
    source=OUT/'asset-source'
    generated=OUT/'asset-gen'
    assets=OUT/'asset-packed'
    source.mkdir(exist_ok=True)
    pixels=[[(r*24+c)%240 for c in range(24)] for r in range(21)]
    sprite=[[(v,0,0) for v in row] for row in pixels]
    m.sheet_save([sprite],source/'sprites.png',16)
    (source/'sprites.txt').write_text('AUDIT\n')
    write_gen,write_parts,write_manifest=m.write_gen,m.write_parts,m.write_manifest
    with patch.object(build,'SPRITE_DIR',str(source)), \
         patch.object(m,'write_gen',lambda n,l,w:write_gen(n,l,w,gen=generated)), \
         patch.object(m,'write_parts',lambda n,d:write_parts(n,d,assets=assets)), \
         patch.object(m,'write_manifest',lambda f,e:write_manifest(f,e,assets=assets)):
        build.build()
    encoded=unpack((assets/'SPRITES0').read_bytes()[2:])
    table=[int(v,16) for v in re.findall(r'\$([0-9a-f]{2})',
                                        (generated/'palette.asm').read_text())]
    palette=list(zip(table[:256],table[256:512],table[512:]))
    assert len(encoded)==512 and len(palette)==256
    assert max(encoded)==254 and len(set(encoded[:504]))==239
    for x in range(24):
        for y in range(21):
            colour=palette[encoded[x*21+y]]
            assert abs(colour[0]-pixels[y][x])<=1 and colour[1:]==(0,0)
    index=encoded[23*21+9]
    colour=palette[index]
    (OUT/'asset_sprite.bin').write_bytes(encoded)
    (OUT/'asset_palette.bin').write_bytes(bytes(m.nibble_swap(v) for v in table))
    control=bytearray(encoded)
    control[23*21+9]=255
    (OUT/'asset_control.bin').write_bytes(control)
    (OUT/'asset-encoding.json').write_text(json.dumps({
        'colours':len(set(encoded[:504])),'maximum_index':max(encoded),
        'pixel_23_9_index':index,'pixel_23_9_rgb':colour},indent=2))
    for name,foreground in [('asset_palette_reserved',False),('asset_foreground_control',True)]:
        sample_index=255 if foreground else index
        body='''
        jsr fcm_init
        jsr rom_unprotect
''' + point('ptr1','audit_sprite') + point('ptr2','SPR_BASE') + word('tmp5',512) + '''
        jsr dma_copy_far
        lda #23
        sta spr_x1
        lda #20
        sta spr_y1
        ldx #0
-       lda audit_palette,x
        sta $d100,x
        lda audit_palette+256,x
        sta $d200,x
        lda audit_palette+512,x
        sta $d300,x
        inx
        bne -
'''
        if foreground:
            for channel,value in enumerate(colour):
                body+=f'        lda #${m.nibble_swap(value):02x}\n'
                body+=f'        sta ${0xd100+channel*256+sample_index:04x}\n'
            body+=point('ptr0','$ff80055')+'''
        ldz #0
        lda #255
        sta [ptr0],z
'''
        body+='''
        jsr blit_sprite
        jsr fcm_present
'''
        CASES[name]=dict(modules=CORE+['video/video_fcm','draw/blit'],body=body,
                         data=f'audit_sprite: .binary "asset_{"control" if foreground else "sprite"}.bin"\n'
                         +'audit_palette: .binary "asset_palette.bin"\n',
                         checks=[f'expect mem $40ccf {sample_index:02x}',
                                 'expect pixel 126 122 '+''.join(f'{v:02X}' for v in colour)])

for name, number, expected in [('decimal_100', 100, 0), ('decimal_110_control', 110, 1)]:
    CASES[name] = dict(modules=CORE+['video/video_fcm', 'draw/fcm_text'],
                      defines='FTEXT_FONT = audit_font\n', body='''
        jsr fcm_init
        lda #0
        sta ftext_x
        sta ftext_x+1
        sta ftext_y
        lda #1
        sta ftext_col
''' + f'        lda #{number}\n        jsr ftext_dec\n', data='''
audit_font:
        .for audit_g = 0, audit_g < 64, audit_g += 1
        .fill 8, audit_g
        .next
''', checks=[f'peek ${fcm_pixel(15,0):x} 1',
             f'expect mem ${fcm_pixel(15,0):x} {expected:02x}'])

for name, bottom in [('frame_400_cross', 300), ('frame_400_control', 200)]:
    body = '''
        jsr rom_unprotect
        jsr f640_init
        lda #0
        jsr f640_clear
'''
    for var, val in [('d6_x',10), ('d6_x1',29), ('d6_y',100), ('d6_y1',bottom)]:
        body += word(var,val)
    body += '''
        lda #3
        sta d6_col
        jsr d6_frame
'''
    checks = [f'peek ${wide_pixel(15,bottom,0x20000):x} 1',
              f'expect mem ${wide_pixel(15,bottom,0x20000):x} 03',
              f'expect mem ${wide_pixel(15,44,0x20000):x} 00']
    CASES[name] = dict(modules=F640_MODULES, defines=F640_DEFS+'F640_ROWS = 50\n',
                      body=body, checks=checks)

for name, edge, expected in [('text_clip_partial', 9, 0), ('text_clip_control',15,3)]:
    body = '''
        jsr f640_init
        lda #0
        jsr f640_clear
''' + word('d6_cx1',edge) + word('d6_y',0) + '''
        lda #1
        sta d6_tc
        lda #3
        sta d6_col
        lda #65
        jsr d6_char
'''
    CASES[name] = dict(modules=F640_MODULES, defines=F640_DEFS+'D6_FONT = audit_font\n',
                      body=body, data='audit_font: .fill 96*8, $ff\n',
                      checks=[f'peek ${wide_pixel(15,0):x} 1',
                              f'expect mem ${wide_pixel(15,0):x} {expected:02x}'])


def decimal_cases():
    """Every byte value, checked against its decimal digits using a diagnostic font."""
    for start in (0,128):
        body='        jsr fcm_init\n        lda #1\n        sta ftext_col\n'
        checks=[]
        for slot,number in enumerate(range(start,start+128)):
            x,y=(slot%8)*32,(slot//8)*8
            body+=word('ftext_x',x)
            body+=f'        lda #{y}\n        sta ftext_y\n'
            body+=f'        lda #{number}\n        jsr ftext_dec\n'
            digits=str(number).ljust(4)
            for col,digit in enumerate(digits):
                glyph=0 if digit==' ' else ord(digit)&63
                row=' '.join(f'{int(bool(glyph&(128>>b))):02x}' for b in range(8))
                checks.append(f'expect mem ${fcm_pixel(x+col*8,y):x} {row}')
        CASES[f'decimal_all_{start}_{start+127}']=dict(
            modules=CORE+['video/video_fcm','draw/fcm_text'],
            defines='FTEXT_FONT = audit_font\n',body=body,
            data=CASES['decimal_100']['data'],checks=checks)


def clipping_cases():
    """Both colour modes and heights; clip edges, transparent rows and strings."""
    font=[0xa5,0x5a,0x81,0x7e,0xff,0,0xc3,0x3c]
    scenarios=[
        (8,0,639,None,None,6,False),        # fully inside, fast path
        (8,11,639,None,None,6,False),       # left edge inside a glyph
        (8,0,12,None,None,6,False),         # right edge inside a glyph
        (8,11,12,None,None,6,False),        # both horizontal edges
        (8,16,20,None,None,6,False),        # completely outside
        (8,-5,11,None,None,6,False),        # signed clip boundary
        (8,0,-1,None,None,6,False),         # entirely left of the screen
        (256,259,262,None,None,6,False),    # high X byte
        (248,0,250,None,None,6,False),      # last column before X = 256
        (8,10,13,2,4,6,False),             # all four edges inside a glyph
        (8,11,13,None,None,255,False),      # transparent background
        (248,251,260,None,None,6,True),     # string crossing X = 256
    ]
    for ncm in (0,1):
        for rows in (25,50):
            start=0x20000 if rows==50 and not ncm else 0x40000
            body='''
        jsr rom_unprotect
        jsr f640_init
        lda #9
        sta f640_fill
        lda #0
        jsr f640_clear
'''
            checks=[]
            for case,(x,left,right,top,bottom,bg,string) in enumerate(scenarios):
                y=(250 if rows==50 else 0)+case*12
                cy0=0 if top is None else y+top
                cy1=rows*8-1 if bottom is None else y+bottom
                for label,value in [('d6_cx0',left),('d6_cx1',right),
                                    ('d6_cy0',cy0),('d6_cy1',cy1),('d6_y',y)]:
                    body+=word(label,value)
                body+=f'        lda #{x//8}\n        sta d6_tc\n'
                body+='        lda #$23\n        sta d6_col\n'
                body+=f'        lda #{bg if bg==255 else 0x16}\n        sta d6_bg\n'
                if string:
                    body+='        lda #<audit_string\n        ldx #>audit_string\n        jsr d6_text\n'
                else:
                    body+='        lda #65\n        jsr d6_char\n'
                states=[y&255,y>>8,(x+8*string)&255,(x+8*string)>>8,x//8+1+string]
                for j,label in enumerate(['d6_y','d6_y+1','d6_x','d6_x+1','d6_tc']):
                    body+=f'        lda {label}\n        sta audit_states+{case*5+j}\n'
                    checks.append(f'expect @(audit_states+${case*5+j:x}) == ${states[j]:02x}')
                width=16 if string else 8
                expected={}
                for py in range(max(0,y-1),y+9):
                    for px in range(x-2,x+width+2):
                        value=9
                        if x<=px<x+width and y<=py<y+8 and left<=px<=right and cy0<=py<=cy1:
                            if font[py-y]&(128>>((px-x)%8)):
                                value=0x23
                            elif bg!=255:
                                value=0x16
                        if ncm:
                            addr=start+(py//8)*2560+(px//16)*64+(py%8)*8+(px%16)//2
                            shift=(px%2)*4
                            expected[addr]=(expected.get(addr,0x99)&~(15<<shift))|((value&15)<<shift)
                        else:
                            expected[wide_pixel(px,py,start)]=value
                checks.extend(f'expect mem ${addr:x} {value:02x}' for addr,value in sorted(expected.items()))
            CASES[f'text_clip_{rows*8}_{"ncm" if ncm else "fcm"}']=dict(
                modules=F640_MODULES,
                defines=F640_DEFS+f'F640_ROWS = {rows}\nF640_NCM = {ncm}\nD6_FONT = audit_font\n',
                body=body,checks=checks,data='audit_states: .fill 60\naudit_string: .null "AA"\n'
                +'audit_font:\n        .for audit_g = 0, audit_g < 96, audit_g += 1\n'
                +'        .byte '+','.join(f'${b:02x}' for b in font)+'\n        .next\n')


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('cases',nargs='*',metavar='CASE')
    args=ap.parse_args()
    OUT.mkdir(parents=True,exist_ok=True)
    (OUT/'sd-empty').mkdir(exist_ok=True)
    asset_cases()
    decimal_cases()
    clipping_cases()
    summary={}
    for name in args.cases or CASES:
        spec=CASES[name]
        source=(base.HEADER+spec.get('defines','')+base.INIT+spec['body']+base.DONE
                +spec.get('data','')
                +''.join(f'        .include "lib/{m}.asm"\n' for m in spec['modules'])
                +'        .dsection bss\n')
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
        lines=[line for line in log.splitlines() if line.startswith(('PASS:','FAIL:','FAIL ','error'))]
        print(f'{name}: exit {result.returncode}; '+ '; '.join(lines[:8]),flush=True)
        summary[name]=result.returncode
    path=OUT/'summary.json'
    previous={k:v for k,v in json.loads(path.read_text()).items() if k in CASES} if path.exists() else {}
    path.write_text(json.dumps({**previous,**summary},indent=2))
    return int(any(summary.values()))


if __name__=='__main__':
    sys.exit(main())
