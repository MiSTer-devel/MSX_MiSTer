#!/bin/bash
# fdc_pages testbench (Verilator --timing): disk ROM and FDC registers in the pages of the FDC
# slot as openMSX maps them. Registers: the whole mem range. ROM: rom_visibility, by default
# National / Sanyo 0000-7FFF, Philips / Sony / Toshiba / Victor 4000-7FFF, the other styles the
# whole range; TC8566AF (TurboRFDC) 4000-7FFF.
# Usage: wsl.exe -- bash rtl/tb/run_fdc_pages.sh <pack dir>
#   pack dir: python createComp.py --output-dir <dir> (Manufacturer/Machine.msx)
#   rom/dev/none/high: page masks (bit 0 = page 0), see fdc_pages_tb.sv
#   OLD=<git rev>: memory_upload.sv of that revision
set -e
DIR=$(realpath "$1")
cd "$(dirname "$0")"
OUT=$(mktemp -d)
MU=../memory_upload.sv
if [ -n "$OLD" ]; then git -C .. show "$OLD:rtl/memory_upload.sv" > "$OUT/memory_upload.sv"; MU="$OUT/memory_upload.sv"; fi
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style \
    --top-module fdc_pages_tb -Mdir "$OUT" \
    ../package.sv "$MU" ../peripheral/ddram.sv ../lib/crc32.sv fdc_pages_tb.sv \
    > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
fail=0
while read -r m s ss args; do
    case "$m" in ''|\#*) continue ;; esac
    if [ ! -f "$DIR/$m.msx" ]; then echo "MISSING $m"; fail=1; continue; fi
    "$OUT/Vfdc_pages_tb" +pack="$DIR/$m.msx" +slot=$s +sub=$ss $args > "$OUT/run.log" 2>&1 || true
    if grep -q "^PASS" "$OUT/run.log"; then echo "PASS $m"
    else fail=1; echo "FAIL $m"; grep -E "^FAIL|^[0-9]-[0-9] p" "$OUT/run.log" | sed 's/^/    /'; fi
done <<'TABLE'
# National: ROM 4000-7FFF (openMSX default visibility 0000-7FFF), registers 4000-BFFF
Daewoo/Daewoo_CPC-400S               2 0 +dev=6 +none=4
Gradiente/Gradiente_Expert_DD_Plus   3 3 +dev=6 +none=4
National/National_CF-3300            3 1 +dev=6 +none=4
National/National_FS-4600F           3 3 +dev=6 +none=4
National/National_FS-4700F           3 3 +dev=6 +none=4
National/National_FS-5000F2          3 3 +dev=6 +none=4
National/National_FS-5500F1          3 3 +dev=6 +none=4
National/National_FS-5500F2          3 3 +dev=6 +none=4
Spectravideo/Spectravideo_SVI-738    3 1 +dev=6 +none=4
Spectravideo/Spectravideo_SVI-738_DE 3 1 +dev=6 +none=4
Spectravideo/Spectravideo_SVI-738_DK 3 1 +dev=6 +none=4
Spectravideo/Spectravideo_SVI-738_PL 3 1 +dev=6 +none=4
Spectravideo/Spectravideo_SVI-738_SE 3 1 +dev=6 +none=4
Yamaha/Yamaha_AX350IIF               3 1 +dev=6 +none=4
Yamaha/Yamaha_YIS-805-128R2          3 1 +dev=6 +none=4
Yamaha/Yamaha_YIS-805-256            0 2 +dev=6 +none=4
# National with rom_visibility 4000-7FFF
Yamaha/Yamaha_AX350II                3 1 +dev=6 +none=4
Yamaha/Yamaha_AX500                  3 1 +dev=6 +none=4
# Sony (PhilipsFDC): ROM 4000-7FFF by default, registers 4000-BFFF
Sony/Sony_HB-F1XD                    3 0 +dev=6 +none=4
Sony/Sony_HB-F500P                   0 1 +dev=6 +none=4
Sony/Sony_HB-F900                    3 2 +dev=6 +none=4
Sony/Sony_HB-G900AP                  0 1 +dev=6 +none=4
Sony/Sony_HB-G900D                   0 1 +dev=6 +none=4
Sony/Sony_HB-G900P                   0 1 +dev=6 +none=4
# Philips style 0000-FFFF: ROM 4000-7FFF by default, registers in all pages
Pioneer/Pioneer_UC-V102              3 0 +dev=15 +none=13
Sanyo/Sanyo_MPC-25FD                 3 1 +dev=15 +none=13
# Canon: 2000-7FFF and A000-BFFF, the upper 8 KB of the ROM in pages 0 and 2
Canon/Canon_V-30F                    3 1 +own=1 +high=5 +rom=4 +romref=0 +dev=7
# Victor: registers 7FF8-7FFD also in slot 0-1 (system control ROM)
Victor/Victor_HC-90A                 3 0 +rom=2 +dev=2 +xdev=5
Victor/Victor_HC-95A                 3 0 +rom=2 +dev=2 +xdev=5
# unchanged: rom_visibility 4000-7FFF / TC8566AF
Philips/Philips_NMS_8245             3 3 +dev=6 +none=4
Philips/Philips_NMS_8250             3 3 +dev=15 +none=13
Sanyo/Sanyo_MPC-25FS                 3 1 +dev=15 +none=13
Sony/Sony_HB-F700P                   3 0 +dev=6 +none=4
Sony/Sony_HB-F500                    0 1 +dev=6 +none=4
Panasonic/Panasonic_FS-A1WX          3 2 +dev=6 +none=4
Panasonic/Panasonic_FS-A1F           3 2 +dev=6 +none=4
Sanyo/Sanyo_PHC-70FD2                3 2 +dev=6 +none=4
Al_Alamiah/Al_Alamiah_AX370          3 0 +dev=6 +none=4
TABLE
rm -rf "$OUT"
[ $fail = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
