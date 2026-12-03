#!/usr/bin/env python3
"""Labels of the LED overlay: writes the ROM between BEGIN / END in led_overlay.sv.

ROM word per column of a 256 pixel line: {in a label box, LED (3 bits, 7 = none), rows 7..0};
row 0 is the empty row above the text, rows 1..7 the 5 x 7 font. Each label has its own box,
drawn only while its LED is lit; the first box starts at column X0.
The order of the LEDs is the 'on' vector of led_overlay.sv.

    python3 rtl/led_overlay_gen.py            (--print: show the bar as text)
"""
import os, re, sys

LABELS = ['FDD', 'CAPS', 'KANA', 'PAUSE', 'TURBO', 'R800']
MARGIN = 2                      # empty columns at both ends of a label box
SPACE = 2                       # columns between two boxes (picture)
X0 = 4                          # first column of the bar

FONT = {                        # 5 x 7, rows top to bottom, MSB = left column
    'A': ['01110', '10001', '10001', '11111', '10001', '10001', '10001'],
    'B': ['11110', '10001', '10001', '11110', '10001', '10001', '11110'],
    'C': ['01110', '10001', '10000', '10000', '10000', '10001', '01110'],
    'D': ['11110', '10001', '10001', '10001', '10001', '10001', '11110'],
    'E': ['11111', '10000', '10000', '11110', '10000', '10000', '11111'],
    'F': ['11111', '10000', '10000', '11110', '10000', '10000', '10000'],
    'K': ['10001', '10010', '10100', '11000', '10100', '10010', '10001'],
    'N': ['10001', '11001', '10101', '10011', '10001', '10001', '10001'],
    'O': ['01110', '10001', '10001', '10001', '10001', '10001', '01110'],
    'P': ['11110', '10001', '10001', '11110', '10000', '10000', '10000'],
    'R': ['11110', '10001', '10001', '11110', '10100', '10010', '10001'],
    'S': ['01111', '10000', '10000', '01110', '00001', '00001', '11110'],
    'T': ['11111', '00100', '00100', '00100', '00100', '00100', '00100'],
    'U': ['10001', '10001', '10001', '10001', '10001', '10001', '01110'],
    '0': ['01110', '10001', '10011', '10101', '11001', '10001', '01110'],
    '8': ['01110', '10001', '10001', '01110', '10001', '10001', '01110'],
}

def columns():
    cols = []
    for n, label in enumerate(LABELS):
        if n:
            cols += [(7, 0)] * SPACE
        cols += [(n, 0)] * MARGIN
        for ch in label:
            g = FONT[ch]
            for c in range(5):
                bits = 0
                for r in range(7):
                    if g[r][c] == '1':
                        bits |= 1 << (r + 1)
                cols.append((n, bits))
            cols.append((n, 0))                                 # gap after the character
        cols = cols[:-1] + [(n, 0)] * MARGIN                    # no gap after the last one
    assert X0 + len(cols) <= 256
    return cols

def word(c):                    # c = (LED, bits) of a bar column
    return 0x800 | c[0] << 8 | c[1]

def block(cols):
    out = ['    // BEGIN labels: led_overlay_gen.py, do not edit.',
           '    (* romstyle = "M10K" *) logic [11:0] rom_q;',
           '    logic [7:0] rom_a;',
           '    always_ff @(posedge clk)',
           '        case (rom_a)']
    for i, c in enumerate(cols):
        out.append("            8'd%d: rom_q <= 12'h%03X;" % (X0 + i, word(c)))
    out += ["            default: rom_q <= 12'h700;",
            '        endcase',
            '    // END labels']
    return '\n'.join(out) + '\n'

def main():
    cols = columns()
    if '--print' in sys.argv:
        for r in range(8):
            print(''.join('#' if b >> r & 1 else '.' for _, b in cols))
        print(''.join(' ' if led == 7 else str(led) for led, _ in cols))
        return
    if '--mem' in sys.argv:                                     # for the testbench ($readmemh)
        for i in range(X0):
            print('700')
        for c in cols:
            print('%03X' % word(c))
        return
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'led_overlay.sv')
    s = open(p, encoding='utf-8', newline='').read()
    nl = '\r\n' if '\r\n' in s else '\n'
    s = s.replace('\r\n', '\n')
    s, n = re.subn(r'    // BEGIN labels:.*?    // END labels\n', lambda m: block(cols), s, flags=re.S)
    assert n == 1
    open(p, 'w', encoding='utf-8', newline='').write(s.replace('\n', nl))
    print('%s: %d columns' % (p, len(cols)))

main()
