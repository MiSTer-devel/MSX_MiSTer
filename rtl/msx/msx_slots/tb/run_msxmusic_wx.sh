#!/bin/bash
# mapper_msxmusic_wx testbench (Verilator --timing). Usage: wsl.exe -- bash rtl/msx/msx_slots/tb/run_msxmusic_wx.sh
# Optional $1 = alternative msxmusic_wx.sv (e.g. an old version for comparison)
set -e
cd "$(dirname "$0")"
DUT=${1:-../mappers/msxmusic_wx.sv}
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module msxmusic_wx_tb -Mdir "$OUT" \
    ../../../package.sv "$DUT" msxmusic_wx_tb.sv > "$OUT/build.log" 2>&1 || { grep -E '%Error' "$OUT/build.log" | head -20; exit 1; }
"$OUT/Vmsxmusic_wx_tb" | grep -E "PASS|FAIL"
rm -rf "$OUT"
