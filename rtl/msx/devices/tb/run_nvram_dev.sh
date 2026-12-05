#!/bin/bash
# RTC memory, Matsushita SRAM, S1985 backup RAM: second port for the SRAM save (Verilator --timing).
# Usage: wsl.exe -- bash rtl/msx/devices/tb/run_nvram_dev.sh [git rev]
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
SRC="../../../peripheral/rtc.sv ../rtc.sv ../matsushita.sv ../s1985.sv"
if [ -n "$1" ]; then
    git -C ../../.. show "$1:rtl/peripheral/rtc.sv" > "$OUT/rtc_p.sv"
    git -C ../../.. show "$1:rtl/msx/devices/rtc.sv" > "$OUT/rtc_d.sv"
    git -C ../../.. show "$1:rtl/msx/devices/matsushita.sv" > "$OUT/m.sv"
    git -C ../../.. show "$1:rtl/msx/devices/s1985.sv" > "$OUT/s.sv"
    SRC="$OUT/rtc_p.sv $OUT/rtc_d.sv $OUT/m.sv $OUT/s.sv"
fi
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module nvram_dev_tb -Mdir "$OUT" \
    ../../../package.sv $SRC nvram_dev_tb.sv > "$OUT/build.log" 2>&1 \
    || { grep -E '%Error' "$OUT/build.log" | head -10; exit 1; }
grep -E '%Warning-(MULTIDRIVEN|WIDTH)' "$OUT/build.log" || true
"$OUT/Vnvram_dev_tb" | grep -E "^(ok|FAIL|PASS|FAILED)"
rm -rf "$OUT"
