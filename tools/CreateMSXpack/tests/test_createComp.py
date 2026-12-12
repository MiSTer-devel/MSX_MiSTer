"""createComp.py: a pack with a missing ROM must not be written; the report lists the result.

Run from tools/CreateMSXpack:  py -m unittest discover tests
"""
import base64
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL_DIR = os.path.dirname(HERE)
CBIOS_XML = os.path.join(TOOL_DIR, 'Computer', 'C-BIOS', 'MSX - C-BIOS.xml')
CBIOS_ROMS = ('cbios_main_msx1.rom', 'cbios_logo_msx1.rom')
LOGO_SHA1 = '2450618b486ab3bc3b28bb9ca7af96d6ef4562d4'

# Machine XML with a device ROM (ROM_SHA1) that no ROM folder has
DEVICE_ROM_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device>
  <device port="0xD8" mask="0xFE" ROM_SHA1="0000000000000000000000000000000000000000">KANJI</device>
  <primary slot="0">
    <block start="0" count="2">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom">ROM</memory>
    </block>
  </primary>
</msxConfig>
"""

# FDC block 1 with its ROM in page 2 too: one block with both refs (MEMORY + DEVICE)
TWO_REFS_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device>
  <primary slot="0">
    <block start="0" count="2">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom">ROM</memory>
    </block>
  </primary>
  <primary slot="3">
    <block start="1" count="1">
      <memory SHA1="2450618b486ab3bc3b28bb9ca7af96d6ef4562d4" filename="cbios_logo_msx1.rom">ROM</memory>
      <device style="National" fdd_count="1">WD2793</device>
    </block>
    <block start="2" count="1">
      <ref to_block="1">MEMORY</ref>
      <ref to_block="1">DEVICE</ref>
    </block>
  </primary>
</msxConfig>
"""


# 8 kB ROM in a 16 kB page: FF padded by default, repeated with mirror="1"
SMALL_ROM_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device>
  <primary slot="0">
    <block start="0" count="2">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom">ROM</memory>
    </block>
  </primary>
  <primary slot="3">
    <block start="1" count="1">
      <memory SHA1="{sha1}" filename="small.rom"{attr}>ROM</memory>
    </block>
  </primary>
</msxConfig>
"""

# RAM blocks: default fill, legacy pattern, generic fill (byte + address mask)
RAM_FILL_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device>
  <primary slot="0">
    <block start="0" count="2">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom">ROM</memory>
    </block>
  </primary>
  <primary slot="1">
    <block start="0" count="4">
      <memory size="65536">RAM</memory>
    </block>
  </primary>
  <primary slot="2">
    <block start="0" count="4">
      <memory size="65536" pattern="4">RAM</memory>
    </block>
  </primary>
  <primary slot="3">
    <block start="0" count="4">
      <memory size="65536" fill="0xF0" fill_mask="0x4140">RAM</memory>
    </block>
  </primary>
</msxConfig>
"""

VRAM_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFC" port="0x98" VDP_ID="%s"%s>V99xx</device>
  <primary slot="0">
    <block start="0" count="2">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom">ROM</memory>
    </block>
  </primary>
</msxConfig>
"""

XREF_FDC = """  <primary slot="3">
    <block start="1" count="1">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom" size="16384">ROM</memory>
      <device style="Victor" fdd_count="1">WD2793</device>
    </block>
  </primary>
"""
XREF_SYS = """  <primary slot="0">
    <secondary slot="1">
      <block start="1" count="1">
        <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom" size="16384">ROM</memory>
        <ref to_block="1" slot="3" subslot="0">DEVICE</ref>
      </block>
    </secondary>
  </primary>
"""
XREF_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device>
%s%s</msxConfig>
"""


