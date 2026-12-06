#!/bin/bash
# Panasonic FS-A1FM mappers testbench (Verilator --timing).
# Usage: wsl.exe -- bash rtl/msx/msx_slots/tb/run_fsa1fm.sh
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module fsa1fm_tb -Mdir "$OUT" \
    ../../../package.sv ../mappers/fsa1fm.sv fsa1fm_tb.sv \
    > "$OUT/build.log" 2>&1 || { grep -E '%Error' -A3 "$OUT/build.log" | head -30; exit 1; }
"$OUT/Vfsa1fm_tb" | grep -E "PASS|FAIL|reads"
rm -rf "$OUT"
