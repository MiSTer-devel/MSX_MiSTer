#!/usr/bin/env python3
"""Read the keyboard tables out of the BIOS of every machine of the core.

Each machine is started in openMSX (no window), parked right after the BIOS init and every
matrix position is pressed with every modifier combination; scan.tcl logs what the BIOS
interrupt handler writes to the keyboard buffer. The result is bios_keys.json. The font of
every machine is identified there by its hash; the bitmaps go to bios_fonts.json, which is ROM
content and stays out of the repository (only key_unicode.py --check reads it).

  python bios_keys.py --openmsx <openmsx.exe> --roms <system ROM folder>... [--machines DIR]... [--work DIR] [--jobs N]

The C-BIOS machines need the openMSX configurations of the C-BIOS release (configs/openMSX) in
--machines and its ROMs in --roms.
"""
import argparse, collections, glob, hashlib, json, os, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.join(HERE, '..', '..', 'CreateMSXpack', 'Computer')

# Core machine without an openMSX machine of the same name:
# (openMSX template, {ROM SHA1 in the template: SHA1 of the core machine}, [ROMs to drop], [(text, replacement)])
OVERRIDE = {
    'Canon V-20': ('Canon_V-20_JP', {}, [], []),
    'Canon V-20E': ('Canon_V-20', {}, [], []),
    'Canon V-20F': ('Canon_V-20_FR', {'d3af963e2529662eae63f04a2530454685a1989f': 'd99eebded5db5fce1e072d08e642c0909bc7efdd'}, [], []),
    'Canon V-20G': ('Canon_V-20', {'8963fc041975f31dc2ab1019cfdd4967999de53e': 'd67be6d7d56d7229418f4e122f2ec27990db7d19'}, [], []),
    'Canon V-20S': ('Canon_V-20', {'8963fc041975f31dc2ab1019cfdd4967999de53e': '9fb289ea5c11d497ee00703f64e82575d1c59923'}, [], []),
    'Daewoo_CPC-51_Zemix V': ('Daewoo_CPC-51_Zemmix_V', {}, [], []),
    'Daewoo_DPC-200E(FR)': ('Daewoo_DPC-200_FR', {}, [], []),
    'Goldstar_FC-80': ('Goldstar_FC-80U', {'58dbe73ae80c2c409e766c3ace730ecd7bec89d0': '8e28899175aadf3bbd8c9ba63d3b82c2caa74709'}, [], []),
    'Goldstar_GFC-1080': ('Goldstar_FC-80U', {'171b587bd5a947a13f3114120b6e7baca3b57d78': '6b0be712b9c95c1e912252ab5703e1c0bc457d9e',
                                              '58dbe73ae80c2c409e766c3ace730ecd7bec89d0': '141b44212ba28e7d03e0b54126fedd9e0807dc42'}, [],
                          [('<mem base="0x8000" size="0x2000"/>', '<mem base="0x8000" size="0x4000"/>')]),
    'Goldstar_GFC-1080A': ('Goldstar_FC-80U', {}, [], []),
    'Hitachi MB-H2': ('Hitachi_MB-H2', {}, [], []),
    'Philips_VG_8000-00': ('Philips_VG_8000', {}, [], []),
    'Philips_VG_8010-00': ('Philips_VG_8010', {}, [], []),
    'Philips_VG_8010-19': ('Philips_VG_8010F', {}, [], []),
    'Philips_VG_8020-00': ('Philips_VG_8020', {}, [], []),
    'Philips_VG_8020-19': ('Philips_VG_8020F', {}, [], []),
    'Philips_VG_8240': ('Philips_VG_8235-00', {'5e1a4bd6826b29302a1eb88c340477e7cbd0b50a': '421ac0dbfdf35b35fe5adba5d528efba28edcecb',
                                             'c289dad246364e2dd716c457ca5eecf98e76c9ab': 'b003a5a12920facb30aa3e526a71fb557c669309'}, [], []),
    'Samsung_SPC-800': ('Goldstar_FC-80U', {'58dbe73ae80c2c409e766c3ace730ecd7bec89d0': 'abd6a1574cc533ed0165f1351c1a3b560bd2dc6b'}, [], []),
    'Yamaha_CX5MII_128': ('Yamaha_CX5MII-128', {}, [], []),
    'Sony_HB-T600': ('Sony_HB-T600', {}, ['773df70f'], []),     # modem ROM is not in the collection
}
# C-BIOS: 'MSX2+ - C-BIOS JP Disk' -> C-BIOS_MSX2+_JP_DISK
for _g, _o in (('MSX', 'MSX1'), ('MSX2', 'MSX2'), ('MSX2+', 'MSX2+')):
    for _r in ('', ' EU', ' JP', ' BR'):
        for _d in ('', ' Disk'):
            OVERRIDE[f'{_g} - C-BIOS{_r}{_d}'] = ('C-BIOS_' + _o + _r.replace(' ', '_') + _d.upper().replace(' ', '_'), {}, [], [])
