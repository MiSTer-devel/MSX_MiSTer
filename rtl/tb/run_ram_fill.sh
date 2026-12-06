#!/bin/bash
# ram_fill testbench (Verilator --timing): power-on content of the RAM blocks, legacy patterns
# and the generic fill (byte + address mask). The pack is built by the testbench.
# Usage: wsl.exe -- bash rtl/tb/run_ram_fill.sh
#   OLD=<git rev>: memory_upload.sv of that revision
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
MU=../memory_upload.sv
if [ -n "$OLD" ]; then git -C .. show "$OLD:rtl/memory_upload.sv" > "$OUT/memory_upload.sv"; MU="$OUT/memory_upload.sv"; fi
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style     --top-module ram_fill_tb -Mdir "$OUT"     ../package.sv "$MU" ../peripheral/ddram.sv ../lib/crc32.sv ram_fill_tb.sv     > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
"$OUT/Vram_fill_tb" | grep -v "^ *BLOCK\|^DEVICE\|^CONFIG\|^DO STATE"
rm -rf "$OUT"
