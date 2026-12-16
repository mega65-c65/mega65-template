"""Headless Xemu test driver.

Boots the project's D81 (the first target/*.d81, or $MEGA65_D81), runs a small script of
monitor actions over the UART-monitor TCP socket, then exits Xemu gracefully so it writes
a screenshot. Labels come from the first target/*.lbl (or $MEGA65_LBL).

  python private/tools/xemu_run.py SHOT.png [actions...]

Actions (run in order). ADDR is hex, or a label from the label file with an
optional +hex offset (e.g. dbg_joy, p_x+1). 28-bit addresses work (ffd3060 = VIC-IV,
8000000 = attic):
  wait:SECS            sleep (Xemu runs "sleepless", i.e. faster than real time)
  poke:ADDR=B[,B...]   write bytes (hex) with the monitor 's' command
  peek:ADDR[:N]        print N (default 16) bytes from ADDR
  regs                 print CPU registers
  realtime             (first action only) run at real speed
  xemu:ARG             extra Xemu command-line argument (before other actions)
The screenshot is written when Xemu exits at the end.
"""
import os
import socket
import subprocess
import sys
import time

import glob

XEMU = r"C:\Emulation\Mega65\xmega65.exe"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# the disk to boot and the label file: $MEGA65_D81 / $MEGA65_LBL, else the first in target/
D81 = os.environ.get('MEGA65_D81') or (sorted(glob.glob(os.path.join(ROOT, 'target', '*.d81'))) or [''])[0]
LBL = os.environ.get('MEGA65_LBL') or (sorted(glob.glob(os.path.join(ROOT, 'target', '*.lbl'))) or [''])[0]
# the uartmon port: $MEGA65_PORT (default 4510), so two runs can go side by side.
# (Don't set USERPROFILE/APPDATA for c1541 in the same shell: Xemu then can't start.)
PORT = int(os.environ.get('MEGA65_PORT', '4510'))


def labels():
    out = {}
    if os.path.exists(LBL):
        for line in open(LBL):
            if '=' in line:
                k, v = line.split('=', 1)
                v = v.strip()
                if v.startswith('$'):
                    out[k.strip()] = int(v[1:], 16)
    return out


LABELS = labels()


def addr(s):
    """hex address, or a label name with optional +hex offset"""
    base, _, off = s.partition('+')
    a = LABELS[base] if base in LABELS else int(base, 16)
    return a + (int(off, 16) if off else 0)


class Mon:
    def __init__(self):
        for _ in range(100):
            try:
                self.s = socket.create_connection(('127.0.0.1', PORT), timeout=5)
                return
            except OSError:
                time.sleep(0.2)
        raise RuntimeError('cannot connect to uartmon')

    def cmd(self, c, wait=0.3):
        self.s.sendall((c + '\n').encode())
        time.sleep(wait)
        out = b''
        self.s.settimeout(0.3)
        try:
            while True:
                d = self.s.recv(65536)
                if not d:
                    break
                out += d
        except socket.timeout:
            pass
        return out.decode(errors='replace')

    def peek(self, a0, n=16):
        data = []
        while len(data) < n:
            out = self.cmd('m %x' % (a0 + len(data)))
            got = False
            for line in out.splitlines():
                if line.startswith(':'):
                    hexs = line.split(':')[2]
                    data += [int(hexs[i:i + 2], 16) for i in range(0, len(hexs), 2)]
                    got = True
            if not got:
                break
        return data[:n]


def main():
    shot = os.path.abspath(sys.argv[1])
    actions = sys.argv[2:]
    speed = ['-sleepless']
    extra = []
    while actions and (actions[0] == 'realtime' or actions[0].startswith('xemu:')):
        if actions[0] == 'realtime':
            speed = []
        else:
            extra.append(actions[0][5:])
        actions = actions[1:]
    if os.path.exists(shot):
        os.remove(shot)
    p = subprocess.Popen([XEMU, '-headless'] + speed + ['-besure', '-uartmon', ':%d' % PORT,
                          '-screenshot', shot, '-8', D81, '-autoload'] + extra,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(1.0)
        m = Mon()
        for a in actions:
            if a.startswith('wait:'):
                time.sleep(float(a[5:]))
            elif a.startswith('poke:'):
                where, vals = a[5:].split('=')
                m.cmd('s %x %s' % (addr(where), ' '.join(vals.split(','))))
            elif a.startswith('peek:'):
                parts = a[5:].split(':')
                where = addr(parts[0])
                n = int(parts[1]) if len(parts) > 1 else 16
                d = m.peek(where, n)
                for i in range(0, len(d), 16):
                    print('%-12s %07x: %s' % (parts[0], where + i, ' '.join('%02x' % b for b in d[i:i + 16])))
            elif a == 'regs':
                print(m.cmd('r'))
        m.cmd('~exit', 1.0)
        p.wait(timeout=15)
    finally:
        if p.poll() is None:
            p.kill()
    print('screenshot:', shot if os.path.exists(shot) else 'MISSING')


if __name__ == '__main__':
    main()
