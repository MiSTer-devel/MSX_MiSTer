# CreateMSXpack: příručka pro vývojáře

[English](DEVELOPERS.md) | **Česky**

Jak přidat model počítače, rozšiřující cartridge nebo nový mapper či zařízení. Pokyny pro uživatele (spuštění nástrojů, příprava ROM) jsou v [README.cs.md](README.cs.md). Zpět na [readme projektu](../../Readme.md).

Související: rozložení klávesnice [../CreateKeyMap/README.md](../CreateKeyMap/README.md), databáze mapperů [../CreateCRC/README.md](../CreateCRC/README.md).

## 1. Přehled a tok dat

```
Computer/**/*.xml  ─┐
ROM/ (by SHA1)      ├─ createComp.py ─> MSX/<Vendor>/<Machine>.msx   (header "MSx")  ─ Load ROM PACK ─┐
*.json tables      ─┘                                                                                 │
Extension/*.xml    ─┐                                                                                 ├─> rtl/memory_upload.sv
ROM/ (by SHA1)      ├─ createDev.py  ─> MSX/CART_FW_EN.msx / _JP.msx (header "MsX")  ─ Load FW PACK ──┤   (builds the slot map
*.json tables      ─┘                                                                                 │    and device config)
CreateCRC: vampier.db (CRC32 -> FW ID)                                          ─ Load DB MAPPERS ────┘
```

- `createComp.py` převádí XML počítače (`<msxConfig>`) na binární seznam 8bajtových záznamů (bloky, zařízení, tabulky klávesnice); za každým záznamem bloku ROM a zařízení KANJI hned následují jeho data. Zavaděč jádra `memory_upload.sv` ho přečte a naplní své tabulky slotů, paměti a zařízení.
- `createDev.py` převádí `Extension/*.xml` (`<fwConfig>`) na tabulku konfigurací cartridgí indexovanou ID („FW ID“). Při naplnění slotu cartridge zavaděč vyhledá konfiguraci zvolené cartridge. U souboru ROM se vyhledá CRC32 v databázi mapperů a DB vrátí FW ID.
- `tools.py` obsahuje sdílené pomocné funkce: prohledání složky ROM podle SHA1, čtení čísel, načítání JSON a kódování parametrů zařízení.
- Tabulky JSON obsahují číselná ID. **Musí přesně odpovídat výčtům (enum) v RTL.**

| Tabulka JSON | Výčet v RTL (`rtl/package.sv`) | Obsah |
|---|---|---|
| `conf.json` | `conf_t` | typy záznamů (BLOCK 0, DEVICE 1, KEYBOARD_LAYOUT 2, CARTRIGE 3, ID 5, END 7) |
| `block.json` | `block_t` | typy bloků 0-11 |
| `device.json` | `device_t` (5 bitů) | názvy zařízení 0-28 (MEM_MAPPER = `DEV_MSX2_RAM`, TMS99xx = `DEV_VDP_TMS`, V99xx = `DEV_VDP_V99xx`) |
| `mapper.json` | `mapper_typ_t` (6 bitů) | názvy mapperů 0-53 (psaní `GENRIC_16KB`/`GENRIC_8KB` je shodné s RTL) |
| `cart_device.json` | `cart_typ_t` | FW ID: 0-14 cartridge z nabídky, 20-60 mappery ROM vybírané podle DB |
| `deviceParams.json` | použití `io_device.param` v modulu každého zařízení | pojmenované parametry zařízení, viz oddíl 2.6 |

Všechny nástroje spouštějte zevnitř `tools/CreateMSXpack`: tabulky JSON a `ROM` (není-li `--rom-dir`), `Extension`, `MSX` se otevírají relativním názvem (`createDev.py` navíc používá dočasný `ROM.bin` v aktuální složce).

## 2. XML počítače (`Computer/<Vendor>/<Machine>.xml`)

Kořenový prvek `<msxConfig>`. Čísla mohou být desítková nebo hexadecimální s `0x` (jen v XML počítače; výjimku viz XML rozšíření).

### 2.1 Potomci kořene