# The 1chipMSX BIOS comes from the SD card
SKIP = {'1chipMSX'}


def prepare(args, share):
    """openMSX machine XML per core machine, key ghosting off (it adds keys with two modifiers)."""
    mdir = os.path.join(args.work, 'user', 'machines')
    os.makedirs(mdir, exist_ok=True)
    roms = os.path.join(args.work, 'user', 'systemroms')
    if not os.path.isdir(roms):
        for i, r in enumerate(args.roms):
            shutil.copytree(r, os.path.join(roms, str(i)))
    rom = bytearray(b'\xff' * 0x4000)                   # parking cartridge: INIT = EI / HALT / JR
    rom[0:16] = b'AB' + bytes([0x10, 0x40]) + bytes(12)
    rom[0x10:0x14] = bytes([0xFB, 0x76, 0x18, 0xFC])
    open(os.path.join(args.work, 'park.rom'), 'wb').write(rom)
    lst = []
    for f in sorted(glob.glob(os.path.join(CORE, '*', '*.xml'))):
        name = os.path.basename(f)[:-4]
        if name in SKIP or not re.search(args.only, name):
            continue
        tpl, rep, drop, txt = OVERRIDE.get(name, (name, {}, [], []))
        src = [p for p in (os.path.join(d, tpl + '.xml') for d in args.machines + [os.path.join(share, 'machines')])
               if os.path.exists(p)]
        assert src, (name, tpl)
        x = open(src[0], encoding='utf-8').read()
        for a, b in list(rep.items()) + txt:
            assert a in x, (name, a)
            x = x.replace(a, b)
        for d in drop:
            m = re.search(r'\n[ \t]*<(\w[\w-]*) id="[^"]*">(?:(?!\n[ \t]*<\w[\w-]* id=).)*?' + d + r'.*?</\1>', x, re.S)
            assert m, (name, d)
            x = x[:m.start()] + x[m.end():]
        x = re.sub(r'\s*<key_ghosting>[^<]*</key_ghosting>', '', x)
        assert '<keyboard_type>' in x, name
        x = x.replace('<keyboard_type>', '<key_ghosting>false</key_ghosting>\n      <keyboard_type>', 1)
        safe = re.sub(r'[^A-Za-z0-9_.+-]', '_', name)
        open(os.path.join(mdir, 'K_' + safe + '.xml'), 'w', encoding='utf-8', newline='\n').write(x)
        kl = re.search(r'<keyboardlayout>(.*?)<', x)
        lst.append({'core': name, 'safe': safe, 'template': tpl,
                    'openmsx_keyboard_type': re.search(r'<keyboard_type>(.*?)<', x).group(1),
                    'kana_layout': kl.group(1).upper().replace('50ON', '50on') if kl else None,
                    'has_keypad': '<has_keypad>false' not in x,
                    'has_yesno_keys': '<has_yesno_keys>true' in x})
    return lst


