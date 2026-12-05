#!/bin/bash
# Static checks of CONF_STR in MSX.sv.
# Usage: bash rtl/tb/check_conf_str.sh [MSX.sv]
# - no "FS" (open save) load entry: Main_MiSTer mounts the .sav of such a file always into
#   image 0, which is the VHD of the virtual SD card here (user_io.cpp, user_io_file_tx)
TOP=${1:-$(dirname "$0")/../../MSX.sv}
fail=0
# load entries: optional H/h/D/d/P prefixes, then F, then S
if grep -nE '^\s*"([HhDd][0-9A-Z]|P[0-9])*FS' "$TOP"; then
    echo "FAIL: open-save load entry (FS) mounts its .sav over image 0 (VHD)"; fail=1
fi
[ $fail = 0 ] && echo "PASS check_conf_str"
exit $fail
