#!/bin/bash
# nvram (SRAM save / load). Usage: wsl.exe -- bash rtl/tb/run_nvram.sh
# DUT=<file>: another nvram.sv. Runs BRAM and SDRAM memory, with and without a HPS that supports it.
set -e
[ -n "$DUT" ] && DUT=$(realpath "$DUT")
cd "$(dirname "$0")"
OUT=$(mktemp -d)
DEFS=""; grep -q disk_busy "${DUT:-../nvram.sv}" || DEFS="+define+NO_BUSY"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style $DEFS --top-module nvram_tb -Mdir "$OUT" \
    ../package.sv dpram_stub.sv "${DUT:-../nvram.sv}" nvram_tb.sv > "$OUT/build.log" 2>&1 \
    || { grep -E '%Error' "$OUT/build.log" | head -20; exit 1; }
for a in "" "+sdram" "+nomain"; do
    "$OUT/Vnvram_tb" $a | grep -E "^(ok|FAIL|PASS|FAILED)"
done
rm -rf "$OUT"
