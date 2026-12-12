#!/usr/bin/env python3
"""Turn the BIOS key tables (bios_keys.json) into Unicode tables (key_unicode.json).

A character code of the BIOS means a glyph of the machine's font. The font is identified by
its hash and assigned a character set mapping of openMSX
(share/unicodemaps/character_set_mappings/*.TXT) in FONTS below; FIX corrects single codes.

  python key_unicode.py --charsets <openMSX share/unicodemaps/character_set_mappings>
  python key_unicode.py --charsets <...> --check       # font report: unknown fonts, glyph differences
  python key_unicode.py --charsets <...> --compare <openMSX share/unicodemaps>
"""
import argparse, collections, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))

# font hash (active font CGPNT, 2048 bytes) -> character set mapping file
FONTS = {
    '8194adb3': 'MSXVIDJP.TXT',     # Japanese MSX1 / MSX2 (95 machines)
    'c9377d76': 'MSXVIDJP.TXT',     # Japanese MSX2+ / turbo R (redrawn hiragana)
    '8880a2f4': 'MSXVIDJP.TXT',     # Nikko PC-70100
    'e2127084': 'MSXVID.TXT',       # international (78 machines)
    '72f90a65': 'MSXVID.TXT',       # German machines
    '0ef27e35': 'MSXVIDKR.TXT',     # Korean
    'f4de8db4': 'MSXVIDRU.TXT',     # Russian
    'b34122e6': 'MSXVIDAE.TXT',     # Arabic, Al Alamiah / Sakhr
    'f05d49a3': 'MSXVIDAR.TXT',     # Arabic, Yamaha AX150 / AX500
    '79014357': 'MSXVIDAR.TXT',     # Arabic, Bawareth Perfect MSX1
    '6b5d9ef6': 'MSXVIDAR.TXT',     # Arabic, Yamaha AX200
    'bb3e8bb0': 'MSXVIDAF.TXT',     # Arabic / French, Yamaha AX350IIF
    '4d823fbf': 'MSXVIDBR.TXT',     # Brazilian, Gradiente Expert 1.1
    '0f838f50': 'MSXVIDBR.TXT',     # Brazilian, CIEL Expert Turbo
    'cb82971b': 'MSXVIDBR.TXT',     # Brazilian, Sharp HotBit 1.2
    '33d2d6f2': 'MSXVIDBG.TXT',     # Brazilian, Gradiente Expert 1.0
    '99bdca4d': 'MSXVIDBH.TXT',     # Brazilian, Sharp HotBit 1.1
    'b9a46c62': 'MSXVIDDK.TXT',     # Danish
    'c16514ac': 'MSXVIDPL.TXT',     # Polish
    '293feecd': 'MSXVID.TXT',       # C-BIOS international and EU
    '67b26b26': 'MSXVIDBR.TXT',     # C-BIOS BR
    'e83b3220': 'MSXVIDJP.TXT',     # C-BIOS JP
}
# (font hash, code) -> Unicode or None (no such glyph): where the font differs from the mapping file
FIX = {('8880a2f4', c): None for c in list(range(0x01, 0x10)) + [0x1E, 0x1F]}     # Nikko PC-70100: no kanji glyphs
FIX[('67b26b26', 0x9E)] = '\u20a7'                       # C-BIOS BR: peseta as in the international font, not cruzeiro
ASCII_REF = 'e2127084'

MOD_ORDER = ['', 'SHIFT', 'CODE', 'SHIFT+CODE', 'GRAPH', 'SHIFT+GRAPH']
MODE_ORDER = ['LAT', 'KANA', 'CAPS', 'KANACAPS']


def load_charset(path):
    """code -> Unicode string. The first mapping of a code wins; the Arabic right-to-left
    variants (<RL>) are used only for codes that have no other mapping."""
    m, rl = {}, {}
    for l in open(path, encoding='utf-8'):
        l = l.split('#')[0].strip()
        if not l.startswith('0x'):
            continue
        f = l.split()
        if len(f) < 2:
            continue
        code = int(f[0], 16)
        u = ''.join(chr(int(x, 16)) for x in f[1].split('+') if x.startswith('0x'))
        if u:
            (rl if '<RL>' in f[1] else m).setdefault(code, u)
    for code, u in rl.items():
        m.setdefault(code, u)
    return m


def charset(args, h):
    cm = load_charset(os.path.join(args.charsets, FONTS[h]))
    for (fh, c), u in FIX.items():
        if fh == h:
            if u is None:
                cm.pop(c, None)
            else:
                cm[c] = u
    return cm


def glyph(font, code):
    return font[code * 8:code * 8 + 8]


