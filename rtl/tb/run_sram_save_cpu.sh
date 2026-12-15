#!/bin/bash
# SRAM save while the real CPU runs from SDRAM: Z80 at 3.58 / 10.7 MHz, R800 in its three modes.
#   wsl.exe -- bash rtl/tb/run_sram_save_cpu.sh
# ALT=<dir> takes system_memory.sv and msx_cpu.sv from <dir>.
cd "$(dirname "$0")"
CPU=../peripheral/CPU
SRC=${ALT:-..}
DEFS=""; grep -q 'input logic *cpu_phase,' "$SRC/system_memory.sv" && DEFS="+define+PHASE_IN"
OUT=$(mktemp -d)
python3 z80_timing_prog.py "$OUT" > "$OUT/gen.log"
# Verilator workarounds on a copy of sdram.sv, as run_sdram.sh
sed -e 's/inout  reg \[15:0\] SDRAM_DQ,/input [15:0] SDRAM_DQ, output reg [15:0] SDRAM_DQ_drv,/' \
    -e 's/SDRAM_DQ <= /SDRAM_DQ_drv <= /' -e "s/SDRAM_DQ_drv <= 16'bz/SDRAM_DQ_drv <= 16'h0/" \
    -e 's/reg  \[3:0\] state = STATE_STARTUP;/reg  [3:0] state;/' ../peripheral/sdram.sv > "$OUT/sdram_dut.sv"
grep -q 'SDRAM_DQ_drv,' "$OUT/sdram_dut.sv" || { echo "DQ port split failed"; exit 1; }
rc=0
for c in "0 0 0" "0 0 1" "1 0 0" "1 1 0" "1 2 0"; do
    set -- $c
    D="$OUT/$1$2$3"
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -O2 $DEFS -GR800=$1 -GFAST=$2 -GCLKSEL=$3 \
        --top-module sram_save_cpu_tb -Mdir "$D" -I"$OUT" \
        ../package.sv ../clock.sv dpram_stub.sv ../peripheral/tb/altddio_out_stub.sv "$OUT/sdram_dut.sv" \
        $CPU/tv80_alu.sv $CPU/tv80_mcode.sv $CPU/tv80_reg.sv $CPU/tv80.sv $CPU/tv80a.sv \
        "$SRC/msx_cpu.sv" "$SRC/system_memory.sv" sram_save_cpu_tb.sv \
        > "$D.log" 2>&1 || { grep -A6 "%Error" "$D.log" | head -40; exit 1; }
    "$D/Vsram_save_cpu_tb" +hex="$OUT/z80_timing.hex" | grep -E "PASS|FAIL" | head -12 | tee "$D.res"
    grep -q "^PASS" "$D.res" || rc=1
done
rm -rf "$OUT"
exit $rc
