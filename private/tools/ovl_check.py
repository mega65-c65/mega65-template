"""Check that no overlay uses another overlay's labels directly (lib/core/overlay.asm).

  python private/tools/ovl_check.py [src/main.asm] [--resident]

All overlays run in the same window, and one assembly has one symbol table, so 64tass
accepts a `jsr` from overlay 1 straight to a routine in overlay 2, which then runs whatever
is in the window. The only way across is #FAR OVL_X, routine.

It reads the layout from main.asm: each `.section ovlN` ... `.send` and the files it
`.include`s (and the files those include), against the `OVL_NAME = n` constants. Then it
lists:
  - an identifier in one overlay's files that is a label (`name:` at the start of a line)
    defined in another overlay's files;
  - a #FAR whose routine isn't in the overlay it names.
With --resident it also lists the resident part's references to overlay labels, with the
routine they are in. Those are fine when that overlay is surely in the window (just after
ovl_load), so they need reading by hand.
Exit code 1 if anything was found.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'src')

LABEL = re.compile(r'^([A-Za-z][A-Za-z0-9_]*):')
TOKEN = re.compile(r'(?<![\\.\w])([A-Za-z][A-Za-z0-9_]*)\b')   # not \param or .directive
FAR = re.compile(r'#FAR\s+([A-Za-z_]\w*|\d+|\$[0-9a-fA-F]+)\s*,\s*([A-Za-z][A-Za-z0-9_]*)')
SECTION = re.compile(r'^\s+\.section\s+(\w+)')
SEND = re.compile(r'^\s+\.send\b')
INCLUDE = re.compile(r'^\s+\.include\s+"([^"]+)"')
CONST = re.compile(r'^(OVL_\w+)\s*=\s*(\$[0-9a-fA-F]+|\d+)\s*(;|$)')


def code_of(line):
    """the line without strings, comments and macro definitions' parameter lists"""
    line = re.sub(r'"[^"]*"', '""', line)
    line = line.split(';')[0]
    return '' if re.search(r'\.(macro|function|segment)\b', line) else line


def number(s):
    return int(s[1:], 16) if s.startswith('$') else int(s)


def includes(path, seen):
    """path and every file it includes, in order"""
    if path in seen or not os.path.exists(path):
        return []
    seen.add(path)
    out = [path]
    for line in open(path, encoding='utf-8', errors='replace'):
        m = INCLUDE.match(line)
        if m:
            out += includes(os.path.join(SRC, m.group(1)), seen)
    return out


def layout(main):
    """{section: [files]}, {OVL_NAME: n}"""
    groups, consts = {}, {}
    cur = None
    seen = {main}
    for line in open(main, encoding='utf-8', errors='replace'):
        m = CONST.match(line)
        if m:
            consts[m.group(1)] = number(m.group(2))
        m = SECTION.match(line)
        if m:
            cur = m.group(1)
            groups.setdefault(cur, [])
            continue
        if SEND.match(line):
            cur = None
            continue
        m = INCLUDE.match(line)
        if m and cur:
            groups[cur] += includes(os.path.join(SRC, m.group(1)), seen)
    return groups, consts


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    resident = '--resident' in sys.argv
    global SRC
    main_asm = os.path.abspath(args[0]) if args else os.path.join(SRC, 'main.asm')
    SRC = os.path.dirname(main_asm)     # (includes are relative to it: 64tass -I src)
    groups, consts = layout(main_asm)
    ovl = {}                            # section -> overlay number
    for s in groups:
        m = re.fullmatch(r'ovl([0-9a-f])', s)
        if m:
            ovl[s] = int(m.group(1), 16)
    if not ovl:
        print('no .section ovlN in %s' % os.path.relpath(main_asm, ROOT))
        return 0
    owner = {}                          # label -> overlay number
    for s, n in ovl.items():
        for f in groups[s]:
            for line in open(f, encoding='utf-8', errors='replace'):
                m = LABEL.match(line)
                if m:
                    owner[m.group(1)] = n
    rel = lambda f: os.path.relpath(f, os.path.dirname(SRC))
    bad = 0
    for s, n in sorted(ovl.items(), key=lambda x: x[1]):
        for f in groups[s]:
            for i, line in enumerate(open(f, encoding='utf-8', errors='replace'), 1):
                code = code_of(line)
                far = FAR.search(code)
                allowed = set()
                if far:
                    want = consts.get(far.group(1))
                    if want is None and re.fullmatch(r'\d+|\$[0-9a-fA-F]+', far.group(1)):
                        want = number(far.group(1))
                    if owner.get(far.group(2)) != want:
                        print('%s:%d: #FAR %s, %s: the routine is in overlay %s' % (
                            rel(f), i, far.group(1), far.group(2), owner.get(far.group(2))))
                        bad += 1
                    allowed.add(far.group(2))
                for t in TOKEN.findall(code):
                    o = owner.get(t)
                    if o is not None and o != n and t not in allowed:
                        print('%s:%d: %s is in overlay %d: %s' % (rel(f), i, t, o, line.strip()))
                        bad += 1
    if resident:
        for f in groups.get('res', []):
            routine = '?'
            for i, line in enumerate(open(f, encoding='utf-8', errors='replace'), 1):
                m = LABEL.match(line)
                if m:
                    routine = m.group(1)
                code = code_of(line)
                far = FAR.search(code)
                for t in TOKEN.findall(code):
                    if t in owner and not (far and far.group(2) == t):
                        print('%s:%d (%s): %s is in overlay %d: %s' % (
                            rel(f), i, routine, t, owner[t], line.strip()))
    print('%d problems' % bad)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
