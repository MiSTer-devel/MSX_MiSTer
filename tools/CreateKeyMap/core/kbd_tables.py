#!/usr/bin/env python3
"""Keyboard tables of the character mode, in the binary form the core reads.

  kbd_pc.bin                ROM of the core: what every PC layout types (key, Shift, AltGr -> Unicode);
                            built into the core as rtl/peripheral/kbd_pc.mif
  machine/<id>.bin          one per distinct machine table: how the machine types a character
                            (Unicode -> matrix position, SHIFT / GRAPH / CODE, dead key)
  kbd_tables.json           index: layout numbers, machine -> table

Inputs are ../pc/pc_layouts.json and ../bios/key_unicode.json. The tables are read back through
the same lookups the core makes (pc_key, pc_compose, machine_find) and checked against the keys
measured in the BIOS (../bios/bios_keys.json).

  python kbd_tables.py [--out DIR] [--mif FILE] [--posmif FILE] [--report] [--tb DIR] [--xml DIR]
    --xml DIR   put the positional table (../key_map_eu.bin) and the character table of the machine
                into every machine XML under DIR (tools/CreateMSXpack/Computer)
    --tb DIR    memory contents and expected results for rtl/peripheral/tb/keyboard_char_tb.sv
  The positional table is also written as rtl/peripheral/kbd.mif.

Everything is a 16-bit word, little endian in the .bin files.

PC layout ROM
  0..31     directory, two words per layout number 0..15:
              +0  address of the layout block, 0 = no such layout
              +1  bit 15 = the layout uses AltGr, bit 14 = JIS keyboard (C12 is the MSX key ] while
                  the keys are positional), bits 9..0 = number of compose entries
  32..159   slot of the PS/2 set-2 code 00h..7Fh (ps2_key[6:0], used when ps2_key[8:7] = 0):
              FFFFh = not a character key, bit 6 = keypad slot (bits 3..0), else key slot (bits 5..0).
              Code 7Fh stands for the keypad slash (E0 4A).
  block     256 words  key table, index {AltGr, Shift, key slot}
            16 words   keypad table, index keypad slot
            2 words per compose entry, sorted: {dead key number, base character (12 bits)}, result
  value     0000h = nothing, FFF0h + n = dead key n, else the character (Unicode, BMP)

Machine table
  0         format version (1)
  1         number of characters N
  2..8      0
  9..15     dead keys 1..7, FFFFh = unused
  16..      N entries sorted by character: Unicode, key
  key       bits 7..0 = matrix position (row << 4 | column), bit 8 = SHIFT, bit 9 = GRAPH,
            bit 10 = CODE, bits 13..11 = dead key to type first (0 = none), bits 15..14 = 0
"""
import argparse, base64, collections, hashlib, json, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))

# Layout numbers are what the OSD option selects (value = number + 1): append only.
ORDER = ['us', 'uk', 'de', 'fr', 'es', 'cz', 'cz_qwerty', 'jp']
LEVELS = ['base', 'shift', 'altgr', 'shift_altgr']
# Keypad: (PS/2 code, character); None = the decimal key
KEYPAD = [(0x70, '0'), (0x69, '1'), (0x72, '2'), (0x7A, '3'), (0x6B, '4'), (0x73, '5'), (0x74, '6'), (0x6C, '7'),
          (0x75, '8'), (0x7D, '9'), (0x71, None), (0x79, '+'), (0x7B, '-'), (0x7C, '*'), (0x7F, '/')]
DECIMAL_COMMA = {'de', 'cz', 'cz_qwerty'}
# A character the machine lacks is typed as the first one of these it has (same character code)
ALIAS = {'\\': ['¥', '₩'], '¥': ['\\'], '₩': ['\\']}

ROM_WORDS, RAM_WORDS = 4096, 1024           # memories of the core (rtl/peripheral/keyboard.sv)
DIR, SLOTMAP, BLOCKS = 0, 32, 160
KEYS, KP, COMPOSE = 0, 256, 272
DEAD0 = 0xFFF0
VERSION, HEADER, DEADSLOT = 1, 16, 8
MODBIT = {'SHIFT': 0x100, 'GRAPH': 0x200, 'CODE': 0x400}


# ---- the lookups of the core -------------------------------------------------------------

