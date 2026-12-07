# Nástroje

[English](README.md) | **Česky**

Pomocné nástroje jádra MSX pro MiSTer. Zpět na [hlavní Readme](../Readme.md).

| Nástroj | K čemu je | Kdo ho potřebuje |
|---|---|---|
| [update_msx_packs](UpdateAll/README.cs.md) | Jeden skript: stáhne nástroje a definice, sestaví všechny packy a databázi | uživatelé |
| [CreateMSXpack](CreateMSXpack/README.cs.md) | Vyrobí balíčky strojů a FW pack | uživatelé i vývojáři |
| [CreateCRC](CreateCRC/README.cs.md) | Vyrobí databázi mapperů pro ROM cartridge | vývojáři (uživatelé si vezmou hotový `vampier.db`) |
| [CreateKeyMap](CreateKeyMap/README.cs.md) | Vyrobí tabulky PS/2 → klávesnicová matice MSX | vývojáři |
| [vdptest](vdptest/README.cs.md) | Testovací ROM pro časování VDP | vývojáři a testeři |
| [miditest](miditest/README.cs.md) | Testovací ROM pro výstup MIDI (MT32-pi, MidiLink) | testeři |
| [vdpcmd](vdpcmd/README.cs.md) | vdpcmd od bengalacka (rychlost příkazů VDP) jako ROM, bez MSX-DOS | vývojáři a testeři |
| [pcmtest](pcmtest/README.cs.md) | PCM turbo R přehrávané jako ve hře Criterion, počítá přeskočené vzorky | vývojáři a testeři |
| [fddtest](fddtest/README.cs.md) | Testovací ROM a diskety pro mechaniku a řadič: čtení, zápis, formátování | vývojáři a testeři |
| [joytest](joytest/README.cs.md) | Testovací ROM: co joystickové porty odpovídají hře (joystick, myš, nic) | testeři |

## Rychlý start pro uživatele

Použij [update_msx_packs](UpdateAll/README.cs.md):
1. Nainstaluj Python 3.8 nebo novější.
2. Ulož `update_msx_packs.bat` (Windows) nebo `update_msx_packs.sh` (Linux, macOS) do prázdné složky a spusť ho.
3. Dumpy BIOS ROM dej do jeho složky `ROM` a spusť ho znovu.
4. Obsah jeho složky `MSX` zkopíruj na SD kartu do `/media/fat/games/MSX/`.
5. V OSD nahraj FW pack, databázi (nepovinně) a balíček stroje.

