# FDDTEST pro MSX

[English](README.md) | **Česky**

Testovací ROM pro disketovou mechaniku (FDD) a řadič (FDC) jádra. Pracuje s testovací disketou
vyrobenou skriptem `make_images.py`. Disketa nese popis (médium, geometrie, pracovní stopy) a
v každém sektoru vzor, podle kterého ROM pozná, že čte správný sektor se správným obsahem.
Výsledky ukáže na obrazovce a zapíše do protokolu na disketu; na PC je přečte `check_image.py`.

Testy mají dvě úrovně:
- **Úroveň 1 (disk ROM):** čtení, zápis a ochrana proti zápisu přes BIOS `PHYDIO`. Tak
  s disketou pracuje software. Funguje na každém stroji s disketou.
- **Úroveň 2 (řadič):** registry řadiče přímo: seek, index nebo otáčka, čtení ID, čtení a
  zápis sektorů, čtení stopy, formátování, chybové stavy a časy.
  - WD2793 se zapojením Philips/Sony, National, Canon, Sanyo, Toshiba nebo Victor (openMSX
    `connectionstyle`): testy W01–W23.
  - TC8566AF (Panasonic FS-A1F/FX/WX/WSX, turbo R) na 7FF8h, u turbo R na 7FF2h: testy
    T01–T25.

## Překlad

```
sh tools/fddtest/build.sh
```

| Soubor | Obsah |
|---|---|
| `fddtest.rom` | 16 kB cartridge na 4000h, menu na klávesách 1–4 |
| `fddtest_auto.rom` | Projde úroveň 1, úroveň 2 a zapíše protokol bez kláves (openMSX) |
| `fddtest_sim.rom` | Totéž se zkrácenými smyčkami (3 otáčky indexu, méně sektorů) pro simulaci jádra |
| `fddtest_720k.dsk`, `_640k`, `_360k`, `_320k` | Testovací diskety (DSK) |
| `make_images.py` | Výroba testovacích disket |
| `check_image.py` | Kontrola diskety a výpis protokolu na PC |

Assembler je `pasmo.exe` 0.6.0 z `tools/vdptest`, obrazy vyrábí Python 3 bez dalších balíčků.

## Spuštění

**FPGA:**
1. Nahraj FW pack a balíček stroje s disketovou mechanikou.
2. V OSD vlož testovací disketu jako **Mount Drive 1**. Obraz musí být zapisovatelný, jinak
   úroveň 1 a 2 testují jen ochranu proti zápisu.
3. `fddtest.rom` nahraj jako ROM do **slotu A** (OSD Slot1 = ROM). Stroj bez vlastního řadiče
   má FDC cartridge ve slotu A; ROM pak patří do **slotu B** (Slot2 = ROM).
4. Po resetu ROM počká, až se nainstaluje disk ROM (hook `H.STKE`), a ukáže menu.

Na Panasonic FS-A1F drž při resetu Delete, pokud se místo ROM spustí A1 Cockpit. Na Sanyo PHC-77 musí
být v OSD **Firmware switch** vypnutý, jinak si hook `H.STKE` vezme vestavěný MSX-Write.

Jednostranné mechaniky (Philips VG-8230/8235/8240, Sony HB-701FD, Sanyo MPC-25FS, Spectravideo
SVI-738, Philips VY-0010) potřebují disketu 360K nebo 320K. Oboustranná disketa v nich na
straně 1 hlásí chyby, jako na skutečném stroji.

**Menu:**

| Klávesa | Co udělá |
|---|---|
| 1 | Úroveň 1 |
| 2 | Úroveň 2 |
| 3 | Obě úrovně a zápis protokolu |
| 4 | Kontrola po znovuvložení: obsah, který poslední běh (3) zapsal do pracovních stop |

**Kontrola, že zápis došel až do souboru na SD kartě:** spusť 3, v OSD vysuň a znovu vlož
stejný obraz (nebo vypni a zapni jádro), pak 4. Kontrola čte přes disk ROM to, co mechanika
načte znovu ze souboru, ne z bufferu stopy.

**openMSX:**

```
openmsx -machine Philips_NMS_8245 -cart fddtest.rom -diska kopie_fddtest_720k.dsk
```

**Simulace celého stroje** (`rtl/tb/machine_boot_tb`, obrazovka jde do logu, `+dsk_out` uloží
obraz se zápisy):

```
wsl.exe -- env SIMARGS="+run_ms=120000 +fw=<CART_FW_EN.msx> +rom=tools/fddtest/fddtest_sim.rom +dsk_out=out.dsk" \
   bash rtl/tb/run_machine_boot.sh <Philips_NMS_8245.msx> <kopie fddtest_720k.dsk> "FDDTEST DONE"
```

