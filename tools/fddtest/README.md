# FDDTEST for MSX

**English** | [Česky](README.cs.md)

A test ROM for the core's floppy disk drive (FDD) and floppy disk controller (FDC). It works
with a test disk made by `make_images.py`.

The test disk carries:
- a descriptor (medium, geometry, scratch tracks);
- a pattern in every sector, from which the ROM can tell it read the right sector with the
  right contents.

The results go to the screen and into a protocol on the disk; `check_image.py` reads them on
a PC.

There are two test levels:
- **Level 1 (disk ROM):** reading, writing and write protection through the BIOS `PHYDIO`
  call. This is how software uses the disk. It works on every machine with a floppy drive.
- **Level 2 (controller):** the controller registers directly. It covers seek, index or
  rotation, reading IDs, sector reads and writes, reading a track, formatting, error states
  and timing.
  - WD2793 with the Philips/Sony, National, Canon, Sanyo, Toshiba or Victor glue (openMSX
    `connectionstyle`): tests W01–W23.
  - TC8566AF (Panasonic FS-A1F/FX/WX/WSX, turbo R) at 7FF8h, or 7FF2h on the turbo R:
    tests T01–T25.

## Build

```
sh tools/fddtest/build.sh
```

| File | Contents |
|---|---|
| `fddtest.rom` | 16 kB cartridge at 4000h, menu on keys 1–4 |
| `fddtest_auto.rom` | Runs level 1 and level 2 and writes the protocol, without keys (openMSX) |
| `fddtest_sim.rom` | The same with shorter loops (3 index rotations, fewer sectors) for the core simulation |
| `fddtest_720k.dsk`, `_640k`, `_360k`, `_320k` | Test disks (DSK) |
| `make_images.py` | Makes the test disks |
| `check_image.py` | Checks a disk image and prints its protocol on a PC |

The ROM is assembled with `pasmo.exe` 0.6.0 from `tools/vdptest`. The images are
made with Python 3 and no extra packages.

## Running

**FPGA:**
1. Load the FW pack and a machine pack with a floppy drive.
2. In the OSD, insert the test disk as **Mount Drive 1**.
   - The image must be writable. On a write protected image, levels 1 and 2 test only the
     write protection.
3. Load `fddtest.rom` as a ROM into **slot A** (OSD Slot1 = ROM).
   - A machine without its own controller has the FDC cartridge in slot A. Load the ROM into
     **slot B** instead (Slot2 = ROM).
4. After the reset, the ROM waits until the disk ROM is installed (hook `H.STKE`), then shows
   its menu.

On the Panasonic FS-A1F, hold Delete during the reset if the A1 Cockpit starts instead of
the ROM. On the Sanyo PHC-77 the OSD **Firmware switch** must be Off, otherwise the built-in
MSX-Write takes the `H.STKE` hook.

Single sided drives need a 360K or 320K disk. These are the Philips VG-8230/8235/8240, Sony
HB-701FD, Sanyo MPC-25FS, Spectravideo SVI-738 and Philips VY-0010. A double sided disk in
such a drive reports errors on side 1, as on a real machine.

**Menu:**

| Key | Action |
|---|---|
| 1 | Level 1 |
| 2 | Level 2 |
| 3 | Both levels, then write the protocol |
| 4 | Check after remount: the contents the last run (3) wrote into the scratch tracks |

**Checking that the writes reached the file on the SD card:**
1. Run 3.
2. In the OSD, eject and insert the same image again, or switch the core off and on.
3. Run 4.

Check 4 reads through the disk ROM what the drive loads again from the file, not what is
still in the track buffer.

**openMSX:**

```
openmsx -machine Philips_NMS_8245 -cart fddtest.rom -diska copy_of_fddtest_720k.dsk
```

**Simulation of the whole machine** (`rtl/tb/machine_boot_tb`):
- the screen goes to the log;
- `+dsk_out` saves the image with the writes.

```
wsl.exe -- env SIMARGS="+run_ms=120000 +fw=<CART_FW_EN.msx> +rom=tools/fddtest/fddtest_sim.rom +dsk_out=out.dsk" \
   bash rtl/tb/run_machine_boot.sh <Philips_NMS_8245.msx> <copy of fddtest_720k.dsk> "FDDTEST DONE"
```

