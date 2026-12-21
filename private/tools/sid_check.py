"""Check the patched title tune against the original PSID, in a small 6502 emulator.

  python private/tools/sid_check.py ORIGINAL.sid PATCHED_FILE GAME_PRG [frames]

PATCHED_FILE: titlesid as written to the disk (2-byte header). GAME_PRG: the game's PRG
(battle65 from the D81), which supplies the thunks at $3000 as assembled. Runs INIT, then
PLAY once a frame, in both and compares:
- the SID 1 writes, in order: they must be identical;
- in the patched run, each SID 1 write must be followed at once by the same value at +$20;
- every write outside the tune image, base page $FB-$FE and the SIDs is reported.
"""
import struct
import sys


class CPU:
    def __init__(self, mem, log):
        self.m, self.log = mem, log
        self.a = self.x = self.y = 0
        self.s, self.p = 0xff, 0x24

    def rd(self, a): return self.m[a & 0xffff]

    def wr(self, a, v):
        a &= 0xffff
        self.log.append((a, v))
        self.m[a] = v

    def w16(self, a): return self.rd(a) | self.rd(a + 1) << 8

    def push(self, v): self.m[0x100 + self.s] = v; self.s = (self.s - 1) & 255

    def pull(self): self.s = (self.s + 1) & 255; return self.m[0x100 + self.s]

    def nz(self, v): self.p = (self.p & 0x7d) | (v & 0x80) | (0 if v else 2); return v

    def flag(self, b, on): self.p = self.p | b if on else self.p & ~b

    def call(self, addr, a=0, limit=200000):
        self.a = a
        self.push(0xff); self.push(0xfe)            # return to $ffff: stop
        pc = addr
        for _ in range(limit):
            if pc == 0xffff:
                return
            pc = self.step(pc)
        raise RuntimeError('runaway')

    def step(self, pc):
        op = self.rd(pc)
        b1, w = self.rd(pc + 1), self.w16(pc + 1)
        cc, aaa, bbb = op & 3, op >> 5, (op >> 2) & 7
        # addressing
        def ea(mode):
            if mode == 'zp': return b1, 2
            if mode == 'zpx': return (b1 + self.x) & 255, 2
            if mode == 'zpy': return (b1 + self.y) & 255, 2
            if mode == 'abs': return w, 3
            if mode == 'abx': return (w + self.x) & 0xffff, 3
            if mode == 'aby': return (w + self.y) & 0xffff, 3
            if mode == 'izx': z = (b1 + self.x) & 255; return self.rd(z) | self.rd((z + 1) & 255) << 8, 2
            if mode == 'izy': return ((self.rd(b1) | self.rd((b1 + 1) & 255) << 8) + self.y) & 0xffff, 2
        single = {0x00: 'brk', 0x08: 'php', 0x18: 'clc', 0x20: 'jsr', 0x28: 'plp', 0x38: 'sec',
                  0x40: 'rti', 0x48: 'pha', 0x4c: 'jmp', 0x58: 'cli', 0x60: 'rts', 0x68: 'pla',
                  0x6c: 'jmpi', 0x78: 'sei', 0x88: 'dey', 0x8a: 'txa', 0x98: 'tya', 0x9a: 'txs',
                  0xa8: 'tay', 0xaa: 'tax', 0xb8: 'clv', 0xba: 'tsx', 0xc8: 'iny', 0xca: 'dex',
                  0xd8: 'cld', 0xe8: 'inx', 0xea: 'nop', 0xf8: 'sed'}
        if op in single:
            n = single[op]
            if n == 'jsr': r = pc + 2; self.push(r >> 8); self.push(r & 255); return w
            if n == 'rts': lo = self.pull(); return ((self.pull() << 8 | lo) + 1) & 0xffff
            if n == 'jmp': return w
            if n == 'jmpi': return self.rd(w) | self.rd((w & 0xff00) | ((w + 1) & 255)) << 8
            if n == 'pha': self.push(self.a)
            elif n == 'pla': self.a = self.nz(self.pull())
            elif n == 'php': self.push(self.p | 0x30)
            elif n == 'plp': self.p = self.pull()
            elif n in ('clc', 'sec'): self.flag(1, n == 'sec')
            elif n in ('cli', 'sei'): self.flag(4, n == 'sei')
            elif n in ('cld', 'sed'): self.flag(8, n == 'sed')
            elif n == 'clv': self.flag(0x40, False)
            elif n == 'dey': self.y = self.nz((self.y - 1) & 255)
            elif n == 'iny': self.y = self.nz((self.y + 1) & 255)
            elif n == 'dex': self.x = self.nz((self.x - 1) & 255)
            elif n == 'inx': self.x = self.nz((self.x + 1) & 255)
            elif n == 'txa': self.a = self.nz(self.x)
            elif n == 'tya': self.a = self.nz(self.y)
            elif n == 'tax': self.x = self.nz(self.a)
            elif n == 'tay': self.y = self.nz(self.a)
            elif n == 'tsx': self.x = self.nz(self.s)
            elif n == 'txs': self.s = self.x
            elif n == 'nop': pass
            else: raise RuntimeError(f'{n} at ${pc:04x}')
            if self.p & 8: raise RuntimeError('decimal mode not modelled')
            return pc + 1
        if cc == 0 and bbb == 4:                      # branches
            cond = [(0x80, 1), (0x80, 0), (0x40, 1), (0x40, 0), (1, 1), (1, 0), (2, 1), (2, 0)]
            f, want = {0: cond[1], 1: cond[0], 2: cond[3], 3: cond[2], 4: cond[5], 5: cond[4], 6: cond[7], 7: cond[6]}[aaa]
            if bool(self.p & f) == bool(want):
                return (pc + 2 + (b1 - 256 if b1 > 127 else b1)) & 0xffff
            return pc + 2
        if cc == 1:
            mode = ['izx', 'zp', 'imm', 'abs', 'izy', 'zpx', 'aby', 'abx'][bbb]
            if mode == 'imm': v, n = b1, 2
            else:
                ad, n = ea(mode)
                if aaa == 4: self.wr(ad, self.a); return pc + n          # sta
                v = self.rd(ad)
            if aaa == 0: self.a = self.nz(self.a | v)
            elif aaa == 1: self.a = self.nz(self.a & v)
            elif aaa == 2: self.a = self.nz(self.a ^ v)
            elif aaa == 3:
                t = self.a + v + (self.p & 1)
                self.flag(0x40, (~(self.a ^ v) & (self.a ^ t)) & 0x80); self.flag(1, t > 255)
                self.a = self.nz(t & 255)
            elif aaa == 5: self.a = self.nz(v)
            elif aaa == 6: t = self.a - v; self.flag(1, t >= 0); self.nz(t & 255)
            elif aaa == 7:
                t = self.a - v - (1 - (self.p & 1))
                self.flag(0x40, ((self.a ^ v) & (self.a ^ t)) & 0x80); self.flag(1, t >= 0)
                self.a = self.nz(t & 255)
            return pc + n
        if cc == 2:
            if bbb == 2:                                # accumulator shifts / ldx imm
                if aaa == 5: self.x = self.nz(b1); return pc + 2
                v = self.a
                v = self.shift(aaa, v); self.a = v; return pc + 1
            mode = {0: 'imm', 1: 'zp', 3: 'abs', 5: 'zpx', 7: 'abx'}[bbb]
            if aaa in (4, 5) and mode in ('zpx', 'abx'): mode = {'zpx': 'zpy', 'abx': 'aby'}[mode]
            if mode == 'imm': self.x = self.nz(b1); return pc + 2
            ad, n = ea(mode)
            if aaa == 4: self.wr(ad, self.x); return pc + n             # stx
            if aaa == 5: self.x = self.nz(self.rd(ad)); return pc + n   # ldx
            v = self.rd(ad)
            if aaa == 6: v = self.nz((v - 1) & 255)
            elif aaa == 7: v = self.nz((v + 1) & 255)
            else: v = self.shift(aaa, v)
            self.wr(ad, v); return pc + n
        if cc == 0:
            mode = {0: 'imm', 1: 'zp', 3: 'abs', 5: 'zpx', 7: 'abx'}[bbb]
            if mode == 'imm': v, n = b1, 2; ad = None
            else: ad, n = ea(mode); v = None
            if aaa == 4: self.wr(ad, self.y); return pc + n             # sty
            if v is None: v = self.rd(ad)
            if aaa == 1:                                                  # bit
                self.p = (self.p & 0x3d) | (v & 0xc0) | (0 if self.a & v else 2)
            elif aaa == 5: self.y = self.nz(v)
            elif aaa == 6: t = self.y - v; self.flag(1, t >= 0); self.nz(t & 255)
            elif aaa == 7: t = self.x - v; self.flag(1, t >= 0); self.nz(t & 255)
            else: raise RuntimeError(f'op ${op:02x} at ${pc:04x}')
            return pc + n
        raise RuntimeError(f'op ${op:02x} at ${pc:04x}')

    def shift(self, aaa, v):
        c = self.p & 1
        if aaa == 0: self.flag(1, v & 0x80); v = (v << 1) & 255
        elif aaa == 1: self.flag(1, v & 0x80); v = ((v << 1) | c) & 255
        elif aaa == 2: self.flag(1, v & 1); v = v >> 1
        elif aaa == 3: self.flag(1, v & 1); v = (v >> 1) | (c << 7)
        return self.nz(v)