Po běhu: `python tools/fddtest/check_image.py out.dsk`.

## Testovací disketa

Obraz je obyčejný DSK (80 stop, geometrie podle velikosti). `make_images.py` vyrobí čtyři
velikosti, které jádro podporuje.

**Boot sektor (LBA 0):** platné BPB (MSX-DOS 1), na offsetu 1Eh `RET` (disketa se nebootuje),
od 100h popis:

| Offset | Obsah |
|---|---|
| 100h | `FDDTEST1` |
| 108h | verze (1) |
| 109h | médium: `D` DSK, `H` HFE, `K` DMK |
| 10Ah | počet stop (80) |
| 10Bh | počet stran |
| 10Ch | sektorů na stopu |
| 10Dh | media byte (F8h–FBh) |
| 10Eh | LBA sektoru protokolu (2 B) |
| 110h | první pracovní stopa (76), počet pracovních stop (4) |
| 112h | počet zvláštních stop, od 120h po 4 B: stopa, strana, druh, parametr (pro HFE a DMK, u DSK 0) |
| 160h | popis v ASCII |

ROM podle média volí očekávání: obraz DSK si drží geometrii (512 B, sektory 1..spt) a
neuchová značku smazaných dat ani nestandardní formát stopy, HFE a DMK ano.

**Ostatní sektory:** 8 B hlavička `53h, stopa, strana, sektor, LBA (2 B), generace, A5h`,
pak bajty `(seed + i) mod 256` pro i = 8..511, druhá polovina sektoru invertovaná;
`seed = LBA_lo × 3 + LBA_hi × 11h + generace × 47h`. Původní obsah má generaci 0.

**Pracovní stopy 76–79** (zapisuje se jen sem):

| Stopa | Kdo zapisuje | Stav po běhu 3 |
|---|---|---|
| 76, strana 0, sektor 1 | protokol | protokol |
| 76 | L04 | strana 0: sektor 2 generace 2, sektory 3.. generace 1; strana 1: generace 1 |
| 77 | W14–W16, T17–T19 | strana 0: 1–2 gen. 1, 3 gen. 3, 4–5 gen. 4, 6.. gen. 1; strana 1: gen. 1 |
| 78 | W18, W19, T21, T22 | strana 0: generace 0 (po formátování zapsáno zpět) |
| 79 | W20, T23 | strana 0: každý sektor vyplněný bajtem 50h + číslo sektoru |

**Protokol** (stopa 76, strana 0, sektor 1): `FDDTESTR`, verze, médium, verze MSX, typ
řadiče, příznaky zápisu (bit 0 úroveň 1, bit 1 úroveň 2, bit 2 W14 nebo T17 zapsal i stranu 1), počet testů, počet chyb, ochrana
proti zápisu, pak 6 B na test: číslo, výsledek (0 OK, 1 FAIL, 2 přeskočeno, 3 INFO),
hodnota 1, hodnota 2.

## Testy

Řádek výsledku: číslo, jméno, `OK` / `FAIL` / `--` (přeskočeno) / `INFO`, podrobnosti
(`st` = stavový registr WD2793 hexadecimálně, `err` = počet chyb). Časy měří smyčka
kalibrovaná na snímky VDP, takže nezáleží na rychlosti CPU.

**Úroveň 1 (disk ROM, `PHYDIO`):**

| Test | Co ověří |
|---|---|
| L01 WPCHK | Ochrana proti zápisu: sektor protokolu zapsaný zpět beze změny. Chyba 0 = chráněno. |
| L02 READALL | Všechny sektory mimo pracovní stopy, jedna strana stopy na volání; čas. |
| L03 RANDOM | 24 náhodných sektorů po jednom (pohyb hlavy). |
| L04 WRITE | Zápis přes konec strany jedním voláním, pak jeden sektor; čtení zpět; soused beze změny. Na chráněné disketě: chyba 0 a sektor beze změny. |
| L08 CHECK | (klávesa 4) Stav pracovních stop podle protokolu. |

**Úroveň 2 (WD2793):**

