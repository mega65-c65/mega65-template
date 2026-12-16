"""MCTS tileset files: read, write, describe, and convert to and from PNG sheets.

The format is documented in docs/TILESET_FORMAT.md. In short: a 64-byte
header, a 16-byte entry per tile, the palette (all reds, all greens, all
blues, nibble-swapped), then every tile's 64-byte full-colour characters back
to back. On disk it is a PRG, so a 2-byte $00 $00 load address comes first.
From mega-simcity (tools/art/mcts.py), whose TILE-EDIT edits these files on
the MEGA65.

Library use:
    from mcts import Tile, Tileset, from_sheet
    ts = Tileset('MY GAME', palette=[(r, g, b), ...])   # 0..255 display values
    ts.tiles.append(Tile(1, 'GRASS', 1, 1, [bytes(64)], category=1))
    ts.save('target/assets/tileset')
    ts = Tileset.load('target/assets/tileset')
    ts = from_sheet('src/assets/tiles/tiles.png', 'src/assets/tiles/tiles.txt', 'MY GAME')

Command line:
    python mcts.py info FILE                        header and tile list
    python mcts.py png FILE OUT.png                 every tile drawn on a sheet (to look at)
    python mcts.py export FILE OUT.png OUT.txt      an editable sheet and its tile list
    python mcts.py import SHEET.png TILES.txt OUT [NAME] [FIRST]
                                                    a sheet and tile list -> a tileset

A tile list has one line per tile: id name x y w h [category], with x, y, w
and h in 8x8 characters on the sheet. '#' starts a comment. On the sheet,
transparent pixels (alpha < 128) become colour 0; the art's colours are
quantised into entries FIRST (default 1) to 255. `export` then `import` gives
the same tiles back (the palette entries may be in another order).
"""

import struct
import sys

MAGIC = b'MCTS'
VERSION = 1
HEADER_LEN = 64
ENTRY_LEN = 16
FMT_FCM = 0                 # 256-colour characters, 64 bytes each
CHAR_BYTES = 64
NAME_LEN = 12
TILE_NAME_LEN = 10
MAX_BODY = 65534            # one KERNAL load into a 64 KB bank


def petscii_name(s, n):
    """Upper-case PETSCII, padded with spaces. Letters, digits and the
    printable ASCII punctuation are the same bytes in PETSCII upper case."""
    s = s.upper()
    if len(s) > n:
        raise ValueError(f'name {s!r} is longer than {n} characters')
    for ch in s:
        if not (0x20 <= ord(ch) <= 0x5F):
            raise ValueError(f'name {s!r}: {ch!r} is not printable PETSCII')
    return s.encode('ascii').ljust(n, b' ')


def swap(v):
    """Display value <-> VIC-IV palette byte (the two nibbles swapped)."""
    return ((v & 0x0F) << 4) | (v >> 4)


class Tile:
    def __init__(self, tid, name, w, h, chars, category=0, flags=0):
        self.id, self.name, self.w, self.h = tid, name, w, h
        self.chars = [bytes(c) for c in chars]
        self.category, self.flags = category, flags

    def check(self):
        if not 1 <= self.id <= 0xFFFF:
            raise ValueError(f'tile {self.name}: id {self.id} out of range 1..65535')
        if not (1 <= self.w <= 255 and 1 <= self.h <= 255):
            raise ValueError(f'tile {self.name}: size {self.w}x{self.h} out of range')
        if len(self.chars) != self.w * self.h:
            raise ValueError(f'tile {self.name}: {len(self.chars)} characters for {self.w}x{self.h}')
        for c in self.chars:
            if len(c) != CHAR_BYTES:
                raise ValueError(f'tile {self.name}: a character is not {CHAR_BYTES} bytes')


