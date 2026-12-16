"""Sample the CPU's PC in headless Xemu: python private/tools/pc_sample.py N [delay]"""
import os, re, subprocess, sys, time, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import xemu_run
n = int(sys.argv[1]); delay = float(sys.argv[2]) if len(sys.argv) > 2 else 3
p = subprocess.Popen([xemu_run.XEMU, '-headless', '-sleepless', '-besure', '-uartmon', ':%d' % xemu_run.PORT,
                      '-8', xemu_run.D81, '-autoload'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    time.sleep(1); m = xemu_run.Mon(); time.sleep(delay)
    labs = sorted((v, k) for k, v in xemu_run.LABELS.items() if 0x2000 <= v < 0xd000)
    def name(pc):
        best = None
        for v, k in labs:
            if v <= pc: best = (k, pc - v)
            else: break
        return '%s+%d' % best if best else '?'
    c = collections.Counter(); sp = None
    for _ in range(n):
        out = m.cmd('r', 0.05)
        mm = re.search(r'\n\s*([0-9A-Fa-f]{4})\s', out)
        if mm:
            c[name(int(mm.group(1), 16))] += 1
        if sp is None: print(out)
    for k, v in c.most_common(25): print('%4d %s' % (v, k))
    print(m.cmd('m ffd3031'))
    print(m.cmd('m 0'))
    m.cmd('~exit', 1.0)
finally:
    time.sleep(1)
    if p.poll() is None: p.kill()