def run(args, m):
    """Cartridge parking first; machines without a usable slot are parked from an interrupt."""
    out = os.path.join(args.work, 'out', m['safe'] + '.txt')
    for nocart in (False, True):
        home = os.path.join(args.work, 'home', m['safe'])
        shutil.rmtree(home, ignore_errors=True)
        os.makedirs(home)
        env = dict(os.environ, OPENMSX_USER_DATA=os.path.join(args.work, 'user'), OPENMSX_HOME=home, KBD_OUT=out)
        cmd = [args.openmsx, '-machine', 'K_' + m['safe'], '-script', os.path.join(HERE, 'scan.tcl')]
        if nocart:
            env['KBD_NOCART'] = '1'
        else:
            cmd += ['-carta', os.path.join(args.work, 'park.rom')]
        if os.path.exists(out):
            os.remove(out)
        try:
            subprocess.run(cmd, env=env, timeout=600, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            pass
        if os.path.exists(out) and open(out).read().rstrip().split('\n')[-1].startswith('DONE'):
            return m['core'], True
    return m['core'], False


def parse(p):
    d = {'k': {}, 'dead': [], 'dk': {}, 'park': 'cartridge'}
    for l in open(p):
        l = l.rstrip('\n')
        f = l.split(' ')
        if f[0] == 'ID':
            d['bios_id'] = {k: v for k, v in (x.split('=') for x in f[1:])}
        elif f[0] == 'CGPNT':
            d['font_slot'], d['font_addr'] = f[1].split('=')[1], f[2].split('=')[1]
        elif f[0] == 'HIJACK':
            d['park'] = 'interrupt'
        elif f[0] == 'CAPSDEFAULT':
            d['caps_on_at_reset'] = int(f[1])
        elif f[0] == 'CODELOCK':
            d['code_locks'] = int(f[1])
        elif f[0] == 'STATE' and 'kanamd' not in d:
            d['kanamd'] = re.search(r'KANAMD=(..)', l).group(1)
        elif f[0] == 'K':
            d['k'][' '.join(f[1:4])] = ' '.join(f[4:])
        elif f[0] == 'DEADKEY':
            d['dead'].append(' '.join(f[1:]))
        elif f[0] == 'DK':
            d['dk'][' '.join(f[1:5])] = ' '.join(f[5:])
    return d


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--openmsx', required=True, help='openmsx executable')
    ap.add_argument('--roms', required=True, action='append', help='folder with the system ROMs (searched by SHA1), repeatable')
    ap.add_argument('--machines', default=[], action='append',
                    help='folder with openMSX machine configurations, searched before share/machines, repeatable')
    ap.add_argument('--work', default=os.path.join(HERE, 'work'), help='working folder (default: ./work)')
    ap.add_argument('--jobs', type=int, default=8)
    ap.add_argument('--only', default='', help='regex: only the core machines it matches (a test run)')
    ap.add_argument('--out', default=os.path.join(HERE, 'bios_keys.json'))
    args = ap.parse_args()
    args.work = os.path.abspath(args.work)
    args.machines = [os.path.abspath(d) for d in args.machines]
    share = os.path.join(os.path.dirname(os.path.abspath(args.openmsx)), 'share')
    lst = prepare(args, share)
    os.makedirs(os.path.join(args.work, 'out'), exist_ok=True)
    failed = []
    with ThreadPoolExecutor(args.jobs) as ex:
        for i, (name, ok) in enumerate(ex.map(lambda m: run(args, m), lst), 1):
            print(f'[{i}/{len(lst)}] {name}: {"ok" if ok else "FAILED"}', flush=True)
            if not ok:
                failed.append(name)
    machines, tables, fonts = {}, {}, {}
    for m in lst:
        if m['core'] in failed:
            continue
        d = parse(os.path.join(args.work, 'out', m['safe'] + '.txt'))
        t = {'keys': d.pop('k'), 'dead_keys': d.pop('dead'), 'dead_combinations': d.pop('dk')}
        h = hashlib.sha1(json.dumps(t, sort_keys=True).encode()).hexdigest()[:8]
        tables[h] = t
        font = open(os.path.join(args.work, 'out', m['safe'] + '.txt.font'), 'rb').read()
        d.update({k: v for k, v in m.items() if k not in ('core', 'safe')})
        fh = hashlib.sha1(font).hexdigest()[:8]
        fonts[fh] = font.hex()
        d.update(table=h, font=fh)
        machines[m['core']] = d
    json.dump({'skipped': sorted(SKIP), 'failed': failed, 'machines': machines, 'tables': tables},
              open(args.out, 'w', encoding='utf-8'), indent=1, sort_keys=True)
    json.dump(fonts, open(os.path.join(os.path.dirname(args.out), 'bios_fonts.json'), 'w', encoding='utf-8'),
              indent=1, sort_keys=True)
    print(f'{len(machines)} machines, {len(tables)} distinct tables, {len(fonts)} fonts, {len(failed)} failed -> {args.out}')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
