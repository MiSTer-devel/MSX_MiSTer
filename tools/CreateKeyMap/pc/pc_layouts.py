#!/usr/bin/env python3
"""PC keyboard layouts: (key, Shift, AltGr) -> Unicode, written to pc_layouts.json.

A key is identified by its PS/2 set-2 code as MiSTer delivers it (ps2_key[8:0], bit 8 = E0).
Sources:
  CLDR 43 keyboards/windows/*.xml   the Windows layouts, i.e. what is printed on the keys
  xkb symbols (xkeyboard-config)    the Japanese 106/109 key layout (the Windows "Japanese" layout
                                    of CLDR is the US one), and a cross-check of the others

  python pc_layouts.py --cldr DIR [--fetch] --xkb DIR --keysymdef FILE
    --cldr DIR        folder with the CLDR files; --fetch downloads the missing ones
    --xkb DIR         xkb folder holding symbols/ (Linux: /usr/share/X11/xkb)
    --keysymdef FILE  X11 keysymdef.h (Linux: /usr/include/X11/keysymdef.h)
"""
import argparse, json, os, re, sys, urllib.request
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
CLDR_URL = 'https://raw.githubusercontent.com/unicode-org/cldr/release-43/keyboards/windows/'

# id: (name, CLDR file or None, xkb file, xkb section)
LAYOUTS = {
    'us':        ('US',                'en-t-k0-windows.xml',        'us', 'basic'),
    'uk':        ('United Kingdom',    'en-GB-t-k0-windows.xml',     'gb', 'basic'),
    'cz':        ('Czech (QWERTZ)',    'cs-t-k0-windows.xml',        'cz', 'basic'),
    'cz_qwerty': ('Czech (QWERTY)',    'cs-t-k0-windows-qwerty.xml', 'cz', 'qwerty'),
    'de':        ('German',            'de-t-k0-windows.xml',        'de', 'basic'),
    'fr':        ('French',            'fr-t-k0-windows.xml',        'fr', 'basic'),
    'es':        ('Spanish',           'es-t-k0-windows.xml',        'es', 'basic'),
    'jp':        ('Japanese (106/109)', None,                        'jp', 'OADG109A'),
}
LEVELS = ['base', 'shift', 'altgr', 'shift_altgr']


def key_table():
    """ISO 9995 position -> (xkb key name, PS/2 set-2 code)."""
    t = {'E00': ('TLDE', 0x0E), 'E13': ('AE13', 0x6A),       # E13: yen key of the Japanese keyboard
         'C12': ('BKSL', 0x5D), 'B00': ('LSGT', 0x61),       # C12: ANSI backslash / ISO key left of Enter, B00: ISO key left of Z
         'B11': ('AB11', 0x51), 'A03': ('SPCE', 0x29)}       # B11: ro key of the Japanese keyboard
    rows = {'E': ('AE', [0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45, 0x4E, 0x55]),
            'D': ('AD', [0x15, 0x1D, 0x24, 0x2D, 0x2C, 0x35, 0x3C, 0x43, 0x44, 0x4D, 0x54, 0x5B]),
            'C': ('AC', [0x1C, 0x1B, 0x23, 0x2B, 0x34, 0x33, 0x3B, 0x42, 0x4B, 0x4C, 0x52]),
            'B': ('AB', [0x1A, 0x22, 0x21, 0x2A, 0x32, 0x31, 0x3A, 0x41, 0x49, 0x4A])}
    for r, (x, codes) in rows.items():
        for i, c in enumerate(codes, 1):
            t['%s%02d' % (r, i)] = ('%s%02d' % (x, i), c)
    return t


KEYS = key_table()
XKB2ISO = {x: iso for iso, (x, c) in KEYS.items()}
XKB2ISO['AC12'] = 'C12'         # the name xkb uses on the Japanese keyboard

# xkb dead keys as the spacing accents CLDR uses
DEAD = {'dead_grave': '`', 'dead_acute': '\u00b4', 'dead_circumflex': '^', 'dead_tilde': '~', 'dead_macron': '\u00af',
        'dead_breve': '\u02d8', 'dead_abovedot': '\u02d9', 'dead_diaeresis': '\u00a8', 'dead_abovering': '\u00b0',
        'dead_doubleacute': '\u02dd', 'dead_caron': '\u02c7', 'dead_cedilla': '\u00b8', 'dead_ogonek': '\u02db'}