def pc_key(rom, layout, code, shift, altgr):
    """ps2_key[8:0] and the PC modifiers -> character, FFF0h + dead key, or 0."""
    if code == 0x14A:
        code = 0x7F
    elif code & 0x180:                  # E0 keys and F7 (83h) are not character keys
        return 0
    block, info = rom[DIR + 2 * layout], rom[DIR + 2 * layout + 1]
    slot = rom[SLOTMAP + code]
    if not block or slot == 0xFFFF:
        return 0
    if slot & 0x40:
        return rom[block + KP + (slot & 15)]
    level = (2 if altgr and info & 0x8000 else 0) | (1 if shift else 0)
    return rom[block + KEYS + level * 64 + (slot & 63)]


def search(mem, first, count, step, key):
    """Binary search of sorted records; index of the record or -1."""
    lo, hi = 0, count
    while lo < hi:
        mid = (lo + hi) >> 1
        k = mem[first + mid * step]
        if k == key:
            return mid
        if k < key:
            lo = mid + 1
        else:
            hi = mid
    return -1


def pc_compose(rom, layout, dead, char):
    """Dead key number and the next character -> composed character or 0."""
    block, info = rom[DIR + 2 * layout], rom[DIR + 2 * layout + 1]
    if char >= 0x1000:
        return 0
    i = search(rom, block + COMPOSE, info & 0x3FF, 2, dead << 12 | char)
    return rom[block + COMPOSE + 2 * i + 1] if i >= 0 else 0


def machine_find(img, char):
    """Character -> [(position, modifier bits)] to type one after another, or None."""
    i = search(img, HEADER, img[1], 2, char)
    if i < 0:
        return None
    v = img[HEADER + 2 * i + 1]
    seq = [(v & 0xFF, v & 0x700)]
    if v >> 11 & 7:
        d = img[DEADSLOT + (v >> 11 & 7)]
        seq.insert(0, (d & 0xFF, d & 0x700))
    return seq


# ---- building ----------------------------------------------------------------------------

def key_word(e):
    pos = e['pos']
    v = int(pos[:-1]) << 4 | int(pos[-1])
    for m in filter(None, e['mods'].split('+')):
        v |= MODBIT[m]
    return v


def build_pc(pc):
    pos = pc['positions']
    slots = {int(p['ps2'], 16): i for i, (iso, p) in enumerate(sorted(pos.items()))}
    assert len(slots) <= 64 and len(KEYPAD) <= 16 and all(c < 0x80 for c in slots)
    rom = [0] * BLOCKS
    for c in range(128):
        rom[SLOTMAP + c] = 0xFFFF
    for c, s in slots.items():
        rom[SLOTMAP + c] = s
    for i, (c, ch) in enumerate(KEYPAD):
        assert c not in slots
        rom[SLOTMAP + c] = 0x40 | i
    info = []
    for n, lid in enumerate(ORDER):
        L = pc['layouts'][lid]
        dead = {a: i for i, a in enumerate(sorted(L['dead']))}
        assert len(dead) <= 16, lid
        block = [0] * COMPOSE
        altgr = False
        for code, k in L['keys'].items():
            for lv, name in enumerate(LEVELS):
                v = k.get(name)
                if v is None:
                    continue
                w = DEAD0 + dead[v['dead']] if isinstance(v, dict) else ord(v)
                assert len(v) == 1 and 0 < w <= 0xFFFF and (isinstance(v, dict) or w < DEAD0), (lid, code, v)
                block[KEYS + lv * 64 + slots[int(code, 16)]] = w
                altgr |= lv >= 2
        for i, (c, ch) in enumerate(KEYPAD):
            block[KP + i] = ord(ch or (',' if lid in DECIMAL_COMMA else '.'))
        comp = []
        for a, m in L['dead'].items():
            for b, r in m.items():
                assert len(b) == 1 and len(r) == 1 and ord(b) < 0x1000 and 0 < ord(r) < DEAD0, (lid, a, b, r)
                comp.append((dead[a] << 12 | ord(b), ord(r)))
        comp.sort()
        assert len(comp) < 0x400 and len({k for k, r in comp}) == len(comp)
        rom[DIR + 2 * n] = len(rom)
        jis = '051' in L['keys']                         # the key ro (B11) only exists on a JIS keyboard
        rom[DIR + 2 * n + 1] = (0x8000 if altgr else 0) | (0x4000 if jis else 0) | len(comp)
        rom += block + [w for e in comp for w in e]
        info.append({'number': n, 'osd_value': n + 1, 'id': lid, 'name': L['name'], 'altgr': altgr,
                     'jis': jis, 'dead_keys': sorted(dead, key=dead.get), 'compose': len(comp), 'address': rom[DIR + 2 * n]})
    return rom, info


