# Tests of core/kbd_tables.py. Run: python -m unittest discover -s tests
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'core'))
import kbd_tables  # noqa: E402

HERE = os.path.dirname(__file__)


class MachinePosmapTest(unittest.TestCase):
    def setUp(self):
        self.posmap = open(os.path.join(HERE, '..', 'key_map_eu.bin'), 'rb').read()

    def test_yesno_keys(self):
        # henkan / right Win / Menu -> YES (row 11 bit 1), muhenkan / left Win -> NO (row 11 bit 3);
        # the Win keys as openMSX
        t = kbd_tables.machine_posmap(self.posmap, {'has_yesno_keys': True})
        self.assertEqual((t[0x64], t[0x127], t[0x12F]), (0xB1, 0xB1, 0xB1))
        self.assertEqual((t[0x67], t[0x11F]), (0xB3, 0xB3))
        self.assertEqual([i for i in range(512) if t[i] != self.posmap[i]], [0x64, 0x67, 0x11F, 0x127, 0x12F])

    def test_no_yesno_keys(self):
        self.assertEqual(kbd_tables.machine_posmap(self.posmap, {'has_yesno_keys': False}), self.posmap)
        self.assertEqual(kbd_tables.machine_posmap(self.posmap, None), self.posmap)

    def test_jis_keys(self):
        # ro -> _ (ro), yen -> yen, katakana/hiragana -> CODE (kana)
        self.assertEqual((self.posmap[0x51], self.posmap[0x6A], self.posmap[0x13]), (0x25, 0x14, 0x64))
        self.assertEqual([self.posmap[c] for c in (0x64, 0x67, 0x11F, 0x127, 0x12F)], [0xFF] * 5)


class PcLayoutTest(unittest.TestCase):
    def test_jis_flag(self):
        # directory bit 14: only the Japanese (106/109) layout is a JIS keyboard
        pc = json.load(open(os.path.join(HERE, '..', 'pc', 'pc_layouts.json'), encoding='utf-8'))
        rom, info = kbd_tables.build_pc(pc)
        jis = {L['id']: bool(rom[kbd_tables.DIR + 2 * L['number'] + 1] & 0x4000) for L in info}
        self.assertEqual([k for k, v in jis.items() if v], ['jp'])


if __name__ == '__main__':
    unittest.main()
