@echo off
rem MSX core for MiSTer: downloads the pack tools and builds the SD card files (see README.md).
rem Checks for Python 3.8+, fetches update_msx_packs.py on the first run, then runs it.
rem No labels or goto: the file may be replaced by update_msx_packs.py while it runs.
setlocal
cd /d "%~dp0"
set "URL=https://raw.githubusercontent.com/MiSTer-devel/MSX_MiSTer/main/tools/UpdateAll/update_msx_packs.py"

rem Started by a double click: keep the window open at the end.
set "HOLD=0"
echo %cmdcmdline% | "%SystemRoot%\System32\find.exe" /i "%~nx0" >nul && set "HOLD=1"

set "PY="
py -3 -c "import sys; sys.exit(sys.version_info < (3, 8))" >nul 2>&1 && set "PY=py -3"
if not defined PY (python -c "import sys; sys.exit(sys.version_info < (3, 8))" >nul 2>&1 && set "PY=python")
if not defined PY (python3 -c "import sys; sys.exit(sys.version_info < (3, 8))" >nul 2>&1 && set "PY=python3")
if not defined PY (
    echo ERROR: Python 3.8 or newer was not found.
    echo Install it from https://www.python.org/downloads/ and tick "Add python.exe to PATH".
    if "%HOLD%"=="1" pause
    exit /b 1
)

if not exist update_msx_packs.py (
    echo Downloading update_msx_packs.py
    %PY% -c "import sys, urllib.request as u; u.urlretrieve(sys.argv[1], 'update_msx_packs.py')" "%URL%"
    if errorlevel 1 (
        echo ERROR: cannot download %URL%
        if "%HOLD%"=="1" pause
        exit /b 1
    )
)

rem One block: cmd reads it whole before running it.
(
    %PY% update_msx_packs.py %*
    if errorlevel 1 (
        if "%HOLD%"=="1" pause
        exit /b 1
    )
    if "%HOLD%"=="1" pause
    exit /b 0
)