def build_machine(t):
    """Unicode table of key_unicode.json -> image, aliases used."""
    ent = {}
    for u, cands in t['unicode'].items():
        if u.count('U+') != 1 or int(u[2:], 16) > 0xFFFF:
            continue
        lat = [c for c in cands if c['mode'] == 'LAT']
        if lat:
            ent[chr(int(u[2:], 16))] = lat[0]            # the list is ranked, best first
    alias = {}
    for ch, subs in ALIAS.items():
        if ch not in ent:
            for s in subs:
                if s in ent and s not in alias:
                    alias[ch] = s
                    break
    for ch, s in alias.items():
        ent[ch] = ent[s]
    dead = sorted({(e['dead']['mods'], e['dead']['pos']) for e in ent.values() if 'dead' in e})
    assert len(dead) <= 7 and len(ent) < 0x1000
    img = [VERSION, len(ent)] + [0] * 7 + [0xFFFF] * 7
    for i, (mods, pos) in enumerate(dead):
        img[DEADSLOT + 1 + i] = key_word({'mods': mods, 'pos': pos})
    for ch in sorted(ent):
        e = ent[ch]
        d = dead.index((e['dead']['mods'], e['dead']['pos'])) + 1 if 'dead' in e else 0
        img += [ord(ch), key_word(e) | d << 11]
    return img, alias


# ---- checking ----------------------------------------------------------------------------

def decode(bs, cmap):
    """Bytes the BIOS wrote for a key -> character or None."""
    b = [int(x, 16) for x in bs.split()]
    if len(b) == 2 and b[0] == 1 and 0x40 <= b[1] < 0x60:
        b = [b[1] - 0x40]
    elif len(b) != 1 or b[0] < 0x20 or b[0] == 0x7F:
        return None
    return cmap.get('%02X' % b[0])


def mods_name(bits):
    return '+'.join(m for m in ('SHIFT', 'GRAPH', 'CODE') if bits & MODBIT[m])


def pos_name(p):
    return '%d%d' % (p >> 4, p & 15)


def check_pc(rom, pc, info):
    err = 0
    for L in info:
        n, src = L['number'], pc['layouts'][L['id']]
        dead = {a: i for i, a in enumerate(L['dead_keys'])}
        want = {}
        for code, k in src['keys'].items():
            for lv, name in enumerate(LEVELS):
                v = k.get(name)
                if v is not None:
                    want[int(code, 16), lv] = DEAD0 + dead[v['dead']] if isinstance(v, dict) else ord(v)
        for c, ch in KEYPAD:
            for lv in range(4):
                want[c, lv] = ord(ch or (',' if L['id'] in DECIMAL_COMMA else '.'))
                if c == 0x7F:           # 7Fh itself is not a code of set 2
                    want[0x14A, lv] = want[c, lv]
        for code in range(512):
            for lv in range(4):
                got = pc_key(rom, n, code, lv & 1, lv >> 1)
                exp = want.get((code, lv), 0)
                if lv >= 2 and not L['altgr']:
                    exp = want.get((code, lv & 1), 0)       # AltGr is not a level of this layout
                if got != exp:
                    err += 1
                    print(f'  PC {L["id"]} code {code:03X} level {lv}: {got:04X}, expected {exp:04X}')
        pairs = {(dead[a], ord(b)): ord(r) for a, m in src['dead'].items() for b, r in m.items()}
        for d in range(len(dead)):
            for ch in range(0x20, 0x180):
                if pc_compose(rom, n, d, ch) != pairs.get((d, ch), 0):
                    err += 1
                    print(f'  PC {L["id"]} dead key {d} + {ch:04X}: wrong result')
    return err


def check_machine(name, img, alias, raw, cmap):
    """Every entry against the bytes measured in the BIOS; every Latin character of the BIOS has an entry."""
    err = 0
    typed = {}
    for k, bs in raw['keys'].items():
        mode, mods, pos = k.split(' ')
        ch = decode(bs, cmap)
        if mode == 'LAT' and 'CTRL' not in mods and ch:
            typed[(mods, pos),] = ch
    for k, bs in raw['dead_combinations'].items():
        dm, dp, mods, pos = k.split(' ')
        ch = decode(bs, cmap)
        if ch:
            typed[(dm, dp), (mods, pos)] = ch
    reachable = {ch for ch in typed.values() if len(ch) == 1 and ord(ch) <= 0xFFFF}
    assert img[0] == VERSION
    last = -1
    for i in range(img[1]):
        u = img[HEADER + 2 * i]
        if u <= last:
            err += 1
            print(f'  {name}: table not sorted at {u:04X}')
        last = u
        seq = machine_find(img, u)
        got = typed.get(tuple((mods_name(m), pos_name(p)) for p, m in seq)) if seq else None
        exp = alias.get(chr(u), chr(u))
        if got != exp:
            err += 1
            print(f'  {name}: U+{u:04X} typed as {seq} gives {got!r}, expected {exp!r}')
    for ch in reachable:
        if machine_find(img, ord(ch)) is None:
            err += 1
            print(f'  {name}: U+{ord(ch):04X} is on the keyboard and not in the table')
    return err