def dist(a, b):
    """Differing pixels of two glyphs, the smallest over shifts by one pixel (fonts are drawn at different offsets)."""
    best = 64
    for dx in (-1, 0, 1):
        s = [(x << 1) & 0xFF if dx < 0 else x >> dx for x in b]
        for dy in (-1, 0, 1):
            t = s[1:] + [0] if dy < 0 else ([0] + s[:-1] if dy > 0 else s)
            best = min(best, sum(bin(x ^ y).count('1') for x, y in zip(a, t)))
    return best


def art(g):
    return [''.join('#' if b & (0x80 >> i) else '.' for i in range(8)) for b in g]


def uname(u):
    return '+'.join('U+%04X' % ord(c) for c in u)


def decode(bs, cmap):
    """Bytes written by the BIOS for one key press -> ('char', unicode) / ('ctrl', code) /
    ('unmapped', code) / ('string', hex) / None."""
    if not bs:
        return None
    b = [int(x, 16) for x in bs.split()]
    if len(b) == 2 and b[0] == 1 and 0x40 <= b[1] < 0x60:       # graphic character 00h-1Fh
        b = [b[1] - 0x40]
    elif len(b) == 1 and (b[0] < 0x20 or b[0] == 0x7F):
        return ('ctrl', b[0])
    if len(b) == 1:
        return ('char', cmap[b[0]]) if b[0] in cmap else ('unmapped', b[0])
    return ('string', bs)


def rank(e):
    row = int(e['pos'][:-1])
    # main block before the numeric keypad (not every machine has one), then the fewest modifiers
    return (MODE_ORDER.index(e['mode']), 'dead' in e, row >= 9,
            MOD_ORDER.index(e['mods']) if e['mods'] in MOD_ORDER else 9, row, e['pos'])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--charsets', required=True, help='openMSX share/unicodemaps/character_set_mappings')
    ap.add_argument('--in', dest='inp', default=os.path.join(HERE, 'bios_keys.json'))
    ap.add_argument('--out', default=os.path.join(HERE, 'key_unicode.json'))
    ap.add_argument('--fonts', default=os.path.join(HERE, 'bios_fonts.json'), help='--check: font bitmaps written by bios_keys.py')
    ap.add_argument('--check', action='store_true', help='font report only')
    ap.add_argument('--pixels', type=int, default=10, help='--check: glyph difference to report (default 10)')
    ap.add_argument('--glyphs', action='store_true', help='--check: draw the differing glyphs')
    ap.add_argument('--compare', help='openMSX share/unicodemaps: compare the result with its keymaps')
    args = ap.parse_args()
    J = json.load(open(args.inp, encoding='utf-8'))
    M, T = J['machines'], J['tables']
    users = collections.defaultdict(list)
    for n, d in M.items():
        users[d['font']].append(n)
    fonts = sorted(users)

    if args.check:
        bitmaps = {h: bytes.fromhex(x) for h, x in json.load(open(args.fonts, encoding='utf-8')).items()}
        return check(args, bitmaps, users, M)

    unknown = [h for h in fonts if h not in FONTS]
    if unknown:
        print('fonts without a character set (run --check):', unknown)
        return 1
    cmaps = {h: charset(args, h) for h in fonts}

    out_tables, out_machines = {}, {}
    stats = collections.Counter()
    for n, d in M.items():
        key = d['table'] + '_' + d['font']
        out_machines[n] = dict(d, unicode_table=key, charset=FONTS[d['font']])
        if key in out_tables:
            continue
        t, cm = T[d['table']], cmaps[d['font']]
        keys, uni = {}, collections.defaultdict(list)
        for k, bs in t['keys'].items():
            mode, mods, pos = k.split(' ')
            if mods == 'CTRL':
                continue
            r = decode(bs, cm)
            if r is None:
                continue
            stats[r[0]] += 1
            if r[0] == 'char':
                keys[k] = r[1]
                uni[r[1]].append({'mode': mode, 'mods': mods, 'pos': pos})
            elif r[0] == 'ctrl':
                keys[k] = 'ctrl:%02X' % r[1]
            elif r[0] == 'unmapped':
                keys[k] = 'code:%02X' % r[1]
        for k, bs in t['dead_combinations'].items():
            dm, dp, mods, pos = k.split(' ')
            r = decode(bs, cm)
            plain = decode(t['keys'].get(f'LAT {mods} {pos}', ''), cm)
            if r and r[0] == 'char' and r != plain:
                uni[r[1]].append({'mode': 'LAT', 'mods': mods, 'pos': pos, 'dead': {'mods': dm, 'pos': dp}})
        for u in uni:
            uni[u].sort(key=rank)
        out_tables[key] = {'keys': keys, 'dead_keys': t['dead_keys'],
                           'unicode': {uname(u): v for u, v in sorted(uni.items())}}
    json.dump({'machines': out_machines, 'tables': out_tables,
               'charsets': {h: {'file': FONTS[h], 'map': {'%02X' % c: u for c, u in sorted(cmaps[h].items())}} for h in fonts}},
              open(args.out, 'w', encoding='utf-8'), indent=1, sort_keys=True)
    print(f'{len(out_machines)} machines, {len(out_tables)} Unicode tables, key results: {dict(stats)} -> {args.out}')
    if args.compare:
        compare(args, out_machines, out_tables)
    return 0


