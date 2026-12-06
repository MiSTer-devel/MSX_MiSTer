import os
import io
import datetime
import xml.etree.ElementTree as ET
import struct
import base64
import argparse
from tools import load_constants, find_files_with_sha1, find_xml_files, convert_to_int_or_string, get_int_or_string_value, convert_to_int, convert_to_8bit, get_device_param

ROM_DIR = 'ROM'
XML_DIR_COMP = 'Computer'
DIR_SAVE = 'MSX'

# <engine>: MSX-Engine of the machine -> header byte 4.
# bit 0: CMOS Z80 inside the engine (OUT (C),0 writes FFh, SCF / CCF keep the Y flag)
# bit 1: one more wait state on the VDP ports 98h-9Bh
ENGINE_FLAGS = {
    '':      0x00,
    'S3527': 0x00,
    'S1985': 0x00,
    'T7775': 0x01,
    'T7937': 0x01,
    'T9763': 0x01,
    'T9769': 0x03,
}

# Header byte 5: the lowest pack format level a core must know to load the pack. A core refuses
# a higher level than its own (MSX::PACK_FORMAT) with NOT SUPPORTED CONF. Raise it only for a
# change an older core must not load; whatever an older core can skip or ignore keeps the level.
PACK_FORMAT = 0

# KEYBOARD_LAYOUT record: kind of the table in byte 1, 512 bytes of data
KBD_PART = 512
KBD_KIND_POSITIONAL = 0
KBD_KIND_CHARS = 1      # byte 2 = part number, byte 3 = number of parts

REPORT_NAME = 'createComp_report.txt'

# Problems of the pack being built; a missing ROM means the pack is not written
pack_log = {'missing': [], 'warnings': []}
# (slot, subslot, page) of the blocks with a device, in the order of the pack being built
dev_blocks = []

def warn(msg):
    print(msg)
    pack_log['warnings'].append(msg)

def missing_rom(msg, rom):
    """rom: short name for the report, the same ROM in several slots is listed once"""
    print(msg)
    if rom not in pack_log['missing']:
        pack_log['missing'].append(rom)

def parse_msx_block(root):
    """
    Parses a 'block' element from the XML and returns a dictionary with its properties.
    
    :param root: XML element <block>
    :return: Dictionary with block details.
    """
    result = {}
    start = convert_to_int_or_string(root.attrib.get("start", 0))
    count = convert_to_int_or_string(root.attrib.get("count", None))
    
    for element in root:
        value = (get_int_or_string_value(element), element.attrib)

        if element.tag not in result:
            result[element.tag] = value
        else:
            if isinstance(result[element.tag], tuple):
                result[element.tag] = [result[element.tag], value]
            else:
                result[element.tag].append(value)
    
    # Adjust the count to not exceed the limit
    if 'count' in  result :
        if count is not None:
            warn("Error, block contain multiple count")
        else :
            count = result['count']
    else :
        if count is None:
            count = 4

    if count > 4 - start:
        count = 4 - start

    result['block_start'] = start
    result['block_count'] = count
    return result

def parse_msx_secondary(root):
    """
    Parses a 'secondary' element from the XML and returns a dictionary with the parsed blocks.

    :param root: XML element <secondary>
    :return: Dictionary containing 'block' key with list of blocks.
    """
    blocks = [parse_msx_block(element) for element in root if element.tag == 'block']
    return {'block': blocks}

def parse_msx_primary(root):
    """
    Parses a 'primary' element from the XML and returns a dictionary with its sub-elements.

    :param root: XML element <primary>
    :return: Dictionary containing parsed blocks and secondary slots.
    """
    results = {}
    expander = 0
    for element in root:
        if element.tag == 'secondary':
            slot = convert_to_int_or_string(element.attrib["slot"])
            if slot > 0 : 
                expander = 1
            results.setdefault('secondary', {})[slot] = parse_msx_secondary(element)
        elif element.tag == 'block':
            results.setdefault('block', []).append(parse_msx_block(element))
        else:
            warn(f"Processing unknown element: {element.tag}")
    
    if root.tag == 'primary':
        expander_en = convert_to_int(root.attrib.get("expander",'0'))
        expander_wo = convert_to_int(root.attrib.get("expander_wo",'0'))
        expander_init = convert_to_8bit(root.attrib.get("expander_init",'0'))
        if expander > 0:
            expander_en = 1
        if expander_en > 0:
            expander = expander_wo << 1 | expander_en
            if 'secondary' in results: 
                for slot, slot_data in results['secondary'].items():
                    if 'block' in slot_data :
                        slot_data['block'].append({'expander': (expander, expander_init)})
                        break
            else :
                results['block'].append({'expander': (expander, expander_init)})
            
    return results

