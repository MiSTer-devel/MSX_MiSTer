#!/usr/bin/env bash
# SVI-738 RS-232C port and physical UART waveform.
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
verilator --binary --timing -Wno-fatal --top-module rs232_tb --Mdir "$out" \
    ../../../package.sv ../../../peripheral/UART/{i8251,i8254,uart_rx}.sv \
    ../rs232.sv rs232_tb.sv > "$out/build.log" 2>&1 || { cat "$out/build.log"; exit 1; }
"$out/Vrs232_tb"
"$out/Vrs232_tb" +svi757
