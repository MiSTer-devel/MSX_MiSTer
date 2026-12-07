#!/bin/sh
# Builds joytest.rom (Git Bash or WSL)
set -e
cd "$(dirname "$0")"
PASMO=../vdptest/pasmo.exe
[ -x "$PASMO" ] || PASMO=pasmo
"$PASMO" --bin joytest.asm joytest.rom
