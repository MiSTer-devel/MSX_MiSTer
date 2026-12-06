#!/bin/bash
# shared_sram testbench (Verilator --timing): the two firmware blocks of the Panasonic FS-A1FM
# with one ROM and one SRAM (<shared_memory>, <sram>SHARED</sram>).
# Usage: wsl.exe -- bash rtl/tb/run_shared_sram.sh <Panasonic_FS-A1FM.msx>
#   OLD=<git rev>: memory_upload.sv of that revision
set -e
PACK=$(realpath "$1")
cd "$(dirname "$0")"
OUT=$(mktemp -d)
MU=../memory_upload.sv
if [ -n "$OLD" ]; then git -C .. show "$OLD:rtl/memory_upload.sv" > "$OUT/memory_upload.sv"; MU="$OUT/memory_upload.sv"; fi
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style     --top-module shared_sram_tb -Mdir "$OUT"     ../package.sv "$MU" ../peripheral/ddram.sv ../lib/crc32.sv shared_sram_tb.sv     > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
"$OUT/Vshared_sram_tb" +pack="$PACK" | grep -E "^PASS|^FAIL|^3-"
rm -rf "$OUT"