Videa krok za krokem na YouTube (anglicky): [update_msx_packs ve Windows](https://youtu.be/S4vFNQHhU3Q), [update_msx_packs v Linuxu](https://youtu.be/v9-VwBVSjDw) (MP4 v repozitáři: [Windows](UpdateAll/video/update_msx_packs_windows.mp4), [Linux](UpdateAll/video/update_msx_packs_linux.mp4)).

Soubory na SD kartě v `/media/fat/games/MSX/`:

| Soubor | Povinný? | Vyrobí | Položka OSD |
|---|---|---|---|
| balíček stroje `.msx` (jeden na stroj, např. `<Vendor>/<Machine>.msx`) | ano, aspoň jeden | update_msx_packs (`createComp.py` z [CreateMSXpack](CreateMSXpack/README.cs.md)) | Load ROM PACK |
| FW pack `CART_FW_EN.msx` nebo `CART_FW_JP.msx` (liší se jen ROM FM-PAC) | prakticky ano: bez něj nefungují sloty pro cartridge, ani „Empty“ | update_msx_packs (`createDev.py` z [CreateMSXpack](CreateMSXpack/README.cs.md)) | Load FW  PACK |
| databáze mapperů `vampier.db` | nepovinná; potřeba pro ROM cartridge větší než 64 kB | update_msx_packs (`createDB.py` z [CreateCRC](CreateCRC/README.cs.md)); hotová v `CreateCRC/vampier.db` | Load DB MAPPERS |

Ruční sestavení, bez update_msx_packs:
1. Nainstaluj Python 3.
2. Dumpy BIOS/firmware ROM dej do `tools/CreateMSXpack/ROM/` (musíš si je obstarat sám;
   v repozitáři jsou jen ROM C-BIOS a IPL ROM 1chipMSX (OCM)).
3. V `tools/CreateMSXpack` spusť `python createComp.py` a `python createDev.py`; balíčky vzniknou
   v `MSX/`. Podrobnosti a význam hlášek na konzoli jsou v
   [README CreateMSXpack](CreateMSXpack/README.cs.md).
4. Obsah `MSX/` a `tools/CreateCRC/vampier.db` zkopíruj do `/media/fat/games/MSX/`.
5. V OSD nahraj FW pack, databázi (nepovinně) a balíček stroje.

ROM her (`*.rom`) se nahrávají přímo z SD karty v OSD (slot 1/slot 2 = ROM); žádný nástroj je
nevyrábí. Tabulky kláves se na SD kartu nekopírují: jsou zabalené v balíčcích strojů.

## Nástroje

### CreateMSXpack

Převede definice strojů (`Computer/**/*.xml`) a tvoje obrazy BIOS ROM na balíčky strojů `.msx`
a definice cartridge (`Extension/*.xml`) na FW pack. ROM se hledají podle SHA1 obsahu souboru,
ne podle jména.

Spuštění (v `tools/CreateMSXpack`): `python createComp.py` a `python createDev.py`.
Dokumentace: [README](CreateMSXpack/README.cs.md) | [README (EN)](CreateMSXpack/README.md).

### CreateCRC

Vyrobí tabulku CRC32 → mapper (`vampier.db`), podle které jádro vybírá mapper ROM cartridge.
Uživatel ji stavět nemusí. Hodí se, když ROM v databázi chybí nebo potřebuje jiný mapper.

Spuštění (v `tools/CreateCRC`): `python createDB.py` (potřebuje internet).
Dokumentace: [README](CreateCRC/README.cs.md) | [README (EN)](CreateCRC/README.md).

### CreateKeyMap

Vyrobí tabulky klávesnice: 512bajtové poziční tabulky, které překládají scancody PS/2 na
klávesnicovou matici MSX (všechny stroje používají tabulku `eu`), a tabulky znakového režimu
(rozložení PC v jádře, jedna znaková tabulka na klávesnici stroje). Tabulky strojů se vkládají do
XML strojů.

Spuštění (v `tools/CreateKeyMap`): `python createKeyMap.py`, potom
`python core/kbd_tables.py --xml ../CreateMSXpack/Computer`.
Dokumentace: [README](CreateKeyMap/README.cs.md) | [README (EN)](CreateKeyMap/README.md).

### vdptest

Testovací ROM (`vdptest.rom`, `vdptest_auto.rom`, `cmdbench.rom`), které měří časování VDP:
stavové příznaky, přerušení a dobu příkazů na TMS9918A/28A/29A, V9938 a V9958. ROM jsou přeložené
a leží v repozitáři, stačí je nahrát jako ROM hry do slotu A.

Spuštění: `sh tools/vdptest/build.sh` (jen pro nový překlad).
Dokumentace: [README](vdptest/README.cs.md) | [README (EN)](vdptest/README.md).

### miditest

Testovací ROM (`miditest.rom`) pro MSX-MIDI: demo píseň na kanálech 2–10, procházení nástrojů
a bicích, hra z klávesnice a SysEx pro mt32-pi. Na obrazovce ukazuje, co na kterém kanálu zní.
ROM je přeložená v repozitáři; nahraje se jako ROM hry do slotu A, nejlépe na FS-A1GT.

Spuštění: `sh tools/miditest/build.sh` (jen pro nový překlad).
Dokumentace: [README](miditest/README.cs.md) | [README (EN)](miditest/README.md).

### vdpcmd

[vdpcmd](https://github.com/bengalack/vdpcmd) od bengalacka jako cartridge ROM (`vdpcmd.rom`):
měří, kolik pixelů zvládne příkazový engine VDP za snímek, a porovná to se skutečnými stroji.
Originální program pro DOS běží uvnitř ROM beze změny, MSX-DOS tedy není potřeba. ROM je
přeložená v repozitáři; nahraje se jako ROM hry do slotu A.

Spuštění: `sh tools/vdpcmd/build.sh` (jen pro nový překlad).
Dokumentace: [README](vdpcmd/README.cs.md) | [README (EN)](vdpcmd/README.md).

### pcmtest

Testovací ROM (`pcmtest.rom`) pro PCM turbo R: přehrává zvuky hry Criterion jejím vlastním
přehrávačem (časovač S1990, 7990 Hz, zpožděné vzorky přeskočí), volitelně se zátěží VDP, a ukáže,
kolik vzorků přehrála a kolik přeskočila. Zvuky jsou z ROM hry a v repozitáři nejsou.

Spuštění: `python tools/pcmtest/mkraw.py <ROM Criterion>`, pak `sh tools/pcmtest/build.sh`.
Dokumentace: [README](pcmtest/README.cs.md) | [README (EN)](pcmtest/README.md).

### fddtest

Testovací ROM (`fddtest.rom`, `fddtest_auto.rom`) a testovací diskety DSK (`make_images.py`).
Přes disk ROM i přímo přes registry řadiče WD2793 nebo TC8566AF čte, zapisuje a formátuje pracovní stopy
diskety, měří časy (index, seek, record not found) a výsledky zapíše do protokolu na disketu.
`check_image.py` disketu po běhu zkontroluje na PC. ROM se nahraje jako ROM hry do slotu A
(stroj s FDC cartridge: do slotu B), disketa jako Mount Drive 1.

Spuštění: `sh tools/fddtest/build.sh` (ROM i diskety).
Dokumentace: [README](fddtest/README.cs.md) | [README (EN)](fddtest/README.md).

### joytest

Testovací ROM (`joytest.rom`), která u obou joystickových portů ukazuje, co vidí hra: čtení
protokolem myši (X / Y), čtení joysticku při pinu 8 dole a nahoře, jestli port vypadá jako myš,
nebo joystick, a jak často se to mění. Nahraje se jako ROM hry do slotu A.

Spuštění: `sh tools/joytest/build.sh`.
Dokumentace: [README](joytest/README.cs.md) | [README (EN)](joytest/README.md).

## Pro vývojáře

- **Nový model stroje nebo rozšiřující cartridge:** viz
  [CreateMSXpack/DEVELOPERS.cs.md](CreateMSXpack/DEVELOPERS.cs.md)
  ([English](CreateMSXpack/DEVELOPERS.md)).
- **Nové rozložení klávesnice:** [CreateKeyMap](CreateKeyMap/README.cs.md).
- **Mapper konkrétní ROM (přepis) nebo nové jméno mapperu:** [CreateCRC](CreateCRC/README.cs.md).
- **Kontrola časování VDP:** [vdptest](vdptest/README.cs.md), [vdpcmd](vdpcmd/README.cs.md).
- **Kontrola výstupu MIDI:** [miditest](miditest/README.cs.md).

Pythonové skripty používají jen standardní knihovnu, kromě ladicí pomůcky
`CreateKeyMap/scancode_debugger.py` (potřebuje balíček `keyboard`). `createKeyMap.py`,
`createComp.py` a `createDev.py` se musí spouštět z vlastní složky, protože datové soubory
otevírají relativním jménem.