| Test | Co ověří | Očekávání |
|---|---|---|
| W01 RESTORE | Restore s verify | TRACK0, bez chyby, registr stopy 0 |
| W02 INDEX | Perioda indexu (10 otáček) a šířka pulzu | 196–204 ms |
| W03 SEEK | Seek s verify 0 → 40 → 79, Step out / Step in s update | bez chyby, registr stopy |
| W04 SEEKEND | Seek s verify na stopu 80 (za obrazem) | seek error |
| W05 RADDR | Read Address přes otáčku, obě strany | C, H, N = 2, CRC, R v pořadí 1..spt, sektorový registr = C |
| W06 READ | Každý sektor stopy 40, obě strany | data podle vzoru |
| W07 MREAD | Vícesektorové čtení od sektoru 1 | spt × 512 B, konec record not found |
| W08 RNF | Sektor spt + 1 | record not found bez DRQ, za 4–5,5 otáčky |
| W09 TRKREG | Registr stopy o 1 menší než poloha hlavy | record not found |
| W10 SIDECMP | Porovnání strany: S = 1 na straně 0, pak S = 0 | not found, pak čtení |
| W11 LOST | Čtení, DRQ neobsloužen | Lost Data, konec s INTRQ |
| W12 FORCE | D0h uprostřed čtení; D8h, pak D0h | konec bez busy; INTRQ nastaven, pak shozen |
| W13 SIDESW | Sektor na straně 0, pak čas do prvního ID na straně 1 | INFO (čas) |
| W14 WRSEC | Zápis všech sektorů stopy 77, čtení zpět, soused beze změny | |
| W15 WRDEL | Zápis se značkou smazaných dat (A1h), čtení po návratu hlavy | data; bit 5: DSK 0, HFE/DMK 1 |
| W16 MWRITE | Vícesektorový zápis 2 sektorů ukončený D0h | třetí sektor beze změny |
| W17 WPWRITE | (chráněná disketa) Write Sector | bit 6, žádná data |
| W18 WTRACK | Write Track standardní stopy, čtení sektorů, Read Address, Read Track | 6100–6400 B, spt ID |
| W19 WTRKPLUS | Write Track se spt + 1 sektory | DSK: spt sektorů, další not found; HFE/DMK: spt + 1 |
| W20 FMTSTEP | Seek bez verify a hned Write Track | mechanika má stopu připravenou, data sedí |
| W21 ROMWIN | (National) co vrací 7FFAh po zápisu 5Ah do sektorového registru | INFO |
| W22 DSKCHG | (Philips/Sony, Canon, Toshiba) příznak výměny diskety dvakrát po sobě: Philips/Sony 7FFDh bit 2, Canon 7FFCh bit 4, Toshiba 7FF6h bit 0 | INFO |
| W23 CTRLREG | Vlastní registry zapojení: Philips/Sony registr strany a mechaniky, National a Sanyo příznaky, Canon, Toshiba a Victor zpětné čtení řízení, Victor systémový registr 7FFDh | jako openMSX (ostatní bity příznaků 1, 7FFDh bit 7 = 1, bit 6 = 0); hodnoty: poslední chybný offset a hodnota |

Ověření zápisů (W15, W18–W20) čte až po odjezdu hlavy na jinou stopu a zpět, tedy to, co
uložilo médium, ne to, co mechanika ještě drží.

**Write Track a Lost Data:** jen ochrana proti zápisu je chyba. Lost Data po Write Track se
zaznamená, ale chybou není (viz openMSX níže).

**Úroveň 2 (TC8566AF):**

Řadič běží v režimu bez DMA: ROM přenáší každý bajt sama podle RQM a NDM v hlavním stavovém
registru. Čtení nebo zápis jednoho sektoru končí TC (terminal count, řídicí registr 1). Seek
končí, když Sense Interrupt Status ukáže konec seeku, stejně jako v disk ROM. `st` = ST0 ST1
ST2 výsledku hexadecimálně.

