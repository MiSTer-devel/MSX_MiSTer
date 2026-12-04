# update_msx_packs

**English** | [Česky](README.cs.md)

One script that prepares everything the MSX core needs on the SD card: the FW packs, the machine
packs and the mapper database. It downloads the tools, the machine and cartridge definitions and
the public ROMs from GitHub, keeps them up to date (itself included) and builds all packs.

## Start

1. Install Python 3.8 or newer.
   - Windows: [python.org](https://www.python.org/downloads/), tick "Add python.exe to PATH".
   - Linux: from the package manager, e.g. `sudo apt install python3`.
2. Make an empty folder and save one file into it:
   - Windows: [update_msx_packs.bat](https://raw.githubusercontent.com/MiSTer-devel/MSX_MiSTer/main/tools/UpdateAll/update_msx_packs.bat)
   - Linux, macOS: [update_msx_packs.sh](https://raw.githubusercontent.com/MiSTer-devel/MSX_MiSTer/main/tools/UpdateAll/update_msx_packs.sh)
3. Run it: double click `update_msx_packs.bat`, or `sh update_msx_packs.sh`.
4. Put your BIOS and firmware ROM dumps into `ROM/` and run it again.
5. Copy the contents of `MSX/` to `/media/fat/games/MSX/` on the SD card.

Run it again whenever you like: it downloads only what changed on GitHub and builds the packs
again.

Step-by-step videos on YouTube: [update_msx_packs on Windows](https://youtu.be/5OkCiGpjLFI), [update_msx_packs on Linux](https://youtu.be/Zk4FkuD2ijs) (MP4 in the repository: [Windows](https://github.com/MiSTer-devel/MSX_MiSTer/blob/main/tools/UpdateAll/video/update_msx_packs_windows.mp4), [Linux](https://github.com/MiSTer-devel/MSX_MiSTer/blob/main/tools/UpdateAll/video/update_msx_packs_linux.mp4))

## Folders

| Folder | Contents | Changed by the script |
|---|---|---|
| `ROM/` | your BIOS and firmware dumps, any subfolders and file names | never |
| `MSX/` | the result for the SD card | rebuilt on every run |
| `reports/` | which machines were built, which ROMs are missing, logs of the tools | rewritten on every run |
| `tools/` | scripts, definitions and public ROMs (C-BIOS, 1chipMSX IPL) from GitHub | overwritten on every update |

ROMs are found by their content (SHA1), not by the file name. A machine whose ROMs are not all
there is not built; `reports/createComp_report.txt` lists what it misses. Without your own ROMs
you still get the FW packs, the C-BIOS machines and the 1chipMSX.

In `MSX/` the script removes only files it made itself in an earlier run. Files in `tools/` that
were removed from GitHub are removed locally too; other files in `tools/` stay.

## What it does

1. Checks for Python (`update_msx_packs.bat` / `update_msx_packs.sh`) and on the first run
   downloads `update_msx_packs.py`.
2. Asks GitHub for the latest version. When `update_msx_packs.py` itself has changed, it
   downloads the new one and starts it. Then it downloads the changed files into `tools/`; each
   file is checked against its hash in the repository.
3. Builds into a temporary folder:
   - `createDev.py`: the FW packs `CART_FW_EN.msx` and `CART_FW_JP.msx` (they differ only in
     the FM-PAC ROM);
   - `createComp.py`: a machine pack `<Vendor>/<Machine>.msx` for each machine whose ROMs are
     all found;
   - `createDB.py`: `vampier.db` from the current ROM database at romdb.vampier.net. When that
     fails, the ready-made `vampier.db` from GitHub is used.
4. Copies the result to `MSX/`.

Without internet it builds from the files it downloaded before.

## Options

Options are passed on to `update_msx_packs.py`, e.g. `update_msx_packs.bat --offline`.

| Option | Meaning |
|---|---|
| `--rom-dir DIR` | another folder with ROM dumps, may be repeated (`ROM/` is always used) |
| `--output DIR` | where to put the result instead of `MSX/` |
| `--offline` | download nothing, build from the local files |
| `--no-build` | only download |
| `--no-db-build` | use the ready-made `vampier.db`, do not download the ROM database |
| `--repo OWNER/NAME`, `--branch NAME` | another GitHub repository or branch (a fork) |
| `--local-repo PATH` | take the files from a local git clone (developers, before a push) |

## Problems

- **Python 3.8 or newer was not found:** install Python; on Windows tick "Add python.exe to
  PATH", or start the installer again and choose Modify.
- **CERTIFICATE_VERIFY_FAILED** (Windows): the root certificate of the server is not yet in the
  Windows certificate store. Open https://github.com once in Edge or Chrome, or install certifi
  (`py -m pip install certifi`); the script uses it when it is there.
- **GitHub rate limit (HTTP 403):** GitHub allows 60 queries an hour without signing in; the
  script makes two or three per run. Wait a while.
- A machine is missing in `MSX/`: see `reports/createComp_report.txt`.
- **You have `update_all.bat` or `update_all.sh`** (the old name of the script): run it once more.
  It downloads `update_msx_packs.*`, removes the old files and builds the packs as usual; at the
  end Windows may say "The batch file cannot be found", which does no harm. From then on run
  `update_msx_packs`.