Afterwards: `python tools/fddtest/check_image.py out.dsk`.

## Test disk

The image is a plain DSK of 80 tracks, with the geometry given by its size. `make_images.py`
makes the four sizes the core supports.

**Boot sector (LBA 0):**
- a valid BPB (MSX-DOS 1);
- `RET` at offset 1Eh, so the disk does not boot;
- from 100h, the descriptor:

| Offset | Contents |
|---|---|
| 100h | `FDDTEST1` |
| 108h | version (1) |
| 109h | medium: `D` DSK, `H` HFE, `K` DMK |
| 10Ah | tracks (80) |
| 10Bh | sides |
| 10Ch | sectors per track |
| 10Dh | media byte (F8h–FBh) |
| 10Eh | LBA of the protocol sector (2 bytes) |
| 110h | first scratch track (76), number of scratch tracks (4) |
| 112h | number of special tracks. From 120h, 4 bytes each: track, side, kind, parameter. Used by HFE and DMK; 0 for DSK. |
| 160h | ASCII description |

The ROM picks its expectations by medium:
- a DSK image keeps its geometry (512 bytes, sectors 1..spt). It does not keep a deleted data
  mark or a non-standard track format.
- HFE and DMK keep both.

**Other sectors:**
- An 8 byte header: `53h, track, side, sector, LBA (2 bytes), generation, A5h`.
- For i = 8..511, the byte `(seed + i) mod 256`, with the second half of the sector inverted.
- `seed = LBA_lo × 3 + LBA_hi × 11h + generation × 47h`.
- The original contents are generation 0.

**Scratch tracks 76–79** (the only tracks written):

| Track | Written by | State after run 3 |
|---|---|---|
| 76, side 0, sector 1 | protocol | protocol |
| 76 | L04 | side 0: sector 2 generation 2, sectors 3.. generation 1; side 1: generation 1 |
| 77 | W14–W16, T17–T19 | side 0: 1–2 gen. 1, 3 gen. 3, 4–5 gen. 4, 6.. gen. 1; side 1: gen. 1 |
| 78 | W18, W19, T21, T22 | side 0: generation 0 (written back after formatting) |
| 79 | W20, T23 | side 0: every sector filled with 50h + sector number |

**Protocol** (track 76, side 0, sector 1), in this order:
- `FDDTESTR`;
- version, medium, MSX version, controller type;
- write flags (bit 0 level 1, bit 1 level 2, bit 2 W14 or T17 wrote side 1 too);
- number of tests, number of failures, write protection;
- then 6 bytes per test: number, result (0 OK, 1 FAIL, 2 skipped, 3 INFO), value 1, value 2.

## Tests

A result line has these fields:
- number and name;
- `OK` / `FAIL` / `--` (skipped) / `INFO`;
- details: `st` = WD2793 status register in hex, `err` = number of errors.

Times are counted by a loop calibrated against VDP frames, so they do not depend on the CPU
speed.

**Level 1 (disk ROM, `PHYDIO`):**

| Test | What it checks |
|---|---|
| L01 WPCHK | Write protection: the protocol sector is written back unchanged. Error 0 means protected. |
| L02 READALL | Every sector outside the scratch tracks, one track side per call; time. |
| L03 RANDOM | 24 random sectors, one at a time (head movement). |
| L04 WRITE | A write across the end of a side in one call, then a single sector; read back; the neighbour is unchanged. On a protected disk: error 0 and the sector unchanged. |
| L08 CHECK | (key 4) State of the scratch tracks as the protocol says. |

**Level 2 (WD2793):**

