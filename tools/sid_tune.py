#!/usr/bin/env python3
"""Turn a PSID tune into a title-music file the game can play (build step).

  python tools/sid_tune.py IN.sid OUT_FILE OUT_ASM [--window LO-HI] [--thunks ADDR]

The player runs at its own load address, inside a window of bank 0 that the game keeps
free after boot (default $1000-$2FFF). Checks, before anything is written:

- PSID (not RSID), version 1-4, one load address, INIT/PLAY inside the image, the start
  song driven by the frame (not a CIA timer), the image inside the window;
- the code reachable from INIT and PLAY (traced statically, both sides of every branch)
  uses only documented NMOS 6502 opcodes. Undocumented ones are different instructions
  on the 45GS02 (MEGA65), so such a tune is refused.

The MEGA65 pans SID 1 ($D400) and SID 2 ($D420) to opposite speakers, and the game's
own sounds write both. A PSID writes SID 1 only, so every absolute store to $D400-$D41F
in the traced code becomes a JSR to a 7-byte routine (generated in OUT_ASM, assembled at
--thunks) that does the same store to SID 1 and SID 2 and returns. JSR/RTS change no
register or flag, so the player sees no difference and the write order is kept.

OUT_FILE: the patched image with a 2-byte header (lib/loader.asm skips it).
OUT_ASM:  TITLE_SID_* constants and the thunks.
"""
import argparse
import struct
import sys

MIRROR = 0x20                     # SID 2 = SID 1 + $20

# documented NMOS 6502 opcodes: opcode -> (mnemonic, mode)
_OPS = """
00 brk imp 01 ora izx 05 ora zp 06 asl zp 08 php imp 09 ora imm 0a asl acc 0d ora abs
0e asl abs 10 bpl rel 11 ora izy 15 ora zpx 16 asl zpx 18 clc imp 19 ora aby 1d ora abx
1e asl abx 20 jsr abs 21 and izx 24 bit zp 25 and zp 26 rol zp 28 plp imp 29 and imm
2a rol acc 2c bit abs 2d and abs 2e rol abs 30 bmi rel 31 and izy 35 and zpx 36 rol zpx
38 sec imp 39 and aby 3d and abx 3e rol abx 40 rti imp 41 eor izx 45 eor zp 46 lsr zp
48 pha imp 49 eor imm 4a lsr acc 4c jmp abs 4d eor abs 4e lsr abs 50 bvc rel 51 eor izy
55 eor zpx 56 lsr zpx 58 cli imp 59 eor aby 5d eor abx 5e lsr abx 60 rts imp 61 adc izx
65 adc zp 66 ror zp 68 pla imp 69 adc imm 6a ror acc 6c jmp ind 6d adc abs 6e ror abs
70 bvs rel 71 adc izy 75 adc zpx 76 ror zpx 78 sei imp 79 adc aby 7d adc abx 7e ror abx
81 sta izx 84 sty zp 85 sta zp 86 stx zp 88 dey imp 8a txa imp 8c sty abs 8d sta abs
8e stx abs 90 bcc rel 91 sta izy 94 sty zpx 95 sta zpx 96 stx zpy 98 tya imp 99 sta aby
9a txs imp 9d sta abx a0 ldy imm a1 lda izx a2 ldx imm a4 ldy zp a5 lda zp a6 ldx zp
a8 tay imp a9 lda imm aa tax imp ac ldy abs ad lda abs ae ldx abs b0 bcs rel b1 lda izy
b4 ldy zpx b5 lda zpx b6 ldx zpy b8 clv imp b9 lda aby ba tsx imp bc ldy abx bd lda abx
be ldx aby c0 cpy imm c1 cmp izx c4 cpy zp c5 cmp zp c6 dec zp c8 iny imp c9 cmp imm
ca dex imp cc cpy abs cd cmp abs ce dec abs d0 bne rel d1 cmp izy d5 cmp zpx d6 dec zpx
d8 cld imp d9 cmp aby dd cmp abx de dec abx e0 cpx imm e1 sbc izx e4 cpx zp e5 sbc zp
e6 inc zp e8 inx imp e9 sbc imm ea nop imp ec cpx abs ed sbc abs ee inc abs f0 beq rel
f1 sbc izy f5 sbc zpx f6 inc zpx f8 sed imp f9 sbc aby fd sbc abx fe inc abx
"""
OPS = {}
_t = _OPS.split()
for _i in range(0, len(_t), 3):
    OPS[int(_t[_i], 16)] = (_t[_i + 1], _t[_i + 2])
