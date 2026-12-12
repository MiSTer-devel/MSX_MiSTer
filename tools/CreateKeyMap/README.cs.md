# CreateKeyMap: tabulky kláves

[English](README.md) | **Česky**

Zpět na [nástroje](../README.cs.md) | [hlavní Readme](../../Readme.md).

Autor: Molekula (návrh nástroje, map a popisu matice).

## Účel

Jádro překládá klávesnici PS/2 (tak, jak ji doručí MiSTer) na klávesnicovou matici MSX. Umí to
dvěma způsoby, volí se položkou OSD **Keyboard**:

- **Positional** (poziční): klávesa PC je klávesa MSX na stejném místě klávesnice. Pozici v matici
  dává pro každou klávesu PC 512bajtová tabulka (`createKeyMap.py`, tato stránka až po
  [Znakový režim](#znakový-režim)).
- **Rozložení PC** (US, UK, German, French, Spanish, Czech, Czech QWERTY, Japanese): klávesa píše
  znak, který je na klávesnici PC natištěný, ať k němu stroj MSX potřebuje jakoukoli klávesu
  a modifikátor. Tabulky k tomu vznikají skripty v `bios/`, `pc/` a `core/`, viz
  [Znakový režim](#znakový-režim).

Je to nástroj pro vývojáře: uživatel ho nepotřebuje, protože tabulky jsou už zabalené v balíčcích
strojů a v jádře.

Poziční tabulka se indexuje kódem klávesy z MiSTeru `ps2_key[8:0]` (bit 8 = klávesa s prefixem E0).
Hodnota je jeden bajt: horní půlbajt je řádek matice MSX, dolní půlbajt je číslo bitu sloupce.
`0xFF` znamená žádná klávesa.

## Požadavky

- Python 3, jen standardní knihovna (`createKeyMap.py`).
- Spouštěj z této složky (`tools/CreateKeyMap`): `map/` a `keyboard/` čte relativní cestou
  a soubory `.bin` zapisuje do aktuálního adresáře.

## Použití

```
cd tools/CreateKeyMap
python createKeyMap.py
```

Nemá žádné volby. Pro každý `map/**/*.json` zapíše `key_map_<name>.bin` (512 bajtů, předvyplněno
`FF`). Vždy přepíše všechny; při opakovaném spuštění nad nezměněnými vstupy vyjdou soubory
bajt po bajtu stejné.

Hlášky:

| Hláška | Význam |
|---|---|
| `<name>` | zpracovávaná mapa |
| `Nenalezen <key>` („nenalezen“) | klávesa přiřazená v mapě není v `keyboard/ps2.json`; ignoruje se |
| `Klavesa nema scancode <key>` | klávesa v `ps2.json` je, ale má prázdný scancode |

## Soubory

| Soubor | Role |
|---|---|
| `createKeyMap.py` | generátor |
| `keyboard/ps2.json` | jméno klávesy → řetězec se scancodem PS/2 set 2, `"0xNN"`. Klávesy s prefixem E0 jsou `0x1NN` (například pravý Alt `0x111`, pravý Ctrl `0x114`, STOP `0x17c`, HOME `0x16c`, kurzory `0x16b`/`0x175`/`0x172`/`0x174`, INS `0x170`, DEL `0x171`). GRAPH = oba Alty (`GRAPH_L` `0x11`, `GRAPH` `0x111`), CTRL = oba Ctrl, CODE = F10 (`0x09`), SELECT = F11 (`0x78`). |
| `map/eu.json`, `map/us.json`, `map/International.json` | blok komentářů s maticí a objekt `"assign"`: jméno klávesy → `"0xRC"` (řádek R, bit sloupce C) nebo `null` |
| `key_map_eu.bin`, `key_map_us.bin`, `key_map_International.bin` | vygenerované tabulky |
| `matrix.yaml` | nepoužívá ho žádný skript |
| `ps2map.py` | pomůcka, viz níže |
| `scancode_debugger.py` | pomůcka, viz níže |
| `bios/`, `pc/`, `core/` | tabulky znakového režimu, viz [Znakový režim](#znakový-režim) |

`map/eu.json` popisuje standardní mezinárodní matici MSX (řádky 0–10). Jeho blok komentářů je
referenční tabulka matice.

## Jak se mapy dostanou do balíčků strojů

1. `createKeyMap.py` zapíše `key_map_<name>.bin`.
2. `.bin` se zakóduje jako base64 a vloží do prvku `<kbd_layout>` v XML stroje
   (`tools/CreateMSXpack/Computer/<Vendor>/<Machine>.xml`). Pro `key_map_eu.bin` to ve všech XML
   strojů najednou udělá `core/kbd_tables.py --xml`.
3. `createComp.py` ho dekóduje a zapíše do balíčku stroje jako záznam KEYBOARD_LAYOUT
   (hlavička záznamu a za ní 512 bajtů).
4. Při nahrání balíčku jádro tabulku zkopíruje do RAM klávesnice.

Soubory `.bin` se tedy **na SD kartu nekopírují**. Všechna XML strojů obsahují `key_map_eu.bin`;
stejná tabulka je obsahem RAM klávesnice po zapnutí (`rtl/peripheral/kbd.mif`, zapisuje ho
`core/kbd_tables.py`). Po změně tabulky musíš aktualizovat `<kbd_layout>` a znovu postavit
balíčky.

Klávesy japonské klávesnice PC jsou také v `key_map_eu.bin`: ろ (`0x51`) je MSX ろ / _ (řádek 2,
sloupec 5), ¥ (`0x6a`) MSX ¥ (řádek 1, sloupec 4), カタカナ/ひらがな (`0x13`) je CODE (かな). Stroje
s klávesami YES / NO (`has_yesno_keys`, jako openMSX: Panasonic FS-A1WX, FS-A1WSX, FS-A1ST,
FS-A1GT, Aucnet NIA-2001) mají ve svém `<kbd_layout>` navíc YES = 変換 (`0x64`), pravé Win
(`0x127`), Menu (`0x12f`) a NO = 無変換 (`0x67`), levé Win (`0x11f`) (řádek 11, sloupce 1 a 3;
klávesy Win jako openMSX); doplní je `kbd_tables.py --xml`.
Klávesa ] (む) klávesnice JIS, C12, posílá `0x5d` jako `\` u ANSI / ISO, a tu tabulka posílá na ¥
(řádek 1, sloupec 4). Rozložení PC označené JIS (bit 14 adresáře, rozložení Japanese) způsobí, že
jádro pro ni použije MSX ] (řádek 2, sloupec 1), kdykoli klávesa jde pozičně.

## Přidání nového rozložení klávesnice

1. Zkopíruj `map/eu.json` do `map/<name>.json`.
2. Uprav objekt `"assign"`. Jméno klávesy (levá strana) je klávesa PC z `keyboard/ps2.json`,
   hodnota je pozice v matici `"0xRC"` z tabulky v komentáři (R = řádek, C = číslo bitu sloupce).
   Na stejnou pozici matice může mířit víc kláves PC. Jedna klávesa PC dává právě jednu pozici:
   tabulka nezná stav Shiftu, takže nejde udělat, aby jedna klávesa PC dávala podle Shiftu různé
   klávesy MSX.
3. Není-li klávesa, kterou přiřazuješ, v `keyboard/ps2.json`, přidej ji tam (`"NAME": "0xNN"`,
   nebo `"0x1NN"` pro klávesu s prefixem E0). Klávesy chybějící v `ps2.json` se přeskočí
   s hláškou `Nenalezen <key>`.
4. Spusť `python createKeyMap.py`. Vznikne nový soubor `key_map_<name>.bin` (stávající se
   přepíšou také).
5. Zakóduj ho do base64 na jeden řádek, například `base64 -w0 key_map_<name>.bin`, nebo
   v Pythonu `base64.b64encode(open("key_map_<name>.bin", "rb").read()).decode()`.
6. Výsledek vlož do `<kbd_layout>` v XML stroje a znovu postav balíček pomocí `createComp.py`
   (viz [../CreateMSXpack](../CreateMSXpack/README.cs.md)).
7. Vyzkoušej na stroji; zkontroluj hlavně Shift, Ctrl, Graph, Code, kurzory a funkční klávesy.

## Znakový režim

Je-li v OSD zvolené rozložení PC, jde znaková klávesa přes dvě tabulky spojené kódem znaku
v Unicode:

1. **Tabulka rozložení PC**: klávesa PC, Shift a AltGr dají znak (nebo mrtvou klávesu). Je stejná
   pro všechny stroje a je součástí jádra (`rtl/peripheral/kbd_pc.mif`).
2. **Tabulka stroje**: znak dá pozici v matici a stav SHIFT / GRAPH / CODE, které k němu BIOS
   stroje potřebuje, a u znaku s diakritikou mrtvou klávesu, která se píše před ním. Je uložená
   v balíčku stroje (`<kbd_chars>` v XML stroje).

Jádro stiskne klávesu MSX s modifikátory stroje, ne s těmi, které se drží na PC. Shift+2 na české
klávesnici tedy na každém stroji napíše `2`, AltGr+V napíše `@` a mrtvá klávesa s písmenem napíše
písmeno s diakritikou, pokud ho stroj má. Klávesy, které nejsou znaky (kurzory, funkční klávesy,
Enter, Ctrl, Caps Lock, ...), zůstávají poziční. Levý Alt je GRAPH a F10 je CODE v obou režimech;
dokud se některý z nich drží, jsou znakové klávesy poziční, takže grafické a národní znaky stroje
zůstávají dosažitelné. Stejně tak, dokud je zapnutá kana (LED KANA stroje): kana se píše pozičně. Pravý Alt je AltGr u rozložení, která ho mají, u ostatních GRAPH. 1chipMSX
tabulku stroje nemá (jeho BIOS je na SD kartě) a zůstává poziční.

### Složky

| Složka | Skript | Výsledek |
|---|---|---|
| `bios/` | `bios_keys.py` (se `scan.tcl`) | `bios_keys.json`: co BIOS každého stroje zapíše do bufferu klávesnice pro každou pozici matice a kombinaci modifikátorů. Stroje běží v openMSX. Bitmapy fontů strojů jdou do `bios_fonts.json`; ten soubor je obsah ROM, v repozitáři není a čte ho jen `key_unicode.py --check` |
| `bios/` | `key_unicode.py` | `key_unicode.json`: tytéž klávesy jako znaky Unicode, přes znakovou sadu fontu stroje |
| `pc/` | `pc_layouts.py` | `pc_layouts.json`: co píše každé rozložení PC (klávesa, Shift, AltGr; mrtvé klávesy a jejich složeniny). Zdroje: CLDR (rozložení Windows) a xkb (japonská klávesnice 106/109) |
| `core/` | `kbd_tables.py` | binární tabulky jádra: `kbd_pc.bin` a `rtl/peripheral/kbd_pc.mif`, `machine/<id>.bin` (jedna na každou odlišnou tabulku stroje), `kbd_tables.json` (rejstřík), `rtl/peripheral/kbd.mif` |

Ostatní soubory JSON jsou v repozitáři, takže `kbd_tables.py` běží bez openMSX i bez zdrojů rozložení.
Formáty tabulek jsou popsané na začátku `core/kbd_tables.py`.

### Použití

```
cd tools/CreateKeyMap
python bios/bios_keys.py --openmsx <openmsx.exe> --roms <složka systémových ROM> --roms <C-BIOS>/roms --machines <C-BIOS>/configs/openMSX
python bios/key_unicode.py --charsets <openMSX share/unicodemaps/character_set_mappings>
python pc/pc_layouts.py --cldr <složka> --fetch --xkb <složka xkb> --keysymdef <keysymdef.h>
python core/kbd_tables.py --xml ../CreateMSXpack/Computer
```

`<C-BIOS>` je rozbalené vydání C-BIOSu; stroje C-BIOS se čtou s jeho konfiguracemi openMSX a ROM.
`--roms` i `--machines` lze opakovat.

Po změně poziční tabulky nebo XML stroje stačí poslední krok; první tři jsou potřeba jen při
přidání strojů nebo rozložení PC. `kbd_tables.py` své tabulky čte zpět stejnými vyhledáními, jaká
dělá jádro, a každý záznam stroje kontroluje proti klávesám změřeným v BIOSu; při rozdílu skončí. Testy: `python -m unittest discover -s tests`.

| Volba `kbd_tables.py` | Význam |
|---|---|
| `--xml DIR` | zapíše `<kbd_layout>` (z `key_map_eu.bin`, u strojů s YES / NO i s nimi) a `<kbd_chars>` do každého XML stroje pod `DIR`; stroj se hledá podle jména souboru |
| `--report` | vypíše, kolik znaků každého rozložení která skupina strojů napíše |
| `--tb DIR` | obsahy pamětí a očekávané výsledky pro `rtl/peripheral/tb/keyboard_char_tb.sv` |
| `--out DIR`, `--mif FILE`, `--posmif FILE` | kam se zapíšou binární tabulky a oba soubory `.mif` |

### Pravidla tabulek

- Čísla rozložení jsou pevná (hodnota OSD = číslo + 1): 0 US, 1 UK, 2 German, 3 French,
  4 Spanish, 5 Czech, 6 Czech QWERTY, 7 Japanese. Nová rozložení se přidávají na konec
  (nejvýš 15).
- Tabulka stroje popisuje latinkový režim stroje (zámek kana, hangul, azbuky nebo arabštiny
  vypnutý). Dá-li se znak napsat víc způsoby, má přednost jedna klávesa před posloupností s mrtvou
  klávesou, hlavní blok před numerickou klávesnicí a pak nejméně modifikátorů.
- `\`, `¥` a `₩` jsou tentýž kód 5Ch znakové sady MSX; každý z nich píše klávesu, kterou stroj
  pro tento kód má.
- Numerická klávesnice píše své znaky (číslice, `+ - * /`, desetinnou tečku; u německého
  a českých rozložení desetinnou čárku).

### Přidání rozložení PC

1. Přidej rozložení do `LAYOUTS` v `pc/pc_layouts.py` a spusť ho.
2. Přidej jeho id na konec `ORDER` v `core/kbd_tables.py` a spusť ho.
3. Přidej jeho jméno na konec položky **Keyboard** v `MSX.sv` (`CONF_STR`); pořadí musí
   odpovídat `ORDER`.

### Po přidání stroje

Spusť `bios/bios_keys.py` (seznam strojů bere z `tools/CreateMSXpack/Computer`)
a `bios/key_unicode.py`, potom `core/kbd_tables.py --xml ../CreateMSXpack/Computer` a znovu postav
balíčky.

## Pomocné skripty

- `ps2map.py`: jen definuje slovník `ps2set2` se scancody PS/2 set 2 a příznaky modifikátorů
  z MiSTeru. Nic ho neimportuje; je to podklad.
- `scancode_debugger.py`: interaktivní pomůcka, která vypisuje scancody PC stisknutých kláves.
  Potřebuje pip balíček `keyboard`. Má chyby (po shodě odkazuje na nedefinovanou proměnnou
  `scancode` a po prvním prvku slovníku skončí), takže ho ber jako zkušební nástroj, ne jako něco,
  na co se dá spolehnout.

## Známá omezení

- **Mapy `us` a `International` nemají klávesu SHIFT.** Jejich `assign` používá jméno `SHIFT`,
  ale `ps2.json` má jen `SHIFT_L` a `SHIFT_R`, takže se záznamy zahodí (scancody Shiftu zůstanou
  `FF`). `International` navíc ztratí `~ ^ : @` a `us` ztratí `~`. Tyto dvě mapy popisují jinou
  matici než `eu`.
- **Numerická klávesnice (klávesy `NUM_*`) není namapovaná v žádné ze tří tabulek.** Ve znakovém
  režimu píše své znaky hlavními klávesami stroje.
- **Všechny stroje používají mapu `eu`.** Zbylé dvě nepoužívá žádné XML stroje.
- V poziční tabulce dává jedna klávesa PC jednu pozici matice; překlad závislý na Shiftu je věc
  znakového režimu.
- Znakový režim píše to, co stroj umí napsat v latinkovém režimu. Znak, který stroj nemá,
  neudělá nic.
- `matrix.yaml` je nepoužitý (žádný skript YAML nečte) a má nestandardní seznam řádků; nepoužívej
  ho jako referenci, vezmi blok komentářů v `map/eu.json`.