def parse_msx_config(root):
    """
    Parses the entire <msxConfig> XML root element.

    :param root: Root XML element <msxConfig>.
    :return: Dictionary with parsed configuration.
    """
    results = {}
    devices = []
    for element in root:
        if element.tag == 'primary':
            slot = convert_to_int_or_string(element.attrib["slot"])
            results.setdefault('primary', {})[slot] = parse_msx_primary(element)
        else:
            value = get_int_or_string_value(element)
            if value:
                if element.tag == 'device' :
                    devices.append((value, element.attrib))
                else :
                    results[element.tag] = (value, element.attrib)

    if len(devices) > 0:
        results['devices'] = devices

    return results

def create_msx_config_header(config, outfile):
    #type, video_standard,
    """
    Writes the MSX configuration header to the output file.
    :param config: Config data
    :param outfile: Opened file object for writing.
    """
    
    #.get('type', ('MSX1',{})), config.get('video_standard', ('PAL',{}))
    cpu = config.get('cpu', ('Z80',{}))[0]
    wait_count = convert_to_int(config.get('wait_count', ('0',{}))[0])
    cpu_frequency = convert_to_int(config.get('cpu_frequency', ('0',{}))[0])
    engine = config.get('engine', ('',{}))[0]
    if engine not in ENGINE_FLAGS:
        raise Exception(f"Unknown engine '{engine}'")
    conf = 0
    
    #CPU variants
    if cpu == 'Z80' :
        conf = conf | 0x00
    elif cpu == 'R800' :
        conf = conf | 0x40

    #Wait states
    conf = conf | (wait_count & 0x7) << 3
    
    #CPU frequency
    conf = conf | (cpu_frequency & 0x7)

    data = struct.pack('BBBBBBBB', ord('M'), ord('S'), ord('x'), conf, ENGINE_FLAGS[engine], PACK_FORMAT, 0, 0)
    outfile.write(data)

def create_msx_config_id(machine_id, outfile, constants):
    """
    Writes the machine ID (name of its SRAM save file, up to 32 characters) as ID records:
    type, offset of the first character, 6 characters (zero padded).
    """
    data = str(machine_id).encode('ascii', 'replace')
    if len(data) > 32:
        print(f"Machine ID '{machine_id}' cut to 32 characters")
        data = data[:32]
    for off in range(0, len(data), 6):
        chunk = data[off:off + 6].ljust(6, b'\0')
        outfile.write(struct.pack('BB6s', constants['conf']['ID'], off, chunk))

def add_block_type_to_file(address, typ, params, outfile, constants):
    """
    Writes a one block configuration to the output file

    :param address: Block address {slot, subslo, block_start, block_count} 
    :param typ: Type of block.
    :param params: List parameters.
    :param outfile: Opened file object for writing.
    :param constants: Dictionary with configuration constants.
    """
    block_type = constants['block'][typ]
    data = struct.pack('BBBBBBBB', constants['conf']['BLOCK'], address, block_type, params[0], params[1], params[2], params[3], params[4])
    if debug_output:
        print(f"BLOCK: {constants['conf']['BLOCK']} {address:02X} {block_type:02X} {params[0]:02X} {params[1]:02X} {params[2]:02X} {params[3]:02X} {params[4]:02X} {address >> 6}/{(address >> 4) & 3}/{(address >> 2) & 3} block_count: {((address&3)+1)} {typ}({block_type})")
    outfile.write(data)
    
    for i in range(len(params)):
        params[i] = 0
    
