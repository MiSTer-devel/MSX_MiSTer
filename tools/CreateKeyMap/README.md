# CreateKeyMap: keyboard tables

**English** | [Česky](README.cs.md)

Back to [tools](../README.md) | [main Readme](../../Readme.md).

Author: Molekula (design of the tool, the maps and the matrix description).

## Purpose

The core translates the PS/2 keyboard (as MiSTer delivers it) to the MSX keyboard matrix. It has
two ways to do it, chosen by the OSD option **Keyboard**:

- **Positional**: a key of the PC is a key of the MSX at the same place of the keyboard. A
  512-byte table gives the matrix position of every PC key (`createKeyMap.py`, this page up to
  [Character mode](#character-mode)).
- **A PC layout** (US, UK, German, French, Spanish, Czech, Czech QWERTY, Japanese): a key types
  the character printed on the PC keyboard, whatever key and modifier the MSX machine needs for
  it. The tables for it come from the scripts in `bios/`, `pc/` and `core/`, see
  [Character mode](#character-mode).

This is a developer tool: users do not need it, because the tables are already embedded in the
machine packs and in the core.

The positional table is indexed by the MiSTer key code `ps2_key[8:0]` (bit 8 = E0-extended key). The value is
one byte: the high nibble is the MSX matrix row, the low nibble is the column bit. `0xFF` means no
key.

## Prerequisites

- Python 3, standard library only (`createKeyMap.py`).
- Run it from this folder (`tools/CreateKeyMap`): it reads `map/` and `keyboard/` by relative path
  and writes the `.bin` files into the current directory.

## Usage

```
cd tools/CreateKeyMap
python createKeyMap.py
```

There are no options. For every `map/**/*.json` it writes `key_map_<name>.bin` (512 bytes, filled
with `FF`). It always rewrites all of them; re-running on unchanged inputs gives byte-identical
files.

Messages:

| Message | Meaning |
|---|---|
| `<name>` | the map being processed |
| `Nenalezen <key>` ("not found") | a key assigned in the map is not in `keyboard/ps2.json`; it is ignored |
| `Klavesa nema scancode <key>` | the key is in `ps2.json` but has an empty scancode |

## Files

| File | Role |
|---|---|
| `createKeyMap.py` | the generator |
| `keyboard/ps2.json` | key name to PS/2 set-2 scancode string, `"0xNN"`. E0-extended keys are `0x1NN` (for example right Alt `0x111`, right Ctrl `0x114`, STOP `0x17c`, HOME `0x16c`, the cursors `0x16b`/`0x175`/`0x172`/`0x174`, INS `0x170`, DEL `0x171`). GRAPH = both Alt keys (`GRAPH_L` `0x11`, `GRAPH` `0x111`), CTRL = both Ctrl keys, CODE = F10 (`0x09`), SELECT = F11 (`0x78`). |
| `map/eu.json`, `map/us.json`, `map/International.json` | a comment block with the matrix and an `"assign"` object: key name to `"0xRC"` (row R, column bit C) or `null` |
| `key_map_eu.bin`, `key_map_us.bin`, `key_map_International.bin` | the generated tables |
| `matrix.yaml` | not used by any script |
| `ps2map.py` | helper, see below |
| `scancode_debugger.py` | helper, see below |
| `bios/`, `pc/`, `core/` | tables of the character mode, see [Character mode](#character-mode) |

`map/eu.json` describes the standard MSX international matrix (rows 0-10). Its comment block is the
reference table of the matrix.

## How the keymaps get into machine packs

1. `createKeyMap.py` writes `key_map_<name>.bin`.
2. The `.bin` is encoded as base64 and put into the `<kbd_layout>` element of the machine XML
   (`tools/CreateMSXpack/Computer/<Vendor>/<Machine>.xml`). For `key_map_eu.bin`,
   `core/kbd_tables.py --xml` does it in all machine XMLs at once.
3. `createComp.py` decodes it and writes it into the machine pack as a KEYBOARD_LAYOUT record
   (a record header followed by the 512 bytes).
4. When the pack is loaded, the core copies the table into the keyboard RAM.

The `.bin` files are therefore **not copied to the SD card**. All machine XMLs embed
`key_map_eu.bin`; the same table is the power-on content of the keyboard RAM
(`rtl/peripheral/kbd.mif`, written by `core/kbd_tables.py`). After you change a table you must
update `<kbd_layout>` and rebuild the packs.

The keys of a Japanese PC keyboard are in `key_map_eu.bin` too: ろ (`0x51`) is the MSX ろ / _
(row 2, column 5), ¥ (`0x6a`) the MSX ¥ (row 1, column 4), カタカナ/ひらがな (`0x13`) is CODE (かな).
Machines with the YES / NO keys (`has_yesno_keys`, as openMSX: Panasonic FS-A1WX, FS-A1WSX,
FS-A1ST, FS-A1GT, Aucnet NIA-2001) get in their `<kbd_layout>` also YES = 変換 (`0x64`), right
Win (`0x127`), Menu (`0x12f`) and NO = 無変換 (`0x67`), left Win (`0x11f`) (row 11, columns 1 and
3; the Win keys as openMSX); `kbd_tables.py --xml` adds them.
The key ] (む) of a JIS keyboard, C12, sends `0x5d` like `\` of ANSI / ISO, which the table maps
to ¥ (row 1, column 4). A PC layout marked JIS (directory bit 14, the Japanese layout) makes the
core use the MSX ] (row 2, column 1) for it whenever the key goes positional.

## Adding a new keyboard layout

1. Copy `map/eu.json` to `map/<name>.json`.
2. Edit the `"assign"` object. Each key name (the left side) is a PC key from `keyboard/ps2.json`,
   the value is the matrix position `"0xRC"` from the comment table (R = row, C = column bit
   number). Several PC keys may point to the same matrix position. One PC key gives exactly one
   position: the table has no notion of Shift state, so you cannot make one PC key produce
   different MSX keys depending on Shift.
3. If a key you assign is not in `keyboard/ps2.json`, add it there (`"NAME": "0xNN"`, or `"0x1NN"`
   for an E0-extended key). Keys missing from `ps2.json` are skipped with the message
   `Nenalezen <key>`.
4. Run `python createKeyMap.py`. A new file `key_map_<name>.bin` appears (the existing ones are
   rewritten too).
5. Encode it as base64 on one line, for example `base64 -w0 key_map_<name>.bin`, or in Python
   `base64.b64encode(open("key_map_<name>.bin", "rb").read()).decode()`.
6. Paste the result into `<kbd_layout>` in the machine XML and rebuild the pack with
   `createComp.py` (see [../CreateMSXpack](../CreateMSXpack/README.md)).
7. Test on the machine; check especially Shift, Ctrl, Graph, Code, the cursors and the function
   keys.

## Character mode

With a PC layout chosen in the OSD, a character key goes through two tables joined by the Unicode
code of the character:

1. **PC layout table**: PC key, Shift and AltGr give a character (or a dead key). It is the same
   for all machines and is built into the core (`rtl/peripheral/kbd_pc.mif`).
2. **Machine table**: a character gives the matrix position and the SHIFT / GRAPH / CODE state the
   BIOS of the machine needs for it, and for an accented character the dead key to type first. It
   is stored in the machine pack (`<kbd_chars>` of the machine XML).

The core presses the MSX key with the modifiers of the machine, not with those held on the PC.
Shift+2 on a Czech keyboard therefore types `2` on every machine, AltGr+V types `@`, and a dead
key followed by a letter types the accented letter when the machine has it. Keys that are not
characters (cursors, function keys, Enter, Ctrl, Caps Lock, ...) stay positional. The left Alt is
GRAPH and F10 is CODE in both modes; while one of them is held, the character keys are positional,
so the graphic and the national characters of the machine remain reachable. The same while the
kana are on (KANA LED of the machine): kana are typed by position. The right Alt is AltGr
on the layouts that have it, GRAPH on the others. The 1chipMSX has no machine table (its BIOS
comes from the SD card) and stays positional.

### Folders

| Folder | Script | Result |
|---|---|---|
| `bios/` | `bios_keys.py` (with `scan.tcl`) | `bios_keys.json`: what the BIOS of every machine puts into the keyboard buffer for every matrix position and modifier combination. The machines run in openMSX. The font bitmaps of the machines go to `bios_fonts.json`; that file is ROM content, it is not kept in the repository and only `key_unicode.py --check` reads it |
| `bios/` | `key_unicode.py` | `key_unicode.json`: the same keys as Unicode characters, through the character set of the machine's font |
| `pc/` | `pc_layouts.py` | `pc_layouts.json`: what every PC layout types (key, Shift, AltGr; dead keys and their compositions). Sources: CLDR (the Windows layouts) and xkb (the Japanese 106/109 keyboard) |
| `core/` | `kbd_tables.py` | the binary tables of the core: `kbd_pc.bin` and `rtl/peripheral/kbd_pc.mif`, `machine/<id>.bin` (one per distinct machine table), `kbd_tables.json` (index), `rtl/peripheral/kbd.mif` |

The other JSON files are kept in the repository, so `kbd_tables.py` runs without openMSX and without the
layout sources. The table formats are described at the top of `core/kbd_tables.py`.

### Usage

```
cd tools/CreateKeyMap
python bios/bios_keys.py --openmsx <openmsx.exe> --roms <system ROM folder> --roms <C-BIOS>/roms --machines <C-BIOS>/configs/openMSX
python bios/key_unicode.py --charsets <openMSX share/unicodemaps/character_set_mappings>
python pc/pc_layouts.py --cldr <folder> --fetch --xkb <xkb folder> --keysymdef <keysymdef.h>
python core/kbd_tables.py --xml ../CreateMSXpack/Computer
```

`<C-BIOS>` is the unpacked C-BIOS release; the C-BIOS machines are read with its openMSX
configurations and ROMs. `--roms` and `--machines` can be repeated.

Only the last step is needed after a change of the positional table or of a machine XML; the first
three only when machines or PC layouts are added. `kbd_tables.py` reads its tables back through the
same lookups the core makes and checks every machine entry against the keys measured in the BIOS;
it stops on a difference. Unit tests: `python -m unittest discover -s tests`.

| Option of `kbd_tables.py` | Meaning |
|---|---|
| `--xml DIR` | write `<kbd_layout>` (from `key_map_eu.bin`, YES / NO added where the machine has them) and `<kbd_chars>` into every machine XML under `DIR`; the machine is found by the file name |
| `--report` | print how many characters of every layout each group of machines can type |
| `--tb DIR` | memory images and expected results for `rtl/peripheral/tb/keyboard_char_tb.sv` |
| `--out DIR`, `--mif FILE`, `--posmif FILE` | where the binary tables and the two `.mif` files go |

### Rules of the tables

- The layout numbers are fixed (OSD value = number + 1): 0 US, 1 UK, 2 German, 3 French,
  4 Spanish, 5 Czech, 6 Czech QWERTY, 7 Japanese. New layouts are appended (up to 15).
- The machine table describes the Latin mode of the machine (kana, Hangul, Cyrillic or Arabic
  lock off). When a character can be typed in several ways, a single key wins over a dead key
  sequence, the main block over the keypad, and then the fewest modifiers.
- `\`, `¥` and `₩` are the same code 5Ch of the MSX character set; each of them types the key the
  machine has for that code.
- The keypad types its characters (digits, `+ - * /`, the decimal point; a decimal comma on the
  German and the Czech layouts).

### Adding a PC layout

1. Add the layout to `LAYOUTS` in `pc/pc_layouts.py` and run it.
2. Append its id to `ORDER` in `core/kbd_tables.py` and run it.
3. Append its name to the **Keyboard** option in `MSX.sv` (`CONF_STR`); the order must match
   `ORDER`.

### After adding a machine

Run `bios/bios_keys.py` (it takes the list of machines from `tools/CreateMSXpack/Computer`) and
`bios/key_unicode.py`, then `core/kbd_tables.py --xml ../CreateMSXpack/Computer`, and
rebuild the packs.

## Helper scripts

- `ps2map.py`: only defines a dictionary `ps2set2` of PS/2 set-2 scancodes with the MiSTer
  modifier flags. Nothing imports it; it is a reference.
- `scancode_debugger.py`: an interactive helper that prints the PC scancodes of pressed keys.
  Needs the pip package `keyboard`. It has bugs (it refers to an undefined variable `scancode`
  after a match and stops after the first dictionary entry), so treat it as a scratch tool, not
  as something to rely on.

## Known limitations

- **The `us` and `International` maps have no SHIFT key.** Their `assign` uses the name `SHIFT`,
  but `ps2.json` has only `SHIFT_L` and `SHIFT_R`, so the entries are dropped (the Shift scancodes
  stay `FF`). `International` also loses `~ ^ : @`, and `us` loses `~`. These two maps describe a
  different matrix than `eu`.
- **The keypad (`NUM_*` keys) is not mapped in any of the three tables.** In the character mode
  it types its characters through the main keys of the machine.
- **All machines use the `eu` map.** The other two are not used by any machine XML.
- In the positional table one PC key maps to one matrix position; the Shift-dependent translation
  is the job of the character mode.
- The character mode types what the machine can type in its Latin mode. A character the machine
  does not have does nothing.
- `matrix.yaml` is unused (no script reads YAML) and uses a non-standard row list; do not treat it
  as the reference, use the comment block of `map/eu.json`.