def check(args, fonts, users, M):
    """Fonts by number of machines. Fonts sharing a mapping file: codes whose glyphs differ much.
    Every font: codes mapped to an ASCII character whose glyph differs much from the international font,
    mapped codes with an empty glyph, glyphs without a mapping."""
    ref = {}
    asc = fonts.get(ASCII_REF)
    blank = {' ', ' ', '　', '\x00'}
    hx = lambda l: ' '.join('%02X' % c for c in l) or 'none'
    for h in sorted(fonts, key=lambda h: -len(users[h])):
        f = FONTS.get(h)
        kts = dict(collections.Counter(M[n]['openmsx_keyboard_type'] for n in users[h]))
        print(f'font {h}: {len(users[h]):3d} machines, mapping {f}, openMSX types {kts}, e.g. {users[h][:2]}')
        if not f:
            continue
        cm = charset(args, h)
        fo = fonts[h]
        if asc and h != ASCII_REF:
            bad = [c for c in range(256) if c in cm and len(cm[c]) == 1 and 0x21 <= ord(cm[c]) <= 0x7E
                   and dist(glyph(fo, c), glyph(asc, ord(cm[c]))) >= args.pixels]
            print('   ASCII glyphs unlike the international font:', ' '.join('%02X=%s' % (c, cm[c]) for c in bad) or 'none')
        print('   mapped but empty glyph:', hx([c for c in range(256) if c in cm and cm[c] not in blank and not any(glyph(fo, c))]),
              '| glyph without a mapping:', hx([c for c in range(256) if c not in cm and any(glyph(fo, c))]))
        if f not in ref:
            ref[f] = h
            continue
        a = fonts[ref[f]]
        diff = [c for c in range(256) if glyph(a, c) != glyph(fo, c)]
        big = [c for c in diff if dist(glyph(a, c), glyph(fo, c)) >= args.pixels]
        print(f'   against {ref[f]}: {len(diff)} glyphs differ, {len(big)} by {args.pixels}+ pixels: {hx(big)}')
        for c in big:
            if (h, c) in FIX or not args.glyphs:
                continue
            print(f'   code {c:02X}: mapping {uname(cm[c])}' if c in cm else f'   code {c:02X}: unmapped')
            for x, y in zip(art(glyph(a, c)), art(glyph(fo, c))):
                print('      ' + x + '   ' + y)
    return 0


def compare(args, machines, tables):
    """Check against the hand-written openMSX keymaps (unicodemap.<type> of the template machine)."""
    maps, total, bad = {}, 0, collections.defaultdict(list)
    for n, d in machines.items():
        kt = d['openmsx_keyboard_type']
        if kt not in maps:
            maps[kt] = []
            for l in open(os.path.join(args.compare, 'unicodemap.' + kt), encoding='utf-8'):
                m = re.match(r'([0-9a-fA-F]{5}),\s*([0-9a-fA-F])([0-7]),\s*(.*)$', l.split('#')[0].strip())
                if m:
                    maps[kt].append((int(m.group(1), 16), '%d%s' % (int(m.group(2), 16), m.group(3)), m.group(4).split()))
        keys = tables[d['unicode_table']]['keys']
        for u, pos, mods in maps[kt]:
            # control codes and the no-break space alias of SPACE are not characters of the BIOS table
            if u < 0x20 or u in (0x7F, 0xA0) or 'CTRL' in mods:
                continue
            mode = 'LAT'
            if d['code_locks'] and 'CODE' in mods:
                mode = 'KANA'
            if 'CAPSLOCK' in mods:
                mode = {'LAT': 'CAPS', 'KANA': 'KANACAPS'}[mode]
            ms = '+'.join(q for q in ('SHIFT', 'GRAPH', 'CODE') if q in mods and not (q == 'CODE' and d['code_locks']))
            got = keys.get(f'{mode} {ms} {pos}')
            total += 1
            # openMSX types a backslash with the yen / won key
            if got != chr(u) and not (u == 0x5C and got in ('¥', '₩')):
                bad[n].append('U+%04X at %s %s %s is %s' % (u, mode, ms, pos, uname(got) if got and ':' not in got else got))
    print(f'compared {total} openMSX keymap entries, {sum(len(v) for v in bad.values())} differ on {len(bad)} machines')
    for n, v in sorted(bad.items()):
        print(f'  {n} ({machines[n]["openmsx_keyboard_type"]}): {len(v)}, e.g. {"; ".join(v[:3])}')


if __name__ == '__main__':
    sys.exit(main())