LEN = {'imp': 1, 'acc': 1, 'imm': 2, 'zp': 2, 'zpx': 2, 'zpy': 2, 'izx': 2, 'izy': 2,
       'rel': 2, 'abs': 3, 'abx': 3, 'aby': 3, 'ind': 3}
SID_STORES = {0x8d, 0x9d, 0x99, 0x8e, 0x8c}          # sta abs / abs,x / abs,y, stx, sty
RMW = {'asl', 'lsr', 'rol', 'ror', 'inc', 'dec'}


def fail(msg):
    sys.exit('sid_tune: ' + msg)


def parse(data):
    if len(data) < 0x76 or data[:4] not in (b'PSID', b'RSID'):
        fail('not a PSID file')
    if data[:4] == b'RSID':
        fail('RSID tunes need a real C64 environment (CIA timers, KERNAL); use a PSID')
    ver, off, load, init, play, songs, start, speed = struct.unpack('>HHHHHHHI', data[4:22])
    if not 1 <= ver <= 4:
        fail(f'unknown PSID version {ver}')
    body = data[off:]
    if load == 0:
        load = body[0] | body[1] << 8
        body = body[2:]
    if not body:
        fail('empty tune')
    if init == 0:
        init = load
    if play == 0:
        fail('PLAY address 0 (the tune installs its own interrupt): not supported')
    start = start or 1
    if not 1 <= start <= songs:
        fail(f'start song {start} outside 1-{songs}')
    flags = struct.unpack('>H', data[0x76:0x78])[0] if ver >= 2 and len(data) >= 0x78 else 0
    # Speed bit for the song (HVSC SID_file_format): bit n-1 for songs 1-32; above 32, bit 31
    # applies, except in PSIDv1 and PlaySID-specific files (flags bit 1), where the bits wrap.
    if ver == 1 or flags & 2:
        speed_bit = (start - 1) % 32
    else:
        speed_bit = min(start, 32) - 1
    if speed >> speed_bit & 1:
        fail(f'song {start} is timed by a CIA timer; only frame-driven (VBI) tunes are supported')
    text = lambda a, b: data[a:b].split(b'\0')[0].decode('latin-1').strip()
    return dict(load=load, body=bytearray(body), init=init, play=play, songs=songs,
                start=start, flags=flags, name=text(0x16, 0x36), author=text(0x36, 0x56),
                released=text(0x56, 0x76))


