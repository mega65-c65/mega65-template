"""Tracing 6502 disassembler for studying C64 originals.

Reads a .prg (2-byte load address) or a raw memory dump, follows code from the entry points
(jsr / jmp / branches, stopping at rts / rti / jmp / brk), and writes a listing where traced code
is disassembled and everything else is shown as hex data.

  python private/tools/disasm6502.py IN.prg OUT.lst --entry 6100 [--entry ADDR ...]
         [--base ADDR] (raw file without a load address) [--range LO-HI] (list only this)

Labels: Sxxxx = jsr target, Jxxxx = jump/branch target. Indirect jumps are not followed; add
their targets with --entry. Undocumented opcodes stop the trace (shown as data).
"""
import argparse

MODES = {  # mode -> (length, format)
    'imp': (1, ''), 'acc': (1, 'a'), 'imm': (2, '#$%02x'), 'zp': (2, '$%02x'),
    'zpx': (2, '$%02x,x'), 'zpy': (2, '$%02x,y'), 'izx': (2, '($%02x,x)'),
    'izy': (2, '($%02x),y'), 'abs': (3, '$%04x'), 'abx': (3, '$%04x,x'),
    'aby': (3, '$%04x,y'), 'ind': (3, '($%04x)'), 'rel': (2, '$%04x'),
}

# the documented 6502 opcodes: "op mnemonic mode" triples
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
""".split()
OPS = {int(_OPS[i], 16): (_OPS[i + 1], _OPS[i + 2]) for i in range(0, len(_OPS), 3)}
ENDS = {'rts', 'rti', 'brk'}


def load(path, base):
    data = open(path, 'rb').read()
    if base is None:
        base, data = data[0] | data[1] << 8, data[2:]
    return base, data


def trace(mem, base, entries):
    """returns {addr: (mnemonic, mode, operand_value, length)} and label kinds"""
    code, labels = {}, {}
    todo = list(entries)
    for e in entries:
        labels[e] = 'S'
    end = base + len(mem)
    while todo:
        pc = todo.pop()
        while base <= pc < end and pc not in code:
            op = mem[pc - base]
            if op not in OPS:
                break
            mn, mode = OPS[op]
            n = MODES[mode][0]
            if pc + n > end:
                break
            v = None
            if n == 2:
                v = mem[pc - base + 1]
                if mode == 'rel':
                    v = (pc + 2 + (v - 256 if v > 127 else v)) & 0xffff
            elif n == 3:
                v = mem[pc - base + 1] | mem[pc - base + 2] << 8
            code[pc] = (mn, mode, v, n)
            if mode == 'rel' or (mn in ('jmp', 'jsr') and mode == 'abs'):
                labels.setdefault(v, 'S' if mn == 'jsr' else 'J')
                todo.append(v)
            if mn in ENDS or mn == 'jmp':
                break
            pc += n
    return code, labels


def listing(mem, base, code, labels, lo, hi):
    out = []
    pc = max(lo, base)
    hi = min(hi, base + len(mem))
    while pc < hi:
        lab = '%s%04x' % (labels[pc], pc) if pc in labels else ''
        if pc in code:
            mn, mode, v, n = code[pc]
            raw = ' '.join('%02x' % b for b in mem[pc - base:pc - base + n])
            arg = MODES[mode][1] % v if '%' in MODES[mode][1] else MODES[mode][1]
            if v in labels and mode in ('rel', 'abs') and mn in ('jmp', 'jsr') or mode == 'rel':
                arg = '%s%04x' % (labels.get(v, 'J'), v)
            out.append('%04x  %-9s %-6s %s %s' % (pc, raw, lab, mn, arg))
            pc += n
        else:
            run = 0
            while pc + run < hi and pc + run not in code and run < 16 and (run == 0 or pc + run not in labels):
                run += 1
            chunk = mem[pc - base:pc - base + run]
            asc = ''.join(chr(b) if 32 <= b < 127 else '.' for b in chunk)
            out.append('%04x  %-6s .byte %-47s ; %s' % (pc, lab, ' '.join('%02x' % b for b in chunk), asc))
            pc += run
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('inp')
    ap.add_argument('out')
    ap.add_argument('--entry', action='append', default=[])
    ap.add_argument('--base')
    ap.add_argument('--range')
    a = ap.parse_args()
    base, mem = load(a.inp, int(a.base, 16) if a.base else None)
    entries = [int(e, 16) for e in a.entry]
    code, labels = trace(mem, base, entries)
    lo, hi = (int(x, 16) for x in a.range.split('-')) if a.range else (base, base + len(mem))
    lines = listing(mem, base, code, labels, lo, hi)
    open(a.out, 'w').write('\n'.join(lines) + '\n')
    print('%s: %d instructions traced, %d labels' % (a.out, len(code), len(labels)))


if __name__ == '__main__':
    main()
