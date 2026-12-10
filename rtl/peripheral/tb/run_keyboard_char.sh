#!/bin/bash
# keyboard character mode testbench (Verilator --timing): every test pair of kbd_tables.py.
# Usage: wsl.exe -- bash rtl/peripheral/tb/run_keyboard_char.sh [keyboard.sv]
set -e
cd "$(dirname "$0")"
DUT=${1:-../keyboard.sv}
OUT=$(mktemp -d)
python3 -B ../../../tools/CreateKeyMap/core/kbd_tables.py --out "$OUT/gen" --mif "$OUT/kbd_pc.mif" --posmif "$OUT/kbd.mif" --tb "$OUT/tb" \
    > "$OUT/gen.log" 2>&1 || { cat "$OUT/gen.log"; exit 1; }
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style \
    --top-module keyboard_char_tb -Mdir "$OUT" \
    ../../package.sv ../../tb/spram_stub.sv "$DUT" keyboard_char_tb.sv > "$OUT/build.log" 2>&1 || { grep -E '%Error' -A3 "$OUT/build.log" | head -40; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
while read -r LAYOUT TAB VEC; do
    "$OUT/Vkeyboard_char_tb" +rom="$OUT/tb/kbd_pc.hex" +pos="$OUT/tb/kbd_pos.hex" +tab="$OUT/tb/$TAB" \
        +vec="$OUT/tb/$VEC" +layout="$LAYOUT" | grep -E "PASS|FAIL" | sed "s|\$| ($VEC)|"
done < "$OUT/tb/pairs.txt"
rm -rf "$OUT"
