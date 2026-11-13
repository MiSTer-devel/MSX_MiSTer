#!/bin/bash
# Old nvram_backup round trip (C11). Usage: wsl.exe -- bash rtl/tb/run_nvram_backup.sh [git rev, default: the last with the module]
set -e
cd "$(dirname "$0")"
OUT=$(mktemp -d)
SRC=../nvram_backup.sv; REV=${1:-$(git -C .. rev-list -1 HEAD -- nvram_backup.sv)^}   # parent of the commit that removed it
if [ -n "$REV" ]; then git -C .. show "$REV:rtl/nvram_backup.sv" > "$OUT/nvram_backup.sv"; SRC="$OUT/nvram_backup.sv"; fi
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module nvram_backup_tb -Mdir "$OUT" \
    ../package.sv dpram_stub.sv "$SRC" nvram_backup_tb.sv > "$OUT/build.log" 2>&1 \
    || { grep -E '%Error' "$OUT/build.log" | head -20; exit 1; }
"$OUT/Vnvram_backup_tb" | grep -E "^(ok|FAIL|PASS|FAILED)"
rm -rf "$OUT"