# ---------------------------------------------------------------- CLDR

def cldr_level(mods):
    """modifiers attribute -> level name, None for the Caps Lock and Ctrl maps."""
    if not mods:
        return 'base'
    for alt in mods.split():
        req = frozenset(t for t in alt.split('+') if not t.endswith('?'))
        if req == {'shift'}:
            return 'shift'
        if req in ({'altR'}, {'ctrl', 'alt'}):
            return 'altgr'
        if req in ({'altR', 'shift'}, {'ctrl', 'alt', 'shift'}):
            return 'shift_altgr'
    return None


def unescape(s):
    return re.sub(r'\\u\{([0-9A-Fa-f]+)\}', lambda m: chr(int(m.group(1), 16)), s)


def read_cldr(path):
    root = ET.parse(path).getroot()
    dead = {}
    for tr in root.iter('transform'):
        f, to = unescape(tr.get('from')), unescape(tr.get('to'))
        if len(f) == 2:
            dead.setdefault(f[0], {})[f[1]] = to
    keys = {}
    for km in root.iter('keyMap'):
        lv = cldr_level(km.get('modifiers'))
        if lv is None:
            continue
        for m in km.iter('map'):
            iso = {'D13': 'C12'}.get(m.get('iso'), m.get('iso'))      # the ANSI backslash key has the code of C12
            to = unescape(m.get('to'))
            if iso not in KEYS or len(to) != 1 or ord(to) < 0x20 or to == '\x7f':
                continue
            keys.setdefault(iso, {})[lv] = {'dead': to} if to in dead and m.get('transform') != 'no' else to
    return keys, dead


# ---------------------------------------------------------------- xkb

def read_keysyms(path):
    t = {}
    for l in open(path, encoding='utf-8', errors='replace'):
        m = re.match(r'#define XK_(\w+)\s+0x([0-9a-fA-F]+)(.*)', l)
        if not m:
            continue
        v = int(m.group(2), 16)
        u = re.search(r'U\+([0-9A-F]{4,6})', m.group(3))
        if u:
            t.setdefault(m.group(1), chr(int(u.group(1), 16)))
        elif 0x20 <= v <= 0xFF and v != 0x7F:
            t.setdefault(m.group(1), chr(v))
        elif v >= 0x01000000:
            t.setdefault(m.group(1), chr(v - 0x01000000))
    return t


class Xkb:
    def __init__(self, folder, keysyms):
        self.dir, self.sym, self.files = os.path.join(folder, 'symbols'), keysyms, {}

    def sections(self, name):
        if name not in self.files:
            s = open(os.path.join(self.dir, name), encoding='utf-8', errors='replace').read()
            s = re.sub(r'/\*.*?\*/', '', re.sub(r'//[^\n]*', '', s), flags=re.S)
            sec, default = {}, None
            for m in re.finditer(r'([\w \t\n]*?)xkb_symbols\s+"([^"]+)"\s*\{', s):
                depth, i = 1, m.end()
                while depth:
                    depth += {'{': 1, '}': -1}.get(s[i], 0)
                    i += 1
                sec[m.group(2)] = s[m.end():i - 1]
                if 'default' in m.group(1).split() and default is None:
                    default = m.group(2)
            self.files[name] = (sec, default or next(iter(sec)))
        return self.files[name]

    def char(self, name):
        if name.lower() in ('nosymbol', 'voidsymbol'):
            return None
        if name in DEAD:
            return {'dead': DEAD[name]}
        if name.startswith('dead_'):
            return {'dead': name}
        if re.fullmatch(r'U[0-9A-Fa-f]{4,6}', name):
            return chr(int(name[1:], 16))
        if re.fullmatch(r'0x1[0-9A-Fa-f]{6}', name):
            return chr(int(name, 16) - 0x01000000)
        return self.sym.get(name)

    def layout(self, name, section=None, keys=None):
        """Key name -> list of levels; a later definition overrides the earlier one level by level."""
        keys = {} if keys is None else keys
        sec, default = self.sections(name)
        body = sec[section or default]
        for m in re.finditer(r'include\s+"([^"(]+)(?:\(([^)]+)\))?"|key\s*<(\w+)>\s*\{(.*?)\}\s*;', body, re.S):
            if m.group(1):
                if os.path.exists(os.path.join(self.dir, m.group(1))):
                    self.layout(m.group(1), m.group(2), keys)
                continue
            d = re.sub(r'type\s*\[\w+\]\s*=\s*"[^"]*"\s*,?|type\s*=\s*"[^"]*"\s*,?|symbols\s*\[\w+\]\s*=', '', m.group(4))
            g = re.search(r'\[([^\]]*)\]', d)
            if not g:
                continue
            new = [self.char(x.strip()) for x in g.group(1).split(',')]
            old = keys.setdefault(m.group(3), [])
            for i, c in enumerate(new):
                if i >= len(old):
                    old.append(c)
                elif c is not None:
                    old[i] = c
        return keys

    def read(self, name, section):
        keys = {}
        for k, lv in self.layout(name, section).items():
            if k in XKB2ISO:
                e = {LEVELS[i]: c for i, c in enumerate(lv[:4]) if c is not None and not (isinstance(c, str) and ord(c[0]) < 0x20)}
                if e:
                    keys[XKB2ISO[k]] = e
        keys.setdefault('A03', {'base': ' ', 'shift': ' '})      # the space bar is defined outside the layout files
        return keys