def run(image, load, init, play, song, frames, extra=None):
    mem = bytearray(65536)
    if extra:
        for addr, data in extra:
            mem[addr:addr + len(data)] = data
    mem[load:load + len(image)] = image
    log = []
    cpu = CPU(mem, log)
    cpu.call(init, song)
    for _ in range(frames):
        cpu.call(play)
    return log


def main():
    orig_path, patched_path, prg_path = sys.argv[1:4]
    frames = int(sys.argv[4]) if len(sys.argv) > 4 else 50 * 180
    d = open(orig_path, 'rb').read()
    off, load, init, play, songs, start = struct.unpack('>HHHHHH', d[6:18])
    body = d[off:]
    if load == 0: load = body[0] | body[1] << 8; body = body[2:]
    p = open(patched_path, 'rb').read()
    assert p[0] | p[1] << 8 == load
    patched = p[2:]
    g = open(prg_path, 'rb').read()
    glo = g[0] | g[1] << 8
    game = g[2:]
    assert glo == 0x2001
    thunks = game[0x3000 - glo:0x3100 - glo]
    hi = load + len(body)
    a = run(body, load, init, play, start - 1, frames)
    b = run(patched, load, init, play, start - 1, frames, extra=[(0x3000, thunks)])

    sid1 = lambda log: [(ad, v) for ad, v in log if 0xd400 <= ad <= 0xd41f]
    sa, sb = sid1(a), sid1(b)
    print(f'{frames} frames: {len(sa)} SID 1 writes in the original, {len(sb)} in the patched tune')
    assert sa == sb, 'SID 1 write sequence differs'
    bad = 0
    for i, (ad, v) in enumerate(b):
        if 0xd400 <= ad <= 0xd41f and (i + 1 >= len(b) or b[i + 1] != (ad + 0x20, v)):
            bad += 1
    assert not bad, f'{bad} SID 1 writes without the same write to SID 2 straight after'
    assert all(0xd420 <= ad <= 0xd43f for ad, _ in b if 0xd420 <= ad <= 0xd7ff and not 0xd400 <= ad <= 0xd41f)
    other = sorted({ad for ad, _ in b if not (load <= ad < hi or 0xfb <= ad <= 0xfe or 0xd400 <= ad <= 0xd43f
                                              or 0x100 <= ad <= 0x1ff)})
    print('patched: every SID 1 write is followed by the same write to SID 2')
    print('writes outside the image, $FB-$FE, the stack and the SIDs:', ' '.join(f'${x:04x}' for x in other) or 'none')
    regs = {ad: v for ad, v in sa}
    print('last $D418 (volume/filter mode): $%02x' % regs.get(0xd418, 0))


if __name__ == '__main__':
    main()