class Tileset:
    def __init__(self, name, palette=None, tiles=None):
        self.name = name
        self.palette = list(palette or [])          # [(r, g, b)] display values 0..255
        self.tiles = list(tiles or [])

    # ---- writing ----
    def to_bytes(self):
        ncol = len(self.palette)
        if not 1 <= ncol <= 256:
            raise ValueError(f'{ncol} palette colours (1..256)')
        ids = set()
        for t in self.tiles:
            t.check()
            if t.id in ids:
                raise ValueError(f'tile id {t.id} is used twice')
            ids.add(t.id)
        if len(self.tiles) > 0xFFFF:
            raise ValueError('too many tiles')
        hdr = (MAGIC + bytes([VERSION]) + struct.pack('<H', HEADER_LEN) + bytes([FMT_FCM])
               + petscii_name(self.name, NAME_LEN) + bytes([ncol & 0xFF])
               + struct.pack('<H', len(self.tiles)))
        hdr = hdr.ljust(HEADER_LEN, b'\0')
        table = b''.join(struct.pack('<HBBBB', t.id, t.w, t.h, t.flags, t.category)
                         + petscii_name(t.name, TILE_NAME_LEN) for t in self.tiles)
        pal = bytes(swap(c[0]) for c in self.palette) + bytes(swap(c[1]) for c in self.palette) \
            + bytes(swap(c[2]) for c in self.palette)
        chars = b''.join(c for t in self.tiles for c in t.chars)
        body = hdr + table + pal + chars
        if len(body) > MAX_BODY:
            raise ValueError(f'tileset is {len(body)} bytes; the limit is {MAX_BODY}')
        return body

    def save(self, path):
        body = self.to_bytes()
        with open(path, 'wb') as f:
            f.write(b'\0\0' + body)
        return len(body)

    # ---- reading ----
    @classmethod
    def from_bytes(cls, body):
        if body[:4] != MAGIC:
            raise ValueError('not an MCTS tileset (no MCTS id)')
        ver = body[4]
        if ver > VERSION:
            raise ValueError(f'version {ver} is newer than this reader ({VERSION})')
        hlen = struct.unpack_from('<H', body, 5)[0]
        if body[7] != FMT_FCM:
            raise ValueError(f'character format {body[7]} is not supported')
        name = body[8:8 + NAME_LEN].decode('ascii', 'replace').rstrip()
        ncol = body[20] or 256
        ntiles = struct.unpack_from('<H', body, 21)[0]
        p = hlen
        entries = []
        for _ in range(ntiles):
            tid, w, h, flags, cat = struct.unpack_from('<HBBBB', body, p)
            tname = body[p + 6:p + ENTRY_LEN].decode('ascii', 'replace').rstrip()
            entries.append((tid, w, h, flags, cat, tname))
            p += ENTRY_LEN
        r, g, b = body[p:p + ncol], body[p + ncol:p + 2 * ncol], body[p + 2 * ncol:p + 3 * ncol]
        palette = [(swap(r[i]), swap(g[i]), swap(b[i])) for i in range(ncol)]
        p += 3 * ncol
        need = sum(w * h for _, w, h, _, _, _ in entries) * CHAR_BYTES
        if len(body) - p != need:
            raise ValueError(f'character data is {len(body) - p} bytes; the tile table needs {need}')
        tiles = []
        for tid, w, h, flags, cat, tname in entries:
            n = w * h
            chars = [body[p + k * CHAR_BYTES:p + (k + 1) * CHAR_BYTES] for k in range(n)]
            p += n * CHAR_BYTES
            tiles.append(Tile(tid, tname, w, h, chars, cat, flags))
        return cls(name, palette, tiles)

    @classmethod
    def load(cls, path):
        data = open(path, 'rb').read()
        return cls.from_bytes(data[2:])           # skip the PRG load address

    def tile(self, tid):
        for t in self.tiles:
            if t.id == tid:
                return t
        raise KeyError(tid)


# ---- PNG sheets ------------------------------------------------------------------------