def trace(mem, lo, hi, entries):
    """Static trace. Returns {addr: (opcode, operand)} for every reached instruction."""
    seen, todo, notes = {}, list(entries), []
    while todo:
        pc = todo.pop()
        while pc not in seen:
            if not lo <= pc < hi:
                fail(f'code at ${pc:04x} is outside the tune image (KERNAL/ROM calls are not available)')
            op = mem[pc - lo]
            if op not in OPS:
                fail(f'undocumented 6502 opcode ${op:02x} at ${pc:04x}: it does something else on the 45GS02')
            name, mode = OPS[op]
            n = LEN[mode]
            if pc + n > hi:
                fail(f'instruction at ${pc:04x} runs off the end of the image')
            arg = mem[pc - lo + 1] | (mem[pc - lo + 2] << 8 if n == 3 else 0) if n > 1 else None
            seen[pc] = (op, arg)
            nxt = pc + n
            if mode == 'rel':
                todo.append((nxt + (arg - 256 if arg > 127 else arg)) & 0xffff)
            if name == 'jsr':
                todo.append(arg)
            if name == 'jmp' and mode == 'abs':
                nxt = arg
            if name == 'jmp' and mode == 'ind':
                notes.append(f'indirect jmp at ${pc:04x}: its targets were not checked')
                break
            if name in ('rts', 'rti', 'brk'):
                break
            pc = nxt
    return seen, notes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('sid')
    ap.add_argument('out_file')
    ap.add_argument('out_asm')
    ap.add_argument('--window', default='1000-2fff', help='bank 0 range kept for the tune (hex, inclusive)')
    ap.add_argument('--thunks', default='3000', help='address where OUT_ASM is assembled (hex)')
    ap.add_argument('--attic', default='80c0000', help='attic address the game loads it to (hex)')
    a = ap.parse_args()
    wlo, whi = (int(x, 16) for x in a.window.split('-'))
    thunk_base = int(a.thunks, 16)
    t = parse(open(a.sid, 'rb').read())
    lo, mem = t['load'], t['body']
    hi = lo + len(mem)
    if lo < wlo or hi - 1 > whi:
        fail(f'tune occupies ${lo:04x}-${hi - 1:04x}, outside the window ${wlo:04x}-${whi:04x} '
             '(relocate it, e.g. with sidreloc, or move the window)')
    for what in ('init', 'play'):
        if not lo <= t[what] < hi:
            fail(f'{what.upper()} ${t[what]:04x} is outside the image')

    code, notes = trace(mem, lo, hi, [t['init'], t['play']])
    sites, outside = [], set()
    for pc, (op, arg) in sorted(code.items()):
        name, mode = OPS[op]
        if mode in ('abs', 'abx', 'aby') and arg is not None and 0xd400 <= arg <= 0xd7ff:
            if op in SID_STORES and arg <= 0xd41f:
                sites.append(pc)
            elif name in RMW or name.startswith('st'):
                fail(f'{name} ${arg:04x} at ${pc:04x}: only plain stores to SID 1 can be mirrored')
        if name.startswith('st') or name in RMW:
            if mode in ('zp', 'zpx', 'zpy') and arg < 0x90:
                fail(f'{name} ${arg:02x} at ${pc:04x}: base page below $90 belongs to the game')
            if mode in ('abs', 'abx', 'aby') and not lo <= arg < hi and not 0xd400 <= arg <= 0xd41f:
                outside.add(f'${arg:04x}@${pc:04x}')
            if mode in ('izx', 'izy'):
                notes.append(f'indirect store at ${pc:04x}: its target was not checked')

    # patch: each distinct SID store gets one thunk, every site JSRs to it
    thunks = {}
    for pc in sites:
        op, arg = code[pc]
        key = (op, arg)
        if key not in thunks:
            thunks[key] = thunk_base + 7 * len(thunks)
        dst = thunks[key]
        mem[pc - lo:pc - lo + 3] = bytes((0x20, dst & 255, dst >> 8))
    for pc, (op, arg) in code.items():          # self-modifying code must not touch a patched site
        name, mode = OPS[op]
        if name.startswith('st') and mode in ('abs', 'abx', 'aby') and any(s <= arg < s + 3 for s in sites):
            fail(f'${pc:04x} modifies the SID store at ${arg:04x}: cannot mirror this tune')

    with open(a.out_file, 'wb') as f:
        f.write(struct.pack('<H', lo) + mem)
    out = [f'; generated by tools/sid_tune.py from {a.sid.replace(chr(92), "/").split("/")[-1]}: do not edit',
           f'; "{t["name"]}" by {t["author"]} ({t["released"]}), song {t["start"]} of {t["songs"]}',
           f'TITLE_SID_LOAD = ${lo:04x}', f'TITLE_SID_BYTES = {len(mem)}',
           f'TITLE_SID_INIT = ${t["init"]:04x}', f'TITLE_SID_PLAY = ${t["play"]:04x}',
           f'TITLE_SID_SONG = {t["start"] - 1}', f'TITLE_SID_ATTIC = ${a.attic}',
           f'TITLE_SID_WINDOW_LO = ${wlo:04x}', f'TITLE_SID_WINDOW_HI = ${whi:04x}',
           f'TITLE_SID_PAL = {1 if (t["flags"] >> 2 & 3) != 2 else 0}  ; 0 = made for NTSC',
           '; SID 1 stores, rewritten as JSRs to these: the same store to SID 1 and SID 2',
           'title_sid_thunks:']
    for (op, arg), addr in sorted(thunks.items(), key=lambda kv: kv[1]):
        name, mode = OPS[op]
        suffix = {'abs': '', 'abx': ',x', 'aby': ',y'}[mode]
        out += [f'    .cerror * != ${addr:04x}, "title_sid_thunks must be assembled at ${thunk_base:04x}"',
                f'    {name} ${arg:04x}{suffix}', f'    {name} ${arg + MIRROR:04x}{suffix}', '    rts']
    with open(a.out_asm, 'w', newline='\n') as f:
        f.write('\n'.join(out) + '\n')
    print(f'sid_tune: "{t["name"]}" ${lo:04x}-${hi - 1:04x}, {len(code)} instructions traced, '
          f'{len(sites)} SID stores mirrored through {len(thunks)} thunks')
    if outside:
        print('sid_tune: note: stores outside the image (check they are unreachable or harmless): '
              + ' '.join(sorted(outside)))
    for n in notes:
        print('sid_tune: note: ' + n)


if __name__ == '__main__':
    main()
