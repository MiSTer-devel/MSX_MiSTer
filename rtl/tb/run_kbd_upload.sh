#!/bin/bash
# Keyboard tables from the machine pack into keyboard.sv (Verilator --timing), see kbd_upload_tb.sv.
#   wsl.exe -- bash rtl/tb/run_kbd_upload.sh <Philips_NMS_8245.msx> <CART_FW_EN.msx> <pack without a table>
#   packs: cd tools/CreateMSXpack; python createComp.py ...; python createDev.py
#   pack without a character table: C-BIOS or 1chipMSX
#   OLD=<git rev> or OLDDIR=<dir with rtl/ of an older core>: the packs on a core without the
#   character mode (compatibility of new packs with released cores)
#   DUT=<file>: memory_upload.sv under test (a mutant must fail)
set -e
PACK=$(realpath "$1"); FW=$(realpath "$2"); PACK2=$(realpath "$3")
[ -n "$DUT" ] && DUT=$(realpath "$DUT")
[ -n "$OLDDIR" ] && OLDDIR=$(realpath "$OLDDIR")
cd "$(dirname "$0")"
OUT=$(mktemp -d)
SRC=..; DEF=""
if [ -n "$OLD" ]; then
    OLDDIR="$OUT/old"
    for f in package.sv memory_upload.sv peripheral/ddram.sv lib/crc32.sv peripheral/keyboard.sv; do
        mkdir -p "$OLDDIR/rtl/$(dirname $f)"; git -C .. show "$OLD:rtl/$f" > "$OLDDIR/rtl/$f"
    done
fi
[ -n "$OLDDIR" ] && { SRC="$OLDDIR/rtl"; DEF="+define+OLD_CORE"; }
MU="$SRC/memory_upload.sv"; [ -n "$DUT" ] && MU="$DUT"
python3 -B ../../tools/CreateKeyMap/core/kbd_tables.py --out "$OUT/gen" --mif "$OUT/kbd_pc.mif" --posmif "$OUT/kbd.mif" --tb "$OUT/tb" \
    > "$OUT/gen.log" 2>&1 || { cat "$OUT/gen.log"; exit 1; }
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style $DEF --top-module kbd_upload_tb -Mdir "$OUT" \
    "$SRC/package.sv" "$MU" "$SRC/peripheral/ddram.sv" "$SRC/lib/crc32.sv" spram_stub.sv "$SRC/peripheral/keyboard.sv" kbd_upload_tb.sv \
    > "$OUT/build.log" 2>&1 || { grep -E '%Error' -A3 "$OUT/build.log" | head -30; exit 1; }
"$OUT/Vkbd_upload_tb" +pack="$PACK" +fw="$FW" +pack2="$PACK2" +pos="$OUT/tb/kbd_pos.hex" +tab="$OUT/tb/tab_Philips_NMS_8245.hex" | grep -E "PASS|FAIL"
rm -rf "$OUT"
