#!/usr/bin/env bash
# SM-X registers and DDR3 mailbox test.
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
verilator --binary --timing -Wno-fatal --top-module smxwifi_tb --Mdir "$out" \
    ../../../package.sv ../../../peripheral/ddram.sv \
    ../smxwifi.sv ../smxwifi_mailbox.sv smxwifi_tb.sv > "$out/build.log" 2>&1 || { cat "$out/build.log"; exit 1; }
"$out/Vsmxwifi_tb"