# ---------------------------------------------------------------- main

def show(c):
    if c is None:
        return '-'
    return ('dead ' if isinstance(c, dict) else '') + 'U+%04X' % ord(c['dead'] if isinstance(c, dict) else c) \
        if not (isinstance(c, dict) and len(c['dead']) > 1) else c['dead']


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--cldr', required=True)
    ap.add_argument('--fetch', action='store_true', help='download missing CLDR files from ' + CLDR_URL)
    ap.add_argument('--xkb', default='/usr/share/X11/xkb')
    ap.add_argument('--keysymdef', default='/usr/include/X11/keysymdef.h')
    ap.add_argument('--out', default=os.path.join(HERE, 'pc_layouts.json'))
    args = ap.parse_args()
    xkb = Xkb(args.xkb, read_keysyms(args.keysymdef))
    out = {}
    for lid, (name, cfile, xfile, xsec) in LAYOUTS.items():
        xk = xkb.read(xfile, xsec)
        if cfile:
            p = os.path.join(args.cldr, cfile)
            if not os.path.exists(p) and args.fetch:
                os.makedirs(args.cldr, exist_ok=True)
                urllib.request.urlretrieve(CLDR_URL + cfile, p)
            keys, dead = read_cldr(p)
            source = 'CLDR 43 keyboards/windows/' + cfile
            # cross-check with xkb: plain and Shift must agree, AltGr is only listed
            d12 = [(iso, lv, keys.get(iso, {}).get(lv), xk.get(iso, {}).get(lv)) for iso in sorted(KEYS) for lv in LEVELS[:2]
                   if keys.get(iso, {}).get(lv) != xk.get(iso, {}).get(lv)]
            # xkb puts many more characters on AltGr than Windows does: only the ones CLDR has are compared
            d34 = [(iso, lv, keys[iso][lv], xk.get(iso, {}).get(lv)) for iso in sorted(keys) for lv in LEVELS[2:]
                   if lv in keys[iso] and keys[iso][lv] != xk.get(iso, {}).get(lv)]
            n34 = sum(1 for iso in keys for lv in LEVELS[2:] if lv in keys[iso])
            print(f'{lid:10s} {len(keys)} keys, {len(dead)} dead keys, {n34} AltGr characters; against xkb {xfile}({xsec}): '
                  f'{len(d12)} plain/Shift differences, {len(d34)} AltGr differences')
            for iso, lv, a, b in d12 + d34:
                print(f'     {iso} {lv}: CLDR {show(a)}, xkb {show(b)}')
        else:
            keys, dead, source = xk, {}, f'xkb symbols/{xfile}({xsec})'
            print(f'{lid:10s} {len(keys)} keys from {source}')
        out[lid] = {'name': name, 'source': source, 'dead': dead,
                    'keys': {'%03X' % KEYS[iso][1]: dict(keys[iso], iso=iso) for iso in sorted(keys)}}
    json.dump({'positions': {iso: {'xkb': x, 'ps2': '%03X' % c} for iso, (x, c) in sorted(KEYS.items())}, 'layouts': out},
              open(args.out, 'w', encoding='utf-8'), indent=1, sort_keys=True)
    print('->', args.out)
    return 0


if __name__ == '__main__':
    sys.exit(main())