# Two mappers of one machine with the same ROM and the same SRAM (Panasonic FS-A1FM)
SHARED_SRAM_XML = """<?xml version="1.0" ?>
<msxConfig>
  <device mask="0xFE" port="0x98" MODE="PAL">TMS99xx</device>
  <primary slot="0">
    <block start="0" count="2">
      <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom">ROM</memory>
    </block>
  </primary>
  <primary slot="3">
    <secondary slot="1">
      <block start="1" count="1">
        <memory SHA1="3d11865fda1fa5a2b3a2857f44e6174c901cb875" filename="cbios_main_msx1.rom" size="16384">ROM</memory>
        <mapper>FSA1FM1</mapper>
        <sram>8192</sram>
      </block>
    </secondary>
    <secondary slot="3">
      <block start="0" count="3">
        <shared_memory slot="3" subslot="1" block="1" size="16384">ROM</shared_memory>
        <mapper>FSA1FM2</mapper>
        <sram>SHARED</sram>
      </block>
    </secondary>
  </primary>
</msxConfig>
"""


class CreateCompTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.xml = os.path.join(self.tmp, 'xml', 'Test')
        self.rom = os.path.join(self.tmp, 'rom')
        self.out = os.path.join(self.tmp, 'out')
        os.makedirs(self.xml)
        os.makedirs(self.rom)

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def add_roms(self, names):
        for n in names:
            shutil.copy(os.path.join(TOOL_DIR, 'ROM', 'cbios', n), self.rom)

    def add_xml(self, name, text=None):
        dst = os.path.join(self.xml, name + '.xml')
        if text is None:
            shutil.copy(CBIOS_XML, dst)
        else:
            with open(dst, 'w') as f:
                f.write(text)

    def run_tool(self, *extra):
        r = subprocess.run([sys.executable, 'createComp.py', '--xml-dir', os.path.dirname(self.xml),
                            '--rom-dir', self.rom, '--output-dir', self.out, *extra],
                           cwd=TOOL_DIR, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return r.stdout

    def pack(self, name):
        return os.path.join(self.out, 'Test', name + '.msx')

    def report(self):
        with open(os.path.join(self.out, 'createComp_report.txt'), encoding='utf-8') as f:
            return f.read()

    def test_all_roms_present(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('Good')
        self.run_tool()
        self.assertTrue(os.path.isfile(self.pack('Good')))
        rep = self.report()
        self.assertIn('Created: 1', rep)
        self.assertIn('Not created: 0', rep)
        self.assertIn('Test/Good', rep)
        self.assertNotIn('|', rep)

    def test_missing_block_rom(self):
        self.add_roms(CBIOS_ROMS[:1])
        self.add_xml('NoLogo')
        self.run_tool()
        self.assertFalse(os.path.exists(self.pack('NoLogo')), 'pack written without its ROM')
        rep = self.report()
        self.assertIn('Not created: 1', rep)
        self.assertIn('Test/NoLogo', rep)
        self.assertIn(LOGO_SHA1, rep)
        self.assertIn('cbios_logo_msx1.rom', rep)

    def test_stale_pack_removed(self):
        # A pack left from an earlier run must not survive a run that fails
        os.makedirs(os.path.dirname(self.pack('NoLogo')))
        with open(self.pack('NoLogo'), 'wb') as f:
            f.write(b'old')
        self.add_roms(CBIOS_ROMS[:1])
        self.add_xml('NoLogo')
        self.run_tool()
        self.assertFalse(os.path.exists(self.pack('NoLogo')))

    def test_missing_device_rom(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('NoKanji', DEVICE_ROM_XML)
        self.run_tool()
        self.assertFalse(os.path.exists(self.pack('NoKanji')))
        self.assertIn('0000000000000000000000000000000000000000', self.report())

    def test_mixed(self):
        self.add_roms(CBIOS_ROMS[:1])
        self.add_xml('NoLogo')
        self.add_xml('NoKanji', DEVICE_ROM_XML)
        self.run_tool()
        rep = self.report()
        self.assertIn('Created: 0', rep)
        self.assertIn('Not created: 2', rep)

    def test_two_refs_in_block(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('TwoRefs', TWO_REFS_XML)
        out = self.run_tool('--debug')
        self.assertTrue(os.path.isfile(self.pack('TwoRefs')), out)
        block2 = [l for l in out.splitlines() if l.startswith('BLOCK:') and ' 3/0/2 ' in l]
        self.assertTrue(any('REF_MEM(6)' in l for l in block2), block2)
        self.assertTrue(any('REF_DEV(7)' in l for l in block2), block2)

    def small_rom_pack(self, attr):
        rom = bytes((i * 7 + (i >> 8)) & 0xFF for i in range(8192))
        with open(os.path.join(self.rom, 'small.rom'), 'wb') as f:
            f.write(rom)
        self.add_roms(CBIOS_ROMS)
        self.add_xml('Small', SMALL_ROM_XML.format(sha1=hashlib.sha1(rom).hexdigest(), attr=attr))
        out = self.run_tool()
        self.assertTrue(os.path.isfile(self.pack('Small')), out)
        with open(self.pack('Small'), 'rb') as f:
            return rom, f.read()

    def test_small_rom_padded(self):
        rom, pack = self.small_rom_pack('')
        self.assertTrue(rom + b'\xff' * 8192 in pack)

    def test_small_rom_mirrored(self):
        rom, pack = self.small_rom_pack(' mirror="1"')
        self.assertTrue(rom + rom in pack)

    def test_ram_fill(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('Fill', RAM_FILL_XML)
        out = self.run_tool()
        self.assertTrue(os.path.isfile(self.pack('Fill')), out)
        with open(self.pack('Fill'), 'rb') as f:
            pack = f.read()
        recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
        self.assertTrue(bytes([0, 0x43, 0, 4, 1, 0, 0, 0]) in recs)             # default: FF
        self.assertTrue(bytes([0, 0x83, 0, 4, 4, 0, 0, 0]) in recs)             # pattern 4
        self.assertTrue(bytes([0, 0xC3, 0, 4, 0xF0, 2, 0x40, 0x41]) in recs)    # byte F0, mask 4140

    def test_device_ref_other_slot(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('Xref', XREF_XML % (XREF_FDC, XREF_SYS))
        self.add_xml('XrefLate', XREF_XML % (XREF_SYS, XREF_FDC))
        self.run_tool()
        with open(self.pack('Xref'), 'rb') as f:
            pack = f.read()
        recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
        self.assertTrue(bytes([0, 0x14, 7, 1, 0x8C, 0, 0, 0]) in recs)       # REF_DEV: block 1 of slot 3-0
        rep = self.report()
        self.assertEqual(rep.count('which is not defined before it'), 1, rep)
        self.assertIn('XrefLate', rep)

    def test_vram_size(self):
        self.add_roms(CBIOS_ROMS)
        cases = {'V128': ('V9938', '', 0x00), 'V64': ('V9938', ' VRAM="64"', 0x20),
                 'V16': ('V9938', ' VRAM="16"', 0x40), 'V58': ('V9958', ' VRAM="128"', 0x02)}
        for name, (vdp, vram, _) in cases.items():
            self.add_xml(name, VRAM_XML % (vdp, vram))
        self.run_tool()
        for name, (_, _, param) in cases.items():
            with open(self.pack(name), 'rb') as f:
                pack = f.read()
            recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
            vdp = [r for r in recs if r[2] == 0x98 and r[3] == 0xFC]
            self.assertEqual(len(vdp), 1, name)
            self.assertEqual(vdp[0][4], param, name)          # VDP_ID [4:0], VRAM size [6:5]

    def test_device_without_ports(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('Rensha', VRAM_XML.replace('  <primary', '  <device>RENSHA_TURBO</device>\n  <primary') % ('V9938', ''))
        self.run_tool()
        with open(self.pack('Rensha'), 'rb') as f:
            pack = f.read()
        recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
        self.assertTrue(bytes([1, 28, 0, 0, 0, 0, 0, 0]) in recs)       # DEVICE: no port, no mask

    def test_psg_port_directions(self):
        """ignorePortDirections (as openMSX): missing or "true" keeps param bit 1 = 0, the core
        default; "false" (discrete AY-3-8910) sets it."""
        self.add_roms(CBIOS_ROMS)
        cases = {'PsgDefault': ('', 0x01), 'PsgTrue': (' ignorePortDirections="true"', 0x01),
                 'PsgFalse': (' ignorePortDirections="false"', 0x03)}
        for name, (attr, _) in cases.items():
            psg = f'  <device mask="0xF8" port="0xA0" system="true"{attr}>PSG</device>\n  <primary'
            self.add_xml(name, VRAM_XML.replace('  <primary', psg, 1) % ('V9938', ''))
        self.run_tool()
        for name, (_, param) in cases.items():
            with open(self.pack(name), 'rb') as f:
                pack = f.read()
            recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
            self.assertTrue(bytes([1, 11, 0xA0, 0xF8, param, 0, 0, 0]) in recs, name)

    def test_psg_keyboard_layout(self):
        """keyboardlayout (as openMSX): missing or "50on" keeps param bit 2 = 0, the core
        default; "JIS" sets it (register 14 bit 6)."""
        self.add_roms(CBIOS_ROMS)
        cases = {'Kbd50on': (' keyboardlayout="50on"', 0x01), 'KbdJis': (' keyboardlayout="JIS"', 0x05),
                 'KbdJisAy': (' ignorePortDirections="false" keyboardlayout="JIS"', 0x07)}
        for name, (attr, _) in cases.items():
            psg = f'  <device mask="0xF8" port="0xA0" system="true"{attr}>PSG</device>\n  <primary'
            self.add_xml(name, VRAM_XML.replace('  <primary', psg, 1) % ('V9938', ''))
        self.run_tool()
        for name, (_, param) in cases.items():
            with open(self.pack(name), 'rb') as f:
                pack = f.read()
            recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
            self.assertTrue(bytes([1, 11, 0xA0, 0xF8, param, 0, 0, 0]) in recs, name)

    def test_shared_sram(self):
        self.add_roms(CBIOS_ROMS)
        self.add_xml('Shared', SHARED_SRAM_XML)
        self.run_tool()
        with open(self.pack('Shared'), 'rb') as f:
            pack = f.read()
        recs = [pack[i:i + 8] for i in range(8, len(pack), 8)]
        self.assertTrue(bytes([0, 0xD4, 4, 52, 0, 0, 0, 0]) in recs)         # MAPPER FSA1FM1
        self.assertTrue(bytes([0, 0xD4, 2, 8, 0, 0, 0, 0]) in recs)          # SRAM 8 kB
        self.assertTrue(bytes([0, 0xF2, 10, 0x35, 0, 1, 1, 0]) in recs)      # SHARED_MEM: block 1 of slot 3-1, read-only
        self.assertTrue(bytes([0, 0xF2, 4, 53, 0, 0, 0, 0]) in recs)         # MAPPER FSA1FM2
        self.assertTrue(bytes([0, 0xF2, 2, 0, 0, 0, 0, 0]) in recs)          # SRAM size 0: the SRAM of the machine
        self.assertEqual(sum(1 for r in recs if r[0] == 0 and r[2] == 2), 2)

    def test_keyboard_tables(self):
        """The character table goes before the positional one, in records an older core takes
        for the positional table; an element the tool does not know changes nothing."""
        self.add_roms(CBIOS_ROMS)
        with open(CBIOS_XML, encoding='utf-8') as f:
            xml = re.sub(r'<kbd_chars>[^<]*</kbd_chars>', '', f.read())
        self.add_xml('Good', xml)
        self.run_tool()
        with open(self.pack('Good'), 'rb') as f:
            plain = f.read()
        self.assertEqual(plain[5], 0)                                   # pack format level
        self.assertEqual(plain[-520:-512], bytes([2, 0, 0, 0, 0, 0, 0, 0]))

        table = bytes(range(256)) * 2 + bytes(range(88))                # 600 bytes: two parts
        extra = '<kbd_chars>%s</kbd_chars><future_element x="1">data</future_element>' % base64.b64encode(table).decode()
        self.add_xml('Good', xml.replace('<kbd_layout>', extra + '<kbd_layout>'))
        self.run_tool()
        with open(self.pack('Good'), 'rb') as f:
            pack = f.read()
        parts = (bytes([2, 1, 0, 2, 0, 0, 0, 0]) + table[:512] +
                 bytes([2, 1, 1, 2, 0, 0, 0, 0]) + table[512:] + bytes(512 - 88))
        self.assertEqual(pack, plain[:-520] + parts + plain[-520:])


if __name__ == '__main__':
    unittest.main()