| Test | What it checks | Expected |
|---|---|---|
| W01 RESTORE | Restore with verify | TRACK0, no error, track register 0 |
| W02 INDEX | Index period (10 rotations) and pulse width | 196–204 ms |
| W03 SEEK | Seek with verify 0 → 40 → 79, Step out / Step in with update | no error, track register |
| W04 SEEKEND | Seek with verify to track 80 (past the image) | seek error |
| W05 RADDR | Read Address over a rotation, both sides | C, H, N = 2, CRC, R in order 1..spt, sector register = C |
| W06 READ | Every sector of track 40, both sides | data as the pattern |
| W07 MREAD | Multi sector read from sector 1 | spt × 512 bytes, ends with record not found |
| W08 RNF | Sector spt + 1 | record not found without DRQ, after 4–5.5 rotations |
| W09 TRKREG | Track register one below the head | record not found |
| W10 SIDECMP | Side compare: S = 1 on side 0, then S = 0 | not found, then read |
| W11 LOST | Read with DRQ never served | Lost Data, ends with INTRQ |
| W12 FORCE | D0h within a read; D8h, then D0h | ends without busy; INTRQ set, then cleared |
| W13 SIDESW | A sector on side 0, then the time to the first ID on side 1 | INFO (time) |
| W14 WRSEC | Write every sector of track 77, read back, the neighbour unchanged | |
| W15 WRDEL | Write with a deleted data mark (A1h), read after the head came back | data; bit 5: DSK 0, HFE/DMK 1 |
| W16 MWRITE | Multi sector write of 2 sectors stopped by D0h | the third sector unchanged |
| W17 WPWRITE | (protected disk) Write Sector | bit 6, no data |
| W18 WTRACK | Write Track of a standard track, read the sectors, Read Address, Read Track | 6100–6400 bytes, spt IDs |
| W19 WTRKPLUS | Write Track with spt + 1 sectors | DSK: spt sectors, the extra one not found; HFE/DMK: spt + 1 |
| W20 FMTSTEP | Seek without verify, then Write Track at once | the drive has the track ready, the data match |
| W21 ROMWIN | (National) what 7FFAh returns after 5Ah was written to the sector register | INFO |
| W22 DSKCHG | (Philips/Sony, Canon, Toshiba) disk changed bit, read twice: Philips/Sony 7FFDh bit 2, Canon 7FFCh bit 4, Toshiba 7FF6h bit 0 | INFO |
| W23 CTRLREG | The glue's own registers: Philips/Sony side and drive register, National and Sanyo flags, Canon, Toshiba and Victor control readback, Victor system control 7FFDh | as in openMSX (other flag bits 1, 7FFDh bit 7 = 1, bit 6 = 0); values: last failing offset and value |

The checks of writes (W15, W18–W20) read only after the head moved to another track and came
back. They see what the medium stored, not what the drive still holds.

**Write Track and Lost Data:** only write protection counts as an error. Lost Data after Write
Track is recorded but is not an error (see openMSX below).

**Level 2 (TC8566AF):**

The controller runs in non-DMA mode: the ROM moves every byte itself, watching RQM and NDM in
the main status register. A read or write of a single sector ends with TC (terminal count,
control register 1). A seek ends when Sense Interrupt Status shows the seek end, as in the
disk ROMs. `st` = ST0 ST1 ST2 of the result in hex.