def coverage(rom, info, images, machines):
    """Per layout and character set of the machine: characters of the layout the machine types."""
    rows = []
    for L in info:
        n = L['number']
        chars = set()
        for code in list(range(128)) + [0x14A]:
            for lv in range(4):
                v = pc_key(rom, n, code, lv & 1, lv >> 1)
                if v and v < DEAD0:
                    chars.add(v)
        for d in range(len(L['dead_keys'])):
            for ch in range(0x20, 0x180):
                v = pc_compose(rom, n, d, ch)
                if v:
                    chars.add(v)
        groups = collections.defaultdict(list)
        for name, m in machines.items():
            groups[m['charset']].append(sum(1 for c in chars if machine_find(images[m['image']], c)))
        rows.append((L['id'], len(chars), {g: (min(v), max(v), len(v)) for g, v in groups.items()}))
    return rows


def write_mif(path, rom):
    rom = rom + [0] * (ROM_WORDS - len(rom))
    with open(path, 'w', encoding='ascii', newline='\n') as f:
        f.write(f'-- generated by tools/CreateKeyMap/core/kbd_tables.py\nWIDTH=16;\nDEPTH={len(rom)};\n'
                'ADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n')
        for a in range(0, len(rom), 8):
            f.write('%04X : %s;\n' % (a, ' '.join('%04X' % w for w in rom[a:a + 8])))
        f.write('END;\n')


def write_pos_mif(path, table):
    """Positional table as the power-up contents of the core."""
    with open(path, 'w', encoding='ascii', newline='\n') as f:
        f.write('-- generated by tools/CreateKeyMap/core/kbd_tables.py from key_map_eu.bin\n'
                'DEPTH = 512;\nWIDTH = 8;\nADDRESS_RADIX = HEX;\nDATA_RADIX = HEX;\nCONTENT BEGIN\n')
        for a in range(0, 512, 24):
            f.write('%04X: %s;\n' % (a, ' '.join('%02X' % b for b in table[a:a + 24])))
        f.write('END;\n')


# row 11: henkan, right Win, Menu -> YES; muhenkan, left Win -> NO (the Win keys as openMSX)
YESNO_KEYS = {0x64: 0xB1, 0x127: 0xB1, 0x12F: 0xB1, 0x67: 0xB3, 0x11F: 0xB3}


def machine_posmap(posmap, machine):
    """Positional table of one machine: row 11 only where the machine has the YES/NO keys."""
    if not machine or not machine['has_yesno_keys']:
        return posmap
    t = bytearray(posmap)
    for code, pos in YESNO_KEYS.items():
        t[code] = pos
    return bytes(t)


def update_xml(path, posmap, images, machines):
    """<kbd_layout> and <kbd_chars> of every machine XML under path; the file name is the machine."""
    changed, without = 0, []
    for root, dirs, files in os.walk(path):
        for fn in sorted(f for f in files if f.endswith('.xml')):
            p = os.path.join(root, fn)
            old = open(p, 'rb').read().decode('utf-8')
            nl = '\r\n' if '\r\n' in old else '\n'
            s = re.sub(r'^[ \t]*<kbd_chars>[^<]*</kbd_chars>[ \t]*\r?\n', '', old, flags=re.M)
            m = re.search(r'^([ \t]*)<kbd_layout>[^<]*</kbd_layout>[ \t]*\r?\n', s, re.M)
            if not m:
                print(f'  {fn}: no <kbd_layout>, left as it is')
                continue
            layout = base64.b64encode(machine_posmap(posmap, machines.get(fn[:-4]))).decode()
            new = f'{m.group(1)}<kbd_layout>{layout}</kbd_layout>{nl}'
            if fn[:-4] in machines:
                table = base64.b64encode(words(images[machines[fn[:-4]]['image']])).decode()
                new += f'{m.group(1)}<kbd_chars>{table}</kbd_chars>{nl}'
            else:
                without.append(fn[:-4])
            s = s[:m.start()] + new + s[m.end():]
            if s != old:
                open(p, 'wb').write(s.encode('utf-8'))
                changed += 1
    print(f'XML: {changed} files changed; without a character table: {", ".join(without) or "none"}')


