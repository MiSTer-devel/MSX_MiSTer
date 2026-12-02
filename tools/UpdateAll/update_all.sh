#!/bin/sh
# MSX core for MiSTer: downloads the pack tools and builds the SD card files (see README.md).
# Checks for Python 3.8+, fetches update_all.py on the first run, then runs it.

URL=https://raw.githubusercontent.com/MiSTer-devel/MSX_MiSTer/main/tools/UpdateAll/update_all.py

main() {
    cd "$(dirname "$0")" || exit 1
    PY=
    for p in python3 python; do
        if command -v "$p" >/dev/null 2>&1 &&
           "$p" -c 'import sys; sys.exit(sys.version_info < (3, 8))' >/dev/null 2>&1; then
            PY=$p
            break
        fi
    done
    if [ -z "$PY" ]; then
        echo "ERROR: Python 3.8 or newer was not found." >&2
        echo "Install it with the package manager, e.g. 'sudo apt install python3'," >&2
        echo "or from https://www.python.org/downloads/" >&2
        exit 1
    fi
    if [ ! -f update_all.py ]; then
        echo "Downloading update_all.py"
        "$PY" -c "import sys, urllib.request as u; u.urlretrieve(sys.argv[1], 'update_all.py')" "$URL" || {
            echo "ERROR: cannot download $URL" >&2
            exit 1
        }
    fi
    "$PY" update_all.py "$@"
}

# One line: the script may be replaced by update_all.py while it runs.
main "$@"; exit $?