| Test | What it checks | Expected |
|---|---|---|
| T01 RECAL | Recalibrate, then Sense Interrupt Status; a Recalibrate steps out at most 77 times, so above track 77 it ends with EC and the tester repeats it once (every other recalibration too) | ST0 20h, PCN 0; time |
| T02 DRVST | Sense Drive Status at track 0 and track 5 | ST3: ready, track 0 only at track 0; write protection taken from it |
| T03 ROTATE | Read Data of sector spt + 1, back to back; each ends at the second index pulse | 196–204 ms per rotation |
| T04 SEEK | Seek 0 → 40 → 79 → 40, Read ID after each | ST0 20h, PCN, C of the ID = track |
| T05 SEEKEND | Seek to track 80 (past the image), Read ID | IC 01, MA (no ID) |
| T06 READID | Read ID over a rotation on track 40, both sides | C, H, N = 2, R in order 1..spt |
| T07 READ | Every sector of track 40, both sides, with TC | data as the pattern, IC 00 |
| T08 MREAD | Read Data of sectors 1..spt without TC | spt × 512 B, then IC 01 with EN (end of cylinder) |
| T09 MTREAD | Multi track read (MT) from side 0 sector 1, without TC | side 0, then side 1, IC 01 with EN |
| T10 RDTRACK | Read Track (read diagnostic) of track 40 | sectors 1..spt from the index, ST1 only EN |
| T11 RNF | Read Data of sector spt + 1 | IC 01 with ND after 190–420 ms, no data |
| T12 HEADCMP | H = 1 on side 0, H = 0 on side 1, then H = 1 on side 1 | not found, not found, read |
| T13 WRONGCYL | Read Data with C = track − 1 | IC 01, ND, ST2 WC (wrong cylinder) |
| T14 OVERRUN | Read Data, the first byte not taken for 2 frames | IC 01 with OR |
| T15 INVALID | Sense Interrupt Status with nothing pending; command 00h | one result byte 80h each |
| T16 SIDESW | A sector on side 0, then the time to the first ID on side 1 | INFO (time) |
| T17 WRSEC | Write every sector of track 77, read back, the neighbour unchanged | |
| T18 WRDEL | Write Deleted Data, read (SK = 0) after the head came back | data; ST2 CM: DSK 0, HFE/DMK 1 |
| T19 MWRITE | Write Data of sectors 4 and 5 (EOT spt), TC after 1024 bytes | IC 00, R = 6, sector 6 unchanged |
| T20 WPWRITE | (protected disk) Write Data | IC 01 with NW |
| T21 FORMAT | Format track 78, read the sectors and the IDs | every sector filled, spt IDs |
| T22 FMTPLUS | Format with spt + 1 sectors | DSK: spt sectors, the extra one not found; HFE/DMK: spt + 1 |
| T23 FMTSTEP | Recalibrate, seek and format at once | the drive has the track ready, the data match |
| T24 WINDOW | The register window xFF0h–xFFFh without the FDC registers | xFFCh–xFFFh = FCh FCh FFh 3Fh, the rest FFh (xFF0h shown only) |
| T25 DSKCHG | (turbo R) 7FF1h, read twice | INFO |

The checks of writes (T18, T21–T23) also read only after the head moved away and came back.

## openMSX differences

With a 720K or 360K image in openMSX (2026), three tests fail (W04, W10, W11) because openMSX
does not emulate these things. Two more differences are worked around by the test, or show
only with 8 sectors per track:

| Test | openMSX |
|---|---|
| W04 SEEKEND | No verify after a seek (`WD2793.cc`: "TODO verify sequence"), so a seek error never comes. |
| W10 SIDECMP | No side compare (C flag): the sector is found with S = 1 too. |
| W11 LOST | A DRQ that is never served keeps the command running forever; Lost Data is set only on a late read. The test stops the command with D0h after 6 s. |
| Write Track | Sets Lost Data after every `F7` (CRC). |
| 640K, 320K | A track of a DSK image always has 9 sectors (`SectorBasedDisk::readTrack`), so an 8 sector disk does not pass level 2. |

openMSX also keeps a written track in its own cache until the head moves. Until then, a
deleted data mark and a non-standard track format show even on a DSK image. This is why the
tests check only after the head came back.

**National, 7FC0h–7FFFh (W21):** here openMSX shows ROM, because its controller registers
are only in 7F80h–7FBFh. The core shows the WD2793 registers. The National disk ROM has FFh
in this area.

**TC8566AF:** on the FS-A1F and the FS-A1GT with a 720K image, seven tests fail in openMSX:

| Test | openMSX |
|---|---|
| T08 MREAD | Without TC the command ends at EOT with IC 00, without EN. |
| T09 MTREAD | No multi track: only side 0 is read. |
| T10 RDTRACK | Read Track (read diagnostic) is not emulated, the command ends at once. |
| T11 RNF, T13 WRONGCYL | A sector that is not on the track gives MA instead of ND, and no WC. |
| T15 INVALID | An invalid command has no result. Sense Interrupt Status returns ST0 and PCN even with nothing pending. |
| T18 WRDEL | Write Deleted Data is not emulated. Sector 3 of track 77 then stays generation 1, and `check_image.py` reports it. |

In T14 OVERRUN, openMSX still gives one byte after the pause, then sets OR.
