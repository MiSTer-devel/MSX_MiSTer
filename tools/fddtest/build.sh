#!/bin/sh
# Builds the FDD/FDC test ROM and the test disks (Git Bash or WSL):
#   fddtest.rom        interactive (keys 1-4)
#   fddtest_auto.rom   runs everything without keys (openMSX)
#   fddtest_sim.rom    the same, shorter (core simulation)
#   fddtest_*.dsk      test disks (make_images.py)
set -e
cd "$(dirname "$0")"
PASMO=../vdptest/pasmo.exe
[ -x "$PASMO" ] || PASMO=pasmo
"$PASMO" --bin fddtest.asm fddtest.rom
"$PASMO" --equ AUTO=1 --bin fddtest.asm fddtest_auto.rom
"$PASMO" --equ SIM=1 --bin fddtest.asm fddtest_sim.rom
PY=python3
command -v "$PY" >/dev/null 2>&1 || PY=python
"$PY" make_images.py .
