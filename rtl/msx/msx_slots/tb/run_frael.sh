#!/bin/bash
# mapper_frael testbench (Verilator --timing). Usage: wsl.exe -- bash rtl/msx/msx_slots/tb/run_frael.sh
# Optional $1 = alternative frael.sv (e.g. an old version for comparison)
set -e
cd "$(dirname "$0")"
DUT=${1:-../mappers/frael.sv}
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module frael_tb -Mdir "$OUT" \
    ../../../package.sv "$DUT" frael_tb.sv > "$OUT/build.log" 2>&1 || { grep -E '%Error' "$OUT/build.log" | head -20; exit 1; }
"$OUT/Vfrael_tb" | grep -E "PASS|FAIL"
rm -rf "$OUT"