def read_rom_data(attributes, slot, subslot, files_with_sha1):
    """
    Reads one <memory ...>ROM</memory> (SHA1 or exactFilename, skip, size).

    :return: bytes, or None when the ROM is missing.
    """
    filename = None
    if 'exactFilename' in attributes:
        filename = attributes['exactFilename']
        if not os.path.isfile(filename):
            missing_rom(f"ROM file not found: {filename} in slot {slot}/{subslot}", filename)
            return None
    elif 'SHA1' not in attributes:
        missing_rom(f"Missing SHA1 for ROM in slot {slot}/{subslot}", f"no SHA1 in XML (slot {slot}/{subslot})")
        return None
    elif attributes['SHA1'] not in files_with_sha1:
        rom_name = attributes.get('filename', '?')
        missing_rom(f"ROM SHA1 not found: {attributes['SHA1']} (ROM name: {rom_name}) in slot {slot}/{subslot}",
                    f"{rom_name}  SHA1 {attributes['SHA1']}")
        return None
    else:
        filename = files_with_sha1[attributes['SHA1']]
    file_size = os.path.getsize(filename)
    if 'size' in attributes:
        file_size = convert_to_int(attributes['size'])
    with open(filename, 'rb') as source_file:
        if 'skip' in attributes:
            source_file.seek(convert_to_int(attributes['skip']))
        return source_file.read(file_size)