| Test | Co ověří | Očekávání |
|---|---|---|
| T01 RECAL | Recalibrate, pak Sense Interrupt Status; Recalibrate udělá nejvýš 77 kroků, takže nad stopou 77 končí chybou EC a tester ho jednou zopakuje (tak i všechny další rekalibrace) | ST0 20h, PCN 0; čas |
| T02 DRVST | Sense Drive Status na stopě 0 a 5 | ST3: ready, track 0 jen na stopě 0; z něj ochrana proti zápisu |
| T03 ROTATE | Read Data sektoru spt + 1 po sobě; každý končí druhým pulzem indexu | 196–204 ms na otáčku |
| T04 SEEK | Seek 0 → 40 → 79 → 40, po každém Read ID | ST0 20h, PCN, C z ID = stopa |
| T05 SEEKEND | Seek na stopu 80 (za obrazem), Read ID | IC 01, MA (žádné ID) |
| T06 READID | Read ID přes otáčku na stopě 40, obě strany | C, H, N = 2, R v pořadí 1..spt |
| T07 READ | Každý sektor stopy 40, obě strany, s TC | data podle vzoru, IC 00 |
| T08 MREAD | Read Data sektorů 1..spt bez TC | spt × 512 B, pak IC 01 s EN (end of cylinder) |
| T09 MTREAD | Čtení přes obě strany (MT) od strany 0 sektoru 1, bez TC | strana 0, pak strana 1, IC 01 s EN |
| T10 RDTRACK | Read Track (read diagnostic) stopy 40 | sektory 1..spt od indexu, v ST1 jen EN |
| T11 RNF | Read Data sektoru spt + 1 | IC 01 s ND za 190–420 ms, žádná data |
| T12 HEADCMP | H = 1 na straně 0, H = 0 na straně 1, pak H = 1 na straně 1 | nenalezen, nenalezen, přečten |
| T13 WRONGCYL | Read Data s C = stopa − 1 | IC 01, ND, ST2 WC (wrong cylinder) |
| T14 OVERRUN | Read Data, první bajt nepřevzatý 2 snímky | IC 01 s OR |
| T15 INVALID | Sense Interrupt Status bez čekajícího přerušení; příkaz 00h | po jednom bajtu výsledku 80h |
| T16 SIDESW | Sektor na straně 0, pak čas do prvního ID na straně 1 | INFO (čas) |
| T17 WRSEC | Zápis všech sektorů stopy 77, čtení zpět, soused beze změny | |
| T18 WRDEL | Write Deleted Data, čtení (SK = 0) po návratu hlavy | data; ST2 CM: DSK 0, HFE/DMK 1 |
| T19 MWRITE | Write Data sektorů 4 a 5 (EOT spt), TC po 1024 bajtech | IC 00, R = 6, sektor 6 beze změny |
| T20 WPWRITE | (chráněná disketa) Write Data | IC 01 s NW |
| T21 FORMAT | Formátování stopy 78, čtení sektorů a ID | každý sektor vyplněný, spt ID |
| T22 FMTPLUS | Formátování se spt + 1 sektory | DSK: spt sektorů, další nenalezen; HFE/DMK: spt + 1 |
| T23 FMTSTEP | Recalibrate, seek a hned formátování | mechanika má stopu připravenou, data sedí |
| T24 WINDOW | Okno registrů xFF0h–xFFFh bez registrů řadiče | xFFCh–xFFFh = FCh FCh FFh 3Fh, ostatní FFh (xFF0h jen vypsán) |
| T25 DSKCHG | (turbo R) 7FF1h dvakrát po sobě | INFO |

Ověření zápisů (T18, T21–T23) také čte až po odjezdu hlavy a návratu.

## Rozdíly openMSX

Při běhu v openMSX (2026) s obrazem 720K nebo 360K selžou tři testy (W04, W10, W11), protože
openMSX tyto věci neemuluje. Další dva rozdíly test obchází nebo se projeví jen u 8 sektorů:

| Test | openMSX |
|---|---|
| W04 SEEKEND | Verify po seeku chybí (`WD2793.cc`: „TODO verify sequence“), seek error nikdy nepřijde. |
| W10 SIDECMP | Porovnání strany (příznak C) chybí, sektor se najde i s S = 1. |
| W11 LOST | Neobsloužený DRQ nechá příkaz běžet navždy, Lost Data se nastaví jen při pozdním čtení. Test příkaz po 6 s ukončí D0h. |
| Write Track | Po každém `F7` (CRC) nastaví Lost Data. |
| 640K, 320K | Stopa obrazu DSK má vždy 9 sektorů (`SectorBasedDisk::readTrack`), disketa 8 sektorů tedy v úrovni 2 neprojde. |

openMSX také drží stopu po zápisu ve vlastní mezipaměti, dokud hlava neodjede: značka
smazaných dat a nestandardní formát jsou do té doby vidět i na obrazu DSK. Proto testy ověřují
až po návratu hlavy.

**National, 7FC0h–7FFFh (W21):** openMSX tu ukazuje ROM (registry řadiče jen v 7F80h–7FBFh),
jádro registry WD2793. Disk ROM National má v této oblasti FFh.

**TC8566AF:** na FS-A1F i FS-A1GT s obrazem 720K selže v openMSX sedm testů:

| Test | openMSX |
|---|---|
| T08 MREAD | Bez TC příkaz skončí na EOT s IC 00, bez EN. |
| T09 MTREAD | Čtení přes obě strany (MT) chybí, přečte se jen strana 0. |
| T10 RDTRACK | Read Track (read diagnostic) není emulovaný, příkaz skončí hned. |
| T11 RNF, T13 WRONGCYL | Sektor, který na stopě není, hlásí MA místo ND a bez WC. |
| T15 INVALID | Neplatný příkaz nemá výsledek. Sense Interrupt Status vrací ST0 a PCN i bez čekajícího přerušení. |
| T18 WRDEL | Write Deleted Data není emulovaný. Sektor 3 stopy 77 pak zůstane generace 1 a `check_image.py` ho ohlásí. |

V T14 OVERRUN dá openMSX po pauze ještě jeden bajt a teprve pak nastaví OR.
