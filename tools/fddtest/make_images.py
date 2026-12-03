#!/usr/bin/env python3
# FDDTEST test disk images.
#
# Copyright (c) 2026 Molekula
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Writes test disks for fddtest.rom: every sector carries a pattern the ROM can check, the boot
# sector carries a descriptor (medium, geometry, scratch tracks, protocol sector) so the ROM
# knows what it tests. The layout is described in README.md ("Test disk").
#
#   python make_images.py [outdir]          all DSK images (720K, 640K, 360K, 320K)
#
# The module is also imported by check_image.py (pattern, descriptor, image reading).

import os
import struct
import sys

MAGIC = b"FDDTEST1"
VERSION = 1
TRACKS = 80
SCRATCH_FIRST = 76          # tracks 76..79 may be written by the tester
SCRATCH_COUNT = 4

# medium codes in the descriptor
MEDIUM_DSK = ord("D")
MEDIUM_HFE = ord("H")
MEDIUM_DMK = ord("K")

# MSX-DOS 1 media: size -> (sides, sectors per track, media byte, sectors per FAT)
GEOMETRIES = {
    "720k": (2, 9, 0xF9, 3),
    "640k": (2, 8, 0xFB, 2),
    "360k": (1, 9, 0xF8, 2),
    "320k": (1, 8, 0xFA, 1),
}


def lba_of(track, side, sector, sides, spt):
    return (track * sides + side) * spt + sector - 1


def pattern(lba, track, side, sector, gen):
    """Sector contents: 8 byte header, then a counting sequence seeded by lba and generation;
    the second half inverted (catches a swapped or shifted half)."""
    head = bytes([0x53, track, side, sector, lba & 0xFF, lba >> 8, gen, 0xA5])
    seed = (lba * 3 + (lba >> 8) * 0x11 + gen * 0x47) & 0xFF
    body = bytearray()
    for i in range(8, 512):
        v = (seed + i) & 0xFF
        body.append(v ^ 0xFF if i >= 256 else v)
    return head + bytes(body)


def boot_sector(sides, spt, media, spf, medium, specials=(), text=""):
    total = TRACKS * sides * spt
    b = bytearray(512)
    b[0:3] = b"\xEB\xFE\x90"
    b[3:11] = b"FDDTEST "
    struct.pack_into("<HBHBHHBHHHH", b, 11,
                     512,        # bytes per sector
                     2,          # sectors per cluster
                     1,          # reserved sectors
                     2,          # FATs
                     112,        # root entries
                     total,
                     media,
                     spf,
                     spt,
                     sides,
                     0)          # hidden sectors
    b[0x1E] = 0xC9               # boot code: RET (the disk is not bootable)
    d = 0x100
    b[d:d + 8] = MAGIC
    b[d + 8] = VERSION
    b[d + 9] = medium
    b[d + 10] = TRACKS
    b[d + 11] = sides
    b[d + 12] = spt
    b[d + 13] = media
    struct.pack_into("<H", b, d + 14, lba_of(SCRATCH_FIRST, 0, 1, sides, spt))   # protocol
    b[d + 16] = SCRATCH_FIRST
    b[d + 17] = SCRATCH_COUNT
    b[d + 18] = len(specials)
    for i, (trk, sd, kind, par) in enumerate(specials[:16]):
        b[0x120 + 4 * i: 0x124 + 4 * i] = bytes([trk, sd, kind, par])
    t = text.encode("ascii")[:0x8F]
    b[0x160:0x160 + len(t)] = t
    return bytes(b)


def make_dsk(name):
    sides, spt, media, spf = GEOMETRIES[name]
    img = bytearray(boot_sector(sides, spt, media, spf, MEDIUM_DSK,
                                text=f"FDDTEST {name.upper()} DSK, 80 tracks, {sides} side(s), {spt} sectors"))
    for track in range(TRACKS):
        for side in range(sides):
            for sector in range(1, spt + 1):
                lba = lba_of(track, side, sector, sides, spt)
                if lba:
                    img += pattern(lba, track, side, sector, 0)
    assert len(img) == TRACKS * sides * spt * 512
    return bytes(img)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    os.makedirs(out, exist_ok=True)
    for name in GEOMETRIES:
        path = os.path.join(out, f"fddtest_{name}.dsk")
        with open(path, "wb") as f:
            f.write(make_dsk(name))
        print(path)


if __name__ == "__main__":
    main()
