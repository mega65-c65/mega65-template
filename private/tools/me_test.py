"""Run a mega65-emu test script against the built program.

  python private/tools/me_test.py SCRIPT.txt [--name NAME] [more Mega65Emu.exe arguments]

Adds `labels "target/NAME.lbl"` and `d81 "target/NAME.d81" 8` (absolute paths) in front of
the script, writes the result to private/temp/me_<script>.txt and runs it with
`Mega65Emu.exe --script`. NAME defaults to the newest target/*.d81 that has a .lbl beside it.
Paths inside the script (screenshots, compare references) are relative to private/temp/.
Exits with the emulator's exit code (0 = every check passed). Run it from Git Bash: through
PowerShell the output can be lost.

Script commands: see the mega65-emu README ("--script"). The useful ones: `run N`,
`run until COND max N`, `run to ADDR max N`, `joy 2 fire N` (also up/down/left/right),
`poke label v`, `peek label N`, `expect COND`, `screenshot "f.png"`, `mon r`, `mon m ADDR`.
In conditions `@label` is a byte and `@@label` a word; `@label+1` is (@label) + 1, not the
byte after it: give a byte you test its own label. Booting a D81 takes about 900 frames.
`{OTHER:label}` anywhere in the script becomes that label's address ($hex) from
target/OTHER.lbl: for a second program the first one starts (jumpmaker65's test play).
(From jumpmaker65, whose private/tests/*.txt are worked examples.)
"""
import glob
import os
import re
import subprocess
import sys

EMU = r"C:\Users\scott\repos\mega65-emu\src\Mega65Emu\bin\Release\net8.0-windows\Mega65Emu.exe"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TARGET = os.path.join(ROOT, 'target')
TEMP = os.path.join(ROOT, 'private', 'temp')


def find_name():
    disks = [d for d in glob.glob(os.path.join(TARGET, '*.d81'))
             if os.path.exists(d[:-4] + '.lbl')]
    if not disks:
        sys.exit('no target/*.d81 with a matching .lbl: build first')
    return os.path.splitext(os.path.basename(max(disks, key=os.path.getmtime)))[0]


def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    name = None
    if '--name' in args:
        i = args.index('--name')
        name = args[i + 1]
        del args[i:i + 2]
    src, extra = args[0], args[1:]
    name = name or find_name()
    os.makedirs(TEMP, exist_ok=True)
    lbl = os.path.join(TARGET, name + '.lbl').replace('\\', '/')
    d81 = os.path.join(TARGET, name + '.d81').replace('\\', '/')
    with open(src) as f:
        body = f.read()

    def other(m):
        path = os.path.join(TARGET, m.group(1) + '.lbl')
        with open(path) as f:
            for line in f:
                lm = re.match(r'(\w+)\s*=\s*\$([0-9a-fA-F]+)', line)
                if lm and lm.group(1) == m.group(2):
                    return '$' + lm.group(2)
        sys.exit('%s: no label %s' % (path, m.group(2)))
    body = re.sub(r'\{(\w+):(\w+)\}', other, body)
    out = os.path.join(TEMP, 'me_' + os.path.basename(src))
    with open(out, 'w') as f:
        f.write('labels "%s"\nd81 "%s" 8\n%s' % (lbl, d81, body))
    r = subprocess.run([EMU, '--script', out] + extra, capture_output=True, text=True)
    print((r.stdout + r.stderr).strip())
    sys.exit(r.returncode)


if __name__ == '__main__':
    main()
