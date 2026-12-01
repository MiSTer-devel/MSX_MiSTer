#!/bin/bash
# video_idle: idle sync without a VDP. Usage: wsl.exe -- bash rtl/msx/devices/tb/run_video_idle.sh
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module video_idle_tb -Mdir "$OUT" \
    ../../../package.sv ../video_idle.sv video_idle_tb.sv > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 1; }
grep -E '%Error' "$OUT/build.log" || true
"$OUT/Vvideo_idle_tb" | grep -E "PASS|FAIL"
rm -rf "$OUT"
