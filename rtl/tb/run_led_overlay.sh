#!/bin/bash
# led_overlay testbench (Verilator): V99x8 and TMS9918 timing, every pixel against a model.
# Usage: wsl.exe -- bash rtl/tb/run_led_overlay.sh [+ppm=<prefix>]
#   ALT=<file>  another led_overlay.sv
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
python3 ../led_overlay_gen.py --mem > "$OUT/rom.mem"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module led_overlay_tb -Mdir "$OUT" \
    ../package.sv "${ALT:-../led_overlay.sv}" led_overlay_tb.sv \
    > "$OUT/build.log" 2>&1 || { grep -E '%Error' "$OUT/build.log" | head -30; exit 1; }
grep -E '%Warning-(WIDTH|CASEINCOMPLETE|MULTIDRIVEN|LATCH)' "$OUT/build.log" | grep led_overlay.sv || true
rc=0
for t in "" +tms; do
    "$OUT/Vled_overlay_tb" +rom="$OUT/rom.mem" $t "$@" | grep -v '^- ' | tee "$OUT/run.log"
    grep -q '^PASS' "$OUT/run.log" || rc=1
done
rm -rf "$OUT"
exit $rc