# layout, machine: every table with dead keys of the machine and one machine per layout
TB_PAIRS = [('cz', 'Philips_NMS_8245'), ('us', 'Sony_HB-F1XV'), ('jp', 'Sony_HB-F1XV'), ('uk', 'Toshiba_HX-10'),
            ('de', 'Panasonic_CF-2700_DE'), ('fr', 'Philips_VG_8010-19'), ('es', 'Sharp_HB-8000_1.1'),
            ('cz_qwerty', 'Philips_VG_8000-00')]


def write_tb(path, rom, info, images, machines, posmap):
    """Files of keyboard_char_tb.sv. A vector is one key press, numbers in hex:
    dead key code, its Shift, AltGr (code 0 = none), key code, Shift, AltGr, result (0 nothing,
    1 key, 2 dead key of the machine and key), position, modifiers, dead key position, modifiers."""
    os.makedirs(path, exist_ok=True)

    def hexfile(name, l, w):
        open(os.path.join(path, name), 'w', encoding='ascii', newline='\n').write(''.join('%0*X\n' % (w, x) for x in l))

    hexfile('kbd_pc.hex', rom + [0] * (ROM_WORDS - len(rom)), 4)
    hexfile('kbd_pos.hex', list(open(posmap, 'rb').read()), 2)
    pairs = []
    for lid, name in TB_PAIRS:
        L = next(l for l in info if l['id'] == lid)
        n, img = L['number'], images[machines[name]['image']]
        levels = range(4 if L['altgr'] else 2)
        codes = [c for c in list(range(128)) + [0x14A] if c == 0x14A or rom[SLOTMAP + c] != 0xFFFF]

        def result(ch):
            seq = machine_find(img, ch) if ch and ch < DEAD0 else None
            if not seq:
                return [0, 0, 0, 0, 0]
            (p, m), (dp, dm) = seq[-1], seq[0] if len(seq) == 2 else (0, 0)
            return [len(seq), p, m >> 8, dp, dm >> 8]

        vec, first, dead = [], {}, None
        for c in codes:
            for lv in levels:
                v = pc_key(rom, n, c, lv & 1, lv >> 1)
                first.setdefault(v, (c, lv & 1, lv >> 1))
                if v >= DEAD0:                                  # a dead key waits for the next character
                    dead, v = v - DEAD0, 0
                elif v and dead is not None:
                    dead, v = None, pc_compose(rom, n, dead, v) or v
                vec.append([0, 0, 0, c, lv & 1, lv >> 1] + result(v))
        for d in range(len(L['dead_keys'])):
            dc = first[DEAD0 + d]
            for ch, key in sorted(first.items()):
                if 0 < ch < DEAD0 and key[0] < 0x69:            # the keypad repeats the digits
                    vec.append(list(dc) + list(key) + result(pc_compose(rom, n, d, ch) or ch))
        safe = name.replace(' ', '_')
        hexfile(f'tab_{safe}.hex', img + [0] * (RAM_WORDS - len(img)), 4)
        open(os.path.join(path, f'vec_{lid}_{safe}.txt'), 'w', encoding='ascii', newline='\n').write(
            ''.join(' '.join('%X' % x for x in v) + '\n' for v in vec))
        pairs.append(f'{n + 1} tab_{safe}.hex vec_{lid}_{safe}.txt')
    open(os.path.join(path, 'pairs.txt'), 'w', encoding='ascii', newline='\n').write('\n'.join(pairs) + '\n')