def sheet(ts, cols=16):
    """Every tile drawn at 1:1 on a grey sheet, in table order (PIL image). For looking at."""
    from PIL import Image
    pal = ts.palette + [(0, 0, 0)] * (256 - len(ts.palette))
    pad, x, y, rowh, maxw = 4, 4, 4, 0, cols * 8 * 4
    places = []
    for t in ts.tiles:
        w, h = t.w * 8, t.h * 8
        if x + w > maxw and x > pad:
            x, y = pad, y + rowh + pad
            rowh = 0
        places.append((t, x, y))
        x += w + pad
        rowh = max(rowh, h)
    im = Image.new('RGB', (maxw + pad, y + rowh + pad), (60, 60, 60))
    px = im.load()
    for t, ox, oy in places:
        for k, c in enumerate(t.chars):
            cx, cy = ox + (k % t.w) * 8, oy + (k // t.w) * 8
            for i, v in enumerate(c):
                px[cx + i % 8, cy + i // 8] = pal[v]
    return im


def to_sheet(ts, cols=32):
    """An editable RGBA sheet on an 8x8 character grid, and its tile list lines.
    Colour 0 is drawn transparent. Tiles are packed in rows, cols characters wide."""
    from PIL import Image
    pal = ts.palette + [(0, 0, 0)] * (256 - len(ts.palette))
    cols = max([cols] + [t.w for t in ts.tiles])
    x = y = rowh = 0
    places = []
    for t in ts.tiles:
        if x + t.w > cols and x > 0:
            x, y, rowh = 0, y + rowh, 0
        places.append((t, x, y))
        x += t.w
        rowh = max(rowh, t.h)
    im = Image.new('RGBA', (cols * 8, max(1, y + rowh) * 8), (0, 0, 0, 0))
    px = im.load()
    lines = ['# id  name        x   y   w   h  category   (x, y, w, h in 8x8 characters)']
    for t, cx, cy in places:
        lines.append(f'{t.id:<5d} {t.name.replace(" ", "_"):10s} {cx:3d} {cy:3d} {t.w:3d} {t.h:3d}  {t.category}')
        for k, c in enumerate(t.chars):
            ox, oy = (cx + k % t.w) * 8, (cy + k // t.w) * 8
            for i, v in enumerate(c):
                if v:
                    px[ox + i % 8, oy + i // 8] = pal[v] + (255,)
    return im, lines


def read_tile_list(path):
    """A tile list -> [(id, name, x, y, w, h, category)]. '_' in a name is a space."""
    out = []
    for n, line in enumerate(open(path), 1):
        line = line.split('#', 1)[0].split()
        if not line:
            continue
        if len(line) not in (6, 7):
            raise ValueError(f'{path}:{n}: want id name x y w h [category]')
        tid, name = int(line[0], 0), line[1].replace('_', ' ')
        x, y, w, h = (int(v, 0) for v in line[2:6])
        cat = int(line[6], 0) if len(line) == 7 else 0
        out.append((tid, name, x, y, w, h, cat))
    return out


def from_sheet(png, tile_list, name, first=1, fixed=()):
    """A PNG sheet and a tile list -> a Tileset. Transparent pixels are colour 0,
    entries 1..first-1 are `fixed` (padded with black), and the art's colours are
    quantised into entries first..255."""
    from PIL import Image
    from m65assets import quantize
    if not 1 <= first <= 255:
        raise ValueError('first must be 1..255')
    im = Image.open(png).convert('RGBA')
    specs = read_tile_list(tile_list)
    cut = []                                    # per tile: per char, 64 RGB or None
    for tid, tname, x, y, w, h, cat in specs:
        if (x + w) * 8 > im.width or (y + h) * 8 > im.height:
            raise ValueError(f'tile {tid} {tname}: {w}x{h} at {x},{y} runs off the {im.width}x{im.height} sheet')
        chars = []
        for k in range(w * h):
            ox, oy = (x + k % w) * 8, (y + k // w) * 8
            pix = []
            for i in range(64):
                p = im.getpixel((ox + i % 8, oy + i // 8))
                pix.append(tuple(p[:3]) if p[3] >= 128 else None)
            chars.append(pix)
        cut.append(chars)
    colours, lookup = quantize(cut, 256 - first)    # tiles -> chars -> pixels
    pal = [(0, 0, 0)] + list(fixed)[:first - 1]
    pal += [(0, 0, 0)] * (first - len(pal)) + colours
    tiles = []
    for (tid, tname, x, y, w, h, cat), chars in zip(specs, cut):
        data = [bytes(0 if p is None else first + lookup[p] for p in c) for c in chars]
        tiles.append(Tile(tid, tname, w, h, data, cat))
    return Tileset(name, pal, tiles)


def main(argv):
    if len(argv) >= 2 and argv[0] == 'info':
        ts = Tileset.load(argv[1])
        nch = sum(t.w * t.h for t in ts.tiles)
        print(f'{argv[1]}: "{ts.name}", {len(ts.palette)} colours, {len(ts.tiles)} tiles, {nch} characters')
        for t in ts.tiles:
            print(f'  {t.id:5d}  {t.name:10s}  {t.w:3d}x{t.h:<3d}  cat {t.category}  flags {t.flags}')
    elif len(argv) >= 3 and argv[0] == 'png':
        sheet(Tileset.load(argv[1])).save(argv[2])
    elif len(argv) >= 4 and argv[0] == 'export':
        im, lines = to_sheet(Tileset.load(argv[1]))
        im.save(argv[2])
        with open(argv[3], 'w') as f:
            f.write('\n'.join(lines) + '\n')
    elif len(argv) >= 4 and argv[0] == 'import':
        name = argv[4] if len(argv) >= 5 else 'TILESET'
        first = int(argv[5], 0) if len(argv) >= 6 else 1
        n = from_sheet(argv[1], argv[2], name, first).save(argv[3])
        print(f'{argv[3]}: {n} bytes')
    else:
        print(__doc__)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