| Prvek | Obsah | Význam |
|---|---|---|
| `<cpu>` | `Z80` nebo `R800` | bity 7:6 hlavičky. Počítače turbo R stále uvádějí `Z80`; R800 se za běhu přepíná zařízením S1990 |
| `<wait_count>` | 0-7 | čekací stavy M1 (bity 5:3 hlavičky). Všechny počítače používají `1` |
| `<cpu_frequency>` | 0, 1, 2, 3 | takt Z80 po resetu: 0 = 3,58, 1 = 5,37, 2 = 10,7, 3 = 7,16 MHz. Všechny počítače používají `0`; turbo se přepíná za běhu zařízením (`MATSUSHITA`, `CIEL_TURBO`, `OCM_BOOT`, `S1990`) |
| `<engine>` | `S3527`, `S1985`, `T7775`, `T7937`, `T9763`, `T9769` | MSX-Engine počítače (nepovinné, atribut `subtype` je jen informativní), bajt 4 hlavičky. Obvody Toshiba obsahují CMOS Z80: `OUT (C),0` zapíše FFh a SCF / CCF nemění příznak Y (bit 0). `T9769` navíc přidá jeden čekací stav ke každému přístupu na porty VDP 98h-9Bh (bit 1). Obvody Yamaha nic nemění. Neznámý název zpracování počítače zastaví |
| `<device>` | název zařízení | I/O zařízení nejvyšší úrovně, viz 2.2 |
| `<id>` | text, nejvýše 32 znaků | jméno souboru, do kterého se ukládá SRAM stroje (`saves/MSX/machine/<id>.sav`). Nepovinné: bez něj se použije jméno souboru XML. Záznamy ID jsou hned za hlavičkou |
| `<kbd_layout>` | base64 | 512bajtová mapa kláves z [../CreateKeyMap/README.md](../CreateKeyMap/README.md), stane se záznamem KEYBOARD_LAYOUT. Každý současný počítač vkládá `key_map_eu.bin` |
| `<kbd_chars>` | base64 | znaková tabulka klávesnice počítače (znak → pozice v matici a SHIFT / GRAPH / CODE), sudý počet bajtů nejvýš 2048, stane se záznamy KEYBOARD_LAYOUT druhu 1 (viz 5.1). Nepovinné: bez ní nejsou rozložení z položky OSD **Keyboard** dostupná a počítač zůstává poziční. Oba prvky zapisuje `kbd_tables.py --xml`, viz [../CreateKeyMap/README.cs.md](../CreateKeyMap/README.cs.md#znakový-režim) |
| `<primary slot="0..3">` | strom slotů | primární slot, viz 2.3 |

Ostatní textové prvky v kořeni se uloží a ignorují (komentáře v XML zmiňují `type` a `video_standard`; nemají žádný účinek).

### 2.2 `<device>` nejvyšší úrovně

Text prvku je název z `device.json`; neznámý název vypíše `Device '<x>' nenalezeno` a záznam se přeskočí. Atributy:

| Atribut | Význam |
|---|---|
| `port`, `mask` | každý 8 bitů. Zařízení reaguje na přístup, když `(addr & mask) == port` |
| pojmenované parametry | kódují se přes `deviceParams.json` (oddíl 2.6): `MODE` (TMS99xx: PAL/NTSC), `VDP_ID` a `VRAM` (V99xx: V9938/V9958, videopaměť 128/64/16 kB), `system` (PSG: true = PSG počítače s porty pro joystick/klávesnici) `ignorePortDirections` a `keyboardlayout` (PSG, jako openMSX), `OCM` (PPI), `inverted` (RESET_STATUS), `turbo` a `sram` (MATSUSHITA: počítač má přepínač turba 5,37 MHz a 2 kB SRAM), `hangul` a `level_2_via` (KANJI, jako openMSX: `hangul="true"` 7bitový řádek; `level_2_via` `read` (výchozí), `write` (FS-A1ST / GT), `interlocked_write_read` (FS-A1WX / WSX, Sanyo PHC-35J / 70FD), `only_level_1` (DAh / DBh se chovají jako D8h / D9h, maska 0xFC)). `S1985` (přepínané I/O FEh, port 40h maska F0h) parametr nemá; uvádí ho každý počítač s `<engine>S1985</engine>`. Ani `KANJI12` (přepínané I/O F7h, port 40h maska F0h, font kanji 12x12 stroje National FS-4600F v `ROM_SHA1`) parametr nemá. `RENSHA_TURBO` (automatická střelba Ren-Sha Turbo, rychlost v OSD) se píše bez `port` a `mask` |
| `param` | surový 8bitový parametr pro zařízení **bez** záznamu v `deviceParams.json` |
| `ROM_SHA1`, `rom_skip`, `rom_size` | vlastní ROM zařízení, připojená k záznamu (font KANJI) |
| `shared_slot`, `shared_subslot`, `shared_block`, `shared_size` (všechny povinné společně), `shared_offset` (výchozí 0) | paměť zařízení je okno do existujícího bloku (KANJI v 1chipMSX používá blok ESE-RAM) |

Zařízení nejvyšší úrovně bez `shared_slot` se zapisují první, zařízení se `shared_slot` až za strom slotů. Zařízení se `shared_slot` proto smí odkazovat jen na bloky vytvořené stromem slotů.

### 2.3 Strom slotů

```xml
<primary slot="P" [expander="0|1"] [expander_wo="0|1"] [expander_init="0xNN"]>
   <secondary slot="S"> <block ...>...</block> ... </secondary>   <!-- S = 0..3 -->
   <!-- or directly: -->
   <block ...>...</block>
</primary>
```

- Nerozšířený slot má buď `<block>` přímo pod `<primary>`, nebo jeden `<secondary slot="0">`. Obojí dává podslot 0.
- **Expander (registr podslotů FFFFh) se zapne automaticky**, když je některý `<secondary slot>` větší než 0, nebo ho vynutí `expander="1"`. `expander_init` je hodnota FFFFh po resetu (1chipMSX používá `0x2B`). `expander_wo` se uloží, ale RTL ho zatím ignoruje.
- **Nemíchejte `<block>` a `<secondary>` v jednom `<primary>`**: zapíšou se jen přímé bloky.
- Sloty se zapisují v pořadí v XML. Externí sloty (`<cart>`) patří nakonec: blok `FLASH` (oddíl 3.2) rozšiřuje paměť přidělenou jako poslední a tou musí být ROM cartridge.
- Limity jádra: nejvýše 64 bloků (4 sloty x 4 podsloty x 4 stránky), 16 paměťových záznamů, 7 zařízení vázaných na blok (8 paměťových oken zařízení).

### 2.4 `<block>`

Atributy: `start` (první 16kB stránka 0-3, výchozí 0) a `count` (počet stránek, výchozí 4, ořízne se na `4 - start`). Použijte atribut: potomek `<count>` se nepodporuje (createComp skončí chybou).

Potomci, každý nejvýše jednou na blok (kromě `<device>`, který se smí opakovat, např. OPM + YM2148 v jednom bloku). Zapisují se v tomto pořadí: memory, shared_memory, mapper, sram, cart, device, ref.

| Potomek | Atributy a obsah | Účinek |
|---|---|---|
| `<memory>ROM</memory>` | `SHA1` (malá hexadecimální písmena, povinný), `filename` (informativní, vypíše se ve zprávě „not found“), `skip` a `size` (bajty, desítkově nebo hexadecimálně, vyříznou úsek z dumpu), `exactFilename` (cesta, obchází hledání podle SHA1; podporováno, nepoužito), `mirror="1"` (ROM menší než 16 kB se místo doplnění FF opakuje do 16 kB) | blok ROM. V packu je doplněn FF na násobek 16 kB; s `mirror="1"` je malá ROM vidět v celé stránce, jako to dělá openMSX u ROM menší než její okno `<mem>` (Yamaha CX5MII-128: sub ROM 8 kB ve 4000-7FFF). Více `<memory>ROM</memory>` v jednom bloku tvoří jednu ROM, jednu za druhou; každá další ROM se místo doplnění FF opakuje na násobek 16 kB (Frael Bruc 100: BIOS 32 kB, za ním firmware pro mapper `FRAEL`) |
| `<memory>RAM</memory>` | `size` (bajty, výchozí = stránky x 16 kB), `fill` + `fill_mask` nebo `pattern` (obsah po zapnutí, výchozí FF) | blok RAM. 4 MB se kóduje jako 0. `size="8192"` v bloku o jedné stránce: 8 kB v horní polovině stránky, dolní polovina nezapojená (Casio PV-7: E000-FFFF). Obsah po zapnutí: bajt `fill` (výchozí `0xFF`), invertovaný na offsetech, kde je počet jedničkových bitů (offset AND `fill_mask`) lichý; offset se počítá od začátku bloku a přetáčí se po 64 kB. Bit n masky obrací obsah každých 2^n bajtů: `fill="0x00" fill_mask="0x0080"` = 128 x 00, 128 x FF; `fill="0xFF" fill_mask="0x0001"` = FF 00 FF 00; `fill="0x00" fill_mask="0x0101"` = 00 FF, obrácené každých 256 bajtů; `fill="0xF0" fill_mask="0x0040"` = 64 x F0, 64 x 0F. `pattern` je starší zápis s pěti pevnými obsahy: 1 = FF, 2 = 00, 3 = FF/0102, 4 = 00/0101, 5 = 00/0080; s `fill` se ignoruje |
| `<shared_memory>` | text `ROM` = jen pro čtení, cokoli jiného čtení/zápis; `slot`, `subslot`, `block` (zdroj), `offset`, `size` (bajty) | okno do paměti jiného bloku. Zdrojový blok už musí v packu existovat. `offset` a `size` se použijí v celých 16kB jednotkách (zaokrouhleno dolů) |
| `<mapper>NAME</mapper>` | název z `mapper.json`; volitelný `param` 0-3, `firmware_switch="1"` | záznam MAPPER. `firmware_switch`: blok je za přepínačem firmwaru stroje a při vypnuté volbě OSD Firmware switch je prázdný (Sanyo PHC-77, MSX-Write); volba se pak u stroje v OSD ukáže. `param` používá `DRAM` (která 16kB stránka horních 64 kB RAM), `MSXDOS2` (registr banky: 0 6000-6FFF, 1 7FF0, 2 7FFE) `PANASONIC` (1 = SRAM zrcadlená přes banky 80h-87h, FS-A1WX / WSX) a `OFFSET` (1 = paměť jen v horních 8 kB stránky od offsetu 0, dolní polovina nepřipojená: disk ROM Canon V-30F na 2000h / A000h). Blok ROM bez mapperu je v jádře lineární (`MAPPER_OFFSET`). Mappery textových editorů berou ROM svého bloku v tomto pořadí (více `<memory>`, nebo jedna s výřezem `skip` / `size`): `BUNSETSU` 32 kB ROM + 128 kB slovník (stránky 1-2), `TCX200X` 16 kB ROM RS-232C + 64 kB ROM textového editoru (stránky 1-2, s `<sram>`), `SKW01` 48 kB hlavní ROM + 32 kB datová ROM (stránky 0-2, s `<sram>`). Panasonic FS-A1FM má dva mappery nad jednou ROM firmwaru a jednou 8 kB SRAM: `FSA1FM1` (slot 3-1, stránka 1; s ROM a `<sram>`; čte přepínač firmwaru, takže se volba v OSD ukáže) a `FSA1FM2` (slot 3-3, stránky 0-2; ROM přes `<shared_memory>`, SRAM přes `<sram>SHARED</sram>`) |
| `<sram>SIZE</sram>` | bajty, násobek 1024, pod 256 kB; nebo `SHARED` | SRAM s baterií mapperu bloku: Panasonic (FS-A1ST 16384, FS-A1GT 32768, FS-A1WX / WSX 16384), National (FS-4600F 4096), Halnote (HB-F1XDJ / XV 16384), Toshiba TCX-200x (HX-33 / HX-34 2048) Yamaha SKW-01 (YIS-805/256 2048) a Panasonic FS-A1FM (8192). Jedna na počítač: je to SRAM počítače a ukládá se s ním; po nahrání packu má FFh, dokud se nenačte uložený stav. `<sram>SHARED</sram>` (záznam SRAM s velikostí 0) dá bloku SRAM, kterou definoval dřívější blok počítače: oba mappery FS-A1FM pracují s jednou SRAM |
| `<cart>A</cart>` | `A`/`a`/`0` nebo `B`/`b`/`1` | označí blok jako slot cartridge A nebo B (záznam SLOT). Obvykle `<block start="0">` (všechny 4 stránky) |
| `<device>NAME</device>` | `port` + `mask` (přidá záznam IO_DEVICE; maska je FF, když je zadán jen `port`), pojmenované parametry nebo surový `param` | zařízení vázané na tento blok (zařízení mapované do paměti nebo zařízení s mapperem): `MEM_MAPPER`, `WD2793`, `TC8566AF`, `OPM`, `YM2148`, `SCC`, ... |
| `<ref to_block="n">DEVICE</ref>` nebo `MEMORY` | `to_block` 0-3; `DEVICE` také `slot`, `subslot` | `DEVICE`: tento blok také vybírá zařízení bloku `n` (registry FDC viditelné i ve stránce 2). `MEMORY`: zkopíruje paměť, mapper, parametr mapperu a offset bloku `n`. Blok smí mít oba, `MEMORY` i `DEVICE` (Canon V-30F: část diskové ROM a registry FDC ve stránkách 0 a 2). Diskovou ROM nezrcadlete do stránky 2, pokud ji tam stroj opravdu nemá: BIOS najde její hlavičku na 8000h, spustí diskovou ROM dvakrát a Disk BASIC ohlásí čtyři jednotky. Řadiče WD2793 stylu National, Sanyo, Philips, Sony, Toshiba a Victor mají ROM jen ve stránce 1 |

`REF_*` odkazují na blok ve **stejném slotu a podslotu** a odkazovaný blok musí být první. `DEVICE` se `slot` (a `subslot`, výchozí 0) odkazuje na blok jiného slotu: `<ref to_block="1" slot="3" subslot="0">DEVICE</ref>` (Victor HC-90A / HC-95A: registry FDC ze slotu 3 i ve slotu 0-1). `<primary>` toho slotu pak musí v XML stát před odkazujícím; createComp jinak vypíše varování.

Počítač má nejvýše jedno `<sram>` s velikostí (položka 3 lookup_SRAM); další bloky ji mohou použít přes `<sram>SHARED</sram>`. Paměť RTC, 2 kB SRAM zařízení `MATSUSHITA` a 16 bajtů `S1985` žádné `<sram>` nepotřebují, jsou v zařízení. Paměť RTC a SRAM Matsushita se ukládají s počítačem, bajty S1985 ne. Po nahrání packu mají všechny FFh, dokud se nenačte uložený stav.

### 2.5 Pravidla pro FDC

- Jádro má **jednu pozici FDC** (a jeden TC8566AF). Druhý FDC na obsazené pozici vyvolá chybu OSD `FDC already in machine`.
- **Vnitřní FDC má přednost před FDC cartridge.** Má-li počítač FDC a uživatel zvolí FDC cartridge ve slotu A, zavaděč tiše zopakuje načtení bez cartridge A. Není to chyba.
- FDC jako cartridge ve slotu (`VY0010`) je možné **jen ve slotu A** (FW pack ho nastavuje s 1 mechanikou). Ve slotu B, nebo když pozice FDC není v jádře sestavena, je chyba `Device not in this core build`.
- Limity počtu kopií zařízení (`MSX::N_*` v `rtl/package.sv`, počítá se přes počítač i obě cartridge): OPLL 2, OPM 1, SCC 2, PSG 2, DAC 2, LATCH_PORT 3, MEM_MAPPER 2, RESET_STATUS 1, OPL4 1, pozice FDC 1, TC8566AF 1; ostatní 1. Překročení limitu dá `DEVICE MISSING`.

### 2.6 Kódování parametrů zařízení (`deviceParams.json`)

U zařízení se záznamem každý pojmenovaný atribut přispívá bity a výsledky se sčítají operací OR. Parametr je buď `int` (hodnota, volitelně dělená `div`, kontrolovaná proti `min`/`max`, převedená přes `values`, posunutá o `value_offset`), nebo `enum` (index v `enums`). Hodnota mimo rozsah nebo neznámá vypíše varování a použije se `default`.

**Atribut, který chybí, přispívá 0, ne svou hodnotou `default`.**

| Zařízení | Parametr | Kódování | Používá |
|---|---|---|---|
| WD2793 | `fdd_count` 1/2 | bity 3:2 = 01 / 11 | povolení mechaniky |
| | `style` Philips/National/Sony/Canon/Sanyo/Toshiba/Victor | bity 6, 1:0 = 0/1/2/3/4/5/6 | zapojení registrů FDC (openMSX `connectionstyle`) |
| | `single_sided` false/true | bit 4 | |
| | `density` MFM/FM | bit 5 | |
| TC8566AF | `fdd_count` | bity 3:2 | |
| | `ioRegs` ""/7FF2/7FF8 | bity 1:0 = 0/1/2 | model registrů |
| | `single_sided` | bit 4 | |
| MEM_MAPPER | `size` v bajtech, děleno 16384, 1..255 | počet segmentů; chybí = 0 = 256 segmentů (4 MB) | `msx2_ram.sv` |
| V99xx | `VDP_ID` V9938/V9958/UNKNOWN | bity 4:0 = 0/2/1 | `v99.sv` |
| | `VRAM` 128/64/16 (kB) | bity 6:5 = 0/1/2; chybí = 128 | chybějící videopaměť čte FFh a zápis ignoruje; 16 kB se zrcadlí jako v openMSX |
| TMS99xx | `MODE` PAL/NTSC | 0/1 | `tms.sv` |
| PSG | `system` | bit 0 | `psg.sv` |
| | `ignorePortDirections` true/false | bit 1 = 0/1; chybí = true | jako openMSX: true (MSX-Engine) drží port A jako vstup a port B jako výstup bez ohledu na registr 7; false (samostatný AY-3-8910) nechá směr na registru 7. Jen PSG počítače (`system="true"`) |
| | `keyboardlayout` 50on/JIS | bit 2 = 0/1; chybí = 50on | jako openMSX: propojka rozložení kana japonských strojů, BIOS ji čte jako bit 6 registru 14 (JIS = 1). Jen PSG počítače |
| PPI | `OCM` | bit 0 | `ppi.sv` |
| RESET_STATUS | `inverted` | bit 0 | `reset_status.sv` |
| OPL4 | `sampleram` v bajtech, děleno 131072, 0..16 | bity 4:0 | `opl4.sv` |
| YM2148 | `variant` SFG-01/SFG-05 | bit 0 | `ym2148.sv` |
| OPM | `variant` YM2151/YM2164 | bit 0 | `opm.sv` (YM2164: testovací registr 09h, časovač B poloviční rychlostí) |
| DAC | `mapper` | bit 0 | `dac.sv` (strobováno zápisem do mapperu, KUC) |
| KANJI | `hangul` | bit 0 | `kanji.sv` |
| | `level_2_via` read/write/interlocked_write_read/only_level_1 | bity 3:2 = 0/1/2/3 | |
| MATSUSHITA | `turbo`, `sram` | bit 0, bit 1 | `matsushita.sv` |

Zařízení bez záznamu berou surový atribut `param` (8 bitů, výchozí 0).

### 2.7 Komentovaný minimální příklad

Odvozeno z `Computer/Philips/Philips_NMS_8245.xml`.

```xml
<?xml version="1.0" ?>
<msxConfig>
  <cpu>Z80</cpu>                         <!-- Z80 | R800 -->
  <wait_count>1</wait_count>             <!-- M1 wait states -->
  <cpu_frequency>0</cpu_frequency>       <!-- 0=3.58 1=5.37 2=10.7 3=7.16 MHz -->
  <!-- I/O devices of the machine: decoded when (port & mask) == port -->
  <device mask="0xFC" port="0x98" VDP_ID="V9938">V99xx</device>   <!-- méně videopaměti: VRAM="64" nebo VRAM="16"; MSX1: <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device> -->
  <device mask="0xF8" port="0xA0" system="true">PSG</device>
  <device mask="0xF8" port="0xA8">PPI</device>
  <device mask="0xFE" port="0xB4">RTC</device>
  <kbd_layout>BASE64 OF key_map_eu.bin (684 chars)</kbd_layout>
  <kbd_chars>BASE64 OF THE CHARACTER TABLE</kbd_chars>
  <primary slot="0">                     <!-- not expanded: one secondary slot 0 -->
    <secondary slot="0">
      <block start="0" count="2">        <!-- pages 0-1 = 0000h-7FFFh -->
        <memory SHA1="6103b39f1e38d1aa2d84b1c3219c44f1abb5436e" filename="nms8245_basic-bios2.rom">ROM</memory>
      </block>
    </secondary>
  </primary>
  <primary slot="3">                     <!-- secondaries > 0 => expander on -->
    <secondary slot="0">
      <block start="0" count="1">
        <memory SHA1="e7905d16d2ccd57a013c122dc432106cd59ef52c" filename="nms8245_msx2sub.rom">ROM</memory>
      </block>
    </secondary>
    <secondary slot="2">
      <block start="0">                  <!-- count defaults to 4 -->
        <memory size="131072" pattern="4">RAM</memory>
        <mapper>MSX2_RAM</mapper>
        <device mask="0xFC" port="0xFC" size="131072">MEM_MAPPER</device>
      </block>
    </secondary>
    <secondary slot="3">
      <block start="1" count="1">        <!-- disk ROM at 4000h + memory-mapped FDC -->
        <memory SHA1="c3f3ca454d66a0bc791f1d4b60e6857b44eb8755" filename="nms8245_disk.rom">ROM</memory>
        <device style="Philips" fdd_count="1">WD2793</device>
      </block>
      <block start="2" count="1">        <!-- FDC registers also in page 2 -->
        <ref to_block="1">DEVICE</ref>
      </block>
    </secondary>
  </primary>
  <!-- external slots last -->
  <primary slot="1"><secondary slot="0"><block start="0"><cart>A</cart></block></secondary></primary>
  <primary slot="2"><secondary slot="0"><block start="0"><cart>B</cart></block></secondary></primary>
</msxConfig>
```

Referenční soubory pro zvláštní funkce:

| Funkce | Soubor |
|---|---|
| přímý `<block>` pod `<primary>` + `expander="1"` | `Computer/Philips/Philips_VG_8020-19.xml` |
| `OFFSET` `param="1"` s výřezem ROM, ref `MEMORY` + `DEVICE` v jednom bloku | `Computer/Canon/Canon_V-30F.xml` |
| výřezy ROM (`skip`/`size`), `param` mapperu `DRAM`, `PANASONIC`, `TURBO_R_FDC`, TC8566AF, KANJI přes `ROM_SHA1`, zařízení turbo R | `Computer/Panasonic/Panasonic_FS-A1ST.xml` |
| `shared_memory`, zařízení se `shared_*`, `expander_init`, zařízení OCM, mapper 4 MB | `Computer/OCM/1chipMSX.xml` |
| dvě zařízení v jednom bloku (OPM + YM2148) | `Computer/Yamaha/Yamaha_CX5MII_128.xml` |
| `ref MEMORY`, mapper `NATIONAL` | `Computer/National/National_FS-4600F.xml` |

## 3. XML rozšíření (`Extension/CART_FW_EN.xml`, `CART_FW_JP.xml`)

Kořen `<fwConfig>`, potomci `<fw name="X">`. `X` musí být klíčem v `cart_device.json`, jinak se přeskočí (`FW name: X SKIP. Not in cart_device.json`). Oba soubory se liší jen SHA1 ROM FM-PAC, takže **každá změna se dělá v obou souborech**.

### 3.1 Potomci `<fw>`

| Potomek | Význam |
|---|---|
| `<block [start] [count] [offset] [fix_offset]>` | konfigurace podslotu 0. `start` výchozí 0, `count` výchozí 4. `offset` 0-3 dá jako parametr mapperu `0x80\|offset` (pro mapper `OFFSET`: `0x0000`, `0x4000`, `0x8000`, `Synthesizer`). `fix_offset` 0-3 dá `0xC0\|n` (pro `MIRROR`) |
| `<secondary slot="n"><block>...</block></secondary>` | podslot n cartridge (MegaFlashROM SCC+ SD používá 0-3) |
| `<expander>` | záznam expanderu pro slot cartridge; text `expander_wo` nastaví příznak jen pro zápis |
| `<io_device>` | přijímá se a ignoruje |

**V XML rozšíření se atributy `<block>` (`start`, `count`, `offset`, `fix_offset`) a `slot` u `<secondary>` čtou funkcí `int()`: jen desítkově.** Hodnoty elementů, `skip`/`size` u `<SHA1>` a `port`/`mask` zařízení berou i hex `0x`.

### 3.2 Potomci `<block>`

| Potomek | Význam |
|---|---|
| `<SHA1 [skip] [size]>sha1</SHA1>` | ROM bloku ze složky ROM |
| `<filename>` | informativní |
| `<mapper>` | název z `mapper.json` |
| `<device [port] [mask] [param] [named params] [memory="block"]>NAME</device>` | zařízení; může se opakovat, všechna zařízení bloku sdílejí jeho referenci zařízení (KUC: SCC + DAC, Yamanooto: SCC + PSG). Pojmenované parametry se kódují přes `deviceParams.json`. `memory="block"` znamená, že zařízení používá paměť bloku (vlnová ROM/RAM OPL4). Chybějící paměť bloku dá v jádře `NOT FW CONF` |
| `<ram>bytes</ram>` | RAM, vzor FF |
| `<sram>bytes</sram>` | SRAM s baterií, ukládá se v jednotkách 1 kB (sloty A a B mají oddělené oblasti SRAM) |
| `<flash>bytes</flash>` | paměť je flash čip této velikosti: načtená ROM, zbytek FF (ASCII16-X, KUC, Yamanooto: 8 MB) |
| `<extend>bytes</extend>` | stejný záznam, s významem „RAM za ROM“ (MoonSound: 2 MB ROM + 2 MB sample RAM = 4 MB) |
| `<device_param>` | načte se, ale nepoužije |

Neznámé značky se zalogují a přeskočí. Záznamy se pro blok generují v pořadí: ROM, FLASH, RAM, MAPPER, DEVICE (+ IO_DEVICE při `port`), SRAM. Velikost `<flash>`/`<extend>` musí být pod 0x2000 x 16 kB. `FLASH` rozšiřuje jen paměť alokovanou jako poslední (ROM cartridge).

### 3.3 Jak se cartridge z nabídky mapují na FW ID

Hodnota položky OSD se převede na `cart_typ_t` v `rtl/msx_config.sv` a zavaděč načte FW konfiguraci, jejíž číslo je tato hodnota výčtu. **U cartridgí z nabídky se FW ID rovná hodnotě `cart_typ_t`** (`rtl/package.sv`).

| Nabídka slotu A | Nabídka slotu B | `cart_typ_t` = FW ID | Název v `cart_device.json` |
|---|---|---|---|
| ROM | ROM | 11 `CART_TYP_ROM` | žádný (přes DB, ID 20-60) |
| FDC | není k dispozici | 5 | `VY0010` |
| SCC | SCC | 0 | `SCC` |
| SCC+ | SCC+ | 1 | `SCC+` |
| FM-PAC | FM-PAC | 2 | `FM_PAC` |
| MegaSCC+ 1MB | není k dispozici | 6 | `MEGASCC1` |
| MegaFlashROM SCC+ SD | není k dispozici | 3 | `MEGA_FLASH_ROM` |
| GameMaster2 | není k dispozici | 4 | `GM2` |
| není k dispozici | MegaSCC+ 2MB | 7 | `MEGASCC2` |
| není k dispozici | MegaRAM ASCII-8K 1MB | 8 | `MEGAASCII8` |
| není k dispozici | MegaRAM ASCII-16K 2MB | 9 | `MEGAASCII16` |
| Empty | Empty | 12 | žádný (prázdná konfigurace) |
| MoonSound | MoonSound | 13 | `MOONSOUND` |
| MSX-MIDI | MSX-MIDI | 14 | `MSX_MIDI` |
| není v nabídce | není v nabídce | 10 `CART_TYP_UNUSED10` | volné (1chipMSX používá mapper MEGARAM přímo ve svém XML) |

- `CART_TYP_ROM` (11) je zvláštní: zavaděč spočítá CRC32 načtené ROM a zeptá se DB. Záznam DB dá FW ID (20-60). ROM o velikosti nejvýše 64 kB, která v DB není, běží jako prostá ROM s FW ID 20/21/22 zvoleným podle hlavičky `AB`.
- `CART_TYP_EMPTY` (12) nemá záznam `<fw>`; jeho položka v tabulce míří na prázdnou konfiguraci. Proto i prázdný slot potřebuje FW pack.
- **Volná FW ID**: 10 a 15 pro nové cartridge z nabídky (`cart_typ_t` i pole stavu mají 4 bity). Pro mappery z DB: 38-48 kromě 40-42 a 61 výše.
- Text nabídky: `CONF_STR_SLOT_A` / `CONF_STR_SLOT_B` v `rtl/msx_config.sv`.

## 4. Postupy

### 4.1 Nový model počítače (bez nového hardwaru)

1. Zkopírujte nejbližší XML v `Computer/<Vendor>/`. Referencí, kterou stávající soubory sledují, je openMSX `share/machines/<name>.xml`.
2. Vyplňte zařízení, strom slotů a SHA1 ROM (`sha1sum` dumpů). Tabulky klávesnice `<kbd_layout>` a `<kbd_chars>` doplní CreateKeyMap: vyčtěte tabulku kláves z BIOSu nového počítače a spusťte `kbd_tables.py --xml` ([../CreateKeyMap/README.cs.md](../CreateKeyMap/README.cs.md#po-přidání-stroje)).
3. Dodržte limity jádra z 2.3 a 2.5.
4. Sestavte jen tento počítač a sledujte konzoli:
   ```
   python createComp.py --xml-dir Computer/<Vendor> --output-dir <dir> --debug
   ```
   Nesmí se objevit žádný řádek `ROM SHA1 not found`. `--debug` vypíše každý záznam (`DEVIC:`, `BLOCK:` se slotem/podslotem/stránkou).
5. Otestujte (oddíl 8).

### 4.2 Nová cartridge v nabídce

1. `cart_device.json`: přidejte název s ID 10 nebo 15 (musí se rovnat nové hodnotě `cart_typ_t`).
2. Přidejte `<fw name="...">` do **obou** souborů `CART_FW_EN.xml` a `CART_FW_JP.xml`.
3. RTL: přidejte hodnotu do `cart_typ_t` (`rtl/package.sv`) na tu pozici. V `rtl/msx_config.sv` přidejte text nabídky do `CONF_STR_SLOT_A` / `_B` a řádky `case`. Pole stavu mají 4 bity: nejvýše 16 položek.
4. Znovu sestavte FW pack (`python createDev.py`) a zkopírujte ho na SD kartu.
5. Pokud cartridge potřebuje nový mapper, zařízení nebo typ bloku, viz 4.4.

### 4.3 Nový mapper ROM vybíraný podle DB

1. Dejte FW konfiguraci volné ID (38-48 kromě 40-42, 61+) v `cart_device.json` a přidejte `<fw>` do obou XML rozšíření.
2. V `../CreateCRC/romtypes.json` přidejte do `types` jeden řádek `"TypROM": "název fw"`. `TypROM` je název z tabulky „Not supported“ v `../CreateCRC/report.md`; FW ID se vezme z `cart_device.json`.
3. Znovu sestavte FW pack a `vampier.db` (viz [../CreateCRC/README.cs.md](../CreateCRC/README.cs.md)).
4. Pokud je samotný mapper nový hardware, viz 4.4.

`createDB.py` zapisuje jen typy, jejichž konfigurace FW existuje, takže ROM nikdy nedostane prázdnou konfiguraci. Jeho report vypíše nepodporované typy s počty, z nichž je vidět, který mapper stojí za to přidat.

### 4.4 Nové zařízení, mapper nebo typ bloku (místa v RTL)

- **Zařízení**: přidejte název do `device.json` a do `device_t` (`rtl/package.sv`, na stejnou pozici, 5 bitů, nejvýše 31); volitelně záznam v `deviceParams.json`; modul v `rtl/msx/devices/` (uvedený v jeho `files.qip`); instanci v `rtl/msx/devices.sv` s `io_device[DEV_X]` (příkladem je OPL4). U zařízení, které může existovat ve více kopiích, přidejte `N_X` a větev `dev_slots()` v `rtl/package.sv`. Zvuková zařízení je nutné přidat i do zvukového mixu.
- **Mapper**: přidejte do `mapper.json` a do `mapper_typ_t` (vložit před `MAPPER_UNUSED` a držet číslování shodné s JSON); modul v `rtl/msx/msx_slots/mappers/` a jeho `files.qip`; instanci v `rtl/msx/msx_slots/mappers.sv` vybíranou podle `block_info.typ == MAPPER_X` (viz `ascii16x.sv`).
- **Typ bloku nebo záznamu**: přidejte do `block.json` / `conf.json` a do `block_t` / `conf_t` a ošetřete ho v `memory_upload.sv` (`STATE_PROCESS_BLOCK` / `STATE_LOAD_CONF`). Jinak jádro ohlásí `NOT SUPPORTED BLOCK` / `NOT SUPPORTED CONF`.
- Kód musí projít Quartusem 17 (pozor na 32bitové literály v typovaných výrazech, přiřazení zabaleného pole do nezabaleného a size casty).

## 5. Binární formát packů (stručně)

### 5.1 Pack počítače (`MSx`)

- Hlavička, 8 bajtů: `'M' 'S' 'x' conf engine format 0 0`, kde `conf = cpu<<6 | (wait_count & 7)<<3 | (cpu_frequency & 7)`, `engine` bit 0 = CMOS Z80, bit 1 = čekací stav na portech VDP (z `<engine>`) a `format` je úroveň formátu packu (0, viz 5.3).
- Záznamy mají 8 bajtů, první bajt je typ záznamu. Pořadí: záznamy ID, zařízení nejvyšší úrovně bez `shared_slot`, všechny sloty `<primary>` v pořadí v XML, zařízení nejvyšší úrovně se `shared_slot`, tabulky klávesnice (znaková, potom poziční). Záznam END neexistuje: pack končí koncem souboru.
- ID: `05 offset c0 c1 c2 c3 c4 c5`, 6 znaků ID stroje od `offset`, doplněno nulami. Jádro starší než tento záznam se zastaví s NOT SUPPORTED CONF.
- Záznam BLOCK: `00 addr type p0 p1 p2 p3 p4`, kde `addr = slot<<6 | subslot<<4 | start_page<<2 | (count-1)`.
- Záznam DEVICE (nejvyšší úroveň): `01 dev_id port mask param size16k shared_ref shared_off`. Pokud je `size16k` > 0 a není `shared_ref`, následují data ROM. `shared_ref = 0x80 | slot<<4 | subslot<<2 | block`.
- KEYBOARD_LAYOUT: `02 kind part parts 00 00 00 00` následovaný 512 bajty tabulky klávesnice.
  - kind 0: poziční tabulka (`<kbd_layout>`); `part` a `parts` jsou 0.
  - kind 1: znaková tabulka počítače (`<kbd_chars>`, 16bitová slova, nižší bajt první) rozdělená do `parts` záznamů (1 až 4) po 512 bajtech; `part` se počítá od 0, poslední je doplněný nulami.
  - Jádro bez znakového režimu bajty 1 až 7 ignoruje a každý záznam načte jako poziční tabulku. Poziční tabulka je proto posledním záznamem klávesnice v packu a stejný pack funguje na obou jádrech. Jádro se znakovým režimem druh, který nezná, přeskočí.

| Typ bloku | Název | Parametry (createComp) |
|---|---|---|
| 0 | RAM | p0 = velikost/16 kB (0 = 256 = 4 MB), p1 = vzor výplně 1-5, p2 bit 0 = 8 kB v horní polovině stránky (p0 = 1); p2 bit 1 = obecná výplň: p1 = bajt, p3, p4 = maska adresy, dolní a horní bajt |
| 1 | ROM | p0, p1 = ceil(velikost/16 kB), dolní a horní bajt; následují data |
| 2 | SRAM | p0 = velikost/1 kB. FW pack: SRAM cartridge (lookup_SRAM 1 / 2), pack počítače: SRAM počítače (3) |
| 3 | DEVICE | p0 = id zařízení, p1 = param; FW pack: p2 bit 0 = zařízení používá paměť bloku (`memory="block"`) |
| 4 | MAPPER | p0 = id mapperu, p1 = (param&3)<<2, bit 5 přepínač firmwaru |
| 5 | SLOT (cartridge) | p0 = 0 (A) / 1 (B) |
| 6 | REF_MEM | p0 = to_block |
| 7 | REF_DEV | p0 = to_block, p1 = 0x80 \| slot<<2 \| subslot pro blok jiného slotu (0 = stejný slot) |
| 8 | IO_DEVICE | p0 = port, p1 = mask, p2 = param |
| 9 | EXPANDER | addr = pouze slot<<6; p0 = wo<<1 \| enable, p1 = počáteční hodnota FFFFh |
| 10 | SHARED_MEM | p0 = slot<<4\|subslot<<2\|block, p1 = offset/16 kB, p2 = velikost/16 kB, p3 = ro |
| 11 | FLASH | jen FW pack; rozšíří poslední paměť na N x 16 kB |

### 5.2 FW pack (`MsX`)

- 16bajtová hlavička: `'M' 's' 'X' 00`, uint32 LE s offsetem tabulky ROM v souboru, uint32 LE s offsetem tabulky jmen (0 = žádná), 4 nulové bajty. Jádro čte jen bajty 0–7.
- Na 0x10: 256 x uint32 LE offset konfigurace N v souboru (N = FW ID). Nepoužitá ID míří na prázdnou konfiguraci (jediný záznam END).
- Konfigurace je seznam 6bajtových záznamů `type addr block_type p1 p2 p3` zakončený `07 00 00 00 00 00`. Bity slotu v `addr` jsou 0, slot cartridge doplní jádro operací OR.
- Tabulka ROM je uint32 LE offset pro každou odlišnou ROM (jeden záznam na blok ROM), následují obrazy ROM doplněné FF na 16 kB.
- Za obrazy ROM následuje tabulka jmen. Je pro Main_MiSTer (`docs/MSX/Configuration.txt`, oddíl 9), ne pro jádro: `'N' 'A' 'M' '1'`, pak tři seznamy, mappery (`mapper.json`), zařízení (`device.json`) a FW konfigurace (`cart_device.json`, 256 položek). Každý seznam je uint16 LE počet a tolik ASCII jmen zakončených NUL, indexovaných číslem; nepoužité číslo má prázdné jméno.

### 5.3 Kompatibilita definic, nástrojů, packů a jader

Jednotlivé části se k uživateli dostávají v různou dobu: jádro aktualizací MiSTeru, nástroje a definice přes update_msx_packs (vždy z konce větve `main`, tedy i mezi dvěma vydáními jádra), packy tehdy, když si je uživatel znovu sestaví. Změna proto musí fungovat se starším i novějším sousedem a odmítá se jen to, co fungovat nemůže.

| Kombinace | Pravidlo |
|---|---|
| nové definice, starší `createComp.py` | Prvky nejvyšší úrovně a atributy, které nezná, ignoruje; zařízení, které nezná, s hláškou vynechá; pack sestaví. Nová nepovinná data patří do nového prvku nebo atributu, význam stávajícího se nemění. |
| starší definice, nový `createComp.py` | Každý novější prvek je nepovinný. |
| nový pack, starší jádro | Nová data patří tam, kam se starší jádro nedívá: bajty 5 až 7 hlavičky, bajty 1 až 7 záznamu KEYBOARD_LAYOUT, nebo záznam KEYBOARD_LAYOUT nového druhu umístěný před poziční tabulkou. Nový typ záznamu nebo bloku starší jádro zastaví s NOT SUPPORTED CONF / NOT SUPPORTED BLOCK; použijte ho jen tehdy, když bez něj počítač fungovat nemůže. |
| starší pack, nové jádro | Vše novější je nepovinné: pack bez znakové tabulky dá poziční klávesnici. |

**Úroveň formátu** (bajt 5 hlavičky, `PACK_FORMAT` v `createComp.py`, `MSX::PACK_FORMAT` v `rtl/package.sv`): nejnižší úroveň, kterou jádro musí znát, aby pack načetlo. Pack vyšší úrovně jádro odmítne s NOT SUPPORTED CONF, čímž uživatele přiměje jádro aktualizovat. Obě konstanty zvyšujte zároveň a jen při změně, kterou starší jádro načíst nesmí; co starší jádro ignoruje, úroveň nemění. Jádra do Release 20261205 se na tento bajt nedívají; zastaví se jen na neznámém typu záznamu nebo bloku.

Kontroly: `rtl/tb/run_kbd_upload.sh` s `OLD=<git rev>` nahraje packy do nahrávače a klávesnice staršího jádra (bez chyby, poziční tabulka na místě). Starší nástroj nad současnými definicemi: vezměte `tools/CreateMSXpack` starší revize (`git archive <rev> tools/CreateMSXpack`), spusťte jeho `createComp.py --xml-dir <současné Computer>` a packy porovnejte s packy současného nástroje.

## 6. Úskalí

1. **Chybějící pojmenovaný parametr se kóduje jako 0**, ne jako jeho `default` (např. WD2793 bez `fdd_count` nedá žádné bity povolení mechaniky).
2. **MEM_MAPPER `size` 4 MB: atribut vynechte.** `size="4194304"` dá 256 segmentů, což je nad maximem 255, takže se vypíše varování a použije se výchozí hodnota (1 segment, 16 kB). Chybějící znamená 256 segmentů.
3. **V XML rozšíření dostane zařízení s `port` surový `param`**, ne zakódované pojmenované parametry (záznam IO_DEVICE se zapíše se surovým atributem a v jádře přepíše param zařízení DEVICE). Spoléhá na to MegaFlashROM SCC+ SD: MEM_MAPPER `param="32"` = 32 x 16 kB = 512 kB. createComp naproti tomu zapisuje do IO_DEVICE zakódovanou hodnotu.
4. Hexadecimální čísla fungují v XML počítače, ale **ne v atributech `<block>` a v `slot` u `<secondary>` v XML rozšíření**.
5. Nemíchejte `<block>` a `<secondary>` v jednom `<primary>`.
6. SHA1 v XML musí být malými hexadecimálními písmeny.
7. createComp sestaví pack v paměti a zapíše ho, jen když nechybí žádná ROM a nenastala výjimka; jinak existující `.msx` toho počítače smaže. Chybějící ROM (`SHA1` / `exactFilename` bloku, `ROM_SHA1` zařízení) se sbírají za celý počítač, takže report vypíše všechny. Ostatní chyby jsou v reportu jen varování. Test: `py -m unittest discover tests`.
8. Počítač má jedno `<sram>` s velikostí (položka 3 lookup_SRAM); druhé by přepsalo první. Blok, který pracuje se stejnou SRAM, použije `<sram>SHARED</sram>` a musí být až za ním.
9. `expander_wo` se uloží, ale RTL ho ignoruje.
10. Nástroje spouštějte zevnitř `tools/CreateMSXpack` (tabulky JSON podle relativního názvu). Složka s ROM může být jinde: `--rom-dir` v obou nástrojích.
11. Obě XML rozšíření se musí upravovat společně.
12. **`<ref>` platí jen pro první stránku svého bloku.** Blok s `count` větším než 1 dostane referenci jen v první stránce; pro každou stránku napište jeden blok s `count="1"`.

## 7. Zprávy v konzoli

Úplná tabulka zpráv a chyb OSD s významem je v [README](README.cs.md#řešení-potíží). Doplňky důležité pro vývojáře:

| Zpráva | Kde | Význam |
|---|---|---|
| `Missing SHA1 for ROM in slot s/ss` | createComp | `<memory>ROM</memory>` bez `SHA1` i bez `exactFilename` |
| `Processing unknown element: <tag>` | createComp | neznámý potomek `<primary>` |
| `Error: missing attribut ... in shared_memory` | createComp | zbytek bloků toho podslotu se přeskočí; pack se přesto zapíše |
| `Device 'X' parameter 'p' value v ... setting to default` | tools.py | chybný pojmenovaný parametr, použit default |
| `Unknown mapper type`, `Unknown device type`, `Tag name: X SKIP` | createDev | název není v tabulkách JSON, nebo neznámá značka |

## 8. Testování

1. Sestavte a přečtěte konzoli (oddíl 4.1). Žádné `ROM SHA1 not found`.
2. Na MiSTeru: Load FW PACK, Load ROM PACK. Sledujte chyby OSD (README, „Chyby OSD v jádře“).
3. Simulace (Verilator běží ve WSL; cesty tam jsou `/mnt/c/...`):
   - Zavedení počítače: `wsl.exe -- bash rtl/tb/run_machine_boot.sh <machine.msx> <image.dsk|none> [expected text]`. Plusargs, předávané v `SIMARGS`: `+run_ms=`, `+fw=<FW pack>`, `+db=`, `+rom=<cart ROM>`, `+slota=`, `+slotb=`, `+key=`, `+vram_dump=`. Pomocník pro obraz disku: `rtl/tb/make_dsk_image.py`.
   - Regrese zavaděče: `rtl/tb/run_mu_equiv.sh <packs dir> <CART_FW.msx> <ROM set dir>`, `run_memory_upload.sh` (OCM), `run_cart_rom.sh <VG_8020 pack> <CART_FW_EN.msx>`, `run_mu_restart.sh`, `run_ocm_boot.sh`.
   - `run_mu_equiv.sh` porovnává zavaděč s referenční revizí; spusťte ho po každé změně `memory_upload.sv` nebo formátu packu.
4. Syntéza v Quartusu se spouští zvlášť; její výsledek nebyl součástí těchto nástrojů.

## 9. Zpráva o konfiguraci (vývojářské sestavení)

Vývojářské sestavení umí ukázat, co zavaděč sestavil: po každém načtení to jádro ohlásí a Main_MiSTer zapíše `docs/MSX/Configuration.txt`, který se otevře v systémovém menu položkou **Help**. Soubor obsahuje:

- načtené packy, databázi mapperů a stav (OK nebo chyba OSD),
- každý slot cartridge: použitou konfiguraci (např. `KONAMI_SCC`), zda pochází z databáze mapperů, z OSD, nebo jde o prostou ROM, soubor ROM a jeho CRC32,
- mapu paměti po slotech, subslotech a stránkách (RAM, ROM, SRAM, mappery, zařízení) a I/O porty zařízení.

Co je potřeba:

- **Jádro:** zapnout `VERILOG_MACRO "MSX_CFG_REPORT=1"` v `MSX.qsf`. Release sestavení ho nemá, logika zprávy pak ve FPGA není.
- **Main_MiSTer** se `support/msx/msx_cfg.cpp`. Main bez něj zprávu ignoruje; jádro bez makra Main nic k zobrazení nedá.
- Jména mapperů a zařízení jsou z tabulky jmen ve FW packu (oddíl 5.2); bez ní se zobrazí čísla.
- Help otevírá textové soubory jen s `fb_terminal=1` v `MiSTer.ini` (výchozí stav).
- Soubor se zapisuje jen při změně textu.

Zpráva: 20 bajtů v DDR3 na `MSX::DDR3_INFO` (0x34000000, vyhrazeno 4 kB), zapisuje ji `rtl/cfg_report.sv` po každém běhu zavaděče: `'MSXR'`, platnost (nejdřív se zapíše 0, nakonec 1), verze 1, generace, `error_t`, pro každý slot cartridge zdroj (`cart_src_t`) a FW ID, pak CRC32 ROM A a ROM B (LE). Testy: `rtl/tb/run_cfg_report.sh <VG_8020 pack> <CART_FW_EN.msx>` a `rtl/tb/run_msxdos2_boot.sh` (`run_machine_boot.sh` s `VDEFS="+define+MSX_CFG_REPORT"`).