def create_msx_config_block(slot, subslot, blocks, outfile, files_with_sha1, constants):
    """
    Writes a block configuration to the output file, including any ROM data if applicable.

    :param slot: Slot number.
    :param subslot: Subslot number.
    :param blocks: List of block configurations.
    :param outfile: Opened file object for writing.
    :param files_with_sha1: Dictionary of files with their SHA1 hashes.
    :param constants: Dictionary with configuration constants.
    """
    for block in blocks:
        params = [0] * 5

        if 'expander' in block:
            address = (slot & 3) << 6
            (params[0], params[1]) = block['expander']
            add_block_type_to_file(address, 'EXPANDER', params, outfile, constants)
            continue

        address = ((slot & 3) << 6) | ((subslot & 3) << 4) | ((block['block_start'] & 3) << 2) | ((block['block_count'] - 1) & 3)
        if 'memory' in block:
            memory = block.pop('memory', (None, None))
            if isinstance(memory, list):
                # several ROMs in one block, one after another (Frael Bruc 100: BIOS, then firmware)
                (typ, attributes) = ('ROM_LIST', None)
            else:
                (typ, attributes) = memory
            if typ == 'ROM_LIST' :
                parts = []
                for (part_typ, part_attributes) in memory:
                    if part_typ != 'ROM':
                        warn(f"Only ROM may be combined in one block, not {part_typ} in slot {slot}/{subslot}")
                        parts = None
                        break
                    data = read_rom_data(part_attributes, slot, subslot, files_with_sha1)
                    if data is None:
                        parts = None
                        break
                    size = (len(data) + 16383) // 16384 * 16384
                    if (parts or part_attributes.get('mirror') == '1') and size % len(data) == 0:
                        data = data * (size // len(data))        # repeated like the address decoding of a small ROM
                    parts.append(data + b'\xff' * (size - len(data)))
                if parts:
                    data = b''.join(parts)
                    rom_blocks = len(data) // 16384
                    params[0] = rom_blocks & 0xFF
                    params[1] = rom_blocks >> 8
                    add_block_type_to_file(address, 'ROM', params, outfile, constants)
                    outfile.write(data)
            elif typ == 'ROM' :
                filename = None	
                if 'exactFilename' in attributes:
                    filename = attributes['exactFilename']
                    if not os.path.isfile(filename):
                        missing_rom(f"ROM file not found: {filename} in slot {slot}/{subslot}", filename)
                        filename = None
                elif 'SHA1' not in attributes:
                    missing_rom(f"Missing SHA1 for ROM in slot {slot}/{subslot}", f"no SHA1 in XML (slot {slot}/{subslot})")
                elif attributes['SHA1'] not in files_with_sha1:
                    rom_name = attributes.get('filename', '?')
                    missing_rom(f"ROM SHA1 not found: {attributes['SHA1']} (ROM name: {rom_name}) in slot {slot}/{subslot}",
                                f"{rom_name}  SHA1 {attributes['SHA1']}")
                else :
                    filename = files_with_sha1[attributes['SHA1']]
                
                if filename:
                    file_size = os.path.getsize(filename)
                    file_skip_bytes = 0
                    if 'skip' in attributes:
                        file_skip_bytes = convert_to_int(attributes['skip'])
                    if 'size' in attributes:
                        file_size = convert_to_int(attributes['size'])
                    
                    blocks = (file_size + 16383) // 16384           # 16 kB units, low and high byte
                    params[0] = blocks & 0xFF
                    params[1] = blocks >> 8
                    add_block_type_to_file(address, typ, params, outfile, constants)

                    with open(filename, 'rb') as source_file:
                        if file_skip_bytes > 0:
                            source_file.seek(file_skip_bytes)

                        data = source_file.read(file_size)
                        size = (len(data) + 16383) // 16384 * 16384
                        if attributes.get('mirror') == '1' and data and size % len(data) == 0:
                            data = data * (size // len(data))        # small ROM seen in the whole page (openMSX Mirrored)
                        outfile.write(data + b'\xff' * (size - len(data)))

                    filename = None
            elif typ == 'RAM' :
                if "size" in attributes :
                    value = convert_to_int(attributes["size"])
                    if value == 8192 :
                        # 8 kB in the upper half of a one-page block (Casio PV-7: E000-FFFF)
                        if block['block_count'] != 1 :
                            warn(f"RAM size 8192 needs a one-page block in slot {slot}/{subslot}")
                        params[0] = 1
                        params[2] = 1
                    elif value :
                        params[0] = (value // 16384) & 0xFF
                    else :
                        warn(f"RAM size not integer : {attributes['size']} in slot {slot}/{subslot}")
                else :
                    params[0] = block['block_count']

                pattern = 1
                if "pattern" in attributes :
                    value = convert_to_int(attributes["pattern"])
                    if value :
                        pattern = value
                        
                params[1] = pattern
                if "fill" in attributes or "fill_mask" in attributes :
                    # power-on content: the byte, inverted where the parity of (offset & fill_mask) is odd
                    fill = convert_to_int(attributes.get("fill", "0xFF"))
                    mask = convert_to_int(attributes.get("fill_mask", "0"))
                    if fill is None or mask is None or not 0 <= fill <= 0xFF or not 0 <= mask <= 0xFFFF :
                        warn(f"RAM fill / fill_mask not valid in slot {slot}/{subslot}")
                    else :
                        if "pattern" in attributes :
                            warn(f"RAM pattern ignored, fill is used in slot {slot}/{subslot}")
                        params[1] = fill
                        params[2] |= 2
                        params[3] = mask & 0xFF
                        params[4] = mask >> 8
                add_block_type_to_file(address, typ, params, outfile, constants)
            else :
                warn(f"memory type {typ} unknown in slot {slot}/{subslot}") 
        
        if 'shared_memory' in block:
            (typ, attributes) = block.pop('shared_memory', (None, None))
            if typ == 'ROM' :
                ro = 1
            else:
                ro = 0

            if "offset" in attributes :
                offset = convert_to_int(attributes["offset"])
            else :
                offset = 0

            if "size" in attributes :
                size = convert_to_int(attributes["size"])
            else :
                warn(f"Error: missing attribut 'size' in shared_memory '{typ}' in slot {slot}/{subslot}") 
                return
            
            ref = 0

            if "slot" in attributes :
                ref = (convert_to_int(attributes["slot"]) & 3) << 4
            else :
                warn(f"Error: missing attribut 'slot' in shared_memory '{typ}' in slot {slot}/{subslot}") 
                return
            
            if "subslot" in attributes :
                ref = ref | ((convert_to_int(attributes["subslot"]) & 3) << 2)
            else :
                warn(f"Error: missing attribut 'subslot' in shared_memory '{typ}' in slot {slot}/{subslot}") 
                return
            
            if "block" in attributes :
                ref = ref | (convert_to_int(attributes["block"]) & 3)
            else :
                warn(f"Error: missing attribut 'block' in shared_memory  '{typ}' in slot {slot}/{subslot}") 
                return

            params[0] = ref
            params[1] = (offset // 16384) & 0xFF
            params[2] = (size // 16384) & 0xFF
            params[3] = ro
            add_block_type_to_file(address, "SHARED_MEM", params, outfile, constants)

        if 'mapper' in block:
            (typ, attributes) = block.pop('mapper', (None, None))
            if typ in constants['mapper'] :
                params[0] = constants['mapper'][typ]
                # mapper parameter (DRAM: first 16 KB page of the top 64 KB of the main RAM)
                if attributes and 'param' in attributes :
                    params[1] = (convert_to_int(attributes['param']) & 3) << 2
                # ROM behind the firmware switch: empty while the OSD switch is off (Sanyo PHC-77)
                if attributes and convert_to_int(attributes.get('firmware_switch', '0')) :
                    params[1] |= 0x20
                add_block_type_to_file(address, "MAPPER", params, outfile, constants)
            else :
                warn(f"Error: unknown mapper '{typ}' in slot {slot}/{subslot}")  
        
        if 'sram' in block:
            # battery-backed SRAM of the block's mapper (lookup_SRAM entry 3, saved with the machine)
            (value, attributes) = block.pop('sram', (None, None))
            size = None if value == 'SHARED' else convert_to_int(value)
            if value == 'SHARED':
                # size 0: the SRAM of an earlier block of the machine (FS-A1FM: two mappers, one SRAM)
                add_block_type_to_file(address, "SRAM", params, outfile, constants)
            elif size and size % 1024 == 0 and size // 1024 < 256:
                params[0] = size // 1024
                add_block_type_to_file(address, "SRAM", params, outfile, constants)
            else :
                print(f"Error: SRAM size '{value}' (1 kB units, below 256 kB) in slot {slot}/{subslot}")

        if 'cart' in block:
            (typ, attributes) = block.pop('cart', (None, None))
            value = None
            if typ == 'A' or typ == 'a' or typ == '0':
                value = 0
            elif typ == 'B' or typ == 'b' or typ == '1' :
                value = 1
            else :
                warn(f"Error: unknown identify CART '{typ}' in slot {slot}/{subslot}")

            if value is not None:
                params[0] = value
                add_block_type_to_file(address, "SLOT", params, outfile, constants)
        if 'device' in block:
            device = block.pop('device')
            if isinstance(device, tuple):
                device = [device]
            
            for (typ, attributes) in device:
                if typ in constants['device']:
                    
                    device_param = get_device_param(constants, typ, attributes)

                    params[0] = constants['device'][typ]
                    dev_blocks.append((slot, subslot, block['block_start'] & 3))
                    params[1] = device_param

                    add_block_type_to_file(address, "DEVICE", params, outfile, constants)

                    device_mask = None
                    device_port = None
                    if "mask" in attributes:
                        device_mask = convert_to_8bit(attributes['mask'])
                    if "port" in attributes:
                        device_port = convert_to_8bit(attributes['port'])
                        if device_mask is None:
                            device_mask = 0xFF  #Default value
                        params[0] = device_port
                        params[1] = device_mask
                        params[2] = device_param
                        add_block_type_to_file(address, "IO_DEVICE", params, outfile, constants)
                else :
                    warn(f"Error: unknown device '{typ}' in slot {slot}/{subslot}") 
        
        refs = block.pop('ref', [])
        if isinstance(refs, tuple):
            refs = [refs]
        for (typ, attributes) in refs:   # MEMORY and DEVICE of one block combine (FDC ROM + registers)
            if typ == "DEVICE" :
                if "to_block" in attributes :
                    value = convert_to_int(attributes["to_block"])
                    if value is not None:
                        params[0] = value & 3
                        if "slot" in attributes:      # device of a block in another slot (it must come first)
                            ref_slot = convert_to_int(attributes["slot"])
                            ref_subslot = convert_to_int(attributes.get("subslot", "0"))
                            params[1] = 0x80 | (ref_slot & 3) << 2 | (ref_subslot & 3)
                            if (ref_slot, ref_subslot, value & 3) not in dev_blocks:
                                warn(f"Error: reference in slot {slot}/{subslot} to a device in {ref_slot}/{ref_subslot} block {value & 3}, which is not defined before it")
                        add_block_type_to_file(address, "REF_DEV", params, outfile, constants)
                    else :
                        warn(f"Error: reference type '{typ}' value to_block is not integger in slot {slot}/{subslot}") 
                else :
                    warn(f"Error: reference type '{typ}' missing value to_block in slot {slot}/{subslot}") 
            elif typ == "MEMORY" :
                if "to_block" in attributes :
                    value = convert_to_int(attributes["to_block"])
                    if value is not None:
                        params[0] = value & 3
                        add_block_type_to_file(address, "REF_MEM", params, outfile, constants)
                    else :
                        warn(f"Error: reference type '{typ}' value to_block is not integger in slot {slot}/{subslot}") 
                else :
                    warn(f"Error: reference type '{typ}' missing value to_block in slot {slot}/{subslot}") 

            else :
                warn(f"Error: unknown reference type '{typ}' in slot {slot}/{subslot}") 
        
        
        del block['block_start']
        del block['block_count']
        if block:
            warn(f"Unknown block elements {block}")
        
        
 

      #  elif block['type'] == 'REF_DEV':
      #      print(f"slot {slot}/{subslot}")
      #      print(block)
      #      params[0] = block.get('block_ref', None)
           
      #  else:
      #      print(f"Error: unknown type '{block['type']}' in slot {slot}/{subslot}")

      #  data = struct.pack('BBBBBBBB', constants['conf']['BLOCK'], address, block_type, params[0], params[1], params[2], params[3], params[4])
      #  print(f"BLOCK: {constants['conf']['BLOCK']} {address:02X} {block_type:02X} {params[0]:02X} {params[1]:02X} {params[2]:02X} {params[3]:02X} {params[4]:02X} {block['type']} block_count: {block['count']}")
      #  outfile.write(data)

      #  if filename:
      #      with open(filename, 'rb') as source_file:
      #          data = source_file.read()
      #          outfile.write(data)
      #          current_size = len(data)
      #          padding_needed = ((current_size + 16383) // 16384) * 16384 - current_size
      #          if padding_needed > 0:
      #              outfile.write(b'\xff' * padding_needed)

def create_msx_config_subslot(slot, secondary, outfile, files_with_sha1, constants):
    """
    Writes the configuration for a subslot to the output file.

    :param slot: Slot number.
    :param secondary: Secondary slot configuration.
    :param outfile: Opened file object for writing.
    :param files_with_sha1: Dictionary of files with their SHA1 hashes.
    :param constants: Dictionary with configuration constants.
    """
    for subslot, subslot_data in secondary.items():
        if 'block' in subslot_data:
            create_msx_config_block(slot, subslot, subslot_data['block'], outfile, files_with_sha1, constants)

def create_msx_config_primary(primary, outfile, files_with_sha1, constants):
    """
    Writes the configuration for the primary slots to the output file.

    :param primary: Primary slot configuration.
    :param outfile: Opened file object for writing.
    :param files_with_sha1: Dictionary of files with their SHA1 hashes.
    :param constants: Dictionary with configuration constants.
    """
    for slot, slot_data in primary.items():
        if 'block' in slot_data:
            create_msx_config_block(slot, 0, slot_data['block'], outfile, files_with_sha1, constants)
        elif 'secondary' in slot_data:
            create_msx_config_subslot(slot, slot_data['secondary'], outfile, files_with_sha1, constants)

def create_msx_config_keyboard(layout, chars, outfile, constants):
    """
    Writes the keyboard tables to the output file. Every table is a KEYBOARD_LAYOUT record with the
    kind of the table in byte 1 and 512 bytes of data.

    A core without the character mode ignores the kind and loads every record as the positional
    table, the last one stays. So the character table (kind 1, in parts of 512 bytes) goes first
    and the positional table (kind 0) last: the same pack works on both cores.

    :param layout: Base64 encoded positional table (512 bytes)
    :param chars: Base64 encoded character table (tools/CreateKeyMap/core), or None
    :param outfile: Opened file object for writing.
    :param constants: Dictionary with configuration constants.
    """
    record = constants['conf']['KEYBOARD_LAYOUT']
    if not (layout and layout[0]):
        if chars and chars[0]:
            warn("kbd_chars without kbd_layout: the character table is left out")
        return
    pos = base64.b64decode(layout[0])
    if len(pos) != KBD_PART:
        raise ValueError(f"kbd_layout: {len(pos)} bytes, expected {KBD_PART}")
    if chars and chars[0]:
        data = base64.b64decode(chars[0])
        if not data or len(data) % 2 or len(data) > 4 * KBD_PART:
            raise ValueError(f"kbd_chars: {len(data)} bytes, expected an even number up to {4 * KBD_PART}")
        parts = (len(data) + KBD_PART - 1) // KBD_PART
        for i in range(parts):
            outfile.write(struct.pack('BBBBBBBB', record, KBD_KIND_CHARS, i, parts, 0, 0, 0, 0))
            outfile.write(data[i * KBD_PART:(i + 1) * KBD_PART].ljust(KBD_PART, b'\0'))
    outfile.write(struct.pack('BBBBBBBB', record, KBD_KIND_POSITIONAL, 0, 0, 0, 0, 0, 0))
    outfile.write(pos)

def create_msx_config_device(device, outfile, files_with_sha1, constants):
    for (device, parameters) in device :
        port = 0
        port_mask = 0
        rom_data = 0
        rom_size = 0
        rom_skip = 0
        param = 0
        filename = None
        
        if 'ROM_SHA1' in parameters :
            if parameters['ROM_SHA1'] not in files_with_sha1 :
                missing_rom(f"ROM SHA1 not found: {parameters['ROM_SHA1']} (device {device})",
                            f"{device} ROM  SHA1 {parameters['ROM_SHA1']}")
            else :
                filename = files_with_sha1[parameters['ROM_SHA1']]
            if filename:
                if 'rom_skip' in parameters : rom_skip  = convert_to_int(parameters['rom_skip'])
                rom_size = os.path.getsize(filename) - rom_skip
                if 'rom_size' in parameters : rom_size  = convert_to_int(parameters['rom_size'])

        # Device memory as a window into an existing block (shared_slot/subslot/block/offset/size):
        # byte 6 = 0x80 | slot<<4 | subslot<<2 | block, byte 7 = offset, byte 5 = size (16 kB units)
        shared_ref = 0
        shared_offset = 0
        if 'shared_slot' in parameters :
            for attr in ('shared_subslot', 'shared_block', 'shared_size') :
                if attr not in parameters :
                    raise Exception(f"Device '{device}': missing attribute '{attr}'")
            shared_ref = (0x80
                          | ((convert_to_int(parameters['shared_slot']) & 3) << 4)
                          | ((convert_to_int(parameters['shared_subslot']) & 3) << 2)
                          | (convert_to_int(parameters['shared_block']) & 3))
            shared_offset = convert_to_int(parameters.get('shared_offset', '0')) // 16384
            rom_size = convert_to_int(parameters['shared_size'])

        if 'mask'     in parameters : port_mask = convert_to_8bit(parameters['mask'])
        if 'port'     in parameters : port      = convert_to_8bit(parameters['port'])
        #if 'param'    in parameters : param     = convert_to_8bit(parameters['param'])
        
        param = get_device_param(constants, device, parameters)
        size = (rom_size + 16383) // 16384
        
        if device not in constants['device'] :
            warn(f"Device '{device}' nenalezeno. Zkontroluj device.json")
            continue       
        
        data = struct.pack('BBBBBBBB', constants['conf']['DEVICE'], constants['device'][device], port, port_mask, param, size, shared_ref, shared_offset & 0xFF)
        if debug_output:
            print(f"DEVIC: {constants['conf']['DEVICE']} {constants['device'][device]:02X} {port:02X} {port_mask:02X} {param:02X} {size:02X} {shared_ref:02X} {shared_offset & 0xFF:02X}")
        outfile.write(data)

        if filename:
            with open(filename, 'rb') as source_file:
                if rom_skip > 0:
                    source_file.seek(rom_skip)

                data = source_file.read(rom_size)
                outfile.write(data)
                current_size = len(data)
                padding_needed = ((current_size + 16383) // 16384) * 16384 - current_size
                if padding_needed > 0:
                    outfile.write(b'\xff' * padding_needed)
        


def create_msx_config(config, file_name, path, files_with_sha1, constants, outpt_dir):
    """
    Creates the MSX configuration file based on the parsed configuration data.
    The pack is built in memory and written only when nothing is missing.

    :param config: Parsed MSX configuration.
    :param file_name: Output file name.
    :param path: Output file path.
    :param files_with_sha1: Dictionary of files with their SHA1 hashes.
    :param constants: Dictionary with configuration constants.
    :return: Path of the written pack, None if it was not written.
    """
    file_path = os.path.join(outpt_dir, path, file_name + '.msx')
    outfile = io.BytesIO()
    dev_blocks.clear()

    try:
        create_msx_config_header(config, outfile)
        # <id> of the XML, else the XML file name: SRAM save file of the machine
        create_msx_config_id(config.get('id', (file_name, {}))[0], outfile, constants)
        # Devices with memory in a shared block go after the slots: the block must exist first
        devices = config.get('devices', [])
        create_msx_config_device([d for d in devices if 'shared_slot' not in d[1]], outfile, files_with_sha1, constants)
        create_msx_config_primary(config.get('primary', {}), outfile, files_with_sha1, constants)
        create_msx_config_device([d for d in devices if 'shared_slot' in d[1]], outfile, files_with_sha1, constants)
        create_msx_config_keyboard(config.get('kbd_layout', None), config.get('kbd_chars', None), outfile, constants)
    except Exception as e:
        pack_log['error'] = str(e)
        print(e)

    if pack_log['missing'] or 'error' in pack_log:
        # A pack from an earlier run must not stay behind
        if os.path.exists(file_path):
            os.remove(file_path)
        print(f"{file_name}: pack NOT written")
        return None

    os.makedirs(os.path.dirname(file_path), exist_ok=True)
    with open(file_path, 'wb') as f:
        f.write(outfile.getvalue())
    return file_path


def create_msx_conf(file_name, path, files_with_sha1, constants, outpt_dir, root_dir):
    """
    Parses the XML configuration file and creates the corresponding MSX configuration file.

    :param file_name: Input XML file name (without extension).
    :param path: Relative path to the XML file.
    :param files_with_sha1: Dictionary of files with their SHA1 hashes.
    :param constants: Dictionary with configuration constants.
    :return: Result of this machine for the report.
    """
    global pack_log
    pack_log = {'missing': [], 'warnings': []}
    name = os.path.normpath(os.path.join(path, file_name)).replace('\\', '/')
    file_path = os.path.join(root_dir, path, file_name + '.xml')
    written = None
    try:
        tree = ET.parse(file_path)
        root = tree.getroot()
        if root.tag != "msxConfig":
            print(f"File {file_path} is not a valid msxConfig XML. Skipping.")
            pack_log['error'] = 'not an msxConfig XML'
        else:
            config = parse_msx_config(root)
            print(file_name)
            written = create_msx_config(config, file_name, path, files_with_sha1, constants, outpt_dir)

    except (ET.ParseError, FileNotFoundError) as e:
        print(f"Error processing file {file_path}: {e}")
        pack_log['error'] = str(e)

    return {'name': name, 'written': written, **pack_log}


def write_report(results, report_path, args):
    """
    Writes a plain text report: which packs were created and which were not, and why.
    """
    ok = [r for r in results if r['written']]
    bad = [r for r in results if not r['written']]

    lines = [
        f"createComp report  {datetime.datetime.now():%Y-%m-%d %H:%M}",
        f"XML:    {args.xml_dir}",
        f"ROM:    {', '.join(args.rom_dir)}",
        f"Output: {args.output_dir}",
        '',
        f"Created: {len(ok)}",
        f"Not created: {len(bad)}",
        '',
        f"NOT CREATED ({len(bad)})",
        '',
    ]
    for r in bad:
        lines.append(f"  {r['name']}")
        lines += [f"      missing ROM: {m}" for m in r['missing']]
        if 'error' in r:
            lines.append(f"      error: {r['error']}")
    if not bad:
        lines.append('  none')

    lines += ['', f"CREATED ({len(ok)})", '']
    for r in ok:
        lines.append(f"  {r['name']}")
        lines += [f"      warning: {w}" for w in r['warnings']]
    if not ok:
        lines.append('  none')

    os.makedirs(os.path.dirname(os.path.abspath(report_path)), exist_ok=True)
    with open(report_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines) + '\n')


debug_output = False

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description="Process ROM and XML files")
    parser.add_argument('--rom-dir', type=str, action='append',
                        help=f'Path to the ROM files directory, may be repeated (default: {ROM_DIR})')
    parser.add_argument('--xml-dir', type=str, default=XML_DIR_COMP,
                        help='Path to the XML files directory (default: %(default)s)')
    parser.add_argument('--output-dir', type=str, default=DIR_SAVE,
                        help='Path to the output directory (default: %(default)s)')
    parser.add_argument('--report', type=str, default=None,
                        help=f'Text report of created and skipped packs (default: OUTPUT_DIR/{REPORT_NAME})')
    parser.add_argument('--debug', action='store_true', help='Debug output')

    args = parser.parse_args()
    args.rom_dir = args.rom_dir or [ROM_DIR]

    if args.debug:
        debug_output = True

    files_with_sha1 = find_files_with_sha1(args.rom_dir)
    constants = load_constants()

    xml_files = find_xml_files(args.xml_dir)

    outpt_dir = args.output_dir

    results = []
    for file_name, path in xml_files:
        results.append(create_msx_conf(file_name, path, files_with_sha1, constants, outpt_dir, args.xml_dir))

    report_path = args.report or os.path.join(outpt_dir, REPORT_NAME)
    write_report(results, report_path, args)
    created = sum(1 for r in results if r['written'])
    print(f"Created {created}, not created {len(results) - created}. Report: {report_path}")
