"""Independent IFF ILBM decoder: checks a file lib/files/iff.asm saved against the original.
  python private/tests/iff_verify.py ORIG.iff SAVED.iff [ORIG2 SAVED2 ...]
Prints the chunks, the FORM size check and whether pixels and palette are identical, and
writes ORIG_ref.png. Exit status 1 if any pair differs.
"""
import struct, sys
from PIL import Image

def decode(path):
    d = open(path, 'rb').read()
    assert d[:4] == b'FORM' and d[8:12] == b'ILBM', path
    formsize = struct.unpack('>I', d[4:8])[0]
    p = 12; bm = None; pal = [0]*768; chunks = []
    while p < len(d) - 7:
        cid = d[p:p+4]; n = struct.unpack('>I', d[p+4:p+8])[0]; body = d[p+8:p+8+n]
        chunks.append((cid.decode(), n))
        if cid == b'BMHD':
            bm = struct.unpack('>HHhhBBBBHBBhh', body)
        elif cid == b'CMAP':
            pal = list(body) + [0]*(768-len(body))
        elif cid == b'BODY':
            w, h, _, _, npl, mask, comp = bm[:7]
            rb = ((w + 15) // 16) * 2
            planes_per_row = npl + (1 if mask == 1 else 0)
            out = bytearray(); i = 0
            need = rb * planes_per_row * h
            if comp == 0:
                out = bytearray(body[:need])
            else:
                while len(out) < need:
                    c = body[i]; i += 1
                    if c < 128:
                        out += body[i:i+c+1]; i += c + 1
                    elif c > 128:
                        out += bytes([body[i]]) * (257 - c); i += 1
            pix = bytearray(w * h)
            for y in range(h):
                for pl in range(npl):
                    row = out[(y*planes_per_row + pl)*rb:][:rb]
                    for x in range(w):
                        if row[x >> 3] & (0x80 >> (x & 7)):
                            pix[y*w + x] |= 1 << pl
            return dict(w=w, h=h, bm=bm, pal=pal, pix=pix, chunks=chunks,
                        formsize=formsize, filelen=len(d), bodylen=n)
        p += 8 + n + (n & 1)
    raise ValueError('no BODY')

def png(img, path):
    im = Image.frombytes('P', (img['w'], img['h']), bytes(img['pix']))
    im.putpalette(img['pal']); im.save(path)

bad = 0
args = sys.argv[1:]
if not args or len(args) % 2:
    sys.exit(__doc__)
for orig, saved in zip(args[0::2], args[1::2]):
    a = decode(orig); b = decode(saved)
    print(saved, 'chunks', b['chunks'], 'BMHD', b['bm'],
          'FORM size ok' if b['formsize'] == b['filelen'] - 8 else 'FORM size WRONG %d vs %d' % (b['formsize'], b['filelen'] - 8))
    print('  pixels identical:', a['pix'] == b['pix'], ' palette identical:', a['pal'] == b['pal'],
          ' body', a['bodylen'], '->', b['bodylen'])
    png(a, orig.replace('.iff', '_ref.png'))
    bad += not (a['pix'] == b['pix'] and a['pal'] == b['pal'] and b['formsize'] == b['filelen'] - 8)
sys.exit(1 if bad else 0)
