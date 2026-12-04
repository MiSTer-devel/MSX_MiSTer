# update_msx_packs

[English](README.md) | **Česky**

Jeden skript, který připraví vše, co jádro MSX potřebuje na SD kartě: FW packy, packy strojů
a databázi mapperů. Stáhne z GitHubu nástroje, definice strojů a cartridgí a veřejné ROM,
udržuje je aktuální (včetně sebe) a sestaví všechny packy.

## Spuštění

1. Nainstaluj Python 3.8 nebo novější.
   - Windows: [python.org](https://www.python.org/downloads/), zaškrtni „Add python.exe to PATH“.
   - Linux: ze správce balíčků, např. `sudo apt install python3`.
2. Vytvoř prázdnou složku a ulož do ní jeden soubor:
   - Windows: [update_msx_packs.bat](https://raw.githubusercontent.com/MiSTer-devel/MSX_MiSTer/main/tools/UpdateAll/update_msx_packs.bat)
   - Linux, macOS: [update_msx_packs.sh](https://raw.githubusercontent.com/MiSTer-devel/MSX_MiSTer/main/tools/UpdateAll/update_msx_packs.sh)
3. Spusť ho: dvojklik na `update_msx_packs.bat`, nebo `sh update_msx_packs.sh`.
4. Dumpy BIOS a firmware ROM dej do `ROM/` a spusť ho znovu.
5. Obsah `MSX/` zkopíruj na SD kartu do `/media/fat/games/MSX/`.

Spouštět ho jde kdykoli znovu: stáhne jen to, co se na GitHubu změnilo, a packy sestaví znovu.

Videa krok za krokem na YouTube (anglicky): [update_msx_packs ve Windows](https://youtu.be/5OkCiGpjLFI), [update_msx_packs v Linuxu](https://youtu.be/Zk4FkuD2ijs) (MP4 v repozitáři: [Windows](https://github.com/MiSTer-devel/MSX_MiSTer/blob/main/tools/UpdateAll/video/update_msx_packs_windows.mp4), [Linux](https://github.com/MiSTer-devel/MSX_MiSTer/blob/main/tools/UpdateAll/video/update_msx_packs_linux.mp4))

## Složky

| Složka | Obsah | Skript ji mění |
|---|---|---|
| `ROM/` | tvoje dumpy BIOS a firmware, libovolné podsložky a názvy souborů | nikdy |
| `MSX/` | výsledek pro SD kartu | při každém běhu znovu |
| `reports/` | které stroje vznikly, které ROM chybí, logy nástrojů | při každém běhu přepíše |
| `tools/` | skripty, definice a veřejné ROM (C-BIOS, IPL 1chipMSX) z GitHubu | při každé aktualizaci přepíše |

ROM se hledají podle obsahu (SHA1), ne podle názvu souboru. Stroj, ke kterému nejsou všechny
ROM, se nesestaví; co mu chybí, je v `reports/createComp_report.txt`. Bez vlastních ROM vzniknou
FW packy, stroje C-BIOS a 1chipMSX.

V `MSX/` skript maže jen soubory, které tam sám dal při dřívějším běhu. Soubory v `tools/`, které
z GitHubu zmizely, smaže i lokálně; jiné soubory v `tools/` nechá být.

## Co dělá

1. Zkontroluje Python (`update_msx_packs.bat` / `update_msx_packs.sh`) a při prvním spuštění
   stáhne `update_msx_packs.py`.
2. Zeptá se GitHubu na poslední verzi. Když se změnil samotný `update_msx_packs.py`, stáhne nový
   a spustí ho. Pak stáhne změněné soubory do `tools/`; každý soubor ověří proti jeho hashi
   v repozitáři.
3. Sestaví do dočasné složky:
   - `createDev.py`: FW packy `CART_FW_EN.msx` a `CART_FW_JP.msx` (liší se jen ROM FM-PAC);
   - `createComp.py`: pack `<Výrobce>/<Stroj>.msx` pro každý stroj, ke kterému najde všechny ROM;
   - `createDB.py`: `vampier.db` z aktuální databáze ROM na romdb.vampier.net. Když to selže,
     použije hotovou `vampier.db` z GitHubu.
4. Výsledek zkopíruje do `MSX/`.

Bez internetu sestaví packy ze souborů stažených dříve.

## Volby

Volby se předávají do `update_msx_packs.py`, např. `update_msx_packs.bat --offline`.

| Volba | Význam |
|---|---|
| `--rom-dir DIR` | další složka s dumpy ROM, může být víckrát (`ROM/` se použije vždy) |
| `--output DIR` | kam dát výsledek místo `MSX/` |
| `--offline` | nic nestahovat, sestavit z lokálních souborů |
| `--no-build` | jen stáhnout |
| `--no-db-build` | použít hotovou `vampier.db`, nestahovat databázi ROM |
| `--repo OWNER/NAME`, `--branch NAME` | jiný repozitář nebo větev na GitHubu (fork) |
| `--local-repo PATH` | vzít soubory z lokálního klonu gitu (vývojáři, před pushem) |

## Problémy

- **Python 3.8 or newer was not found:** nainstaluj Python; na Windows zaškrtni „Add python.exe
  to PATH“, případně spusť instalátor znovu a zvol Modify.
- **CERTIFICATE_VERIFY_FAILED** (Windows): kořenový certifikát serveru ještě není v úložišti
  certifikátů Windows. Jednou otevři https://github.com v Edge nebo Chrome, nebo nainstaluj
  certifi (`py -m pip install certifi`); skript ho použije, když je k dispozici.
- **Limit GitHubu (HTTP 403):** bez přihlášení GitHub dovolí 60 dotazů za hodinu, skript
  potřebuje dva až tři na jeden běh. Chvíli počkej.
- Ve `MSX/` chybí stroj: viz `reports/createComp_report.txt`.
- **Máš `update_all.bat` nebo `update_all.sh`** (staré jméno skriptu): spusť ho ještě jednou.
  Stáhne `update_msx_packs.*`, staré soubory smaže a packy sestaví jako obvykle; Windows na konci
  může vypsat „The batch file cannot be found“, to nevadí. Dál už spouštěj `update_msx_packs`.