def words(l):
    return struct.pack('<%dH' % len(l), *l)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--pc', default=os.path.join(HERE, '..', 'pc', 'pc_layouts.json'))
    ap.add_argument('--unicode', default=os.path.join(HERE, '..', 'bios', 'key_unicode.json'))
    ap.add_argument('--bios', default=os.path.join(HERE, '..', 'bios', 'bios_keys.json'))
    ap.add_argument('--out', default=HERE)
    ap.add_argument('--mif', default=os.path.join(HERE, '..', '..', '..', 'rtl', 'peripheral', 'kbd_pc.mif'))
    ap.add_argument('--posmap', default=os.path.join(HERE, '..', 'key_map_eu.bin'), help='positional table of the machines')
    ap.add_argument('--posmif', default=os.path.join(HERE, '..', '..', '..', 'rtl', 'peripheral', 'kbd.mif'))
    ap.add_argument('--xml', help='folder of machine XML files: update their <kbd_layout> and <kbd_chars>')
    ap.add_argument('--tb', help='write the files of the keyboard testbench to this folder')
    ap.add_argument('--report', action='store_true', help='print what every layout types on every group of machines')
    args = ap.parse_args()
    pc = json.load(open(args.pc, encoding='utf-8'))
    ku = json.load(open(args.unicode, encoding='utf-8'))
    bk = json.load(open(args.bios, encoding='utf-8'))

    rom, info = build_pc(pc)
    built, images, img_info, machines = {}, {}, {}, {}
    for name, m in sorted(ku['machines'].items()):
        tid = m['unicode_table']
        if tid not in built:
            img, alias = build_machine(ku['tables'][tid])
            iid = hashlib.sha1(words(img)).hexdigest()[:8]
            built[tid] = (iid, alias)
            images[iid] = img
            img_info.setdefault(iid, {'characters': img[1], 'words': len(img),
                                      'dead_keys': sum(1 for w in img[DEADSLOT + 1:HEADER] if w != 0xFFFF),
                                      'alias': {'U+%04X' % ord(a): 'U+%04X' % ord(b) for a, b in sorted(alias.items())},
                                      'machines': 0})
        iid = built[tid][0]
        img_info[iid]['machines'] += 1
        machines[name] = {'image': iid, 'charset': m['charset'][6:-4] or 'INT', 'has_keypad': m['has_keypad'],
                          'has_yesno_keys': m['has_yesno_keys'], 'code_locks': m['code_locks']}

    err = check_pc(rom, pc, info)
    for name, m in sorted(ku['machines'].items()):
        iid, alias = built[m['unicode_table']]
        err += check_machine(name, images[iid], alias, bk['tables'][m['table']], ku['charsets'][m['font']]['map'])
    if err:
        print(f'{err} errors, nothing written')
        return 1

    os.makedirs(os.path.join(args.out, 'machine'), exist_ok=True)
    for f in os.listdir(os.path.join(args.out, 'machine')):
        if f.endswith('.bin') and f[:-4] not in images:
            os.remove(os.path.join(args.out, 'machine', f))
    open(os.path.join(args.out, 'kbd_pc.bin'), 'wb').write(words(rom))
    assert len(rom) <= ROM_WORDS and all(len(i) <= RAM_WORDS for i in images.values())
    write_mif(args.mif, rom)
    posmap = open(args.posmap, 'rb').read()
    assert len(posmap) == 512
    write_pos_mif(args.posmif, posmap)
    if args.tb:
        write_tb(args.tb, rom, info, images, machines, args.posmap)
    if args.xml:
        update_xml(args.xml, posmap, images, machines)
    for iid, img in images.items():
        open(os.path.join(args.out, 'machine', iid + '.bin'), 'wb').write(words(img))
    json.dump({'layouts': info, 'rom_words': len(rom), 'images': img_info, 'machines': machines},
              open(os.path.join(args.out, 'kbd_tables.json'), 'w', encoding='utf-8', newline='\n'), indent=1, sort_keys=True)

    print(f'PC layout ROM: {len(rom)} words of 16 bits, {len(info)} layouts')
    for L in info:
        print(f'  {L["number"]} {L["id"]:10s} at {L["address"]:4d}, AltGr {"yes" if L["altgr"] else "no ":3s}, '
              f'{len(L["dead_keys"])} dead keys, {L["compose"]} compose entries')
    big = max(img_info.values(), key=lambda i: i['words'])
    print(f'machine tables: {len(machines)} machines, {len(images)} distinct, at most {big["characters"]} characters '
          f'= {big["words"]} words, {sum(1 for i in img_info.values() if i["alias"])} with an alias')
    print('checked: every key and compose entry of the ROM against pc_layouts.json, every machine entry against bios_keys.json')
    print('OSD: Keyboard,Positional,' + ','.join(L['name'] for L in info))
    if args.report:
        for lid, n, groups in coverage(rom, info, images, machines):
            print(f'{lid}: {n} characters; typed on ' +
                  ', '.join(f'{g} {lo}' + (f'-{hi}' if hi != lo else '') + f' ({c})'
                            for g, (lo, hi, c) in sorted(groups.items(), key=lambda x: -x[1][2])))
    return 0


if __name__ == '__main__':
    sys.exit(main())
