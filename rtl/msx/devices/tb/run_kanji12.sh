#!/bin/bash
# dev_kanji12 testbench (Verilator --timing). Usage: wsl.exe -- bash rtl/msx/devices/tb/run_kanji12.sh
# Optional $1 = alternative kanji12.sv (e.g. old version for comparison)
set -e
cd "$(dirname "$0")"
DUT=${1:-../kanji12.sv}
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module kanji12_tb -Mdir "$OUT" \
    ../../../package.sv "$DUT" kanji12_tb.sv > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
"$OUT/Vkanji12_tb"
rm -rf "$OUT"
