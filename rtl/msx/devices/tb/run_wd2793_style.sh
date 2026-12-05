#!/bin/bash
# dev_WD2793 connection styles (Verilator --timing).
# Usage: wsl.exe -- bash rtl/msx/devices/tb/run_wd2793_style.sh   (OLD=<git rev>: dev_WD2793 of that revision)
set -e
cd "$(dirname "$0")"
ROOT=$(cd ../../../.. && pwd)
OUT=$(mktemp -d)
DEV="$ROOT/rtl/msx/devices/wd2793.sv"
if [ -n "$OLD" ]; then
    git -C "$ROOT" show "$OLD:rtl/msx/devices/wd2793.sv" > "$OUT/wd2793.sv"
    DEV="$OUT/wd2793.sv"
fi
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
    --top-module wd2793_style_tb -Mdir "$OUT" \
    "$ROOT/rtl/package.sv" "$ROOT/rtl/peripheral/FDC/package.sv" "$ROOT"/rtl/peripheral/FDC/WD279x/*.sv \
    "$ROOT"/rtl/peripheral/FDC/modem/*.sv "$ROOT/rtl/peripheral/FDD/clockEnabler.sv" "$DEV" wd2793_style_tb.sv > "$OUT/build.log" 2>&1 \
    || { grep -E "%Error" "$OUT/build.log" | head -30; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
"$OUT/Vwd2793_style_tb" | grep -E "PASS|FAIL"
rm -rf "$OUT"
