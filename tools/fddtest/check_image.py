#!/usr/bin/env python3
# FDDTEST image check: what fddtest.rom left in a test disk image.
#
# Copyright (c) 2026 Molekula
# SPDX-License-Identifier: GPL-3.0-or-later
#
#   python check_image.py <image.dsk>
#
# Prints the protocol sector (tests and results of the last run that wrote it) and checks
# every sector: outside the scratch tracks the original pattern (generation 0), in the
# scratch tracks the state the last run left (README.md, "Test disk"). Exit code 1 when a
# sector differs.

import struct
import sys

import make_images as mi

RESULTS = ["OK", "FAIL", "--", "INFO"]
GLUES = ["unknown", "WD2793 Philips/Sony", "WD2793 National", "TC8566AF 7FF8", "TC8566AF 7FF2",
         "WD2793 Canon", "WD2793 Sanyo", "WD2793 Toshiba", "WD2793 Victor"]
NAMES = {
    0x01: "WPCHK", 0x02: "READALL", 0x03: "RANDOM", 0x04: "WRITE", 0x08: "CHECK",
    0x21: "RESTORE", 0x22: "INDEX", 0x23: "SEEK", 0x24: "SEEKEND", 0x25: "RADDR",
    0x26: "READ", 0x27: "MREAD", 0x28: "RNF", 0x29: "TRKREG", 0x2A: "SIDECMP",
    0x2B: "LOST", 0x2C: "FORCE", 0x2D: "SIDESW", 0x2E: "WRSEC", 0x2F: "WRDEL",
    0x30: "MWRITE", 0x31: "WPWRITE", 0x32: "WTRACK", 0x33: "WTRKPLUS", 0x34: "FMTSTEP",
    0x35: "ROMWIN", 0x36: "DSKCHG", 0x37: "CTRLREG",
    0x41: "RECAL", 0x42: "DRVST", 0x43: "ROTATE", 0x44: "SEEK", 0x45: "SEEKEND",
    0x46: "READID", 0x47: "READ", 0x48: "MREAD", 0x49: "MTREAD", 0x4A: "RDTRACK",
    0x4B: "RNF", 0x4C: "HEADCMP", 0x4D: "WRONGCYL", 0x4E: "OVERRUN", 0x4F: "INVALID",
    0x50: "SIDESW", 0x51: "WRSEC", 0x52: "WRDEL", 0x53: "MWRITE", 0x54: "WPWRITE",
    0x55: "FORMAT", 0x56: "FMTPLUS", 0x57: "FMTSTEP", 0x58: "WINDOW", 0x59: "DSKCHG",
}

# final state of the scratch tracks (as FINAL in fddtest.asm): PFLAGS bit, track - first
# scratch track, side, first sector, last sector (0 = spt), kind, value
FINAL = [
    (1, 0, 0, 2, 2, "gen", 2),
    (1, 0, 0, 3, 0, "gen", 1),
    (1, 0, 1, 1, 0, "gen", 1),
    (2, 1, 0, 1, 2, "gen", 1),
    (2, 1, 0, 3, 3, "gen", 3),
    (2, 1, 0, 4, 5, "gen", 4),
    (2, 1, 0, 6, 0, "gen", 1),
    (4, 1, 1, 1, 0, "gen", 1),
    (2, 2, 0, 1, 0, "gen", 0),
    (2, 3, 0, 1, 0, "fill", 0x50),
]


def main():
    if len(sys.argv) != 2:
        print(__doc__ or "usage: check_image.py <image.dsk>")
        return 2
    img = open(sys.argv[1], "rb").read()
    boot = img[:512]
    d = 0x100
    if boot[d:d + 8] != mi.MAGIC:
        print("not an FDDTEST disk (no descriptor in the boot sector)")
        return 2
    medium, tracks, sides, spt, media = boot[d + 9], boot[d + 10], boot[d + 11], boot[d + 12], boot[d + 13]
    prot = struct.unpack_from("<H", boot, d + 14)[0]
    scr, scn = boot[d + 16], boot[d + 17]
    if medium != mi.MEDIUM_DSK:
        print(f"medium {chr(medium)}: only DSK images can be read here yet")
        return 2
    print(f"DSK {tracks}x{sides}x{spt} media {media:02X}, scratch tracks {scr}..{scr + scn - 1}, protocol LBA {prot}")

    def sector(track, side, sec):
        lba = mi.lba_of(track, side, sec, sides, spt)
        return lba, img[lba * 512:(lba + 1) * 512]

    # protocol
    _, p = sector(scr, 0, 1)
    pflags = 0
    if p[:8] == b"FDDTESTR":
        ver, med, mver, glue, pflags, ntest, nfail, wprot = p[8:16]
        print(f"protocol: medium {chr(med)}, MSX version {mver}, {GLUES[glue] if glue < len(GLUES) else glue}, "
              f"flags {pflags:02X}, write protected {wprot}, tests {ntest}, failed {nfail}")
        for i in range(min(ntest, 64)):
            tid, res, v1, v2 = struct.unpack_from("<BBHH", p, 16 + 6 * i)
            lvl, num = ("L", tid) if tid < 0x20 else ("W", tid - 0x20) if tid < 0x40 else ("T", tid - 0x40)
            print(f"  {lvl}{num:02d} {NAMES.get(tid, '?'):9s} {RESULTS[res] if res < 4 else res:5s} {v1:6d} {v2:6d}")
    else:
        print("protocol: none (the run did not write it, or the disk is protected)")

    # every sector
    expect = {}
    for bit, toff, side, first, last, kind, val in FINAL:
        if not pflags & bit or side >= sides:
            continue
        for sec in range(first, (last or spt) + 1):
            expect[(scr + toff, side, sec)] = (kind, val)
    bad = 0
    for track in range(tracks):
        for side in range(sides):
            for sec in range(1, spt + 1):
                lba, data = sector(track, side, sec)
                if lba == 0 or (track, side, sec) == (scr, 0, 1):
                    continue
                kind, val = expect.get((track, side, sec), ("gen", 0))
                if scr <= track < scr + scn and (track, side, sec) not in expect:
                    continue        # scratch sector the last run did not define
                want = mi.pattern(lba, track, side, sec, val) if kind == "gen" else bytes([(val + sec) & 0xFF]) * 512
                if data != want:
                    bad += 1
                    if bad <= 20:
                        print(f"  differs: track {track} side {side} sector {sec} (LBA {lba}), expected {kind} {val:02X}")
    print(f"sectors differing: {bad}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
