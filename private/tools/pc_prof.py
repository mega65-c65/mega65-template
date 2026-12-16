"""Profile the program in headless Xemu by sampling the PC.

  python private/tools/pc_prof.py [--n N] [--delay S] [--realtime] [--top T] [--callers]
                                  [--ovl K] [--stop LABEL] [xemu_run actions ...]

Boots the D81 (xemu_run.py's: the first target/*.d81), runs the xemu_run-style actions
given (poke:dbg_x=1 wait:2 ... to get to the part worth profiling), waits --delay seconds,
then reads the registers N times over the monitor and counts which code label each PC
falls in. Labels come from the listing (the first target/*.lst, or $MEGA65_LST), which
gives each label's physical address too, so overlays sharing a window don't confuse it:
it names a PC from the resident part (physical bank 0) and overlay K only (default 0;
physical $100000 + K * $10000, the layout build.bat uses). So profile one overlay at a
time. Without overlays, every label counts.

A sample counts against the subroutine it is in (no call graph). --callers also reads
the return address on the stack, which shows who calls a hot subroutine. --stop LABEL
ends early once that byte is non-zero (a "done" flag). The monitor connection is kept
open (about 2 ms a sample in sleepless mode, not xemu_run's 0.3 s).
"""
import argparse
import bisect
import collections
import glob
import os
import re
import socket
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import xemu_run  # noqa: E402

ROOT = xemu_run.ROOT
LST = os.environ.get('MEGA65_LST') or (sorted(glob.glob(os.path.join(ROOT, 'target', '*.lst'))) or [''])[0]


def labels(ovl):
    lo = 0x100000 + ovl * 0x10000
    out = {}
    # ".PHYS<tab>LOGICAL<tab>..." (overlays and .logical blocks) or ".PHYS<tab><tab>..."
    pat = re.compile(r'^\.([0-9a-f]+)\t([0-9a-f]{4})?\t.*?\t([A-Za-z_]\w*):(\s|$)')
    for line in open(LST, encoding='latin-1'):
        m = pat.match(line)
        if not m:
            continue
        phys, name = int(m.group(1), 16), m.group(3)
        log = int(m.group(2), 16) if m.group(2) else phys
        # the resident part (physical bank 0), and overlay K's own labels
        if phys < 0x10000 or lo <= phys < lo + 0x10000:
            out.setdefault(log, name)
    keys = sorted(out)
    return keys, [out[k] for k in keys]


class Fast:
    """one monitor connection for the whole run"""
    def __init__(self):
        for _ in range(100):
            try:
                self.s = socket.create_connection(('127.0.0.1', xemu_run.PORT), timeout=5)
                break
            except OSError:
                time.sleep(0.1)
        self.s.settimeout(2)

    def cmd(self, c, until):
        self.s.sendall((c + '\n').encode())
        buf = b''
        t0 = time.time()
        while time.time() - t0 < 2:
            try:
                buf += self.s.recv(4096)
            except socket.timeout:
                break
            m = re.search(until, buf)
            if m:
                return m
        return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--n', type=int, default=1500)
    ap.add_argument('--delay', type=float, default=2)
    ap.add_argument('--ovl', type=int, default=0)
    ap.add_argument('--realtime', action='store_true')
    ap.add_argument('--top', type=int, default=40)
    ap.add_argument('--callers', action='store_true')
    ap.add_argument('--stop', default=None)
    ap.add_argument('actions', nargs='*')
    a = ap.parse_args()
    if not LST:
        sys.exit('no target/*.lst: build first')
    keys, names = labels(a.ovl)

    def name(pc):
        i = bisect.bisect_right(keys, pc) - 1
        return names[i] if i >= 0 else '?'

    args = [xemu_run.XEMU, '-headless'] + ([] if a.realtime else ['-sleepless']) + [
        '-besure', '-uartmon', ':%d' % xemu_run.PORT, '-8', xemu_run.D81, '-autoload']
    p = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    c = collections.Counter()
    cc = collections.Counter()
    try:
        time.sleep(1)
        m = Fast()
        for act in a.actions:           # xemu_run-style set-up: poke:ADDR=B,B / wait:S
            kind, _, arg = act.partition(':')
            if kind == 'wait':
                time.sleep(float(arg))
            elif kind == 'poke':
                where, _, data = arg.partition('=')
                m.cmd('s %x %s' % (xemu_run.addr(where), ' '.join(data.split(','))), rb'\.')
        time.sleep(a.delay)
        stop = xemu_run.LABELS[a.stop] if a.stop else None
        t0 = time.time()
        got = 0
        for k in range(a.n):
            r = m.cmd('r', rb'\n\s*([0-9A-Fa-f]{4}) [0-9A-Fa-f]{2} [0-9A-Fa-f]{2} [0-9A-Fa-f]{2} '
                           rb'[0-9A-Fa-f]{2} [0-9A-Fa-f]{2} ([0-9A-Fa-f]{4})')
            if not r:
                continue
            pc, sp = int(r.group(1), 16), int(r.group(2), 16)
            c[name(pc)] += 1
            got += 1
            if a.callers:
                s = m.cmd('m %x' % (sp + 1), rb'\n:0*%X:([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})' % (sp + 1))
                if s:
                    ret = int(s.group(1), 16) | int(s.group(2), 16) << 8
                    cc['%s <- %s' % (name(pc), name(ret))] += 1
            if stop is not None and k % 100 == 99:
                d = m.cmd('m %x' % stop, rb'\n:0*%X:([0-9A-Fa-f]{2})' % stop)
                if d and int(d.group(1), 16) != 0:
                    print('(%s was set after %d samples)' % (a.stop, got))
                    break
        print('%d samples in %.0f s' % (got, time.time() - t0))
        for k, v in c.most_common(a.top):
            print('%5.1f%% %5d %s' % (100.0 * v / max(got, 1), v, k))
        if a.callers:
            print('-- with the caller')
            for k, v in cc.most_common(a.top):
                print('%5.1f%% %5d %s' % (100.0 * v / max(got, 1), v, k))
        m.s.sendall(b'~exit\n')
        time.sleep(1)
    finally:
        if p.poll() is None:
            p.kill()


if __name__ == '__main__':
    main()
