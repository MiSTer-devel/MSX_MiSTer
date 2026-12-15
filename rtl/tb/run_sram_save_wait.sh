#!/bin/bash
# SRAM save while the CPU waits (real sdram.sv + system_memory). Verilator --timing.
#   wsl.exe -- bash rtl/tb/run_sram_save_wait.sh
# ALT=<dir> takes system_memory.sv from <dir> (without the cpu_held port: wiring before the fix).
set -e
cd "$(dirname "$0")"
SYSMEM=${ALT:-..}/system_memory.sv
DEFS=""; grep -q 'cpu_held' "$SYSMEM" || DEFS="+define+OLD"
grep -q 'cpu_phase' "$SYSMEM" || DEFS="$DEFS +define+NO_PHASE"
grep -q 'input logic *cpu_phase,' "$SYSMEM" && DEFS="$DEFS +define+PHASE_IN"
OUT=$(mktemp -d)
# Verilator workarounds on a copy of sdram.sv, as run_sdram.sh
sed -e 's/inout  reg \[15:0\] SDRAM_DQ,/input [15:0] SDRAM_DQ, output reg [15:0] SDRAM_DQ_drv,/' \
    -e 's/SDRAM_DQ <= /SDRAM_DQ_drv <= /' -e "s/SDRAM_DQ_drv <= 16'bz/SDRAM_DQ_drv <= 16'h0/" \
    -e 's/reg  \[3:0\] state = STATE_STARTUP;/reg  [3:0] state;/' ../peripheral/sdram.sv > "$OUT/sdram_dut.sv"
grep -q 'SDRAM_DQ_drv,' "$OUT/sdram_dut.sv" || { echo "DQ port split failed"; exit 1; }
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style $DEFS \
    --top-module sram_save_wait_tb -Mdir "$OUT" \
    ../package.sv dpram_stub.sv ../peripheral/tb/altddio_out_stub.sv "$OUT/sdram_dut.sv" "$SYSMEM" \
    sram_save_wait_tb.sv > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
"$OUT/Vsram_save_wait_tb"
rm -rf "$OUT"
