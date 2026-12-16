"""Procedural enhancement of low-resolution C64 shapes into shaded 256-colour art.

A shape is a list of rows of colour classes (0 = transparent, 1-3 = the C64 colour that
pixel used), at C64 multicolour resolution (each pixel 2 wide). enhance() returns RGB
rows (None = transparent) at 1:1 resolution:

  1. smooth   the 2:1 pixels are split into two half pixels, following the diagonals of
              the shape (scale2x-style), so edges no longer step in pairs
  2. shade    every class has a material (a ramp of 5 colours, dark to light). A pixel's
              tone comes from where it sits in the shape: edges facing the light (top
              left) are lit, edges facing away are shaded, plus a top-to-bottom gradient
  3. outline  transparent pixels touching the shape get the rim colour
"""


def lerp(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def ramp(base, dark=(0, 0, 0), light=(255, 255, 255), spread=0.55):
    """5 tones of a material: deep, dark, base, light, highlight"""
    return [lerp(base, dark, spread), lerp(base, dark, spread * 0.5), base,
            lerp(base, light, spread * 0.45), lerp(base, light, spread * 0.8)]


def smooth(rows):
    """2:1 multicolour pixels -> 1:1, splitting each along the shape's diagonals"""
    h, w = len(rows), len(rows[0])

    def at(x, y):
        return rows[y][x] if 0 <= x < w and 0 <= y < h else 0

    out = []
    for y in range(h):
        line = []
        for x in range(w):
            e = rows[y][x]
            b, d, f, hh = at(x, y - 1), at(x - 1, y), at(x + 1, y), at(x, y + 1)
            left = right = e
            # scale2x: a corner takes its neighbours' value when they agree diagonally.
            # A half pixel changes only when its top and bottom corners agree.
            tl = d if (d == b and b != f and d != hh) else e
            bl = d if (d == hh and d != b and hh != f) else e
            tr = f if (b == f and b != d and f != hh) else e
            br = f if (hh == f and d != hh and f != b) else e
            if tl == bl:
                left = tl
            elif e == 0:
                left = tl or bl
            if tr == br:
                right = tr
            elif e == 0:
                right = tr or br
            line += [left, right]
        out.append(line)
    return out


def enhance(rows, materials, rim, hires=False):
    """rows: classes at multicolour resolution (hires=True: already 1:1, kept as is);
    materials: {class: 5-tone ramp}; rim: outline colour (None = no outline).
    Returns RGB rows (None = transparent)."""
    px = [list(r) for r in rows] if hires else smooth(rows)
    h, w = len(px), len(px[0])

    def solid(x, y):
        return 0 <= x < w and 0 <= y < h and px[y][x] != 0

    top = next((y for y in range(h) if any(px[y])), 0)
    bot = max((y for y in range(h) if any(px[y])), default=h - 1)
    span = max(1, bot - top)
    out = [[None] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            c = px[y][x]
            if c:
                tone = 2.0
                lit = (not solid(x - 1, y)) + (not solid(x, y - 1)) + 0.5 * (not solid(x - 1, y - 1))
                shade = (not solid(x + 1, y)) + (not solid(x, y + 1)) + 0.5 * (not solid(x + 1, y + 1))
                tone += 0.9 * lit - 0.9 * shade
                # a second ring in from the edge, for a rounded look
                if lit == 0 and (not solid(x - 2, y) or not solid(x, y - 2)):
                    tone += 0.4
                if shade == 0 and (not solid(x + 2, y) or not solid(x, y + 2)):
                    tone -= 0.4
                tone += 0.8 * (0.5 - (y - top) / span)
                r = materials[c]
                out[y][x] = r[max(0, min(4, int(round(tone))))]
            elif rim is not None and any(solid(x + dx, y + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)):
                out[y][x] = rim
    return out
