"""Read files from an Amiga ADF disk image (AmigaDOS OFS or FFS), without an Amiga.

  import adf
  disk = adf.ADF('game.adf')
  disk.walk()               -> [(path, size)] of every file
  disk.read('c/startup')    -> bytes

  python private/tools/adf.py IMAGE.adf                list every file
  python private/tools/adf.py IMAGE.adf OUTDIR         extract every file into OUTDIR
Names compare case-insensitively. Non-DOS disks (custom loaders) can't be read this way.
"""
import os
import struct
import sys

BLOCK = 512
ROOT_BLOCK = 880                        # a double-density disk's root


class ADF:
    def __init__(self, path):
        self.data = open(path, 'rb').read()
        if self.data[:3] != b'DOS':
            raise ValueError('not an AmigaDOS disk (custom bootblock)')
        self.ffs = self.data[3] & 1

    def block(self, n):
        return self.data[n * BLOCK:(n + 1) * BLOCK]

    def long(self, blk, off):
        return struct.unpack('>I', blk[off:off + 4])[0]

    def name(self, blk):
        n = blk[BLOCK - 80]
        return blk[BLOCK - 79:BLOCK - 79 + n].decode('latin-1')

    def entries(self, dir_block):
        """[(name, block, is_dir)] of one directory (its hash chains)"""
        blk = self.block(dir_block)
        out = []
        for i in range(72):
            h = self.long(blk, 24 + 4 * i)
            while h:
                e = self.block(h)
                sec_type = struct.unpack('>i', e[BLOCK - 4:])[0]
                out.append((self.name(e), h, sec_type == 2))
                h = self.long(e, BLOCK - 16)        # next in the hash chain
        return sorted(out)

    def walk(self, dir_block=ROOT_BLOCK, prefix=''):
        out = []
        for name, blk, is_dir in self.entries(dir_block):
            if is_dir:
                out += self.walk(blk, prefix + name + '/')
            else:
                out.append((prefix + name, self.long(self.block(blk), BLOCK - 188)))
        return out

    def find(self, path):
        blk = ROOT_BLOCK
        for part in path.split('/'):
            for name, b, _ in self.entries(blk):
                if name.lower() == part.lower():
                    blk = b
                    break
            else:
                raise KeyError(path)
        return blk

    def read(self, path):
        hdr = self.block(self.find(path))
        size = self.long(hdr, BLOCK - 188)
        if not self.ffs:                    # OFS: data blocks are chained, 488 bytes each
            out, n = bytearray(), self.long(hdr, 16)
            while n and len(out) < size:
                d = self.block(n)
                out += d[24:24 + self.long(d, 12)]
                n = self.long(d, 16)
            return bytes(out[:size])
        # FFS: the header (then extension blocks) lists the data blocks, last entry first
        blocks, h = [], hdr
        while True:
            count = self.long(h, 8)
            blocks += [self.long(h, 24 + 4 * (71 - i)) for i in range(count)]
            ext = self.long(h, BLOCK - 8)
            if not ext:
                break
            h = self.block(ext)
        return b''.join(self.block(b) for b in blocks)[:size]


if __name__ == '__main__':
    disk = ADF(sys.argv[1])
    files = disk.walk()
    for path, size in files:
        print('%8d  %s' % (size, path))
        if len(sys.argv) > 2:
            out = os.path.join(sys.argv[2], *path.split('/'))
            os.makedirs(os.path.dirname(out), exist_ok=True)
            open(out, 'wb').write(disk.read(path))
