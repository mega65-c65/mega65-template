#!/bin/sh
# Builds private/examples/iffdemo.asm into private/temp/iff/ (not target/).
#   sh private/tests/iff_build.sh [NAME] [64tass defines...]
set -e
# Load and save earth.iff / tut.iff in the demo, then compare with iff_verify.py.
cd "$(dirname "$0")/../.."
OUT=private/temp/iff
NAME=${1:-iffdemo}
[ $# -gt 0 ] && shift
mkdir -p $OUT/userprofile/AppData/Roaming
export USERPROFILE="$(cygpath -w "$PWD/$OUT/userprofile")"
export APPDATA="$USERPROFILE\\AppData\\Roaming"
./64tass.exe -C -I src --line-numbers "$@" private/examples/iffdemo.asm --cbm-prg \
    -l $OUT/$NAME.lbl -L $OUT/$NAME.lst -o $OUT/iffdemo
python tools/autoboot.py iffdemo $OUT/autoboot
cp /c/Users/scott/repos/deluxepaint65/src/earth.iff $OUT/earth.iff
cp /c/Users/scott/repos/deluxepaint65/src/tut.iff $OUT/tut.iff
cd $OUT
rm -f $NAME.d81
../../../c1541.exe -format "iffdemo,01" d81 $NAME.d81 >/dev/null
../../../c1541.exe -attach $NAME.d81 -write autoboot autoboot.c65 >/dev/null
../../../c1541.exe -attach $NAME.d81 -write iffdemo iffdemo >/dev/null
../../../c1541.exe -attach $NAME.d81 -write earth.iff earth.iff >/dev/null
../../../c1541.exe -attach $NAME.d81 -write tut.iff tut.iff >/dev/null
echo "built $OUT/$NAME.d81"
