#!/bin/bash
# Word processor mappers (Bunsetsu, Toshiba TCX-200x, Yamaha SKW-01) testbench (Verilator --timing).
# Usage: wsl.exe -- bash rtl/msx/msx_slots/tb/run_wp_mappers.sh
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module wp_mappers_tb -Mdir "$OUT" \
    ../../../package.sv ../mappers/bunsetsu.sv ../mappers/tcx200x.sv ../mappers/skw01.sv wp_mappers_tb.sv \
    > "$OUT/build.log" 2>&1 || { grep -E '%Error' -A3 "$OUT/build.log" | head -30; exit 1; }
"$OUT/Vwp_mappers_tb" | grep -E "PASS|FAIL"
rm -rf "$OUT"
