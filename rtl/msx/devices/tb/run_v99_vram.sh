#!/bin/bash
# dev_v99: VRAM size of the V9938 (128 / 64 / 16 kB), missing chips and mirrors as in openMSX.
#   wsl.exe -- bash rtl/msx/devices/tb/run_v99_vram.sh      (ALT=<v99.sv> another wrapper)
set -e
cd "$(dirname "$0")"
V=../../../peripheral/VIDEO/VDP
DUT=${ALT:-../v99.sv}
OUT=$(mktemp -d)
verilator --binary --timing -O2 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
    --top-module v99_vram_tb -Mdir "$OUT" \
    ../../../package.sv $V/vdp_package.sv $V/vdp_ram.sv $V/vdp_spinforam.sv $V/vdp_hvcounter.sv $V/vdp_ssg.sv \
    $V/vdp_interrupt.sv $V/vdp_register.sv $V/vdp_command.sv $V/vdp_access_slots.sv \
    $V/vdp_colordec.sv $V/vdp_graphic123m.sv $V/vdp_graphic4567.sv $V/vdp_text12.sv \
    $V/vdp_sprite.sv $V/vdp_ntsc_pal.sv $V/vdp.sv "$DUT" v99_vram_tb.sv \
    > "$OUT/build.log" 2>&1 || { grep -E '%Error' -A4 "$OUT/build.log" | head -40; exit 1; }
"$OUT/Vv99_vram_tb"
rm -rf "$OUT"
