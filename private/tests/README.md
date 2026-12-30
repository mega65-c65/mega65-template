# Library tests

Tests that check `src/lib/` modules in mega65-emu. Their output goes to `private/temp/`, which
is scratch space: delete it any time. The audit regression tests
(`private/tools/audit_library*.py`) are the main set; these are the extra ones.

| Test | Checks | Run |
|---|---|---|
| `rrb_terminator.py` | `video/rrb.asm` ends every row with a terminator past the right edge (commit `a4d5e48`): builds its own program; 6 checks | `python private/tests/rrb_terminator.py` |
| `guidemo_canvas.txt` | `gui/` canvases (`GK_CANVAS`): `private/examples/guidemo.asm`'s canvas follows a click, and a drag past its edges is kept inside; 7 checks | copy `guidemo.asm` over `src/main.asm`, `build.bat`, then `python private/tools/me_test.py private/tests/guidemo_canvas.txt` |
| `guidemo_blink.txt` | `gui/` text cursor blink (`GUI_BLINK`): guidemo's name box's caret goes off and on by itself every 25 frames, and a click shows it at once and restarts the count; 9 checks. Screenshots `guidemo_blink_off.png` / `_on.png` show the caret gone and back | copy `guidemo.asm` over `src/main.asm`, `build.bat`, then `python private/tools/me_test.py private/tests/guidemo_blink.txt` |
| `tabsdemo.txt` | `gui/tabs.asm` (`GK_TABS`): `private/examples/tabsdemo.asm`'s strips pick a tab on a click, ignore the page below and the space beside, scroll with the arrow buttons, bring a tab set by the program into view, and do nothing while greyed; 17 checks. Also passes with `-D GD_ROWS=50`, `-D GD_NCM=1` and `-D TD_SKIN=1` or `2` | copy `tabsdemo.asm` over `src/main.asm`, `build.bat`, then `python private/tools/me_test.py private/tests/tabsdemo.txt` |
| `chaindemo.txt` | `files/chain.asm`: `private/examples/chaindemo.asm` starts itself from the disk twice after the takeover, passing a run count at `$1D80`, then tries a missing file (`chain_run` comes back with carry set); 3 checks | copy `chaindemo.asm` over `src/main.asm`, `set M65DEFS=-D CD_AUTO=1`, `build.bat`, then `python private/tools/me_test.py private/tests/chaindemo.txt` |
| `iffdemo.txt` + `iff_build.sh` + `iff_verify.py` | `files/iff.asm`: `private/examples/iffdemo.asm` loads two pictures, saves them (ByteRun1, uncompressed, 5 planes), reloads and compares; 15 checks. `-D IFD_BUF=1` does it with the buffers at `IFF_BUF`. `iff_verify.py` is an independent Python decoder for the files it saved | see `iffdemo.txt`'s header; then extract `out1.iff` / `out2.iff` from the D81 with c1541 and run `python private/tests/iff_verify.py earth.iff out1.iff tut.iff out2.iff` (in `private/temp/iff/`) |

Put the template's own program back afterwards (`git restore src/main.asm target/`) and clear
`M65DEFS`.
