"""Read files from a C64 D64 disk image (35 or 40 tracks), without c1541.

  import d64
  disk = d64.D64('private/resources/game.d64')
  disk.files()            -> [(name, type, blocks)]
  disk.read('archon i')   -> bytes (the whole file, PRG load address included)

  python private/tools/d64.py IMAGE.d64 [NAME OUT]   list the directory, or extract one file
Names compare case-insensitively (directory names are PETSCII, shown as ASCII).
"""
import sys

SECTORS = [21] * 17 + [19] * 7 + [18] * 6 + [17] * 10      # tracks 1-40
TYPES = ['del', 'seq', 'prg', 'usr', 'rel']


class D64:
    def __init__(self, path):
        self.data = open(path, 'rb').read()

    def sector(self, track, sec):
        off = sum(SECTORS[:track - 1]) * 256 + sec * 256
        return self.data[off:off + 256]

    def _entries(self):
        t, s = 18, 1
        while t:
            blk = self.sector(t, s)
            for i in range(8):
                e = blk[i * 32:i * 32 + 32]
                if e[2] & 7:
                    name = bytes(e[5:21]).rstrip(b'\xa0').decode('latin-1')
                    yield name, TYPES[(e[2] & 7) % 5], e[3], e[4], e[30] | e[31] << 8
            t, s = blk[0], blk[1]

    def files(self):
        return [(n, ty, b) for n, ty, _, _, b in self._entries()]

    def read(self, name):
        for n, _, t, s, _ in self._entries():
            if n.lower() == name.lower():
                out = bytearray()
                while t:
                    blk = self.sector(t, s)
                    t, s = blk[0], blk[1]
                    out += blk[2:] if t else blk[2:s + 1]
                return bytes(out)
        raise KeyError(name)


if __name__ == '__main__':
    disk = D64(sys.argv[1])
    if len(sys.argv) > 3:
        open(sys.argv[3], 'wb').write(disk.read(sys.argv[2]))
    else:
        for n, ty, b in disk.files():
            print('%4d  "%s" %s' % (b, n, ty))
