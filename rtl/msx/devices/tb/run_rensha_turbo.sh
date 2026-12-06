#!/bin/bash
# Ren-Sha Turbo (generator, space key in dev_ppi, trigger A in dev_psg) testbench (Verilator --timing).
# Usage: wsl.exe -- bash rtl/msx/devices/tb/run_rensha_turbo.sh
set -e
cd "$(dirname "$0")"
JT=../../../peripheral/SOUND/jt49/hdl
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module rensha_turbo_tb -Mdir "$OUT" \
    ../../../package.sv ../../../clock.sv ../../../peripheral/ps2mouse.sv \
    $JT/jt49_bus.v $JT/jt49.v $JT/jt49_cen.v $JT/jt49_div.v $JT/jt49_eg.v $JT/jt49_exp.v $JT/jt49_noise.v \
    ../../../peripheral/jt8255.v ../../../peripheral/keyboard.sv ../../../tb/spram_stub.sv \
    ../psg.sv ../ppi.sv ../rensha_turbo.sv rensha_turbo_tb.sv > "$OUT/build.log" 2>&1 || { grep -E '%Error' -A4 "$OUT/build.log" | head -30; exit 1; }
"$OUT/Vrensha_turbo_tb" | grep -E "PASS|FAIL"
rm -rf "$OUT"
