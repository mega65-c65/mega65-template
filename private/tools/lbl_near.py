"""Labels near an address: python private/tools/lbl_near.py ADDR [RANGE]   (both hex)

Reads the label file xemu_run.py uses (the first target/*.lbl, or $MEGA65_LBL) and prints
every label within RANGE (default $80) of ADDR, with its offset. Handy for a PC from a
crash or a monitor dump.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import xemu_run  # noqa: E402

a = int(sys.argv[1].lstrip('$'), 16)
rng = int(sys.argv[2].lstrip('$'), 16) if len(sys.argv) > 2 else 0x80
labs = []
for line in open(xemu_run.LBL):
    m = re.match(r'(\S+)\s*=\s*\$([0-9a-fA-F]+)', line)
    if m:
        v = int(m.group(2), 16)
        if a - rng <= v <= a + rng:
            labs.append((v, m.group(1)))
for v, n in sorted(labs):
    print('$%04x %+5d  %s' % (v, v - a, n))
