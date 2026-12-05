; FDDTEST for MSX - floppy disk drive and controller test
;
; Copyright (c) 2026 Molekula
; SPDX-License-Identifier: GPL-3.0-or-later
;
; 16 kB cartridge ROM at 4000h. INIT only hooks H.STKE, the tests start when every ROM (the
; disk ROM too) is initialised. Drive A must hold a test disk of make_images.py: the boot
; sector carries a descriptor (medium DSK / HFE / DMK, geometry, scratch tracks, protocol
; sector), every other sector a pattern of (track, side, sector, generation). README.md.
;
;   level 1  through the disk ROM (BIOS PHYDIO): read, write, write protection
;   level 2  the controller registers directly. WD2793 (glue Philips/Sony, National, Canon,
;            Sanyo, Toshiba or Victor): restore, seek, index, read address, read/write
;            sector, read/write track, record not found, lost data, force interrupt, side
;            switch, format after a step, the glue's own registers.
;            TC8566AF (7FF8h or turbo R 7FF2h): recalibrate, seek, rotation, read ID, read
;            / write data, multi sector and multi track, read track, no data, head and
;            cylinder compare, overrun, invalid command, format, register window
;   check    after the image was mounted again: what the last run wrote is in the image
;
; Writes go only to the scratch tracks (76..79). The results go to the screen and to the
; protocol sector (track 76, side 0, sector 1), check_image.py reads them on a PC.
;
; Level 2 runs with interrupts off from code copied to RAM at 8000h: the controller
; registers are in the disk ROM page (4000h-7FFFh), where this ROM is. Times are counted
; by a polling loop calibrated against VDP frames (independent of the CPU speed).
;
; Build: build.sh (pasmo). --equ AUTO=1 runs everything without keys; --equ SIM=1 also
; shortens the long loops (core simulation: about 13 min per MSX second).

        IFNDEF  SIM
SIM     EQU     0               ; shorter run for the core simulation (implies AUTO)
        ENDIF
        IFNDEF  AUTO
AUTO    EQU     SIM
        ENDIF
        IF      SIM
NREV    EQU     3               ; W02 rotations
NRAND   EQU     4               ; L03 sectors
NRSEC   EQU     3               ; W06 sectors per side
        ELSE
NREV    EQU     10
NRAND   EQU     24
NRSEC   EQU     0               ; 0 = spt
        ENDIF

; ------------------------------------------------------------------------- BIOS
RDSLT   EQU     000Ch
WRSLT   EQU     0014h
ENASLT  EQU     0024h
IDBYT1  EQU     002Bh           ; bit 7: 1 = 50 Hz
MSXVER  EQU     002Dh
INITXT  EQU     006Ch
CHGET   EQU     009Fh
CHPUT   EQU     00A2h
ERAFNK  EQU     00CCh
PHYDIO  EQU     0144h
LINL40  EQU     0F3AEh
DRVTBL  EQU     0FB21h
EXPTBL  EQU     0FCC1h
JIFFY   EQU     0FC9Eh
HSTKE   EQU     0FEDAh

; ------------------------------------------------------------------------- RAM (page 2)
RAMCODE EQU     8000h           ; code copied from RAMSRC
V       EQU     8C00h           ; variables
OWNSLT  EQU     V+0
DSLOT   EQU     V+1             ; slot of the disk interface
GLUE    EQU     V+2             ; G_xxx
NDRV    EQU     V+3
FREQ    EQU     V+4             ; 1 = 50 Hz
MVER    EQU     V+5
WPROT   EQU     V+6             ; 1 = write protected
DMED    EQU     V+7             ; descriptor: medium, tracks, sides, sectors, media byte
DTRK    EQU     V+8
DSID    EQU     V+9
DSPT    EQU     V+10
DMEDIA  EQU     V+11
DPROT   EQU     V+12            ; word, protocol sector
DSCR    EQU     V+14            ; first scratch track
DSCN    EQU     V+15
REGB    EQU     V+16            ; word, register base (GLTAB, TC8566AF 7FF8h / 7FF2h)
FLAGO   EQU     V+18            ; offset of the DRQ / INTRQ register from REGB
VSIDE   EQU     V+19
VMOT    EQU     V+20
XCMD    EQU     V+21            ; RXFER / RTCMD parameters and results
XDIR    EQU     V+22
XBUF    EQU     V+23
XLEN    EQU     V+25
XSTOP   EQU     V+27
XFILL   EQU     V+28
XSTAT   EQU     V+29
XPTR    EQU     V+30
XREM    EQU     V+32
XTOUT   EQU     V+34
XTOC    EQU     V+35
XTO     EQU     V+36
XOVF    EQU     V+37
TADDR   EQU     V+38            ; timed wait: address, mask, value, jump on zero
TMASK   EQU     V+40
TVAL    EQU     V+41
TJPZ    EQU     V+42
TFRM    EQU     V+43            ; word, frames left
TCNT    EQU     V+45            ; 3 bytes, loop iterations
TEVT    EQU     V+48            ; 0 hit, 1 timeout
IPF     EQU     V+49            ; word, iterations per frame
VZERO   EQU     V+51
NTEST   EQU     V+52
NFAIL   EQU     V+53
TNUM    EQU     V+54
LCG     EQU     V+55            ; word
Q32     EQU     V+57            ; 4 bytes
A32     EQU     V+61            ; 4 bytes
T0      EQU     V+65            ; 3 bytes
T1      EQU     V+68            ; 3 bytes
TMPW    EQU     V+71            ; word
PFLAGS  EQU     V+73            ; bit 0 level 1 wrote, bit 1 level 2 wrote, bit 2 W14 side 1
CTRK    EQU     V+74            ; current track, side, sector, generation
CSID    EQU     V+75
CSEC    EQU     V+76
CGEN    EQU     V+77
ERRS    EQU     V+78            ; word
CNT2    EQU     V+80            ; word
JIF0    EQU     V+82            ; word
FTX     EQU     V+84            ; word, frame time in us
RV1     EQU     V+86
RV2     EQU     V+88
RRES    EQU     V+90
BR      EQU     V+91            ; track builder: sector, fill, gap 3, sectors
BFILL   EQU     V+92
BGAP3   EQU     V+93
BNSEC   EQU     V+94
TMPB    EQU     V+95
MAXR    EQU     V+96
T2      EQU     V+97            ; 3 bytes
LOOPN   EQU     V+100
RMAX2   EQU     V+101
WTLOST  EQU     V+102           ; 04h: a write track ended with lost data
ELOG    EQU     V+180h          ; last 16 errors: caller, test, track, sector, side (diagnosis)
IDS     EQU     V+104           ; 16 x 6 bytes, read address results
KCB     EQU     V+0C8h          ; TC8566AF: command bytes (9)
KCL     EQU     V+0D1h          ; command length
KRB     EQU     V+0D2h          ; result bytes (8)
KRN     EQU     V+0DAh          ; result bytes read
KERR    EQU     V+0DBh          ; 1 no RQM for a command byte, 2 command refused, 3 no result
KOVN    EQU     V+0DCh          ; word, bytes after XLEN (dropped / filled)
KCV     EQU     V+0DEh          ; C, H, EOT of the next read / write command
KHV     EQU     V+0DFh
KEOT    EQU     V+0E0h
IPF2    EQU     V+0E1h          ; word, sense interrupt loops per frame
KT1     EQU     V+0E3h          ; 2 bytes
FXOR    EQU     V+0E5h          ; WD2793 flags XOR this = active high (GLTAB)
FDRQM   EQU     V+0E6h          ; WD2793 DRQ bit in the flags, INTRQ is the other of 80h / 40h
W23O    EQU     V+0E7h          ; W23: offset, value read, last failing offset and value
W23V    EQU     V+0E8h
W23FO   EQU     V+0E9h
W23FV   EQU     V+0EAh
RESTAB  EQU     V+200h          ; 64 x 6 bytes: id, result, value 1, value 2
BUFT    EQU     9000h           ; 4608 bytes: a track of 9 sectors (level 1: up to BE00h)
BUFB    EQU     0A200h          ; 7168 bytes: read / write track
BUFBL   EQU     7168
BUFS    EQU     0BE00h          ; 512 bytes: expected sector

G_NONE  EQU     0
G_PHI   EQU     1               ; WD2793, Philips / Sony glue, 7FF8h
G_NAT   EQU     2               ; WD2793, National glue, 7FB8h
G_TC8   EQU     3               ; TC8566AF, 7FF8h
G_TC2   EQU     4               ; TC8566AF, 7FF2h (turbo R)
G_CAN   EQU     5               ; WD2793, Canon glue, 7FF8h
G_SAN   EQU     6               ; WD2793, Sanyo glue, 7FF8h
G_TOS   EQU     7               ; WD2793, Toshiba glue, 7FF0h
G_VIC   EQU     8               ; WD2793, Victor glue, 7FF8h

R_OK    EQU     0
R_FAIL  EQU     1
R_SKIP  EQU     2
R_INFO  EQU     3

; ------------------------------------------------------------------------- header
        ORG     4000h
        DB      "AB"
        DW      INIT
        DW      0, 0, 0
        DS      6, 0

; Own slot (page 1) into H.STKE: the BIOS calls it when every ROM is initialised.
INIT:   IN      A,(0A8h)
        RRCA
        RRCA
        AND     3
        LD      C,A
        LD      B,0
        LD      HL,EXPTBL
        ADD     HL,BC
        LD      A,(HL)
        AND     80h
        JR      Z,INIT1
        OR      C
        LD      C,A
        INC     HL
        INC     HL
        INC     HL
        INC     HL
        LD      A,(HL)
        AND     0Ch
INIT1:  OR      C
        LD      (HSTKE+1),A
        LD      HL,MAIN
        LD      (HSTKE+2),HL
        LD      A,0C9h
        LD      (HSTKE+4),A
        LD      A,0F7h
        LD      (HSTKE),A
        RET

; ------------------------------------------------------------------------- main
MAIN:   LD      A,(HSTKE+1)
        LD      B,A
        LD      A,0C9h
        LD      (HSTKE),A
        LD      HL,V
        LD      DE,V+1
        LD      BC,03FFh
        LD      (HL),0
        LDIR
        LD      A,(HSTKE+1)
        LD      (OWNSLT),A
        LD      HL,RAMSRC
        LD      DE,RAMCODE
        LD      BC,RAMEND-RAMSRC
        LDIR
        LD      A,(MSXVER)
        LD      (MVER),A
        LD      A,(IDBYT1)
        RLCA
        AND     1
        LD      (FREQ),A
        LD      HL,16688                ; NTSC frame 16.688 ms
        JR      Z,MAIN1
        LD      HL,19937                ; PAL frame 19.937 ms
MAIN1:  LD      (FTX),HL
        LD      HL,1234h
        LD      (LCG),HL
        EI
        LD      A,40
        LD      (LINL40),A
        CALL    INITXT
        CALL    ERAFNK
        LD      HL,S_TITLE
        CALL    PRSTR
        CALL    FINDFDC
        JR      NZ,MAIN2
        LD      HL,S_NOFDC
        CALL    PRSTR
        JP      STOP
MAIN2:  CALL    DETGLUE
        CALL    PRINFO
        CALL    RDDESC
        JR      Z,MAIN3
        LD      HL,S_NODESC
        CALL    PRSTR
        IF      AUTO
        JP      STOP
        ELSE
        CALL    CHGET
        JR      MAIN2
        ENDIF
MAIN3:  CALL    PRDESC
        IF      AUTO
        CALL    RUNALL
        LD      HL,S_DONE
        CALL    PRSTR
        CALL    SUMMARY
        JP      STOP
        ELSE
MENU:   LD      HL,S_MENU
        CALL    PRSTR
MENU1:  CALL    CHGET
        CP      '1'
        JR      Z,MENUL1
        CP      '2'
        JR      Z,MENUL2
        CP      '3'
        JR      Z,MENUA
        CP      '4'
        JR      Z,MENUP
        JR      MENU1
MENUL1: CALL    RESCLR
        CALL    RUNL1
        JR      MENUE
MENUL2: CALL    RESCLR
        CALL    RUNL2
        JR      MENUE
MENUA:  CALL    RUNALL
        JR      MENUE
MENUP:  CALL    RESCLR
        CALL    RUNCHK
MENUE:  CALL    SUMMARY
        LD      HL,S_KEY
        CALL    PRSTR
        CALL    CHGET
        CALL    CLS
        CALL    PRDESC
        JR      MENU
        ENDIF

STOP:   EI
STOP1:  HALT
        JR      STOP1

CLS:    XOR     A
        LD      A,0Ch
        JP      CHPUT

RESCLR: XOR     A
        LD      (NTEST),A
        LD      (NFAIL),A
        RET

RUNALL: CALL    RESCLR
        XOR     A
        LD      (PFLAGS),A
        CALL    RUNL1
        CALL    RUNL2
        JP      PROTW

SUMMARY:
        LD      HL,S_SUM1
        CALL    PRSTR
        LD      A,(NTEST)
        CALL    PRDECA
        LD      HL,S_SUM2
        CALL    PRSTR
        LD      A,(NFAIL)
        CALL    PRDECA
        JP      CRLF

; ------------------------------------------------------------------------- detection
; Z if no disk interface; else NDRV, DSLOT of the first one
FINDFDC:
        LD      HL,DRVTBL
        LD      B,4
FF1:    LD      A,(HL)
        OR      A
        JR      NZ,FF2
        INC     HL
        INC     HL
        DJNZ    FF1
        XOR     A
        RET
FF2:    LD      (NDRV),A
        INC     HL
        LD      A,(HL)
        LD      (DSLOT),A
        OR      1
        RET

; Controller type: turbo R = TC8566AF 7FF2h; else a register that keeps a written value
; (WD sector register): National 7FBAh first (the core mirrors the National registers up
; to 7FFFh), then 7FFAh (DGW8 tells the glue); TC8566AF at 7FF8h when 7FFAh reads as an
; idle MSR; last Toshiba 7FF2h (written only when nothing else answered).
DETGLUE:
        XOR     A
        LD      (GLUE),A
        LD      A,(MVER)
        CP      3
        JR      NZ,DG1
        LD      HL,7FF2h
        LD      (REGB),HL
        LD      A,G_TC2
        JR      DGSET
DG1:    LD      HL,7FBAh
        CALL    PROBE
        LD      A,G_NAT
        JR      Z,DGWD
        LD      HL,7FFAh
        CALL    PROBE
        JR      Z,DGW8
        LD      A,(DSLOT)
        LD      HL,7FFAh
        CALL    RDSLT
        EI
        CP      80h
        JR      NZ,DG4
        LD      HL,7FF8h
        LD      (REGB),HL
        LD      A,G_TC8
DGSET:  LD      (GLUE),A
        RET
DG4:    LD      HL,7FF2h
        CALL    PROBE
        RET     NZ
        LD      A,G_TOS
        JR      DGWD

; WD2793 at 7FF8h: 7FFCh after 00h was written, AND 2Fh: Philips / Sony side register 00h,
; Canon 20h (bit 5 reads 1), Victor 08h (side reads inverted), Sanyo 2Fh (flags, rest 1)
DGW8:   LD      HL,7FFCh
        LD      E,0
        LD      A,(DSLOT)
        CALL    WRSLT
        LD      HL,7FFCh
        LD      A,(DSLOT)
        CALL    RDSLT
        EI
        AND     2Fh
        LD      C,G_CAN
        CP      20h
        JR      Z,DGW8X
        LD      C,G_VIC
        CP      08h
        JR      Z,DGW8X
        LD      C,G_SAN
        CP      2Fh
        JR      Z,DGW8X
        LD      C,G_PHI
DGW8X:  LD      A,C
; A = WD2793 glue: GLUE, REGB, FLAGO, FXOR, FDRQM from GLTAB
DGWD:   LD      (GLUE),A
        ADD     A,A
        ADD     A,A
        LD      E,A
        LD      D,0
        LD      HL,GLTAB-4
        ADD     HL,DE
        LD      E,(HL)
        LD      D,7Fh
        LD      (REGB),DE
        INC     HL
        LD      A,(HL)
        LD      (FLAGO),A
        INC     HL
        LD      A,(HL)
        LD      (FXOR),A
        INC     HL
        LD      A,(HL)
        LD      (FDRQM),A
        RET

; WD2793 glues (openMSX connectionstyle): register base low byte (high 7Fh), offset of the
; DRQ / INTRQ register, XOR that makes the flags active high, DRQ bit
GLTAB:  DB      0F8h, 7, 0C0h, 80h      ; 1 Philips / Sony
        DB      0B8h, 4, 40h, 40h       ; 2 National
        DB      0, 0, 0, 0              ; 3 TC8566AF
        DB      0, 0, 0, 0              ; 4 TC8566AF
        DB      0F8h, 4, 0, 80h         ; 5 Canon
        DB      0F8h, 4, 0, 40h         ; 6 Sanyo
        DB      0F0h, 7, 0C0h, 80h      ; 7 Toshiba
        DB      0F8h, 4, 0, 40h         ; 8 Victor

; Z if (HL) in the disk slot keeps 5Ah and A5h
PROBE:  LD      E,5Ah
        CALL    PROBE1
        RET     NZ
        LD      E,0A5h
PROBE1: PUSH    HL
        PUSH    DE
        LD      A,(DSLOT)
        CALL    WRSLT
        POP     DE
        POP     HL
        PUSH    HL
        PUSH    DE
        LD      A,(DSLOT)
        CALL    RDSLT
        POP     DE
        POP     HL
        EI
        CP      E
        RET

PRINFO: LD      HL,S_MSX
        CALL    PRSTR
        LD      A,(MVER)
        LD      HL,S_VER
        CALL    PRSEL
        LD      A,(FREQ)
        LD      HL,S_HZ60
        OR      A
        JR      Z,PI1
        LD      HL,S_HZ50
PI1:    CALL    PRSTR
        LD      HL,S_FDC
        CALL    PRSTR
        LD      A,(DSLOT)
        CALL    PRSLOT
        LD      A,' '
        CALL    CHPUT
        LD      A,(GLUE)
        LD      HL,S_GLUE
        CALL    PRSEL
        LD      A,','
        CALL    CHPUT
        LD      A,(NDRV)
        CALL    PRDECA
        LD      HL,S_DRV
        JP      PRSTR

; A = slot ID (E000SSPP)
PRSLOT: LD      B,A
        AND     3
        ADD     A,'0'
        CALL    CHPUT
        BIT     7,B
        RET     Z
        LD      A,'-'
        CALL    CHPUT
        LD      A,B
        RRCA
        RRCA
        AND     3
        ADD     A,'0'
        JP      CHPUT

; Descriptor from LBA 0. Z = test disk
RDDESC: LD      HL,BUFT
        LD      DE,0
        LD      B,1
        LD      A,0F9h
        LD      (DMEDIA),A
        CALL    PREAD
        JR      C,RDD9
        LD      HL,BUFT+100h
        LD      DE,S_MAGIC
        LD      B,8
RDD1:   LD      A,(DE)
        CP      (HL)
        JR      NZ,RDD9
        INC     HL
        INC     DE
        DJNZ    RDD1
        INC     HL                      ; version
        LD      DE,DMED
        LD      BC,7                    ; medium, tracks, sides, sectors, media, protocol
        LDIR
        LD      DE,DSCR
        LD      BC,2
        LDIR
        XOR     A
        RET
RDD9:   OR      1
        RET

PRDESC: LD      HL,S_DISK
        CALL    PRSTR
        LD      A,(DMED)
        CALL    CHPUT
        LD      A,(DMED)
        LD      HL,S_DSK
        CP      'D'
        JR      Z,PDS1
        LD      HL,S_HFE
        CP      'H'
        JR      Z,PDS1
        LD      HL,S_DMK
PDS1:   CALL    PRSTR
        LD      A,(DTRK)
        CALL    PRDECA
        LD      A,'x'
        CALL    CHPUT
        LD      A,(DSID)
        CALL    PRDECA
        LD      A,'x'
        CALL    CHPUT
        LD      A,(DSPT)
        CALL    PRDECA
        LD      HL,S_MEDIA
        CALL    PRSTR
        LD      A,(DMEDIA)
        CALL    PRHEX
        JP      CRLF

; ------------------------------------------------------------------------- level 1
RUNL1:  EI
        LD      HL,S_L1
        CALL    PRSTR
        CALL    TL01
        CALL    TL02
        CALL    TL03
        JP      TL04

; L01 write protection: the protocol sector written back unchanged
TL01:   LD      A,01h
        LD      HL,N_WPCHK
        CALL    TBEGIN
        LD      DE,(DPROT)
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JR      C,TL01F
        LD      DE,(DPROT)
        LD      HL,BUFT
        LD      B,1
        CALL    PWRITE
        LD      HL,S_WRITABLE
        LD      B,0
        JR      NC,TL01A
        OR      A
        JR      NZ,TL01F
        LD      HL,S_PROTECTED
        LD      B,1
TL01A:  LD      A,B
        LD      (WPROT),A
        PUSH    HL
        LD      A,R_INFO
        CALL    TRES0
        POP     HL
        CALL    PRSTR
        JP      CRLF
TL01F:  PUSH    AF
        LD      A,R_FAIL
        CALL    TRES0
        POP     AF
        JP      PRERR

; L02 read every sector outside the scratch tracks, one track side per PHYDIO
TL02:   LD      A,02h
        LD      HL,N_READALL
        CALL    TBEGIN
        LD      HL,(JIFFY)
        LD      (JIF0),HL
        LD      HL,0
        LD      (ERRS),HL
        LD      (CNT2),HL
        XOR     A
        LD      (CTRK),A
TL02T:  LD      A,(CTRK)
        LD      B,A
        LD      A,(DSCR)
        CP      B
        JP      Z,TL02E                 ; scratch tracks are the last ones
        IF      AUTO
        IF      SIM
TL02N0  EQU     1                       ; track 0 and the one before scratch
        ELSE
TL02N0  EQU     3                       ; tracks 0..2 and the 3 before scratch
        ENDIF
        LD      A,B
        CP      TL02N0
        JR      C,TL02G
        LD      A,(DSCR)
        SUB     TL02N0
        CP      B
        JR      Z,TL02G
        JR      C,TL02G
        LD      A,(DSCR)
        SUB     TL02N0
        LD      (CTRK),A
        JR      TL02T
TL02G:
        ENDIF
        XOR     A
        LD      (CSID),A
TL02S:  LD      A,1
        LD      (CSEC),A
        CALL    LBAOF
        EX      DE,HL
        LD      HL,BUFT
        LD      A,(DSPT)
        LD      B,A
        CALL    PREAD
        JR      NC,TL02V
        LD      A,(DSPT)
        CALL    ERRADD
        JR      TL02N
TL02V:  XOR     A
        LD      (CGEN),A
        LD      HL,BUFT
TL02C:  PUSH    HL
        CALL    LBAOF
        LD      A,H
        OR      L
        POP     HL
        PUSH    HL
        JR      Z,TL02K                 ; LBA 0 is the descriptor
        CALL    CHKSEC
        CALL    NZ,ERR1
TL02K:  POP     HL
        LD      DE,512
        ADD     HL,DE
        LD      A,(CSEC)
        INC     A
        LD      (CSEC),A
        LD      B,A
        LD      A,(DSPT)
        CP      B
        JR      NC,TL02C
TL02N:  LD      HL,(CNT2)
        LD      A,(DSPT)
        LD      E,A
        LD      D,0
        ADD     HL,DE
        LD      (CNT2),HL
        LD      A,(CSID)
        INC     A
        LD      (CSID),A
        LD      B,A
        LD      A,(DSID)
        CP      B
        JR      NZ,TL02S
        LD      A,(CTRK)
        INC     A
        LD      (CTRK),A
        JP      TL02T
TL02E:  LD      HL,(JIFFY)
        LD      DE,(JIF0)
        OR      A
        SBC     HL,DE
        CALL    FR2DS                   ; HL = 0.1 s
        EX      DE,HL
        LD      HL,(CNT2)
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_SEC
        CALL    PRSTR
        CALL    PRERRS
        EX      DE,HL
        CALL    PRDS
        JP      CRLF

; L03 random sectors outside the scratch tracks, one per PHYDIO
TL03:   LD      A,03h
        LD      HL,N_RANDOM
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        LD      (CGEN),A
        ; LBA range 1 .. first scratch LBA - 1
        LD      A,(DSCR)
        LD      (CTRK),A
        XOR     A
        LD      (CSID),A
        INC     A
        LD      (CSEC),A
        CALL    LBAOF
        DEC     HL
        LD      (TMPW),HL
        LD      B,NRAND
TL03L:  PUSH    BC
        LD      HL,(LCG)
        LD      DE,25173
        CALL    MULHL
        LD      DE,13849
        ADD     HL,DE
        LD      (LCG),HL
        LD      (Q32),HL
        LD      HL,0
        LD      (Q32+2),HL
        LD      BC,(TMPW)
        CALL    DIVU                    ; HL = LCG mod range
        INC     HL                      ; 1 .. range
        PUSH    HL
        CALL    LBA2CHS
        POP     DE
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JR      C,TL03E
        LD      HL,BUFT
        CALL    CHKSEC
        JR      Z,TL03N
TL03E:  CALL    ERR1
TL03N:  POP     BC
        DJNZ    TL03L
        LD      HL,NRAND
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_SEC
        CALL    PRSTR
        CALL    PRERRS
        JP      CRLF

; L04 write: scratch track 0, side 0 sectors 2.. and side 1 in one PHYDIO, generation 1,
; then sector 2 alone with generation 2; read back; the last sector before scratch stays.
; A protected disk must refuse with error 0 and keep the sector.
TL04:   LD      A,04h
        LD      HL,N_WRITE
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(WPROT)
        OR      A
        JP      NZ,TL04P
        LD      A,(DSCR)
        LD      (CTRK),A
        LD      A,1
        LD      (CGEN),A
        CALL    T04BLD                  ; BUFT.. = generation 1, B = sectors
        PUSH    BC
        LD      A,2
        LD      (CSEC),A
        XOR     A
        LD      (CSID),A
        CALL    LBAOF
        EX      DE,HL
        POP     BC
        PUSH    BC
        PUSH    DE
        LD      HL,BUFT
        CALL    PWRITE
        POP     DE
        POP     BC
        JR      NC,TL04A
        CALL    PRERR
        CALL    ERR1
        JR      TL04B
TL04A:  LD      HL,BUFT
        CALL    PREAD                   ; same sectors back
        JR      C,TL04E
        CALL    T04CHK
        JR      TL04B
TL04E:  CALL    ERR1
TL04B:  ; sector 2 alone, generation 2
        XOR     A
        LD      (CSID),A
        LD      A,2
        LD      (CSEC),A
        LD      (CGEN),A
        LD      HL,BUFS
        CALL    GENPAT
        CALL    LBAOF
        EX      DE,HL
        PUSH    DE
        LD      HL,BUFS
        LD      B,1
        CALL    PWRITE
        POP     DE
        JR      C,TL04F
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JR      C,TL04F
        LD      HL,BUFT
        CALL    CHKSEC
        JR      Z,TL04G
TL04F:  CALL    ERR1
TL04G:  CALL    T04NB                   ; neighbour unchanged
        LD      HL,PFLAGS
        SET     0,(HL)
        LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF
; protected: write must fail with 0 (write protect), the sector must stay
TL04P:  LD      A,(DSCR)
        LD      (CTRK),A
        XOR     A
        LD      (CSID),A
        LD      A,2
        LD      (CSEC),A
        CALL    LBAOF
        EX      DE,HL
        PUSH    DE
        LD      HL,BUFS
        LD      B,1
        CALL    PREAD
        POP     DE
        JR      C,TL04Q
        PUSH    DE
        LD      HL,BUFT
        LD      (HL),0
        LD      B,1
        CALL    PWRITE
        POP     DE
        JR      NC,TL04Q                ; written although protected
        OR      A
        JR      NZ,TL04Q                ; wrong error
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JR      C,TL04Q
        LD      HL,BUFT
        LD      DE,BUFS
        CALL    CMP512
        JR      Z,TL04R
TL04Q:  CALL    ERR1
TL04R:  LD      HL,S_PROTECTED
        PUSH    HL
        LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        POP     HL
        CALL    PRSTR
        JP      CRLF

; generation CGEN for side 0 sectors 2..spt and (two sides) side 1 sectors 1..spt into BUFT
T04BLD: LD      HL,BUFT
        XOR     A
        LD      (CSID),A
        LD      B,0
        LD      A,2
T04B1:  LD      (CSEC),A
        PUSH    BC
        PUSH    HL
        CALL    GENPAT
        POP     HL
        LD      DE,512
        ADD     HL,DE
        POP     BC
        INC     B
        LD      A,(DSPT)
        LD      C,A
        LD      A,(CSEC)
        INC     A
        CP      C
        JR      C,T04B1
        JR      Z,T04B1
        LD      A,(CSID)
        OR      A
        RET     NZ
        LD      A,(DSID)
        CP      2
        RET     NZ
        LD      A,1
        LD      (CSID),A
        JR      T04B1
; check BUFT against the same layout
T04CHK: LD      HL,BUFT
        XOR     A
        LD      (CSID),A
        LD      A,2
T04C1:  LD      (CSEC),A
        PUSH    HL
        CALL    CHKSEC
        CALL    NZ,ERR1
        POP     HL
        LD      DE,512
        ADD     HL,DE
        LD      A,(DSPT)
        LD      C,A
        LD      A,(CSEC)
        INC     A
        CP      C
        JR      C,T04C1
        JR      Z,T04C1
        LD      A,(CSID)
        OR      A
        RET     NZ
        LD      A,(DSID)
        CP      2
        RET     NZ
        LD      A,1
        LD      (CSID),A
        JR      T04C1
; last sector of the track before the scratch tracks still generation 0
T04NB:  LD      A,(DSCR)
        DEC     A
        LD      (CTRK),A
        LD      A,(DSID)
        DEC     A
        LD      (CSID),A
        LD      A,(DSPT)
        LD      (CSEC),A
        XOR     A
        LD      (CGEN),A
        CALL    LBAOF
        EX      DE,HL
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JP      C,ERR1
        LD      HL,BUFT
        CALL    CHKSEC
        RET     Z
        JP      ERR1

; ------------------------------------------------------------------------- check after remount
; What the last full run left in the scratch tracks (protocol PFLAGS), read through PHYDIO.
RUNCHK: EI
        LD      A,08h
        LD      HL,N_CHECK
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      DE,(DPROT)
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JP      C,RC9
        LD      HL,BUFT
        LD      DE,S_PMAGIC
        LD      B,8
RC1:    LD      A,(DE)
        CP      (HL)
        JP      NZ,RC9
        INC     HL
        INC     DE
        DJNZ    RC1
        LD      A,(BUFT+12)
        LD      (PFLAGS),A
        LD      HL,FINAL
RC2:    LD      A,(HL)
        CP      0FFh
        JP      Z,RC8
        LD      B,A                     ; PFLAGS bit
        LD      A,(PFLAGS)
        AND     B
        JR      Z,RC7
        INC     HL
        LD      A,(DSCR)
        ADD     A,(HL)
        LD      (CTRK),A
        INC     HL
        LD      A,(HL)
        LD      (CSID),A
        LD      B,A
        LD      A,(DSID)
        DEC     A
        CP      B
        JR      C,RC6                   ; side 1 on a single sided disk
        INC     HL
        LD      A,(HL)
        LD      (CSEC),A
        INC     HL
        LD      A,(HL)                  ; last sector (0 = spt)
        OR      A
        JR      NZ,RC3
        LD      A,(DSPT)
RC3:    LD      (LOOPN),A
        INC     HL
        LD      A,(HL)                  ; 0 = generation, 1 = fill
        LD      (TMPB),A
        INC     HL
        LD      A,(HL)
        LD      (CGEN),A
        INC     HL
        PUSH    HL
RC4:    CALL    LBAOF
        EX      DE,HL
        LD      HL,BUFT
        LD      B,1
        CALL    PREAD
        JR      C,RC5E
        LD      A,(TMPB)
        OR      A
        LD      HL,BUFT
        JR      NZ,RC4F
        CALL    CHKSEC
        JR      RC5
RC4F:   LD      A,(CSEC)
        LD      B,A
        LD      A,(CGEN)
        ADD     A,B
        CALL    CHKFIL
RC5:    JR      Z,RC5N
RC5E:   CALL    ERR1
RC5N:   LD      A,(LOOPN)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        LD      (CSEC),A
        JR      C,RC4
        POP     HL
        JR      RC2
RC6:    LD      DE,5                    ; HL at the side byte
        ADD     HL,DE
        JP      RC2
RC7:    LD      DE,7
        ADD     HL,DE
        JP      RC2
RC8:    LD      A,(PFLAGS)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      HL,S_FLAGS
        CALL    PRSTR
        LD      A,(PFLAGS)
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        CALL    PRERRS
        JP      CRLF
RC9:    LD      HL,S_NOPROT
        PUSH    HL
        LD      A,R_FAIL
        CALL    TRES0
        POP     HL
        CALL    PRSTR
        JP      CRLF

; final state of the scratch tracks: PFLAGS bit, track - first scratch, side, first sector,
; last sector (0 = spt), 0 generation / 1 fill (value + sector), value
FINAL:  DB      1, 0, 0, 2, 2, 0, 2
        DB      1, 0, 0, 3, 0, 0, 1
        DB      1, 0, 1, 1, 0, 0, 1
        DB      2, 1, 0, 1, 2, 0, 1
        DB      2, 1, 0, 3, 3, 0, 3
        DB      2, 1, 0, 4, 5, 0, 4
        DB      2, 1, 0, 6, 0, 0, 1
        DB      4, 1, 1, 1, 0, 0, 1
        DB      2, 2, 0, 1, 0, 0, 0
        DB      2, 3, 0, 1, 0, 1, 50h
        DB      0FFh

; ------------------------------------------------------------------------- protocol
; Protocol sector: "FDDTESTR", version, medium, MSX version, glue, PFLAGS, tests, failures,
; write protection, then 6 bytes per test (id, result, value 1, value 2).
PROTW:  LD      A,(WPROT)
        OR      A
        RET     NZ
        EI
        LD      HL,BUFT
        LD      DE,BUFT+1
        LD      BC,511
        LD      (HL),0
        LDIR
        LD      HL,S_PMAGIC
        LD      DE,BUFT
        LD      BC,8
        LDIR
        EX      DE,HL
        LD      (HL),1
        INC     HL
        LD      A,(DMED)
        LD      (HL),A
        INC     HL
        LD      A,(MVER)
        LD      (HL),A
        INC     HL
        LD      A,(GLUE)
        LD      (HL),A
        INC     HL
        LD      A,(PFLAGS)
        LD      (HL),A
        INC     HL
        LD      A,(NTEST)
        LD      (HL),A
        INC     HL
        LD      A,(NFAIL)
        LD      (HL),A
        INC     HL
        LD      A,(WPROT)
        LD      (HL),A
        INC     HL
        EX      DE,HL
        LD      HL,RESTAB
        LD      BC,64*6
        LDIR
        LD      DE,(DPROT)
        LD      HL,BUFT
        LD      B,1
        CALL    PWRITE
        LD      HL,S_PROTOK
        JR      NC,PW1
        LD      HL,S_PROTERR
PW1:    JP      PRSTR

; ------------------------------------------------------------------------- level 2
RUNL2:  LD      HL,S_L2
        CALL    PRSTR
        LD      A,(GLUE)
        CP      G_TC8
        JP      Z,RUNT2
        CP      G_TC2
        JP      Z,RUNT2
        OR      A
        JR      NZ,L2GO
        LD      HL,S_NOL2
        JP      PRSTR
L2GO:   CALL    SETGLUE
        DI
        CALL    CALIB
        XOR     A
        LD      (VSIDE),A
        INC     A
        LD      (VMOT),A
        CALL    WSEL
        LD      HL,30
        CALL    WAITF                   ; motor spin up
        LD      A,0D0h
        CALL    RCMDW
        XOR     A
        CALL    RGET
        CALL    TW01
        CALL    TW02
        CALL    TW03
        CALL    TW04
        CALL    TW05
        CALL    TW06
        CALL    TW07
        CALL    TW08
        CALL    TW09
        CALL    TW10
        CALL    TW11
        CALL    TW12
        CALL    TW13
        LD      A,(WPROT)
        OR      A
        JR      NZ,L2P
        CALL    TW14
        CALL    TW15
        CALL    TW16
        CALL    TW18
        CALL    TW19
        CALL    TW20
        LD      HL,PFLAGS
        SET     1,(HL)
        JR      L2X
L2P:    CALL    TW17
L2X:    CALL    TW21
        CALL    TW22
        CALL    TW23
        LD      A,0Ch                   ; restore, motor off
        CALL    WT1
        XOR     A
        LD      (VMOT),A
        LD      (VSIDE),A
        CALL    WSEL
        EI
        RET

; patch the RAM code for the glue: DRQ / INTRQ register and polarity, data register
SETGLUE:
        LD      HL,(REGB)
        LD      A,(FLAGO)
        ADD     A,L
        LD      L,A
        LD      (FWA+1),HL
        LD      (FWB+1),HL
        LD      HL,(REGB)
        INC     HL
        INC     HL
        INC     HL
        LD      (FDINA+1),HL
        LD      (FDSKA+1),HL
        LD      (FDOA+1),HL
        LD      (FDFA+1),HL
        LD      A,(FDRQM)
        CALL    FJMP
        LD      (FWJ),A
        LD      A,(FDRQM)
        XOR     0C0h
        CALL    FJMP
        LD      (FWI),A
        RET
; A = flag bit (80h / 40h): the jump taken when it is active, after ADD A,A (C = bit 7,
; S = bit 6)
FJMP:   LD      B,A
        LD      A,(FXOR)
        AND     B
        LD      C,A                     ; not 0: active low
        LD      A,B
        RLCA
        LD      A,0DAh                  ; JP C
        LD      B,0D2h                  ; JP NC
        JR      C,FJ1
        LD      A,0FAh                  ; JP M
        LD      B,0F2h                  ; JP P
FJ1:    INC     C
        DEC     C
        RET     Z
        LD      A,B
        RET

; timed wait setups: DRQ or INTRQ / INTRQ only / status (B mask, C value)
SETTDI: LD      B,0C0h
        LD      A,(FXOR)
        LD      C,A
        JR      STF
SETTI:  LD      A,(FDRQM)
        XOR     0C0h
        LD      B,A
        LD      A,(FXOR)
        AND     B
        LD      C,A
STF:    LD      HL,(REGB)
        LD      A,(FLAGO)
        ADD     A,L
        LD      L,A
        XOR     A                       ; hit when (flags AND B) XOR C <> 0
        JR      STSET
SETTST: LD      HL,(REGB)               ; hit when (status AND B) = C
        LD      A,1
STSET:  LD      (TADDR),HL
        LD      (TJPZ),A
        LD      A,B
        LD      (TMASK),A
        LD      A,C
        LD      (TVAL),A
        RET

TCLR:   LD      HL,0
        LD      (TCNT),HL
        XOR     A
        LD      (TCNT+2),A
        RET

; HL frames of waiting
WAITF:  LD      (TFRM),HL
        LD      HL,VZERO
        LD      (TADDR),HL
        XOR     A
        LD      (VZERO),A
        LD      (TMASK),A
        INC     A
        LD      (TVAL),A
        LD      (TJPZ),A
        JP      RTWAIT

; iterations of the timed loop per frame (8 frames)
CALIB:  LD      HL,1
        CALL    WAITF
        CALL    TCLR
        LD      HL,8
        CALL    WAITF
        LD      HL,(TCNT)
        LD      A,(TCNT+2)
        LD      B,3
CAL1:   SRL     A
        RR      H
        RR      L
        DJNZ    CAL1
        LD      (IPF),HL
        RET

; drive A, side VSIDE, motor VMOT
WSEL:   LD      A,(VSIDE)
        AND     1
        LD      D,A
        LD      A,(VMOT)
        AND     1
        LD      C,A
        LD      A,(GLUE)
        LD      B,1
        CP      G_NAT
        JR      Z,WSELN
        CP      G_SAN
        JR      Z,WSELN
        DEC     B
        CP      G_CAN
        JR      Z,WSELN
        CP      G_TOS
        JR      Z,WSELT
        CP      G_VIC
        JR      Z,WSELV
        LD      A,C                     ; Philips / Sony: +4 side, +5 bit 7 motor
        RRCA
        PUSH    AF
        LD      E,D
        LD      A,4
        CALL    RPUT
        POP     AF
        LD      E,A
        LD      A,5
        JP      RPUT
WSELN:  LD      A,C                     ; National / Sanyo (drive A bit 0), Canon (0):
        ADD     A,A                     ; +4 motor bit 3, side bit 2
        OR      D
        ADD     A,A
        ADD     A,A
        OR      B
        JR      WSELE
WSELT:  LD      A,C                     ; Toshiba: +4 motor bit 1, side bit 0; +5 drive A
        ADD     A,A
        OR      D
        LD      E,A
        LD      A,4
        CALL    RPUT
        LD      E,0
        LD      A,5
        JP      RPUT
WSELV:  LD      A,D                     ; Victor: +4 side bit 3, motor A bit 0
        ADD     A,A
        ADD     A,A
        ADD     A,A
        OR      C
WSELE:  LD      E,A
        LD      A,4
        JP      RPUT

WSIDE:  LD      (VSIDE),A
        LD      (CSID),A
        JP      WSEL

; A = normalised flags: bit 0 DRQ, bit 1 INTRQ
FLAGN:  LD      A,(FLAGO)
        CALL    RGET
        LD      B,A
        LD      A,(FXOR)
        XOR     B
        LD      B,A
        LD      C,0
        LD      A,(FDRQM)
        AND     B
        JR      Z,FLN1
        INC     C
FLN1:   LD      A,(FDRQM)
        XOR     0C0h
        AND     B
        LD      A,C
        RET     Z
        OR      2
        RET

; type I or a command without data, timed until INTRQ (10 s). A = status, TEVT, TCNT
WT1:    LD      (XCMD),A
        CALL    SETTI
        LD      HL,600
        LD      (TFRM),HL
        CALL    TCLR
        CALL    RTCMD
        XOR     A
        CALL    RGET
        LD      (XSTAT),A
        RET

; seek with verify to A (CTRK too). A = status
WGO:    LD      (CTRK),A
        LD      E,A
        LD      A,3
        CALL    RPUT
        LD      A,1Ch
        JP      WT1

; read data: A = command, HL = buffer, BC = maximum. HL = bytes, A = status
WRDT:   PUSH    AF
        XOR     A
        LD      (XSTOP),A
        POP     AF
WRDTS:  LD      (XCMD),A
        LD      (XBUF),HL
        LD      (XLEN),BC
        XOR     A
        LD      (XDIR),A
        LD      A,8
        LD      (XTOUT),A
        CALL    RXFER
        LD      HL,(XPTR)
        LD      DE,(XBUF)
        OR      A
        SBC     HL,DE
        LD      A,(XSTAT)
        RET

; write data: A = command, HL = buffer, BC = bytes (then XFILL, or D0h with XSTOP).
; HL = bytes taken from the buffer, A = status
WWRT0:  PUSH    AF
        XOR     A
        LD      (XSTOP),A
        LD      A,4Eh
        LD      (XFILL),A
        POP     AF
WWRT:   LD      (XCMD),A
        LD      (XBUF),HL
        LD      (XLEN),BC
        LD      A,1
        LD      (XDIR),A
        LD      A,8
        LD      (XTOUT),A
        CALL    RXFER
        LD      HL,(XLEN)
        LD      DE,(XREM)
        OR      A
        SBC     HL,DE
        LD      A,(XSTAT)
        RET

; read sector CSEC into BUFT (command A) and check it against CTRK/CSID/CSEC/CGEN.
; Z = 512 bytes, status clean, data right
WRSEC:  PUSH    AF
        LD      A,(CSEC)
        LD      E,A
        LD      A,2
        CALL    RPUT
        POP     AF
        LD      HL,BUFT
        LD      BC,512
        CALL    WRDT
        AND     1Ch
        RET     NZ
        LD      DE,512
        OR      A
        SBC     HL,DE
        LD      A,0FFh
        RET     NZ
        LD      HL,BUFT
        JP      CHKSEC

; same with a fill byte A + CSEC expected
WRFIL:  LD      (TMPB),A
        LD      A,(CSEC)
        LD      E,A
        LD      A,2
        CALL    RPUT
        LD      A,80h
        LD      HL,BUFT
        LD      BC,512
        CALL    WRDT
        AND     1Ch
        RET     NZ
        LD      DE,512
        OR      A
        SBC     HL,DE
        LD      A,0FFh
        RET     NZ
        LD      A,(CSEC)
        LD      B,A
        LD      A,(TMPB)
        ADD     A,B
        LD      HL,BUFT
        JP      CHKFIL

; write sector CSEC from generation CGEN (command A). Z = 512 bytes, status clean
WWSEC:  PUSH    AF
        LD      A,(CSEC)
        LD      E,A
        LD      A,2
        CALL    RPUT
        LD      HL,BUFS
        CALL    GENPAT
        POP     AF
        LD      HL,BUFS
        LD      BC,512
        CALL    WWRT0
        AND     7Ch
        RET     NZ
        LD      DE,512
        OR      A
        SBC     HL,DE
        RET

; status line detail: "st XX "
PRST:   PUSH    AF
        LD      HL,S_ST
        CALL    PRSTR
        POP     AF
        CALL    PRHEX
        LD      A,' '
        JP      CHPUT

; HL = TCNT in 0.1 ms
TTIME:  LD      HL,(TCNT)
        LD      (Q32),HL
        LD      A,(TCNT+2)
        LD      L,A
        LD      H,0
        LD      (Q32+2),HL
        JP      T10

; W01 restore: track 0 reached, no error, track register 0
TW01:   LD      A,21h
        LD      HL,N_REST
        CALL    TBEGIN
        LD      A,0Ch
        CALL    WT1
        LD      B,A
        AND     40h                     ; write protect seen by the controller
        JR      Z,TW01A
        LD      A,1
        LD      (WPROT),A
TW01A:  LD      A,(TEVT)
        OR      A
        JR      NZ,TW01F
        LD      A,B
        AND     9Dh
        CP      04h
        JR      NZ,TW01F
        LD      A,1
        CALL    RGET
        OR      A
        JR      NZ,TW01F
        LD      A,R_OK
        JR      TW01R
TW01F:  LD      A,R_FAIL
TW01R:  PUSH    AF
        CALL    TTIME
        EX      DE,HL
        LD      A,(XSTAT)
        LD      L,A
        LD      H,0
        POP     AF
        CALL    TRES
        LD      A,L
        CALL    PRST
        EX      DE,HL
        CALL    PRT10
        JP      CRLF

; W02 index: period of 10 rotations (196..204 ms), pulse width
TW02:   LD      A,22h
        LD      HL,N_INDEX
        CALL    TBEGIN
        LD      A,0D0h
        CALL    RCMDW
        CALL    TCLR
        LD      HL,250
        LD      (TFRM),HL
        LD      C,0
        CALL    WIDX
        JP      NZ,TW02F
        LD      C,2
        CALL    WIDX
        JR      NZ,TW02F
        LD      HL,T0
        CALL    TSAVE
        LD      C,0
        CALL    WIDX
        JR      NZ,TW02F
        LD      HL,T1
        CALL    TSAVE
        LD      B,NREV
TW02L:  PUSH    BC
        LD      C,0
        CALL    WIDX
        JR      NZ,TW02P
        LD      C,2
        CALL    WIDX
        POP     BC
        JR      NZ,TW02F
        DJNZ    TW02L
        LD      HL,T2
        CALL    TSAVE
        LD      HL,T1
        LD      DE,T0
        CALL    TSUB
        CALL    T10
        LD      (TMPW),HL               ; width
        LD      HL,T2
        LD      DE,T0
        CALL    TSUB
        CALL    T10                     ; NREV rotations in 0.1 ms
        LD      C,NREV
        CALL    DIV8                    ; period
        LD      DE,1960
        OR      A
        SBC     HL,DE
        ADD     HL,DE
        JR      C,TW02B
        LD      DE,2041
        SBC     HL,DE
        ADD     HL,DE
        LD      A,R_OK
        JR      C,TW02R
TW02B:  LD      A,R_FAIL
TW02R:  LD      DE,(TMPW)
        CALL    TRES
        CALL    PRT10
        LD      HL,S_PULSE
        CALL    PRSTR
        EX      DE,HL
        CALL    PRT10
        JP      CRLF
TW02P:  POP     BC
TW02F:  LD      HL,S_NOIDX
        PUSH    HL
        LD      A,R_FAIL
        CALL    TRES0
        POP     HL
        CALL    PRSTR
        JP      CRLF

; wait until status bit 1 (index) = C
WIDX:   LD      B,2
        CALL    SETTST
        CALL    RTWAIT
        LD      A,(TEVT)
        OR      A
        RET

; W03 seek with verify 0 -> 40 -> 79, step out and step in with update
TW03:   LD      A,23h
        LD      HL,N_SEEK
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,40
        CALL    WGO
        CALL    TW03C
        CALL    TTIME
        LD      (TMPW),HL
        LD      A,79
        CALL    WGO
        CALL    TW03C
        LD      A,7Ch                   ; step out, update, verify
        CALL    WT1
        CALL    TW03S
        CP      78
        CALL    NZ,ERR1
        LD      A,5Ch                   ; step in, update, verify
        CALL    WT1
        CALL    TW03S
        CP      79
        CALL    NZ,ERR1
        LD      HL,(TMPW)
        EX      DE,HL
        LD      HL,0
        CALL    RESERR
        CALL    TRES
        LD      HL,S_SEEK40
        CALL    PRSTR
        EX      DE,HL
        CALL    PRT10
        LD      A,' '
        CALL    CHPUT
        CALL    PRERRS
        JP      CRLF
; status clean and track register = CTRK
TW03C:  CALL    TW03S
        LD      B,A
        LD      A,(CTRK)
        CP      B
        RET     Z
        JP      ERR1
; A = track register; error if the status shows an error or timeout
TW03S:  LD      A,(TEVT)
        OR      A
        CALL    NZ,ERR1
        LD      A,(XSTAT)
        AND     99h
        CALL    NZ,ERR1
        LD      A,1
        JP      RGET

; W04 seek with verify to the first track after the image: seek error
TW04:   LD      A,24h
        LD      HL,N_SEEKEND
        CALL    TBEGIN
        LD      A,(DTRK)
        CALL    WGO
        LD      B,A
        LD      A,R_FAIL
        BIT     4,B
        JR      Z,TW04R
        LD      A,R_OK
TW04R:  LD      L,B
        LD      H,0
        LD      DE,0
        CALL    TRES
        LD      A,L
        CALL    PRST
        CALL    CRLF
        LD      A,0Ch
        JP      WT1

; W05 read address over a rotation on track 40, both sides: C H R N, CRC, R in sequence
TW05:   LD      A,25h
        LD      HL,N_RADDR
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,40
        CALL    WGO
        XOR     A
        CALL    WSIDE
        LD      A,(DSPT)
        ADD     A,2
        CALL    RADSEQ
        LD      A,2
        CALL    RGET                     ; sector register = C of the first ID
        LD      B,A
        LD      A,(CTRK)
        CP      B
        CALL    NZ,ERR1
        CALL    TW05M
        LD      A,(DSID)
        CP      2
        JR      NZ,TW05A
        LD      A,1
        CALL    WSIDE
        LD      A,(DSPT)
        ADD     A,2
        CALL    RADSEQ
        CALL    TW05M
        XOR     A
        CALL    WSIDE
TW05A:  LD      A,(MAXR)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      HL,S_RMAX
        CALL    PRSTR
        LD      A,(MAXR)
        CALL    PRDECA
        LD      A,' '
        CALL    CHPUT
        CALL    PRERRS
        JP      CRLF

; largest R = spt
TW05M:  LD      A,(DSPT)
        LD      B,A
        LD      A,(MAXR)
        CP      B
        RET     Z
        JP      ERR1

; A read address commands into IDS; check C = CTRK, H = CSID, N = 2, R = previous R mod spt
; + 1 (wraps at MAXR+1 when the track has more sectors); MAXR = largest R
RADSEQ: LD      (LOOPN),A
        LD      B,A
        XOR     A
        LD      (MAXR),A
        LD      HL,IDS
RS1:    PUSH    BC
        PUSH    HL
        LD      A,0C0h
        LD      BC,6
        CALL    WRDT
        POP     HL
        POP     BC
        AND     1Ch
        CALL    NZ,ERR1
        PUSH    HL
        LD      A,(HL)                  ; C
        LD      E,A
        LD      A,(CTRK)
        CP      E
        CALL    NZ,ERR1
        INC     HL
        LD      A,(CSID)
        CP      (HL)
        CALL    NZ,ERR1
        INC     HL
        LD      A,(MAXR)
        CP      (HL)
        JR      NC,RS2
        LD      A,(HL)
        LD      (MAXR),A
RS2:    INC     HL
        LD      A,(HL)
        CP      2
        CALL    NZ,ERR1
        POP     HL
        LD      DE,6
        ADD     HL,DE
        DJNZ    RS1
        ; sequence: R(k) = R(k-1) + 1, or 1 after MAXR
RSSEQ:  LD      A,(LOOPN)
        DEC     A
        LD      B,A
        LD      HL,IDS+2
RS3:    LD      A,(HL)
        LD      DE,6
        ADD     HL,DE
        LD      C,A
        LD      A,(MAXR)
        CP      C
        LD      A,C
        JR      NZ,RS4
        XOR     A
RS4:    INC     A
        CP      (HL)
        CALL    NZ,ERR1
        DJNZ    RS3
        RET

; W06 read every sector of track 40, both sides
TW06:   LD      A,26h
        LD      HL,N_READ
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      (CNT2),HL
        XOR     A
        LD      (CGEN),A
        LD      A,40
        CALL    WGO
        XOR     A
TW06S:  CALL    WSIDE
        LD      A,1
TW06L:  LD      (CSEC),A
        LD      A,80h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      HL,(CNT2)
        INC     HL
        LD      (CNT2),HL
        IF      NRSEC
        LD      B,NRSEC
        ELSE
        LD      A,(DSPT)
        LD      B,A
        ENDIF
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TW06L
        LD      A,(DSID)
        LD      B,A
        LD      A,(VSIDE)
        INC     A
        CP      B
        JR      C,TW06S
        XOR     A
        CALL    WSIDE
        LD      HL,(CNT2)
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_SEC
        CALL    PRSTR
        CALL    PRERRS
        JP      CRLF

; W07 multi sector read from sector 1 on track 41: spt sectors, then record not found
TW07:   LD      A,27h
        LD      HL,N_MREAD
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,41
        CALL    WGO
        LD      E,1
        LD      A,2
        CALL    RPUT
        LD      A,90h
        LD      HL,BUFB
        LD      BC,BUFBL
        CALL    WRDT
        LD      (CNT2),HL
        LD      (TMPB),A
        AND     0Ch                     ; CRC, lost data
        CALL    NZ,ERR1
        LD      A,(TMPB)
        AND     10h                     ; ends with record not found
        CALL    Z,ERR1
        LD      HL,(CNT2)               ; bytes = spt * 512
        LD      A,(DSPT)
        ADD     A,A
        LD      D,A
        LD      E,0
        OR      A
        SBC     HL,DE
        CALL    NZ,ERR1
        XOR     A
        LD      (CGEN),A
        LD      (CSID),A
        LD      HL,BUFB
        LD      A,1
TW07L:  LD      (CSEC),A
        PUSH    HL
        CALL    CHKSEC
        CALL    NZ,ERR1
        POP     HL
        LD      DE,512
        ADD     HL,DE
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TW07L
        LD      HL,(CNT2)
        LD      A,(TMPB)
        LD      E,A
        LD      D,0
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_BYTES
        CALL    PRSTR
        LD      A,(TMPB)
        CALL    PRST
        CALL    PRERRS
        JP      CRLF

; W08 record not found (sector spt + 1): no DRQ, status bit 4, 4..5.5 rotations
TW08:   LD      A,28h
        LD      HL,N_RNF
        CALL    TBEGIN
        LD      A,(DSPT)
        INC     A
        LD      E,A
        LD      A,2
        CALL    RPUT
        LD      A,80h
        LD      (XCMD),A
        CALL    SETTDI
        LD      HL,600
        LD      (TFRM),HL
        CALL    TCLR
        CALL    RTCMD
        CALL    FLAGN
        LD      (TMPB),A
        AND     1
        JR      Z,TW08A
        LD      A,0D0h                  ; DRQ: a sector was found
        CALL    RCMDW
TW08A:  XOR     A
        CALL    RGET
        LD      (XSTAT),A
        CALL    TTIME
        LD      (TMPW),HL
        LD      A,(TEVT)
        OR      A
        JR      NZ,TW08F
        LD      A,(TMPB)
        AND     1
        JR      NZ,TW08F
        LD      A,(XSTAT)
        AND     10h
        JR      Z,TW08F
        LD      DE,7500
        OR      A
        SBC     HL,DE
        JR      C,TW08F
        LD      HL,(TMPW)
        LD      DE,11001
        OR      A
        SBC     HL,DE
        LD      A,R_OK
        JR      C,TW08R
TW08F:  LD      A,R_FAIL
TW08R:  LD      HL,(XSTAT)
        LD      H,0
        LD      DE,(TMPW)
        CALL    TRES
        LD      A,L
        CALL    PRST
        EX      DE,HL
        CALL    PRT10
        JP      CRLF

; W09 track register one below the head: record not found
TW09:   LD      A,29h
        LD      HL,N_TRKREG
        CALL    TBEGIN
        LD      A,(CTRK)
        DEC     A
        LD      E,A
        LD      A,1
        CALL    RPUT
        LD      E,1
        LD      A,2
        CALL    RPUT
        LD      A,80h
        LD      HL,BUFT
        LD      BC,512
        CALL    WRDT
        LD      (TMPB),A
        LD      (CNT2),HL
        LD      A,(CTRK)
        LD      E,A
        LD      A,1
        CALL    RPUT
        LD      A,(TMPB)
        LD      B,A
        LD      A,R_FAIL
        BIT     4,B
        JR      Z,TW09R
        LD      HL,(CNT2)
        LD      A,H
        OR      L
        LD      A,R_FAIL
        JR      NZ,TW09R
        LD      A,R_OK
TW09R:  LD      L,B
        LD      H,0
        LD      DE,0
        CALL    TRES
        LD      A,L
        CALL    PRST
        JP      CRLF

; W10 side compare: S = 1 on side 0 is not found, S = 0 reads
TW10:   LD      A,2Ah
        LD      HL,N_SIDECMP
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        LD      (CGEN),A
        CALL    WSIDE
        LD      E,1
        LD      A,2
        CALL    RPUT
        LD      A,8Ah
        LD      HL,BUFT
        LD      BC,512
        CALL    WRDT
        LD      (TMPB),A
        BIT     4,A
        CALL    Z,ERR1
        LD      A,1
        LD      (CSEC),A
        LD      A,82h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      A,(TMPB)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      A,L
        CALL    PRST
        CALL    PRERRS
        JP      CRLF

; W11 lost data: read sector, DRQ never served
TW11:   LD      A,2Bh
        LD      HL,N_LOST
        CALL    TBEGIN
        LD      E,1
        LD      A,2
        CALL    RPUT
        LD      A,80h
        LD      (XCMD),A
        CALL    SETTI
        LD      HL,300
        LD      (TFRM),HL
        CALL    TCLR
        CALL    RTCMD
        LD      A,(TEVT)
        OR      A
        LD      A,0D0h
        CALL    NZ,RCMDW
        XOR     A
        CALL    RGET
        LD      B,A
        LD      A,(TEVT)
        OR      A
        LD      A,R_FAIL
        JR      NZ,TW11R
        BIT     2,B
        JR      Z,TW11R
        LD      A,R_OK
TW11R:  LD      L,B
        LD      H,0
        LD      DE,0
        CALL    TRES
        LD      A,L
        CALL    PRST
        JP      CRLF

; W12 force interrupt: D0h within a read stops it; D8h sets INTRQ, D0h clears it
TW12:   LD      A,2Ch
        LD      HL,N_FORCE
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      E,2
        LD      A,2
        CALL    RPUT
        LD      A,1
        LD      (XSTOP),A
        LD      A,80h
        LD      HL,BUFT
        LD      BC,100
        CALL    WRDTS
        LD      (TMPB),A
        AND     1                       ; busy after D0h
        CALL    NZ,ERR1
        LD      DE,100
        OR      A
        SBC     HL,DE
        CALL    NZ,ERR1
        LD      A,0D8h
        CALL    RCMDW
        CALL    FLAGN
        BIT     1,A
        CALL    Z,ERR1
        LD      A,0D0h
        CALL    RCMDW
        CALL    FLAGN
        BIT     1,A
        CALL    NZ,ERR1
        XOR     A
        CALL    RGET
        LD      A,(TMPB)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      A,L
        CALL    PRST
        CALL    PRERRS
        JP      CRLF

; W13 side switch: read a sector on side 0, then the time to the first ID on side 1
TW13:   LD      A,2Dh
        LD      HL,N_SIDESW
        CALL    TBEGIN
        LD      A,(DSID)
        CP      2
        JR      Z,TW13A
        LD      HL,S_SS
        JP      TSKIP
TW13A:  XOR     A
        LD      (CGEN),A
        CALL    WSIDE
        LD      A,1
        LD      (CSEC),A
        LD      A,80h
        CALL    WRSEC
        LD      A,1
        CALL    WSIDE
        LD      A,0C0h
        LD      (XCMD),A
        CALL    SETTDI
        LD      HL,120
        LD      (TFRM),HL
        CALL    TCLR
        CALL    RTCMD
        CALL    TTIME
        LD      (TMPW),HL
        LD      A,(TEVT)
        LD      (TMPB),A
        CALL    SETTI                   ; the rest of the ID (lost data is fine)
        LD      HL,120
        LD      (TFRM),HL
        CALL    RTWAIT
        XOR     A
        CALL    RGET
        LD      B,A
        XOR     A
        CALL    WSIDE
        LD      A,(TMPB)
        OR      A
        LD      A,R_FAIL
        JR      NZ,TW13R
        BIT     4,B
        LD      A,R_FAIL
        JR      NZ,TW13R
        LD      A,R_INFO
TW13R:  LD      L,B
        LD      H,0
        LD      DE,(TMPW)
        CALL    TRES
        LD      HL,S_FIRSTID
        CALL    PRSTR
        EX      DE,HL
        CALL    PRT10
        JP      CRLF

; W14 write every sector of scratch track 1 (both sides) with generation 1, read back;
; the last sector of the track before scratch stays
TW14:   LD      A,2Eh
        LD      HL,N_WRSEC
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        INC     A
        CALL    WGO
        LD      A,1
        LD      (CGEN),A
        XOR     A
TW14S:  CALL    WSIDE
        LD      A,1
TW14W:  LD      (CSEC),A
        LD      A,0A0h
        CALL    WWSEC
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TW14W
        LD      A,1
TW14R:  LD      (CSEC),A
        LD      A,80h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TW14R
        IF      SIM
        LD      B,1
        ELSE
        LD      A,(DSID)
        LD      B,A
        ENDIF
        LD      A,(VSIDE)
        OR      A
        JR      Z,TW14T
        LD      HL,PFLAGS
        SET     2,(HL)
TW14T:  LD      A,(VSIDE)
        INC     A
        CP      B
        JR      C,TW14S
        ; neighbour: track before scratch, side 0, last sector, generation 0
        LD      A,(DSCR)
        DEC     A
        CALL    WGO
        XOR     A
        LD      (CGEN),A
        CALL    WSIDE
        LD      A,(DSPT)
        LD      (CSEC),A
        LD      A,80h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

; W15 write sector with deleted mark (A1h), sector 3 generation 3: data back, record type
; bit 5 as the medium can keep it (DSK: no, HFE / DMK: yes)
TW15:   LD      A,2Fh
        LD      HL,N_WRDEL
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        INC     A
        CALL    WGO
        XOR     A
        CALL    WSIDE
        LD      A,3
        LD      (CSEC),A
        LD      (CGEN),A
        LD      A,0A1h
        CALL    WWSEC
        CALL    NZ,ERR1
        CALL    AWAY
        LD      A,(CSEC)
        LD      E,A
        LD      A,2
        CALL    RPUT
        LD      A,80h
        LD      HL,BUFT
        LD      BC,512
        CALL    WRDT
        LD      (TMPB),A
        AND     1Ch
        CALL    NZ,ERR1
        LD      HL,BUFT
        CALL    CHKSEC
        CALL    NZ,ERR1
        LD      A,(DMED)
        CP      'D'
        LD      B,0
        JR      Z,TW15A
        LD      B,20h
TW15A:  LD      A,(TMPB)
        AND     20h
        CP      B
        CALL    NZ,ERR1
        LD      A,(TMPB)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      A,L
        CALL    PRST
        CALL    PRERRS
        JP      CRLF

; W16 multi sector write (B0h) of sectors 4 and 5 (generation 4), D0h at the next DRQ;
; sector 6 stays generation 1
TW16:   LD      A,30h
        LD      HL,N_MWRITE
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        LD      (CSID),A
        LD      A,4
        LD      (CGEN),A
        LD      (CSEC),A
        LD      HL,BUFB
        CALL    GENPAT
        LD      A,5
        LD      (CSEC),A
        LD      HL,BUFB+512
        CALL    GENPAT
        LD      E,4
        LD      A,2
        CALL    RPUT
        LD      A,1
        LD      (XSTOP),A
        LD      A,0B0h
        LD      HL,BUFB
        LD      BC,1024
        CALL    WWRT
        LD      (TMPB),A
        AND     45h                     ; busy, lost data, write protect
        CALL    NZ,ERR1
        LD      DE,1024
        OR      A
        SBC     HL,DE
        CALL    NZ,ERR1
        LD      A,4
TW16L:  LD      (CSEC),A
        LD      A,80h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      A,(CSEC)
        INC     A
        CP      6
        JR      C,TW16L
        LD      (CSEC),A
        LD      A,1
        LD      (CGEN),A
        LD      A,80h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      A,(TMPB)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      A,L
        CALL    PRST
        CALL    PRERRS
        JP      CRLF

; W17 protected disk: write sector ends at once with status bit 6, no data taken
TW17:   LD      A,31h
        LD      HL,N_WPW
        CALL    TBEGIN
        LD      A,(DSCR)
        INC     A
        CALL    WGO
        LD      E,1
        LD      A,2
        CALL    RPUT
        LD      A,0A0h
        LD      HL,BUFT
        LD      BC,512
        CALL    WWRT0
        LD      B,A
        LD      A,H
        OR      L
        LD      A,R_FAIL
        JR      NZ,TW17R
        BIT     6,B
        JR      Z,TW17R
        LD      A,R_OK
TW17R:  LD      L,B
        LD      H,0
        LD      DE,0
        CALL    TRES
        LD      A,L
        CALL    PRST
        JP      CRLF

; W18 write track (format) of scratch track 2 side 0: spt sectors, fill 10h + R; read the
; sectors, read address, read track (length, ID marks)
TW18:   LD      A,32h
        LD      HL,N_WTRACK
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        ADD     A,2
        CALL    WGO
        XOR     A
        CALL    WSIDE
        LD      A,(DSPT)
        LD      B,A
        LD      C,10h
        LD      A,84
        CALL    FMTTRK
        CALL    AWAY
        LD      A,10h
        CALL    RDFILS
        LD      A,(DSPT)
        ADD     A,1
        CALL    RADSEQ
        LD      A,(DSPT)
        LD      B,A
        LD      A,(MAXR)
        CP      B
        CALL    NZ,ERR1
        ; read track
        LD      A,0E0h
        LD      HL,BUFB
        LD      BC,BUFBL
        CALL    WRDT
        LD      (CNT2),HL
        CALL    CNTIDAM
        LD      (TMPB),A
        LD      B,A
        LD      A,(DSPT)
        CP      B
        CALL    NZ,ERR1
        LD      HL,(CNT2)               ; 6100..6400 bytes
        LD      DE,6100
        OR      A
        SBC     HL,DE
        CALL    C,ERR1
        LD      HL,(CNT2)
        LD      DE,6401
        OR      A
        SBC     HL,DE
        CALL    NC,ERR1
        LD      HL,(CNT2)
        LD      A,(TMPB)
        LD      E,A
        LD      D,0
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_BYTES
        CALL    PRSTR
        EX      DE,HL
        CALL    PRDEC
        LD      HL,S_IDS
        CALL    PRSTR
        CALL    PRERRS
        JP      CRLF

; format the current track: B sectors (1..B), fill C + R, gap 3 A. ERR1 on write protect;
; lost data only goes to WTLOST (openMSX sets it after every F7: no DRQ during the second CRC
; byte, then the next byte counts as late)
FMTTRK: LD      (BGAP3),A
        LD      A,B
        LD      (BNSEC),A
        LD      A,C
        LD      (BFILL),A
        CALL    BLDTRK
FMTGO:  LD      A,0F0h
        LD      HL,BUFB
        CALL    WWRT0
        LD      B,A
        AND     04h
        LD      HL,WTLOST
        OR      (HL)
        LD      (HL),A
        LD      A,B
        AND     40h
        RET     Z
        JP      ERR1

; seek with verify to the track before the scratch tracks and back to CTRK: later reads
; come from the medium, not from what the drive (or an emulator's track cache) still holds
AWAY:   LD      A,(CTRK)
        PUSH    AF
        LD      A,(DSCR)
        DEC     A
        CALL    WGO
        POP     AF
        JP      WGO

; read sectors 1..spt, each filled with A + R; ERR1 per bad one
RDFILS: LD      (BFILL),A
        LD      A,1
RDF1:   LD      (CSEC),A
        LD      A,(BFILL)
        CALL    WRFIL
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,RDF1
        RET

; ID address marks (A1 FE) in BUFB, CNT2 bytes. A = count
CNTIDAM:
        LD      HL,BUFB
        LD      BC,(CNT2)
        DEC     BC
        LD      E,0
CI1:    LD      A,B
        OR      C
        JR      Z,CI3
        LD      A,(HL)
        INC     HL
        DEC     BC
        CP      0A1h
        JR      NZ,CI1
        LD      A,(HL)
        CP      0FEh
        JR      NZ,CI1
        INC     E
        JR      CI1
CI3:    LD      A,E
        RET

; W19 write track with spt + 1 sectors (fill 30h + R, gap 3 24). DSK keeps its geometry
; (spt sectors, the extra one not found), HFE / DMK keep the track as written. Then the
; track is formatted and written back to generation 0.
TW19:   LD      A,33h
        LD      HL,N_WTRK10
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        ADD     A,2
        CALL    WGO
        XOR     A
        CALL    WSIDE
        LD      A,(DSPT)
        INC     A
        LD      B,A
        LD      C,30h
        LD      A,24
        CALL    FMTTRK
        CALL    AWAY
        LD      A,(DSPT)
        ADD     A,4
        CALL    RADSEQ
        LD      A,(MAXR)
        LD      (RMAX2),A
        LD      A,(DSPT)
        LD      B,A
        LD      A,(DMED)
        CP      'D'
        JR      Z,TW19A
        INC     B
TW19A:  LD      A,(RMAX2)
        CP      B
        CALL    NZ,ERR1
        LD      A,1                     ; sector 1 written by both
        LD      (CSEC),A
        LD      A,30h
        CALL    WRFIL
        CALL    NZ,ERR1
        LD      A,(DSPT)                ; sector spt + 1: DSK not found, else filled
        INC     A
        LD      (CSEC),A
        LD      A,30h
        CALL    WRFIL
        LD      B,A
        LD      A,(DMED)
        CP      'D'
        LD      A,B
        JR      NZ,TW19B
        CP      10h                     ; WRFIL: status AND 1Ch = record not found
        CALL    NZ,ERR1
        JR      TW19C
TW19B:  OR      A
        CALL    NZ,ERR1
TW19C:  ; back to the standard track, generation 0
        LD      A,(DSPT)
        LD      B,A
        LD      C,10h
        LD      A,84
        CALL    FMTTRK
        XOR     A
        LD      (CGEN),A
        LD      A,1
TW19W:  LD      (CSEC),A
        LD      A,0A0h
        CALL    WWSEC
        CALL    NZ,ERR1
        LD      A,80h
        CALL    WRSEC
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TW19W
        LD      A,(RMAX2)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        LD      HL,S_RMAX
        CALL    PRSTR
        LD      A,(RMAX2)
        CALL    PRDECA
        LD      A,' '
        CALL    CHPUT
        CALL    PRERRS
        JP      CRLF

; W20 format right after a step: restore, seek without verify to scratch track 3, write
; track at once (the drive has to have the track ready), read the sectors back
TW20:   LD      A,34h
        LD      HL,N_FMTSTEP
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    WSIDE
        LD      A,(DSCR)
        ADD     A,3
        LD      (CTRK),A
        LD      A,(DSPT)
        LD      (BNSEC),A
        LD      A,50h
        LD      (BFILL),A
        LD      A,84
        LD      (BGAP3),A
        CALL    BLDTRK
        PUSH    BC
        LD      A,0Ch
        CALL    WT1
        LD      A,(CTRK)
        LD      E,A
        LD      A,3
        CALL    RPUT
        LD      A,18h                   ; seek, no verify
        CALL    WT1
        POP     BC
        CALL    FMTGO
        CALL    AWAY
        LD      A,50h
        CALL    RDFILS
        LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

; W21 National: what the ROM window 7FF8h-7FFFh shows (openMSX: ROM, the core: registers)
TW21:   LD      A,35h
        LD      HL,N_ROMWIN
        CALL    TBEGIN
        LD      A,(GLUE)
        CP      G_NAT
        JR      Z,TW21A
        LD      HL,S_NAT
        JP      TSKIP
TW21A:  LD      E,5Ah
        LD      A,2
        CALL    RPUT
        LD      A,42h                   ; 7FB8h + 42h = 7FFAh
        CALL    RGET
        LD      L,A
        LD      H,0
        LD      DE,0
        LD      A,R_INFO
        CALL    TRES
        PUSH    HL
        LD      HL,S_7FFA
        CALL    PRSTR
        POP     HL
        LD      A,L
        CALL    PRHEX
        JP      CRLF

; W22 disk changed (Philips / Sony 7FFDh bit 2, Canon 7FFCh bit 4, Toshiba 7FF6h bit 0),
; read twice: the read clears it
TW22:   LD      A,36h
        LD      HL,N_DCHG
        CALL    TBEGIN
        LD      A,(GLUE)
        LD      C,5
        CP      G_PHI
        JR      Z,TW22A
        LD      C,4
        CP      G_CAN
        JR      Z,TW22A
        LD      C,6
        CP      G_TOS
        JR      Z,TW22A
        LD      HL,S_DCONLY
        JP      TSKIP
TW22A:  LD      A,C
        LD      (W23O),A
        CALL    RGET
        LD      (TMPB),A
        LD      A,(W23O)
        CALL    RGET
        LD      L,A
        LD      H,0
        LD      A,(TMPB)
        LD      E,A
        LD      D,0
        LD      A,R_INFO
        CALL    TRES
        PUSH    HL
        CALL    PRREG
        POP     HL
        LD      A,E
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        LD      A,L
        CALL    PRHEX
        JP      CRLF

; "xxxx: " = REGB + (W23O)
PRREG:  LD      HL,(REGB)
        LD      A,(W23O)
        ADD     A,L
        PUSH    AF
        LD      A,H
        CALL    PRHEX
        POP     AF
        CALL    PRHEX
        LD      A,':'
        CALL    CHPUT
        LD      A,' '
        JP      CHPUT

; W23 the glue's own registers against openMSX: GLTAB entry list of offset, 1 = write the
; value first, value, mask, expected (FFh ends). Values 1 / 2: last failing offset / value.
TW23:   LD      A,37h
        LD      HL,N_CTRL
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        LD      (VSIDE),A
        LD      (CSID),A
        LD      (W23FV),A
        DEC     A
        LD      (W23FO),A
        INC     A
        INC     A
        LD      (VMOT),A
        CALL    WSEL
        LD      A,(GLUE)
        ADD     A,A
        LD      E,A
        LD      D,0
        LD      HL,W23TAB-2
        ADD     HL,DE
        LD      A,(HL)
        INC     HL
        LD      H,(HL)
        LD      L,A
TW23L:  LD      A,(HL)
        CP      0FFh
        JR      Z,TW23E
        LD      (W23O),A
        INC     HL
        LD      A,(HL)
        INC     HL
        LD      E,(HL)
        INC     HL
        PUSH    HL
        OR      A
        LD      A,(W23O)
        CALL    NZ,RPUT
        LD      A,(W23O)
        CALL    RGET
        LD      (W23V),A
        POP     HL
        AND     (HL)
        INC     HL
        CP      (HL)
        INC     HL
        JR      Z,TW23L
        CALL    ERR1
        PUSH    HL
        CALL    PRREG
        LD      A,(W23V)
        LD      (W23FV),A
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        POP     HL
        LD      A,(W23O)
        LD      (W23FO),A
        JR      TW23L
TW23E:  CALL    WSEL
        LD      A,(W23FO)
        LD      L,A
        LD      H,0
        LD      A,(W23FV)
        LD      E,A
        LD      D,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

W23TAB: DW      W23PHI, W23NAT, W23NO, W23NO, W23CAN, W23SAN, W23TOS, W23VIC
W23PHI: DB      4, 1, 01h, 0FFh, 01h    ; side register
        DB      4, 1, 00h, 0FFh, 00h
        DB      5, 0, 0, 83h, 80h       ; drive register: motor, drive A
W23NO:  DB      0FFh
W23NAT: DB      4, 0, 0, 3Fh, 3Fh       ; flags, other bits 1
        DB      0FFh
W23CAN: DB      4, 1, 0Ch, 2Fh, 2Ch     ; control reads back, bit 5 1 (bit 4 disk change)
        DB      4, 1, 08h, 2Fh, 28h
        DB      0FFh
W23SAN: DB      4, 0, 0, 3Fh, 3Fh       ; flags in 7FFCh-7FFFh, other bits 1
        DB      5, 0, 0, 3Fh, 3Fh
        DB      6, 0, 0, 3Fh, 3Fh
        DB      7, 0, 0, 3Fh, 3Fh
        DB      0FFh
W23TOS: DB      4, 1, 03h, 0FFh, 0FFh   ; FCh | motor bit 1 | side bit 0
        DB      4, 1, 02h, 0FFh, 0FEh
        DB      5, 0, 0, 0FFh, 0FEh     ; FEh | drive B
        DB      6, 0, 0, 0FEh, 0FEh     ; FEh | not changed
        DB      0FFh
W23VIC: DB      4, 1, 09h, 3Fh, 01h     ; control reads back, side bit inverted
        DB      4, 1, 01h, 3Fh, 09h
        DB      5, 0, 0, 0C0h, 80h      ; 7FFDh system control (HC-9x): bit 7 1, bit 6 0
        DB      0FFh

; ------------------------------------------------------------------------- level 2, TC8566AF
; Registers from REGB: +0 control 0 (motor, drive), +1 control 1 (TC), +2 MSR, +3 data.
; Non-DMA mode: every byte of the execution phase through MSR RQM / NDM. A seek ends with
; sense interrupt status (ST0 bit 5), as the disk ROMs do it.
NROT    EQU     (NREV+1)/2              ; T03: commands of 2 rotations each

RUNT2:  CALL    KGLUE
        DI
        CALL    CALIB
        XOR     A
        LD      (VSIDE),A
        LD      (CSID),A
        INC     A
        LD      (VMOT),A
        CALL    KSEL
        LD      HL,30
        CALL    WAITF                   ; motor spin up
        CALL    KDRAIN
        CALL    KSPEC
        CALL    KSCAL
        CALL    TT01
        CALL    TT02
        CALL    TT03
        CALL    TT04
        CALL    TT05
        CALL    TT06
        CALL    TT07
        CALL    TT08
        CALL    TT09
        CALL    TT10
        CALL    TT11
        CALL    TT12
        CALL    TT13
        CALL    TT14
        CALL    TT15
        CALL    TT16
        LD      A,(WPROT)
        OR      A
        JR      NZ,T2P
        CALL    TT17
        CALL    TT18
        CALL    TT19
        CALL    TT21
        CALL    TT22
        CALL    TT23
        LD      HL,PFLAGS
        SET     1,(HL)
        JR      T2X
T2P:    CALL    TT20
T2X:    CALL    TT24
        CALL    TT25
        CALL    KRECAL
        XOR     A
        LD      (VMOT),A
        LD      (VSIDE),A
        LD      (CSID),A
        CALL    KSEL
        EI
        RET

; patch the RAM code: control 1, MSR, data register
KGLUE:  LD      HL,(REGB)
        INC     HL
        LD      (KC1A+1),HL
        LD      (KC1B+1),HL
        INC     HL
        LD      (KMS1+1),HL
        LD      (KMS2+1),HL
        LD      (KRM1+1),HL
        LD      (KWM1+1),HL
        LD      (KDM1+1),HL
        LD      (KNM1+1),HL
        INC     HL
        LD      (KDA1+1),HL
        LD      (KDA2+1),HL
        LD      (KDA3+1),HL
        LD      (KRD1+1),HL
        LD      (KWD1+1),HL
        LD      (KDD1+1),HL
        LD      (KDD2+1),HL
        RET

; control 0: drive 0, motor VMOT; bit 2 set as the disk ROM keeps it
KSEL:   LD      A,(VMOT)
        AND     1
        RRCA
        RRCA
        RRCA
        RRCA
        OR      04h
        LD      E,A
        XOR     A
        JP      RPUT

KSIDE:  LD      (VSIDE),A
        LD      (CSID),A
        RET

; A = HD / US byte of the commands (drive 0, head VSIDE)
KHDUS:  LD      A,(VSIDE)
        AND     1
        ADD     A,A
        ADD     A,A
        RET

KC1:    LD      (KCB),A
        LD      A,1
        LD      (KCL),A
        RET

; command KCB without an execution phase for the CPU
KNO:    LD      A,2
        LD      (XDIR),A
        LD      A,16
        LD      (XTOUT),A
        JP      KRUN

KSIS:   LD      A,8
        CALL    KC1
        JP      KNO

; pending interrupts (seeks of the disk ROM) cleared
KDRAIN: LD      B,4
KDR1:   PUSH    BC
        CALL    KSIS
        POP     BC
        LD      A,(KRB)
        CP      80h
        RET     Z
        DJNZ    KDR1
        RET

; specify: step rate 3 ms, head unload, head load, non-DMA as the disk ROMs set it
KSPEC:  LD      A,3
        LD      (KCB),A
        LD      A,0DFh
        LD      (KCB+1),A
        LD      A,(GLUE)
        CP      G_TC2
        LD      A,03h                   ; turbo R
        JR      Z,KSP1
        LD      A,09h                   ; FS-A1F
KSP1:   LD      (KCB+2),A
        LD      A,3
        LD      (KCL),A
        JP      KNO

; sense interrupt loop iterations per frame (nothing pending: 8 frames)
KSCAL:  CALL    KDRAIN
        LD      HL,1
        CALL    WAITF
        CALL    TCLR
        LD      HL,8
        LD      (TFRM),HL
        CALL    KSEEKW
        LD      HL,(TCNT)
        LD      A,(TCNT+2)
        LD      B,3
KSC1:   SRL     A
        RR      H
        RR      L
        DJNZ    KSC1
        LD      A,H
        OR      L
        JR      NZ,KSC2
        INC     HL
KSC2:   LD      (IPF2),HL
        RET

; HL = TCNT of KSEEKW in 0.1 ms
TTIME2: LD      HL,(IPF)
        PUSH    HL
        LD      HL,(IPF2)
        LD      (IPF),HL
        CALL    TTIME
        POP     DE
        LD      (IPF),DE
        RET

; recalibrate / seek to A, wait for the seek end. Z = ST0 20h (+ HD), PCN = CTRK.
; A recalibrate steps out at most 77 times (uPD765): from track 78 and up it ends with EC,
; so a failed one is repeated once.
KRECAL: CALL    KRCAL1
        RET     Z
KRCAL1: XOR     A
        LD      (CTRK),A
        LD      A,7
        LD      (KCB),A
        XOR     A
        LD      (KCB+1),A
        LD      A,2
        JR      KSK1
KSEEK:  LD      (CTRK),A
        LD      (KCB+2),A
        LD      A,0Fh
        LD      (KCB),A
        XOR     A
        LD      (KCB+1),A
        LD      A,3
KSK1:   LD      (KCL),A
        CALL    KNO
        LD      HL,300
        LD      (TFRM),HL
        CALL    TCLR
        CALL    KSEEKW
        LD      A,(TEVT)
        OR      A
        RET     NZ
        LD      A,(KRB)
        AND     0F8h
        CP      20h
        RET     NZ
        LD      A,(CTRK)
        LD      B,A
        LD      A,(KRB+1)
        CP      B
        RET

; seek to the track before the scratch tracks and back: later reads come from the medium
KAWAY:  LD      A,(CTRK)
        PUSH    AF
        LD      A,(DSCR)
        DEC     A
        CALL    KSEEK
        CALL    NZ,ERR1
        POP     AF
        CALL    KSEEK
        RET     Z
        JP      ERR1

; A = ST3 of drive 0, head VSIDE (0 without a result)
KSDS:   LD      A,4
        LD      (KCB),A
        CALL    KHDUS
        LD      (KCB+1),A
        LD      A,2
        LD      (KCL),A
        CALL    KNO
        LD      A,(KRN)
        CP      1
        LD      A,(KRB)
        RET     Z
        XOR     A
        RET

; read ID on head VSIDE. Z = clean result (KRB+3.. = C H R N)
KRID:   LD      A,4Ah
        LD      (KCB),A
        CALL    KHDUS
        LD      (KCB+1),A
        LD      A,2
        LD      (KCL),A
        CALL    KNO
; Z if 7 result bytes, IC 00 without EC / NR, ST1 = ST2 = 0, no timeout
KROK:   LD      A,(KERR)
        LD      B,A
        LD      A,(XTO)
        OR      B
        RET     NZ
        LD      A,(KRN)
        CP      7
        RET     NZ
        LD      A,(KRB)
        AND     0D8h
        RET     NZ
        LD      A,(KRB+1)
        OR      A
        RET     NZ
        LD      A,(KRB+2)
        OR      A
        RET

; read ID: ERR1 unless clean with C = CTRK
KRIDC:  CALL    KRID
        JP      NZ,ERR1
        LD      A,(CTRK)
        LD      B,A
        LD      A,(KRB+3)
        CP      B
        RET     Z
        JP      ERR1

; A read IDs into IDS (C H R N), checked as RADSEQ
KIDSEQ: LD      (LOOPN),A
        LD      B,A
        XOR     A
        LD      (MAXR),A
        LD      HL,IDS
KQ1:    PUSH    BC
        PUSH    HL
        CALL    KRID
        CALL    NZ,ERR1
        POP     HL
        PUSH    HL
        EX      DE,HL
        LD      HL,KRB+3
        LD      BC,4
        LDIR
        POP     HL
        PUSH    HL
        LD      A,(CTRK)
        CP      (HL)
        CALL    NZ,ERR1
        INC     HL
        LD      A,(CSID)
        CP      (HL)
        CALL    NZ,ERR1
        INC     HL
        LD      A,(MAXR)
        CP      (HL)
        JR      NC,KQ2
        LD      A,(HL)
        LD      (MAXR),A
KQ2:    INC     HL
        LD      A,(HL)
        CP      2
        CALL    NZ,ERR1
        POP     HL
        LD      DE,6
        ADD     HL,DE
        POP     BC
        DJNZ    KQ1
        JP      RSSEQ

; C, H, EOT of the next command from CTRK, CSID, CSEC
KDEF:   LD      A,(CTRK)
        LD      (KCV),A
        LD      A,(CSID)
        LD      (KHV),A
        LD      A,(CSEC)
        LD      (KEOT),A
        RET

; 9 byte read / write command A: HD VSIDE, C KCV, H KHV, R CSEC, N 2, EOT KEOT
KBLD:   LD      (KCB),A
        CALL    KHDUS
        LD      (KCB+1),A
        LD      A,(KCV)
        LD      (KCB+2),A
        LD      A,(KHV)
        LD      (KCB+3),A
        LD      A,(CSEC)
        LD      (KCB+4),A
        LD      A,2
        LD      (KCB+5),A
        LD      A,(KEOT)
        LD      (KCB+6),A
        LD      A,2Ah                   ; gap 3
        LD      (KCB+7),A
        LD      A,0FFh                  ; DTL
        LD      (KCB+8),A
        LD      A,9
        LD      (KCL),A
        RET

; run the command in KCB: A = 0 read / 1 write, HL = buffer, BC = bytes, E = 1: TC after
; them. HL = bytes moved
KXFER:  LD      (XDIR),A
        LD      A,E
        LD      (XSTOP),A
        LD      (XBUF),HL
        LD      (XLEN),BC
        LD      A,16
        LD      (XTOUT),A
        XOR     A
        LD      (XFILL),A
        CALL    KRUN
        LD      HL,(XPTR)
        LD      DE,(XBUF)
        OR      A
        SBC     HL,DE
        RET

; read sector CSEC into BUFT with TC. Z = 512 bytes, clean result
KRD1S:  CALL    KDEF
        LD      A,46h
        CALL    KBLD
        LD      HL,BUFT
        LD      BC,512
        LD      E,1
        XOR     A
        CALL    KXFER
        LD      DE,512
        OR      A
        SBC     HL,DE
        LD      A,0FFh
        RET     NZ
        JP      KROK
; same, data of generation CGEN
KRSEC:  CALL    KRD1S
        RET     NZ
        LD      HL,BUFT
        JP      CHKSEC
; same, every byte A
KRFIL:  LD      (BFILL),A
        CALL    KRD1S
        RET     NZ
        LD      A,(BFILL)
        LD      HL,BUFT
        JP      CHKFIL

; write sector CSEC with generation CGEN (command A) and TC. Z = 512 bytes, clean result
KWSEC:  PUSH    AF
        LD      HL,BUFS
        CALL    GENPAT
        CALL    KDEF
        POP     AF
        CALL    KBLD
        LD      HL,BUFS
KWS1:   LD      BC,512
        LD      E,1
        LD      A,1
        CALL    KXFER
        LD      DE,512
        OR      A
        SBC     HL,DE
        LD      A,0FFh
        RET     NZ
        JP      KROK

; sectors 1..spt written with generation CGEN and read back
KWGEN:  LD      A,1
KWG1:   LD      (CSEC),A
        LD      A,45h
        CALL    KWSEC
        CALL    NZ,ERR1
        CALL    KRSEC
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,KWG1
        RET

; sectors 1..spt written, each filled with A + R
KWFILS: LD      (TMPB),A
        LD      A,1
KWF1:   LD      (CSEC),A
        LD      B,A
        LD      A,(TMPB)
        ADD     A,B
        LD      HL,BUFS
        LD      (HL),A
        LD      DE,BUFS+1
        LD      BC,511
        LDIR
        CALL    KDEF
        LD      A,45h
        CALL    KBLD
        LD      HL,BUFS
        CALL    KWS1
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,KWF1
        RET

; sectors 1..spt read, each filled with A (+ R when BR = 1); ERR1 per bad one
KRFILS: LD      (TMPB),A
        LD      A,1
KRF1:   LD      (CSEC),A
        LD      B,A
        LD      A,(BR)
        OR      A
        LD      A,(TMPB)
        JR      Z,KRF2
        ADD     A,B
KRF2:   CALL    KRFIL
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,KRF1
        RET

; format the current track: B sectors (R 1..B), gap 3 C, fill A. Z = every ID taken,
; clean result
KFMT:   LD      (BFILL),A
        LD      A,C
        LD      (BGAP3),A
        LD      A,B
        LD      (BNSEC),A
        LD      HL,BUFB
        LD      C,1
KF1:    LD      A,(CTRK)
        LD      (HL),A
        INC     HL
        LD      A,(CSID)
        LD      (HL),A
        INC     HL
        LD      (HL),C
        INC     HL
        LD      (HL),2
        INC     HL
        INC     C
        DJNZ    KF1
        LD      A,4Dh
        LD      (KCB),A
        CALL    KHDUS
        LD      (KCB+1),A
        LD      A,2
        LD      (KCB+2),A
        LD      A,(BNSEC)
        LD      (KCB+3),A
        LD      A,(BGAP3)
        LD      (KCB+4),A
        LD      A,(BFILL)
        LD      (KCB+5),A
        LD      A,6
        LD      (KCL),A
        LD      A,(BNSEC)
        ADD     A,A
        ADD     A,A
        LD      C,A
        LD      B,0
        LD      HL,BUFB
        LD      E,0
        LD      A,1
        CALL    KXFER
        LD      A,(BNSEC)
        ADD     A,A
        ADD     A,A
        LD      E,A
        LD      D,0
        OR      A
        SBC     HL,DE
        LD      A,0FFh
        RET     NZ
        LD      HL,(KOVN)
        LD      A,H
        OR      L
        LD      A,0FFh
        RET     NZ
        JP      KROK

; RQM as the event of the timed wait
KTRQM:  LD      HL,(REGB)
        INC     HL
        INC     HL
        LD      (TADDR),HL
        LD      A,80h
        LD      (TMASK),A
        LD      (TVAL),A
        LD      A,1
        LD      (TJPZ),A
        RET

; data (dropped) and result of a command started by KTCMD
KFIN0:  XOR     A
        LD      (XDIR),A
        LD      (XSTOP),A
        LD      HL,0
        LD      (XLEN),HL
        LD      HL,BUFT
        LD      (XBUF),HL
        LD      A,16
        LD      (XTOUT),A
        JP      KFIN

; read data (KCV, KHV, CSEC as set) of a sector that is not there. Z = IC 01 with ND or MA,
; no data
KRNF1:  LD      A,46h
        CALL    KBLD
        LD      HL,BUFT
        LD      BC,512
        LD      E,1
        XOR     A
        CALL    KXFER
        LD      A,H
        OR      L
        RET     NZ
KNFOK:  LD      A,(KERR)
        LD      B,A
        LD      A,(XTO)
        OR      B
        RET     NZ
        LD      HL,(KOVN)
        LD      A,H
        OR      L
        RET     NZ
        LD      A,(KRN)
        CP      7
        RET     NZ
        LD      A,(KRB)
        AND     0C0h
        CP      40h
        RET     NZ
        LD      A,(KRB+1)
        AND     05h
        JR      Z,KNF1
        XOR     A
        RET
KNF1:   INC     A
        RET

; timed read data of the missing sector CSEC (TCNT goes on, 2 s at most). Z as KNFOK
KRNFT:  CALL    KDEF
        LD      A,46h
        CALL    KBLD
        CALL    KTRQM
        LD      HL,120
        LD      (TFRM),HL
        CALL    KTCMD
        LD      A,(TEVT)
        PUSH    AF
        CALL    KFIN0
        POP     AF
        OR      A
        RET     NZ
        JP      KNFOK

; "st XX XX XX " = ST0 ST1 ST2 (keeps HL, DE)
KPRST:  PUSH    HL
        LD      HL,S_ST
        CALL    PRSTR
        LD      A,(KRN)
        OR      A
        JR      Z,KPS2
        LD      HL,KRB
        LD      B,3
KPS1:   LD      A,(HL)
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        INC     HL
        DJNZ    KPS1
        POP     HL
        RET
KPS2:   LD      HL,S_NORES
        CALL    PRSTR
        POP     HL
        RET

; BUFT..BUFT+9216 cleared (a short read must not find old data)
KCLRB:  LD      HL,BUFT
        LD      DE,BUFT+1
        LD      BC,9215
        LD      (HL),0
        LDIR
        RET

; check a multi sector read in BUFT: HL = bytes, A = sides; sectors 1..spt per side of CTRK,
; generation 0. ERR1 per bad sector, a wrong count, bytes after the buffer
KMCHK:  LD      (TMPB),A
        LD      (CNT2),HL
        LD      A,(DSPT)
        ADD     A,A
        LD      B,A
        LD      A,(TMPB)
        DEC     A
        LD      A,B
        JR      Z,KM1
        ADD     A,A
KM1:    LD      D,A
        LD      E,0
        OR      A
        SBC     HL,DE
        CALL    NZ,ERR1
        LD      HL,(KOVN)
        LD      A,H
        OR      L
        CALL    NZ,ERR1
        XOR     A
        LD      (CGEN),A
        LD      (CSID),A
        LD      HL,BUFT
KM2:    LD      A,1
KM3:    LD      (CSEC),A
        PUSH    HL
        CALL    CHKSEC
        POP     HL
        CALL    NZ,ERR1
        LD      DE,512
        ADD     HL,DE
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,KM3
        LD      A,(CSID)
        INC     A
        LD      (CSID),A
        LD      B,A
        LD      A,(TMPB)
        CP      B
        JR      NZ,KM2
        XOR     A
        LD      (CSID),A
        RET

; ERR1 unless the result has 7 bytes, no timeout
KRES7:  LD      A,(KERR)
        LD      B,A
        LD      A,(XTO)
        OR      B
        CALL    NZ,ERR1
        LD      A,(KRN)
        CP      7
        RET     Z
        JP      ERR1

; result line of a multi sector read: bytes, ST0..ST2
KMRES:  LD      HL,(CNT2)
        LD      A,(KRB)
        LD      D,A
        LD      A,(KRB+1)
        LD      E,A
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_BYTES
        CALL    PRSTR
        CALL    KPRST
        CALL    PRERRS
        JP      CRLF

; T01 recalibrate: seek end, ST0 20h, PCN 0
TT01:   LD      A,41h
        LD      HL,N_RECAL
        CALL    TBEGIN
        CALL    KRECAL
        LD      A,R_OK
        JR      Z,TT01A
        LD      A,R_FAIL
TT01A:  PUSH    AF
        CALL    TTIME2
        EX      DE,HL
        LD      A,(KRB)
        LD      L,A
        LD      H,0
        POP     AF
        CALL    TRES
        LD      A,L
        CALL    PRST
        EX      DE,HL
        CALL    PRT10
        JP      CRLF

; T02 sense drive status: ready and track 0 at track 0, not track 0 at track 5; write
; protection taken from ST3
TT02:   LD      A,42h
        LD      HL,N_DRVST
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        CALL    KSDS
        LD      (KT1),A
        AND     30h                     ; ready, track 0
        CP      30h
        CALL    NZ,ERR1
        LD      A,(KT1)
        AND     40h
        JR      Z,TT02A
        LD      A,1
        LD      (WPROT),A
TT02A:  LD      A,5
        CALL    KSEEK
        CALL    NZ,ERR1
        CALL    KSDS
        LD      (KT1+1),A
        AND     30h
        CP      20h
        CALL    NZ,ERR1
        LD      A,(KT1)
        LD      L,A
        LD      H,0
        LD      A,(KT1+1)
        LD      E,A
        LD      D,0
        CALL    RESERR
        CALL    TRES
        PUSH    HL
        LD      HL,S_ST3
        CALL    PRSTR
        POP     HL
        LD      A,L
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        LD      A,E
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        CALL    PRERRS
        JP      CRLF

; T03 rotation: read data of a missing sector ends at the second index pulse; back to back,
; each command after the first takes 2 rotations (196..204 ms per rotation)
TT03:   LD      A,43h
        LD      HL,N_ROTATE
        CALL    TBEGIN
        XOR     A
        CALL    KSIDE
        LD      A,(DSPT)
        INC     A
        LD      (CSEC),A
        CALL    KRNFT                   ; ends at an index pulse
        JR      NZ,TT03F
        CALL    TCLR
        LD      B,NROT
TT03L:  PUSH    BC
        CALL    KRNFT
        POP     BC
        JR      NZ,TT03F
        DJNZ    TT03L
        CALL    TTIME
        LD      C,2*NROT
        CALL    DIV8
        LD      DE,1960
        OR      A
        SBC     HL,DE
        ADD     HL,DE
        JR      C,TT03B
        LD      DE,2041
        SBC     HL,DE
        ADD     HL,DE
        LD      A,R_OK
        JR      C,TT03R
TT03B:  LD      A,R_FAIL
TT03R:  LD      DE,0
        CALL    TRES
        CALL    PRT10
        JP      CRLF
TT03F:  LD      A,(KRB+1)
        LD      L,A
        LD      H,0
        LD      DE,0
        LD      A,R_FAIL
        CALL    TRES
        CALL    KPRST
        JP      CRLF

; T04 seek 0 -> 40 (time), 79, 40; read ID shows the track each time
TT04:   LD      A,44h
        LD      HL,N_SEEK
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    KSIDE
        CALL    KSEEK
        CALL    NZ,ERR1
        LD      A,40
        CALL    KSEEK
        CALL    NZ,ERR1
        CALL    TTIME2
        LD      (TMPW),HL
        CALL    KRIDC
        LD      A,79
        CALL    KSEEK
        CALL    NZ,ERR1
        CALL    KRIDC
        LD      A,40
        CALL    KSEEK
        CALL    NZ,ERR1
        CALL    KRIDC
        LD      HL,(TMPW)
        EX      DE,HL
        LD      HL,0
        CALL    RESERR
        CALL    TRES
        LD      HL,S_SEEK40
        CALL    PRSTR
        EX      DE,HL
        CALL    PRT10
        LD      A,' '
        CALL    CHPUT
        CALL    PRERRS
        JP      CRLF

; T05 seek to the first track after the image (no verify in the uPD765), then read ID:
; no ID there (IC 01, MA)
TT05:   LD      A,45h
        LD      HL,N_SEEKEND
        CALL    TBEGIN
        LD      A,(DTRK)
        CALL    KSEEK
        PUSH    AF
        CALL    KRID
        POP     AF
        LD      A,R_FAIL
        JR      NZ,TT05R
        LD      A,(KRN)
        CP      7
        LD      A,R_FAIL
        JR      NZ,TT05R
        LD      A,(KRB)
        AND     0C0h
        CP      40h
        LD      A,R_FAIL
        JR      NZ,TT05R
        LD      A,(KRB+1)
        AND     01h
        LD      A,R_FAIL
        JR      Z,TT05R
        LD      A,R_OK
TT05R:  PUSH    AF
        LD      A,(KRB)
        LD      L,A
        LD      H,0
        LD      A,(KRB+1)
        LD      E,A
        LD      D,0
        POP     AF
        CALL    TRES
        CALL    KPRST
        CALL    CRLF
        LD      A,40
        JP      KSEEK

; T06 read ID over a rotation on track 40, both sides: C H R N, R in sequence
TT06:   LD      A,46h
        LD      HL,N_READID
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,40
        CALL    KSEEK
        CALL    NZ,ERR1
        XOR     A
        CALL    KSIDE
        LD      A,(DSPT)
        ADD     A,2
        CALL    KIDSEQ
        CALL    TW05M
        LD      A,(DSID)
        CP      2
        JP      NZ,TW05A
        LD      A,1
        CALL    KSIDE
        LD      A,(DSPT)
        ADD     A,2
        CALL    KIDSEQ
        CALL    TW05M
        XOR     A
        CALL    KSIDE
        JP      TW05A

; T07 every sector of track 40, both sides, one read data with TC each
TT07:   LD      A,47h
        LD      HL,N_READ
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      (CNT2),HL
        XOR     A
        LD      (CGEN),A
TT07S:  CALL    KSIDE
        LD      A,1
TT07L:  LD      (CSEC),A
        CALL    KRSEC
        CALL    NZ,ERR1
        LD      HL,(CNT2)
        INC     HL
        LD      (CNT2),HL
        IF      NRSEC
        LD      B,NRSEC
        ELSE
        LD      A,(DSPT)
        LD      B,A
        ENDIF
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TT07L
        LD      A,(DSID)
        LD      B,A
        LD      A,(VSIDE)
        INC     A
        CP      B
        JR      C,TT07S
        XOR     A
        CALL    KSIDE
        LD      HL,(CNT2)
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRDEC
        LD      HL,S_SEC
        CALL    PRSTR
        CALL    PRERRS
        JP      CRLF

; T08 read data 1..spt without TC: every sector, then IC 01 with EN (uPD765)
TT08:   LD      A,48h
        LD      HL,N_MREAD
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    KSIDE
        LD      A,46h
        CALL    KMREAD
        LD      A,1
        CALL    KMCHK
        CALL    KRES7
        LD      A,(KRB)
        AND     0D8h
        CP      40h
        CALL    NZ,ERR1
        LD      A,(KRB+1)
        CP      80h
        CALL    NZ,ERR1
        LD      A,(KRB+2)
        OR      A
        CALL    NZ,ERR1
        JP      KMRES

; read command A from sector 1 to EOT = spt of CTRK, side 0, no TC, into BUFT. HL = bytes
KMREAD: PUSH    AF
        CALL    KCLRB
        LD      A,1
        LD      (CSEC),A
        CALL    KDEF
        LD      A,(DSPT)
        LD      (KEOT),A
        POP     AF
        CALL    KBLD
        LD      A,(DSPT)
        ADD     A,A
        ADD     A,A
        LD      B,A                     ; room for both sides
        LD      C,0
        LD      HL,BUFT
        LD      E,0
        XOR     A
        JP      KXFER

; T09 multi track read (MT): side 0 sectors 1..spt, then side 1, then IC 01 with EN
TT09:   LD      A,49h
        LD      HL,N_MTREAD
        CALL    TBEGIN
        LD      A,(DSID)
        CP      2
        JR      Z,TT09A
        LD      HL,S_SS
        JP      TSKIP
TT09A:  LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    KSIDE
        LD      A,0C6h
        CALL    KMREAD
        LD      A,2
        CALL    KMCHK
        CALL    KRES7
        LD      A,(KRB)
        AND     0D8h
        CP      40h
        CALL    NZ,ERR1
        LD      A,(KRB+1)
        CP      80h
        CALL    NZ,ERR1
        LD      A,(KRB+2)
        OR      A
        CALL    NZ,ERR1
        JP      KMRES

; T10 read track (read diagnostic) of track 40 side 0: sectors 1..spt from the index, then
; IC 00 or 01 with EN only
TT10:   LD      A,4Ah
        LD      HL,N_RDTRACK
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    KSIDE
        LD      A,42h
        CALL    KMREAD
        LD      A,1
        CALL    KMCHK
        CALL    KRES7
        LD      A,(KRB)
        AND     98h
        CALL    NZ,ERR1
        LD      A,(KRB+1)
        AND     7Fh
        CALL    NZ,ERR1
        LD      A,(KRB+2)
        OR      A
        CALL    NZ,ERR1
        JP      KMRES

; T11 read data of sector spt + 1: IC 01 with ND after the second index pulse (190..420 ms)
TT11:   LD      A,4Bh
        LD      HL,N_RNF
        CALL    TBEGIN
        XOR     A
        CALL    KSIDE
        LD      A,(DSPT)
        INC     A
        LD      (CSEC),A
        CALL    TCLR
        CALL    KRNFT
        PUSH    AF
        CALL    TTIME
        LD      (TMPW),HL
        POP     AF
        LD      A,R_FAIL
        JR      NZ,TT11R
        LD      A,(KRB+1)
        AND     04h                     ; ND (MA: no ID at all)
        LD      A,R_FAIL
        JR      Z,TT11R
        LD      HL,(TMPW)
        LD      DE,1900
        OR      A
        SBC     HL,DE
        LD      A,R_FAIL
        JR      C,TT11R
        LD      HL,(TMPW)
        LD      DE,4201
        OR      A
        SBC     HL,DE
        LD      A,R_OK
        JR      C,TT11R
        LD      A,R_FAIL
TT11R:  PUSH    AF
        LD      A,(KRB+1)
        LD      L,A
        LD      H,0
        LD      DE,(TMPW)
        POP     AF
        CALL    TRES
        CALL    KPRST
        EX      DE,HL
        CALL    PRT10
        JP      CRLF

; T12 head compare: H 1 on side 0 and H 0 on side 1 not found, H 1 on side 1 read
TT12:   LD      A,4Ch
        LD      HL,N_HEADCMP
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        LD      (CGEN),A
        CALL    KSIDE
        LD      A,1
        LD      (CSEC),A
        CALL    KDEF
        LD      A,1
        LD      (KHV),A
        CALL    KRNF1
        CALL    NZ,ERR1
        LD      A,(DSID)
        CP      2
        JR      NZ,TT12A
        LD      A,1
        CALL    KSIDE
        CALL    KDEF
        XOR     A
        LD      (KHV),A
        CALL    KRNF1
        CALL    NZ,ERR1
        CALL    KRSEC
        CALL    NZ,ERR1
        XOR     A
        CALL    KSIDE
TT12A:  LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

; T13 read data with C = track - 1: IC 01, ND, and ST2 WC (uPD765 data sheet)
TT13:   LD      A,4Dh
        LD      HL,N_WRONGC
        CALL    TBEGIN
        XOR     A
        CALL    KSIDE
        LD      A,1
        LD      (CSEC),A
        CALL    KDEF
        LD      A,(CTRK)
        DEC     A
        LD      (KCV),A
        CALL    KRNF1
        LD      A,R_FAIL
        JR      NZ,TT13R
        LD      A,(KRB+1)
        AND     04h
        LD      A,R_FAIL
        JR      Z,TT13R
        LD      A,(KRB+2)
        AND     10h
        LD      A,R_FAIL
        JR      Z,TT13R
        LD      A,R_OK
TT13R:  PUSH    AF
        LD      A,(KRB+1)
        LD      L,A
        LD      H,0
        LD      A,(KRB+2)
        LD      E,A
        LD      D,0
        POP     AF
        CALL    TRES
        CALL    KPRST
        JP      CRLF

; T14 read data, the first byte not taken for 2 frames: IC 01 with OR; value 1 = bytes the
; FDC still offered after that
TT14:   LD      A,4Eh
        LD      HL,N_OVERRUN
        CALL    TBEGIN
        XOR     A
        CALL    KSIDE
        LD      A,1
        LD      (CSEC),A
        CALL    KDEF
        LD      A,46h
        CALL    KBLD
        CALL    KTRQM
        LD      HL,120
        LD      (TFRM),HL
        CALL    TCLR
        CALL    KTCMD                   ; until the first byte is there
        LD      A,(TEVT)
        LD      (TMPB),A
        LD      HL,2
        CALL    WAITF
        CALL    KFIN0
        LD      A,(TMPB)
        LD      B,A
        LD      A,(KERR)
        OR      B
        LD      B,A
        LD      A,(XTO)
        OR      B
        JR      NZ,TT14F
        LD      A,(KRN)
        CP      7
        JR      NZ,TT14F
        LD      A,(KRB)
        AND     0C0h
        CP      40h
        JR      NZ,TT14F
        LD      A,(KRB+1)
        AND     10h
        JR      Z,TT14F
        LD      A,R_OK
        JR      TT14R
TT14F:  LD      A,R_FAIL
TT14R:  PUSH    AF
        LD      HL,(KOVN)
        LD      A,(KRB+1)
        LD      E,A
        LD      D,0
        POP     AF
        CALL    TRES
        CALL    KPRST
        CALL    PRDEC
        LD      HL,S_BYTES
        CALL    PRSTR
        JP      CRLF

; T15 sense interrupt status with nothing pending and an invalid command (00h): one result
; byte 80h each
TT15:   LD      A,4Fh
        LD      HL,N_INVALID
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        CALL    KDRAIN
        CALL    KSIS
        CALL    KONE80
        CALL    NZ,ERR1
        LD      A,(KRN)
        LD      (KT1),A
        LD      A,(KRB)
        LD      (KT1+1),A
        XOR     A
        CALL    KC1
        CALL    KNO
        CALL    KONE80
        CALL    NZ,ERR1
        LD      HL,(KT1)                ; L = bytes, H = first byte
        LD      A,(KRN)
        LD      E,A
        LD      A,(KRB)
        LD      D,A
        CALL    RESERR
        CALL    TRES
        PUSH    HL
        LD      HL,S_SIS
        CALL    PRSTR
        POP     HL
        LD      A,H
        CALL    PRHEX
        LD      A,'/'
        CALL    CHPUT
        LD      A,L
        CALL    PRDECA
        LD      HL,S_INV
        CALL    PRSTR
        LD      A,D
        CALL    PRHEX
        LD      A,'/'
        CALL    CHPUT
        LD      A,E
        CALL    PRDECA
        JP      CRLF
; Z if the result is one byte 80h
KONE80: LD      A,(KERR)
        OR      A
        RET     NZ
        LD      A,(KRN)
        CP      1
        RET     NZ
        LD      A,(KRB)
        CP      80h
        RET

; T16 a sector on side 0, then the time to the first ID on side 1
TT16:   LD      A,50h
        LD      HL,N_SIDESW
        CALL    TBEGIN
        LD      A,(DSID)
        CP      2
        JR      Z,TT16A
        LD      HL,S_SS
        JP      TSKIP
TT16A:  XOR     A
        LD      (CGEN),A
        CALL    KSIDE
        LD      A,1
        LD      (CSEC),A
        CALL    KRSEC
        LD      A,1
        CALL    KSIDE
        LD      A,4Ah
        LD      (KCB),A
        CALL    KHDUS
        LD      (KCB+1),A
        LD      A,2
        LD      (KCL),A
        CALL    KTRQM
        LD      HL,120
        LD      (TFRM),HL
        CALL    TCLR
        CALL    KTCMD
        CALL    TTIME
        LD      (TMPW),HL
        LD      A,(TEVT)
        LD      (TMPB),A
        LD      A,2
        LD      (XDIR),A
        LD      A,16
        LD      (XTOUT),A
        CALL    KFIN
        LD      A,(KRB+4)               ; H of the ID
        LD      (KT1),A
        XOR     A
        CALL    KSIDE
        LD      A,(TMPB)
        OR      A
        LD      A,R_FAIL
        JR      NZ,TT16R
        CALL    KROK
        LD      A,R_FAIL
        JR      NZ,TT16R
        LD      A,(KT1)
        CP      1
        LD      A,R_FAIL
        JR      NZ,TT16R
        LD      A,R_INFO
TT16R:  LD      HL,(KRB)
        LD      H,0
        LD      DE,(TMPW)
        CALL    TRES
        LD      HL,S_FIRSTID
        CALL    PRSTR
        EX      DE,HL
        CALL    PRT10
        JP      CRLF

; T17 write every sector of scratch track 1 (both sides) with generation 1, read back; the
; last sector of the track before scratch stays
TT17:   LD      A,51h
        LD      HL,N_WRSEC
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        INC     A
        CALL    KSEEK
        CALL    NZ,ERR1
        LD      A,1
        LD      (CGEN),A
        XOR     A
TT17S:  CALL    KSIDE
        LD      A,1
TT17W:  LD      (CSEC),A
        LD      A,45h
        CALL    KWSEC
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TT17W
        LD      A,1
TT17R:  LD      (CSEC),A
        CALL    KRSEC
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      A,(CSEC)
        CP      B
        INC     A
        JR      C,TT17R
        IF      SIM
        LD      B,1
        ELSE
        LD      A,(DSID)
        LD      B,A
        ENDIF
        LD      A,(VSIDE)
        OR      A
        JR      Z,TT17T
        LD      HL,PFLAGS
        SET     2,(HL)
TT17T:  LD      A,(VSIDE)
        INC     A
        CP      B
        JR      C,TT17S
        LD      A,(DSCR)
        DEC     A
        CALL    KSEEK
        CALL    NZ,ERR1
        XOR     A
        LD      (CGEN),A
        CALL    KSIDE
        LD      A,(DSPT)
        LD      (CSEC),A
        CALL    KRSEC
        CALL    NZ,ERR1
        LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

; T18 write deleted data, sector 3 generation 3; read data (SK 0) after the head came back:
; the data, ST2 CM as the medium keeps it (DSK: no, HFE / DMK: yes)
TT18:   LD      A,52h
        LD      HL,N_WRDEL
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        INC     A
        CALL    KSEEK
        CALL    NZ,ERR1
        XOR     A
        CALL    KSIDE
        LD      A,3
        LD      (CSEC),A
        LD      (CGEN),A
        LD      A,49h
        CALL    KWSEC
        CALL    NZ,ERR1
        CALL    KAWAY
        CALL    KDEF
        LD      A,46h
        CALL    KBLD
        LD      HL,BUFT
        LD      BC,512
        LD      E,1
        XOR     A
        CALL    KXFER
        LD      DE,512
        OR      A
        SBC     HL,DE
        CALL    NZ,ERR1
        LD      A,(KRB+2)
        LD      (TMPB),A
        AND     0BFh
        LD      (KRB+2),A
        CALL    KROK
        CALL    NZ,ERR1
        LD      HL,BUFT
        CALL    CHKSEC
        CALL    NZ,ERR1
        LD      A,(DMED)
        CP      'D'
        LD      B,0
        JR      Z,TT18A
        LD      B,40h
TT18A:  LD      A,(TMPB)
        LD      (KRB+2),A
        AND     40h
        CP      B
        CALL    NZ,ERR1
        LD      A,(TMPB)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    KPRST
        CALL    PRERRS
        JP      CRLF

; T19 write data of sectors 4 and 5 (generation 4), EOT spt, TC after 1024 bytes: normal
; end with R 6, sector 6 stays generation 1
TT19:   LD      A,53h
        LD      HL,N_MWRITE
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    KSIDE
        LD      A,4
        LD      (CGEN),A
        LD      (CSEC),A
        LD      HL,BUFB
        CALL    GENPAT
        LD      A,5
        LD      (CSEC),A
        LD      HL,BUFB+512
        CALL    GENPAT
        LD      A,4
        LD      (CSEC),A
        CALL    KDEF
        LD      A,(DSPT)
        LD      (KEOT),A
        LD      A,45h
        CALL    KBLD
        LD      HL,BUFB
        LD      BC,1024
        LD      E,1
        LD      A,1
        CALL    KXFER
        LD      DE,1024
        OR      A
        SBC     HL,DE
        CALL    NZ,ERR1
        CALL    KROK
        CALL    NZ,ERR1
        LD      A,(KRB+5)
        LD      (KT1),A
        CP      6
        CALL    NZ,ERR1
        LD      A,4
TT19L:  LD      (CSEC),A
        CALL    KRSEC
        CALL    NZ,ERR1
        LD      A,(CSEC)
        INC     A
        CP      6
        JR      C,TT19L
        LD      (CSEC),A
        LD      A,1
        LD      (CGEN),A
        CALL    KRSEC
        CALL    NZ,ERR1
        LD      A,(KT1)
        LD      L,A
        LD      H,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

; T20 protected disk: write data ends with IC 01 and NW; value 1 = bytes taken
TT20:   LD      A,54h
        LD      HL,N_WPW
        CALL    TBEGIN
        LD      A,(DSCR)
        INC     A
        CALL    KSEEK
        XOR     A
        CALL    KSIDE
        LD      A,1
        LD      (CSEC),A
        CALL    KDEF
        LD      A,45h
        CALL    KBLD
        LD      HL,BUFT
        LD      BC,512
        LD      E,1
        LD      A,1
        CALL    KXFER
        LD      A,(KRB)
        AND     0C0h
        CP      40h
        LD      A,R_FAIL
        JR      NZ,TT20R
        LD      A,(KRB+1)
        AND     02h
        LD      A,R_FAIL
        JR      Z,TT20R
        LD      A,R_OK
TT20R:  PUSH    AF
        LD      A,(KRB+1)
        LD      E,A
        LD      D,0
        POP     AF
        CALL    TRES
        CALL    KPRST
        CALL    PRDEC
        LD      HL,S_BYTES
        CALL    PRSTR
        JP      CRLF

; T21 format scratch track 2 side 0 (fill 10h), read the sectors and the IDs after the head
; came back, then generation 0 written back
TT21:   LD      A,55h
        LD      HL,N_FORMAT
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        ADD     A,2
        CALL    KSEEK
        CALL    NZ,ERR1
        XOR     A
        CALL    KSIDE
        LD      A,(DSPT)
        LD      B,A
        LD      C,50h
        LD      A,10h
        CALL    KFMT
        CALL    NZ,ERR1
        CALL    KAWAY
        XOR     A
        LD      (BR),A
        LD      A,10h
        CALL    KRFILS
        LD      A,(DSPT)
        INC     A
        CALL    KIDSEQ
        CALL    TW05M
        XOR     A
        LD      (CGEN),A
        CALL    KWGEN
        JP      TW05A

; T22 format with spt + 1 sectors (gap 3 24, fill 30h): DSK keeps spt (the extra one not
; found), HFE / DMK spt + 1. Then the standard track, generation 0.
TT22:   LD      A,56h
        LD      HL,N_FMTPLUS
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      A,(DSCR)
        ADD     A,2
        CALL    KSEEK
        CALL    NZ,ERR1
        XOR     A
        CALL    KSIDE
        LD      A,(DSPT)
        INC     A
        LD      B,A
        LD      C,24
        LD      A,30h
        CALL    KFMT
        CALL    NZ,ERR1
        CALL    KAWAY
        LD      A,(DSPT)
        ADD     A,4
        CALL    KIDSEQ
        LD      A,(MAXR)
        LD      (RMAX2),A
        LD      A,(DSPT)
        LD      B,A
        LD      A,(DMED)
        CP      'D'
        JR      Z,TT22A
        INC     B
TT22A:  LD      A,(RMAX2)
        CP      B
        CALL    NZ,ERR1
        LD      A,1
        LD      (CSEC),A
        LD      A,30h
        CALL    KRFIL
        CALL    NZ,ERR1
        LD      A,(DSPT)
        INC     A
        LD      (CSEC),A
        LD      A,(DMED)
        CP      'D'
        JR      NZ,TT22B
        CALL    KDEF
        CALL    KRNF1
        CALL    NZ,ERR1
        JR      TT22C
TT22B:  LD      A,30h
        CALL    KRFIL
        CALL    NZ,ERR1
TT22C:  LD      A,(DSPT)
        LD      B,A
        LD      C,50h
        LD      A,10h
        CALL    KFMT
        CALL    NZ,ERR1
        XOR     A
        LD      (CGEN),A
        CALL    KWGEN
        LD      A,(RMAX2)
        LD      (MAXR),A
        JP      TW05A

; T23 recalibrate, seek to scratch track 3 and format at once (fill 50h), check after the
; head came back; then every sector written with 50h + R
TT23:   LD      A,57h
        LD      HL,N_FMTSTEP
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        XOR     A
        CALL    KSIDE
        CALL    KRECAL
        CALL    NZ,ERR1
        LD      A,(DSCR)
        ADD     A,3
        CALL    KSEEK
        CALL    NZ,ERR1
        LD      A,(DSPT)
        LD      B,A
        LD      C,50h
        LD      A,50h
        CALL    KFMT
        CALL    NZ,ERR1
        CALL    KAWAY
        XOR     A
        LD      (BR),A
        LD      A,50h
        CALL    KRFILS
        LD      A,50h
        CALL    KWFILS
        LD      A,1
        LD      (BR),A
        LD      A,50h
        CALL    KRFILS
        XOR     A
        LD      (BR),A
        LD      HL,0
        LD      DE,0
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        JP      CRLF

; T24 the register window xFF0..xFFF without the FDC registers (and 7FF1, T25): C..F =
; FCh FCh FFh 3Fh (openMSX, measured on an FS-A1GT), the rest FFh; xFF0 printed only
TT24:   LD      A,58h
        LD      HL,N_WINDOW
        CALL    TBEGIN
        LD      HL,0
        LD      (ERRS),HL
        LD      C,0
TT24L:  LD      A,C
        CALL    KWSKIP
        LD      A,0
        JR      Z,TT24W
        PUSH    BC
        LD      HL,(REGB)
        LD      A,L
        AND     0F0h
        OR      C
        LD      L,A
        LD      A,(DSLOT)
        CALL    RDSLT
        DI
        POP     BC
        LD      B,A
        LD      A,C
        OR      A
        JR      Z,TT24V
        LD      E,0FCh
        CP      0Ch
        JR      Z,TT24E
        CP      0Dh
        JR      Z,TT24E
        LD      E,3Fh
        CP      0Fh
        JR      Z,TT24E
        LD      E,0FFh
TT24E:  LD      A,B
        CP      E
        CALL    NZ,ERR1
TT24V:  LD      A,B
TT24W:  LD      HL,BUFS
        LD      B,0
        ADD     HL,BC
        LD      (HL),A
        INC     C
        LD      A,C
        CP      16
        JR      C,TT24L
        LD      HL,(BUFS+12)
        LD      DE,(BUFS+14)
        CALL    RESERR
        CALL    TRES
        CALL    PRERRS
        CALL    CRLF
        LD      C,0
TT24P:  LD      A,C
        AND     7
        JR      NZ,TT24Q
        LD      HL,S_XFF
        CALL    PRSTR
        LD      A,C
        CALL    PRNIB
        LD      A,':'
        CALL    CHPUT
TT24Q:  LD      A,' '
        CALL    CHPUT
        LD      A,C
        CALL    KWSKIP
        JR      NZ,TT24H
        LD      A,'-'
        CALL    CHPUT
        CALL    CHPUT
        JR      TT24N
TT24H:  LD      HL,BUFS
        LD      B,0
        ADD     HL,BC
        LD      A,(HL)
        CALL    PRHEX
TT24N:  INC     C
        LD      A,C
        AND     7
        CALL    Z,CRLF
        LD      A,C
        CP      16
        JR      C,TT24P
        RET
; Z if window offset A is not read (status, data, turbo R 7FF1)
KWSKIP: LD      B,A
        LD      A,(REGB)
        AND     0Fh
        ADD     A,2
        CP      B
        RET     Z
        INC     A
        CP      B
        RET     Z
        LD      A,(GLUE)
        CP      G_TC2
        RET     NZ
        LD      A,B
        CP      1
        RET

; T25 turbo R 7FF1h (disk change bits 4 / 5), read twice: the read clears them
TT25:   LD      A,59h
        LD      HL,N_DCHG
        CALL    TBEGIN
        LD      A,(GLUE)
        CP      G_TC2
        JR      Z,TT25A
        LD      HL,S_TRONLY
        JP      TSKIP
TT25A:  LD      HL,7FF1h
        LD      A,(DSLOT)
        CALL    RDSLT
        DI
        LD      (TMPB),A
        LD      HL,7FF1h
        LD      A,(DSLOT)
        CALL    RDSLT
        DI
        LD      L,A
        LD      H,0
        LD      A,(TMPB)
        LD      E,A
        LD      D,0
        LD      A,R_INFO
        CALL    TRES
        PUSH    HL
        LD      HL,S_7FF1
        CALL    PRSTR
        POP     HL
        LD      A,E
        CALL    PRHEX
        LD      A,' '
        CALL    CHPUT
        LD      A,L
        CALL    PRHEX
        JP      CRLF

; track image for write track into BUFB: BNSEC sectors (1..BNSEC) of CTRK / CSID, data
; BFILL + R, gap 3 BGAP3. BC = bytes
BLDTRK: LD      DE,BUFB
        LD      B,80
        LD      A,4Eh
        CALL    PUTN
        LD      B,12
        XOR     A
        CALL    PUTN
        LD      B,3
        LD      A,0F6h
        CALL    PUTN
        LD      A,0FCh
        CALL    PUT1
        LD      B,50
        LD      A,4Eh
        CALL    PUTN
        LD      A,1
        LD      (BR),A
BT1:    LD      B,12
        XOR     A
        CALL    PUTN
        LD      B,3
        LD      A,0F5h
        CALL    PUTN
        LD      A,0FEh
        CALL    PUT1
        LD      A,(CTRK)
        CALL    PUT1
        LD      A,(CSID)
        CALL    PUT1
        LD      A,(BR)
        CALL    PUT1
        LD      A,2
        CALL    PUT1
        LD      A,0F7h
        CALL    PUT1
        LD      B,22
        LD      A,4Eh
        CALL    PUTN
        LD      B,12
        XOR     A
        CALL    PUTN
        LD      B,3
        LD      A,0F5h
        CALL    PUTN
        LD      A,0FBh
        CALL    PUT1
        LD      A,(BR)
        LD      C,A
        LD      A,(BFILL)
        ADD     A,C
        LD      B,0
        CALL    PUTN
        LD      B,0
        CALL    PUTN
        LD      A,0F7h
        CALL    PUT1
        LD      A,(BGAP3)
        LD      B,A
        LD      A,4Eh
        CALL    PUTN
        LD      A,(BR)
        INC     A
        LD      (BR),A
        LD      C,A
        LD      A,(BNSEC)
        CP      C
        JR      NC,BT1
        EX      DE,HL
        LD      DE,BUFB
        OR      A
        SBC     HL,DE
        LD      B,H
        LD      C,L
        RET
PUTN:   LD      (DE),A
        INC     DE
        DJNZ    PUTN
        RET
PUT1:   LD      (DE),A
        INC     DE
        RET

; ------------------------------------------------------------------------- test framework
; A = test id (01h.. level 1, 21h.. level 2), HL = name (8 characters at most)
TBEGIN: LD      (TNUM),A
        PUSH    HL
        LD      B,'L'
        CP      20h
        JR      C,TB1
        LD      B,'W'
        SUB     20h
        CP      20h
        JR      C,TB1
        LD      B,'T'                   ; 41h.. TC8566AF
        SUB     20h
TB1:    LD      C,A
        LD      A,B
        CALL    CHPUT
        LD      A,C
        LD      B,2Fh
TB2:    INC     B
        SUB     10
        JR      NC,TB2
        ADD     A,10+'0'
        LD      C,A
        LD      A,B
        CALL    CHPUT
        LD      A,C
        CALL    CHPUT
        LD      A,' '
        CALL    CHPUT
        POP     HL
        LD      B,9
TB3:    LD      A,(HL)
        OR      A
        JR      Z,TB4
        CALL    CHPUT
        INC     HL
        DEC     B
        JR      TB3
TB4:    LD      A,' '
        CALL    CHPUT
        DJNZ    TB4
        RET

; skipped test, HL = reason
TSKIP:  PUSH    HL
        LD      A,R_SKIP
        CALL    TRES0
        POP     HL
        CALL    PRSTR
        JP      CRLF

; result A with values 0
TRES0:  LD      HL,0
        LD      DE,0
; result A (R_xxx), values HL and DE: recorded and printed. Keeps HL, DE.
TRES:   LD      (RV1),HL
        LD      (RV2),DE
        LD      (RRES),A
        CP      R_FAIL
        JR      NZ,TR0
        LD      HL,NFAIL
        INC     (HL)
TR0:    LD      A,(NTEST)
        CP      64
        JR      NC,TR2
        LD      L,A
        INC     A
        LD      (NTEST),A
        LD      H,0
        LD      D,H
        LD      E,L
        ADD     HL,HL
        ADD     HL,DE
        ADD     HL,HL
        LD      DE,RESTAB
        ADD     HL,DE
        LD      A,(TNUM)
        LD      (HL),A
        INC     HL
        LD      A,(RRES)
        LD      (HL),A
        INC     HL
        LD      DE,(RV1)
        LD      (HL),E
        INC     HL
        LD      (HL),D
        INC     HL
        LD      DE,(RV2)
        LD      (HL),E
        INC     HL
        LD      (HL),D
TR2:    LD      A,(RRES)
        LD      C,A
        ADD     A,A
        ADD     A,C
        ADD     A,A
        LD      E,A
        LD      D,0
        LD      HL,S_RES
        ADD     HL,DE
        CALL    PRSTR
        LD      HL,(RV1)
        LD      DE,(RV2)
        LD      A,(RRES)
        RET

; A = R_OK if ERRS = 0, else R_FAIL (keeps HL, DE)
RESERR: PUSH    HL
        LD      HL,(ERRS)
        LD      A,H
        OR      L
        POP     HL
        LD      A,R_OK
        RET     Z
        LD      A,R_FAIL
        RET

; ERRS += 1 (keeps all but flags); the caller, test, track, sector, side go to ELOG
ERR1:   PUSH    HL
        PUSH    DE
        PUSH    AF
        LD      HL,(ERRS)
        INC     HL
        LD      (ERRS),HL
        LD      A,(ELOG+7Fh)            ; ring index
        AND     0Fh
        INC     A
        LD      (ELOG+7Fh),A
        DEC     A
        ADD     A,A
        ADD     A,A
        ADD     A,A
        LD      E,A
        LD      D,0
        LD      HL,ELOG
        ADD     HL,DE
        EX      DE,HL
        LD      HL,6
        ADD     HL,SP
        LD      A,(HL)
        LD      (DE),A
        INC     HL
        INC     DE
        LD      A,(HL)
        LD      (DE),A
        INC     DE
        LD      A,(TNUM)
        LD      (DE),A
        INC     DE
        LD      A,(CTRK)
        LD      (DE),A
        INC     DE
        LD      A,(CSEC)
        LD      (DE),A
        INC     DE
        LD      A,(CSID)
        LD      (DE),A
        POP     AF
        POP     DE
        POP     HL
        RET
; ERRS += A
ERRADD: PUSH    HL
        PUSH    DE
        LD      HL,(ERRS)
        LD      E,A
        LD      D,0
        ADD     HL,DE
        LD      (ERRS),HL
        POP     DE
        POP     HL
        RET

; "n err " when ERRS > 0
PRERRS: PUSH    HL
        LD      HL,(ERRS)
        LD      A,H
        OR      L
        JR      Z,PE1
        CALL    PRDEC
        LD      HL,S_ERR
        CALL    PRSTR
PE1:    POP     HL
        RET

; PHYDIO error A
PRERR:  PUSH    AF
        LD      HL,S_PHYERR
        CALL    PRSTR
        POP     AF
        CALL    PRDECA
        JP      CRLF

; ------------------------------------------------------------------------- disk ROM
; PHYDIO on drive A: DE = sector, B = count, HL = buffer. CY = error, A = code
PREAD:  LD      A,(DMEDIA)
        LD      C,A
        XOR     A
        CALL    PHYDIO
        EI
        RET
PWRITE: LD      A,(DMEDIA)
        LD      C,A
        XOR     A
        SCF
        CALL    PHYDIO
        EI
        RET

; ------------------------------------------------------------------------- patterns
; HL = LBA of CTRK, CSID, CSEC
LBAOF:  LD      A,(CTRK)
        LD      L,A
        LD      H,0
        LD      A,(DSID)
        LD      E,A
        LD      D,0
        CALL    MULHL
        LD      A,(CSID)
        LD      E,A
        LD      D,0
        ADD     HL,DE
        LD      A,(DSPT)
        LD      E,A
        CALL    MULHL
        LD      A,(CSEC)
        DEC     A
        LD      E,A
        LD      D,0
        ADD     HL,DE
        RET

; LBA HL -> CTRK, CSID, CSEC
LBA2CHS:
        LD      A,(DSPT)
        LD      C,A
        CALL    DIV8
        INC     A
        LD      (CSEC),A
        LD      A,(DSID)
        LD      C,A
        CALL    DIV8
        LD      (CSID),A
        LD      A,L
        LD      (CTRK),A
        RET

; sector pattern of CTRK, CSID, CSEC, CGEN into HL (see make_images.py)
GENPAT: PUSH    HL
        CALL    LBAOF
        LD      (TMPW),HL
        POP     DE
        LD      A,53h
        LD      (DE),A
        INC     DE
        LD      A,(CTRK)
        LD      (DE),A
        INC     DE
        LD      A,(CSID)
        LD      (DE),A
        INC     DE
        LD      A,(CSEC)
        LD      (DE),A
        INC     DE
        LD      A,(TMPW)
        LD      (DE),A
        INC     DE
        LD      A,(TMPW+1)
        LD      (DE),A
        INC     DE
        LD      A,(CGEN)
        LD      (DE),A
        INC     DE
        LD      A,0A5h
        LD      (DE),A
        INC     DE
        ; seed = lo * 3 + hi * 11h + gen * 47h
        LD      A,(TMPW)
        LD      B,A
        ADD     A,A
        ADD     A,B
        LD      C,A
        LD      A,(TMPW+1)
        LD      B,A
        ADD     A,A
        ADD     A,A
        ADD     A,A
        ADD     A,A
        ADD     A,B
        ADD     A,C
        LD      C,A
        LD      A,(CGEN)
        OR      A
        JR      Z,GP0
        LD      B,A
        LD      A,C
GPG:    ADD     A,47h
        DJNZ    GPG
        LD      C,A
GP0:    LD      A,C
        ADD     A,8
        LD      B,248
GP1:    LD      (DE),A
        INC     DE
        INC     A
        DJNZ    GP1
        LD      A,C
        LD      B,0
GP2:    LD      H,A
        CPL
        LD      (DE),A
        INC     DE
        LD      A,H
        INC     A
        DJNZ    GP2
        RET

; Z if the 512 bytes at HL are the pattern of CTRK, CSID, CSEC, CGEN
CHKSEC: PUSH    HL
        LD      HL,BUFS
        CALL    GENPAT
        POP     HL
        LD      DE,BUFS
; Z if 512 bytes at HL and DE are equal
CMP512: LD      BC,512
CM1:    LD      A,(DE)
        CP      (HL)
        RET     NZ
        INC     HL
        INC     DE
        DEC     BC
        LD      A,B
        OR      C
        JR      NZ,CM1
        RET

; Z if the 512 bytes at HL are all A
CHKFIL: LD      BC,512
        LD      E,A
CF1:    LD      A,(HL)
        CP      E
        RET     NZ
        INC     HL
        DEC     BC
        LD      A,B
        OR      C
        JR      NZ,CF1
        RET

; ------------------------------------------------------------------------- arithmetic
; HL = HL * DE (16 bit)
MULHL:  LD      B,H
        LD      C,L
        LD      HL,0
        LD      A,16
MH1:    ADD     HL,HL
        EX      DE,HL
        ADD     HL,HL
        EX      DE,HL
        JR      NC,MH2
        ADD     HL,BC
MH2:    DEC     A
        JR      NZ,MH1
        RET

; DE:HL = BC * DE
MUL16:  LD      HL,0
        LD      A,16
MU1:    ADD     HL,HL
        RL      E
        RL      D
        JR      NC,MU2
        ADD     HL,BC
        JR      NC,MU2
        INC     DE
MU2:    DEC     A
        JR      NZ,MU1
        RET

; Q32 = Q32 / BC, HL = remainder
DIVU:   LD      HL,0
        LD      A,32
DV1:    PUSH    AF
        LD      IX,Q32
        SLA     (IX+0)
        RL      (IX+1)
        RL      (IX+2)
        RL      (IX+3)
        ADC     HL,HL
        JR      C,DV3
        OR      A
        SBC     HL,BC
        JR      NC,DV2
        ADD     HL,BC
        JR      DV4
DV3:    OR      A
        SBC     HL,BC
DV2:    INC     (IX+0)
DV4:    POP     AF
        DEC     A
        JR      NZ,DV1
        RET

; HL = HL / C, A = remainder
DIV8:   XOR     A
        LD      B,16
D81:    ADD     HL,HL
        RLA
        CP      C
        JR      C,D82
        SUB     C
        INC     L
D82:    DJNZ    D81
        RET

; HL = Q32 loop iterations in 0.1 ms (FFFFh at most)
T10:    LD      BC,(IPF)
        CALL    DIVU
        LD      (TMPW),HL               ; remainder
        LD      BC,(Q32)
        LD      DE,(FTX)
        CALL    MUL16
        LD      (A32),HL
        LD      (A32+2),DE
        LD      BC,(TMPW)
        LD      DE,(FTX)
        CALL    MUL16
        LD      (Q32),HL
        LD      (Q32+2),DE
        LD      BC,(IPF)
        CALL    DIVU
        LD      HL,(A32)
        LD      DE,(Q32)
        ADD     HL,DE
        LD      (Q32),HL
        LD      HL,(A32+2)
        LD      DE,(Q32+2)
        ADC     HL,DE
        LD      (Q32+2),HL
        LD      BC,100
        CALL    DIVU
        LD      HL,(Q32+2)
        LD      A,H
        OR      L
        LD      HL,(Q32)
        RET     Z
        LD      HL,0FFFFh
        RET

; HL frames -> HL in 0.1 s
FR2DS:  LD      B,H
        LD      C,L
        LD      DE,(FTX)
        CALL    MUL16
        LD      (Q32),HL
        LD      (Q32+2),DE
        LD      BC,10000
        CALL    DIVU                    ; 10 ms
        LD      HL,(Q32)
        LD      C,10
        JP      DIV8

; TCNT -> (HL), 3 bytes
TSAVE:  EX      DE,HL
        LD      HL,TCNT
        LD      BC,3
        LDIR
        RET

; Q32 = (HL) - (DE), 3 bytes
TSUB:   LD      IX,Q32
        LD      B,3
        OR      A
TSB1:   LD      A,(HL)
        EX      DE,HL
        SBC     A,(HL)
        EX      DE,HL
        LD      (IX+0),A
        INC     HL
        INC     DE
        INC     IX
        DJNZ    TSB1
        LD      (IX+0),0
        RET

; ------------------------------------------------------------------------- output
PRSTR:  LD      A,(HL)
        OR      A
        RET     Z
        CALL    CHPUT
        INC     HL
        JR      PRSTR

CRLF:   LD      A,13
        CALL    CHPUT
        LD      A,10
        JP      CHPUT

; A-th zero terminated string from HL
PRSEL:  OR      A
        JR      Z,PRSTR
        LD      B,A
PS1:    LD      A,(HL)
        INC     HL
        OR      A
        JR      NZ,PS1
        DJNZ    PS1
        JR      PRSTR

PRHEX:  PUSH    AF
        RRCA
        RRCA
        RRCA
        RRCA
        CALL    PRNIB
        POP     AF
PRNIB:  AND     0Fh
        ADD     A,'0'
        CP      3Ah
        JR      C,PN1
        ADD     A,7
PN1:    JP      CHPUT

PRDECA: LD      L,A
        LD      H,0
; HL in decimal
PRDEC:  PUSH    HL
        PUSH    DE
        PUSH    BC
        LD      E,0
        LD      BC,-10000
        CALL    PD1
        LD      BC,-1000
        CALL    PD1
        LD      BC,-100
        CALL    PD1
        LD      BC,-10
        CALL    PD1
        LD      A,L
        ADD     A,'0'
        CALL    CHPUT
        POP     BC
        POP     DE
        POP     HL
        RET
PD1:    LD      A,2Fh
PD2:    INC     A
        ADD     HL,BC
        JR      C,PD2
        SBC     HL,BC
        CP      '0'
        JR      NZ,PD3
        INC     E
        DEC     E
        RET     Z
PD3:    LD      E,1
        JP      CHPUT

; HL in 0.1 ms: "12.3ms"
PRT10:  PUSH    HL
        PUSH    DE
        LD      C,10
        CALL    DIV8
        PUSH    AF
        CALL    PRDEC
        LD      A,'.'
        CALL    CHPUT
        POP     AF
        ADD     A,'0'
        CALL    CHPUT
        LD      HL,S_MS
        CALL    PRSTR
        POP     DE
        POP     HL
        RET

; HL in 0.1 s: "12.3s"
PRDS:   PUSH    HL
        LD      C,10
        CALL    DIV8
        PUSH    AF
        CALL    PRDEC
        LD      A,'.'
        CALL    CHPUT
        POP     AF
        ADD     A,'0'
        CALL    CHPUT
        LD      A,'s'
        CALL    CHPUT
        POP     HL
        RET

; ------------------------------------------------------------------------- strings
S_TITLE:    DB  "FDDTEST 1 - FDD / FDC test",13,10,0
S_NOFDC:    DB  "No disk interface",13,10,0
S_NODESC:   DB  "Drive A: no FDDTEST disk (make_images.py)",13,10,0
S_MSX:      DB  "MSX",0
S_VER:      DB  "1 ",0,"2 ",0,"2+ ",0," turbo R ",0
S_HZ60:     DB  "60Hz",13,10,0
S_HZ50:     DB  "50Hz",13,10,0
S_FDC:      DB  "FDC slot ",0
S_GLUE:     DB  "unknown",0,"WD2793 Philips/Sony",0,"WD2793 National",0
            DB  "TC8566AF 7FF8",0,"TC8566AF 7FF2",0,"WD2793 Canon",0
            DB  "WD2793 Sanyo",0,"WD2793 Toshiba",0,"WD2793 Victor",0
S_DRV:      DB  " drv",13,10,0
S_DISK:     DB  "Disk ",0
S_DSK:      DB  " DSK ",0
S_HFE:      DB  " HFE ",0
S_DMK:      DB  " DMK ",0
S_MEDIA:    DB  " media ",0
S_MAGIC:    DB  "FDDTEST1"
S_PMAGIC:   DB  "FDDTESTR"
            IF  AUTO
            ELSE
S_MENU:     DB  "1 level 1 (disk ROM)  2 level 2 (FDC)",13,10
            DB  "3 all + protocol  4 check after remount",13,10,0
S_KEY:      DB  "Press a key",13,10,0
            ENDIF
S_DONE:     DB  "FDDTEST DONE",13,10,0
S_SUM1:     DB  "Tests ",0
S_SUM2:     DB  ", failed ",0
S_L1:       DB  "-- level 1: disk ROM",13,10,0
S_L2:       DB  "-- level 2: controller",13,10,0
S_NOL2:     DB  "unknown FDC: no level 2",13,10,0
S_RES:      DB  "OK   ",0,"FAIL ",0,"--   ",0,"INFO ",0
S_WRITABLE: DB  "writable",0
S_PROTECTED: DB "protected",0
S_SEC:      DB  " sec ",0
S_ERR:      DB  " err ",0
S_PHYERR:   DB  "error ",0
S_MS:       DB  "ms",0
S_ST:       DB  "st ",0
S_PULSE:    DB  " pulse ",0
S_NOIDX:    DB  "no index",0
S_SEEK40:   DB  "0-40 ",0
S_RMAX:     DB  "R max ",0
S_BYTES:    DB  " B ",0
S_IDS:      DB  " ID ",0
S_SS:       DB  "single sided",0
S_FIRSTID:  DB  "1st ID ",0
S_NAT:      DB  "National only",0
S_DCONLY:   DB  "Philips/Sony, Canon, Toshiba only",0
S_7FFA:     DB  "7FFA = ",0
S_FLAGS:    DB  "flags ",0
S_NOPROT:   DB  "no protocol",0
S_PROTOK:   DB  "Protocol written",13,10,0
S_PROTERR:  DB  "Protocol write error",13,10,0
S_ST3:      DB  "ST3 ",0
S_XFF:      DB  "  xFF",0
S_7FF1:     DB  "7FF1: ",0
S_TRONLY:   DB  "turbo R only",0
S_NORES:    DB  "no result ",0
S_SIS:      DB  "SIS ",0
S_INV:      DB  " inv ",0

N_WPCHK:    DB  "WPCHK",0
N_READALL:  DB  "READALL",0
N_RANDOM:   DB  "RANDOM",0
N_WRITE:    DB  "WRITE",0
N_CHECK:    DB  "CHECK",0
N_REST:     DB  "RESTORE",0
N_INDEX:    DB  "INDEX",0
N_SEEK:     DB  "SEEK",0
N_SEEKEND:  DB  "SEEKEND",0
N_RADDR:    DB  "RADDR",0
N_READ:     DB  "READ",0
N_MREAD:    DB  "MREAD",0
N_RNF:      DB  "RNF",0
N_TRKREG:   DB  "TRKREG",0
N_SIDECMP:  DB  "SIDECMP",0
N_LOST:     DB  "LOST",0
N_FORCE:    DB  "FORCE",0
N_SIDESW:   DB  "SIDESW",0
N_WRSEC:    DB  "WRSEC",0
N_WRDEL:    DB  "WRDEL",0
N_MWRITE:   DB  "MWRITE",0
N_WPW:      DB  "WPWRITE",0
N_WTRACK:   DB  "WTRACK",0
N_WTRK10:   DB  "WTRKPLUS",0
N_FMTSTEP:  DB  "FMTSTEP",0
N_ROMWIN:   DB  "ROMWIN",0
N_RECAL:    DB  "RECAL",0
N_DRVST:    DB  "DRVST",0
N_ROTATE:   DB  "ROTATE",0
N_READID:   DB  "READID",0
N_MTREAD:   DB  "MTREAD",0
N_RDTRACK:  DB  "RDTRACK",0
N_HEADCMP:  DB  "HEADCMP",0
N_WRONGC:   DB  "WRONGCYL",0
N_OVERRUN:  DB  "OVERRUN",0
N_INVALID:  DB  "INVALID",0
N_FORMAT:   DB  "FORMAT",0
N_FMTPLUS:  DB  "FMTPLUS",0
N_WINDOW:   DB  "WINDOW",0
N_DCHG:     DB  "DSKCHG",0
N_CTRL:     DB  "CTRLREG",0

; ------------------------------------------------------------------------- RAM code
; Copied to RAMCODE. Every routine switches page 1 to the disk interface, works with
; interrupts off and switches back; addresses and conditions patched by SETGLUE / TSETUP.
RAMSRC:
        .PHASE  RAMCODE
RENTER: DI
        LD      A,(DSLOT)
        LD      H,40h
        CALL    ENASLT
        DI
        RET
RLEAVE: PUSH    AF
        LD      A,(OWNSLT)
        LD      H,40h
        CALL    ENASLT
        DI
        POP     AF
        RET

; A = (REGB + A)
RGET:    LD      (RTMP),A
        CALL    RENTER
        LD      HL,(REGB)
        LD      A,(RTMP)
        ADD     A,L
        LD      L,A
        LD      A,(HL)
        JP      RLEAVE

; (REGB + A) = E
RPUT:    LD      (RTMP),A
        LD      A,E
        LD      (RTMP+1),A
        CALL    RENTER
        LD      HL,(REGB)
        LD      A,(RTMP)
        ADD     A,L
        LD      L,A
        LD      A,(RTMP+1)
        LD      (HL),A
        JP      RLEAVE

; command A, then a short delay
RCMDW:  LD      (XCMD),A
        CALL    RENTER
        LD      HL,(REGB)
        LD      A,(XCMD)
        LD      (HL),A
        LD      B,20
        DJNZ    $
        JP      RLEAVE

; Timed wait: loop until (TADDR) AND TMASK XOR TVAL is zero (TJPZ = 1) or not zero (0),
; counting iterations in TCNT (continues) and frames down from TFRM. TEVT 0 hit, 1 timeout.
TSETUP: LD      HL,(TADDR)
        LD      (TLA+1),HL
        LD      A,(TMASK)
        LD      (TLM+1),A
        LD      A,(TVAL)
        LD      (TLV+1),A
        LD      A,(TJPZ)
        OR      A
        LD      A,0CAh                  ; JP Z
        JR      NZ,TS1
        LD      A,0C2h                  ; JP NZ
TS1:    LD      (TLJ),A
        RET
RTCMD:  CALL    RENTER
        CALL    TSETUP
        LD      HL,(REGB)
        LD      A,(XCMD)
        LD      (HL),A
        LD      B,20
        DJNZ    $
        JR      TLGO
RTWAIT: CALL    RENTER
        CALL    TSETUP
TLGO:   LD      DE,(TCNT)
        LD      A,(TCNT+2)
        LD      C,A
TLA:    LD      A,(0)
TLM:    AND     0
TLV:    XOR     0
TLJ:    JP      Z,THIT
        IN      A,(99h)
        RLCA
        JR      NC,TL2
        LD      HL,(TFRM)
        DEC     HL
        LD      (TFRM),HL
        LD      A,H
        OR      L
        JR      Z,TTO
TL2:    INC     E
        JP      NZ,TLA
        INC     D
        JP      NZ,TLA
        INC     C
        JP      TLA
THIT:   XOR     A
        JR      TEND
TTO:    LD      A,1
TEND:   LD      (TEVT),A
        LD      (TCNT),DE
        LD      A,C
        LD      (TCNT+2),A
        JP      RLEAVE

; Command XCMD with data (XDIR 0 in, 1 out) through XBUF / XLEN. In: when XLEN is
; reached, D0h at once (XSTOP) or the rest is read and dropped (XOVF). Out: when XLEN is
; written, D0h at the next DRQ (XSTOP) or XFILL until the end. Ends with INTRQ or after
; XTOUT x ~0.8 s (D0h, XTO). XSTAT = status, XPTR / XREM = pointer / count left.
; Worst case DRQ to data register about 100 T (a byte lasts 114 T at 3.58 MHz).
RXFER:  CALL    RENTER
        LD      HL,FDIN
        LD      A,(XDIR)
        OR      A
        JR      Z,RX1
        LD      HL,FDOUT
RX1:    LD      (FWJ+1),HL
        XOR     A
        LD      (XOVF),A
        LD      (XTO),A
        LD      A,(XTOUT)
        LD      (XTOC),A
        LD      HL,(REGB)
        LD      A,(XCMD)
        LD      (HL),A
        LD      B,20
        DJNZ    $
        LD      HL,(XBUF)
        LD      BC,(XLEN)
        LD      DE,0
FW:
FWA:    LD      A,(0)
        ADD     A,A
FWJ:    JP      NC,FDIN
        DEC     E
        JP      NZ,FW
FWB:    LD      A,(0)
        ADD     A,A
FWI:    JP      P,FEND
        DEC     D
        JP      NZ,FW
        LD      A,(XTOC)
        DEC     A
        LD      (XTOC),A
        JP      NZ,FW
        LD      A,1
        LD      (XTO),A
        JR      FSTOP
FDIN:
FDINA:  LD      A,(0)
        LD      (HL),A
        LD      E,0                     ; no slow path while bytes flow
        INC     HL
        DEC     BC
        LD      A,B
        OR      C
        JP      NZ,FW
        LD      A,(XSTOP)
        OR      A
        JR      NZ,FSTOP
        LD      (XPTR),HL
        LD      HL,FDSK
        LD      (FWJ+1),HL
        LD      HL,(XPTR)
        JP      FW
FDSK:
FDSKA:  LD      A,(0)
        LD      E,0
        LD      A,1
        LD      (XOVF),A
        JP      FW
FDOUT:  LD      A,(HL)
FDOA:   LD      (0),A
        LD      E,0
        INC     HL
        DEC     BC
        LD      A,B
        OR      C
        JP      NZ,FW
        LD      (XPTR),HL
        LD      HL,FDFIL
        LD      A,(XSTOP)
        OR      A
        JR      Z,FO1
        LD      HL,FSTOP
FO1:    LD      (FWJ+1),HL
        LD      HL,(XPTR)
        JP      FW
FDFIL:  LD      A,(XFILL)
FDFA:   LD      (0),A
        LD      E,0
        JP      FW
FSTOP:  LD      (XPTR),HL
        LD      (XREM),BC
        LD      HL,(REGB)
        LD      (HL),0D0h
        JR      FEX
FEND:   LD      (XPTR),HL
        LD      (XREM),BC
FEX:    LD      B,20
        DJNZ    $
        LD      HL,(REGB)
        LD      A,(HL)
        LD      (XSTAT),A
        JP      RLEAVE

; ---- TC8566AF. MSR, data and control 1 addresses patched by KGLUE.
; wait for RQM: A = MSR, NC; CY after 65536 polls
KWRQM:  LD      DE,0
KWQ1:
KMS1:   LD      A,(0)
        OR      A
        RET     M
        DEC     E
        JR      NZ,KWQ1
        DEC     D
        JR      NZ,KWQ1
        SCF
        RET

; after a data register access, before the next MSR read
KPAUSE: PUSH    BC
        LD      B,6
        DJNZ    $
        POP     BC
        RET

; a result left from an earlier command is read and dropped
KFLUSH: LD      B,16
KFL1:
KMS2:   LD      A,(0)
        AND     0E0h
        CP      0C0h                    ; RQM, DIO, no NDM
        RET     NZ
KDA3:   LD      A,(0)
        CALL    KPAUSE
        DJNZ    KFL1
        RET

; command phase: KCL bytes from KCB. Before the first byte the FDC must be idle, before the
; others busy and asking for data (a refused command ends at once). CY = error, KERR
KSND:   LD      HL,KCB
        LD      A,(KCL)
        LD      B,A
        LD      C,0                     ; CB expected
KS1:    PUSH    BC
        CALL    KWRQM
        POP     BC
        JR      C,KSE1
        AND     50h                     ; DIO, CB
        CP      C
        JR      NZ,KSE2
        LD      A,(HL)
KDA1:   LD      (0),A
        CALL    KPAUSE
        INC     HL
        LD      C,10h
        DJNZ    KS1
        OR      A
        RET
KSE1:   LD      A,1
        JR      KSE
KSE2:   LD      A,2
KSE:    LD      (KERR),A
        SCF
        RET

; result phase into KRB (8 bytes at most), KRN = count. CY = timeout (KERR 3)
KRSR:   LD      HL,KRB
        LD      B,0
KR1:    PUSH    BC
        CALL    KWRQM
        POP     BC
        JR      C,KR9
        AND     60h                     ; DIO, NDM
        CP      40h
        JR      NZ,KR8
KDA2:   LD      A,(0)
        LD      (HL),A
        INC     HL
        INC     B
        CALL    KPAUSE
        LD      A,B
        CP      8
        JR      C,KR1
KR8:    LD      A,B
        LD      (KRN),A
        OR      A
        RET
KR9:    LD      A,B
        LD      (KRN),A
        LD      A,3
        LD      (KERR),A
        SCF
        RET

; Command KCB / KCL, execution phase by XDIR: 0 read into XBUF, 1 write from XBUF, 2 none.
; After XLEN bytes: TC (XSTOP) or the rest dropped / XFILL given (counted in KOVN). Then
; the result into KRB / KRN. XPTR = end of the data; XTO = no end after XTOUT x 65536
; polls (TC given). Per byte about 100 T (a byte lasts 114 T at 3.58 MHz).
KRUN:   CALL    RENTER
        XOR     A
        LD      (KERR),A
        LD      (KRN),A
        LD      (XTO),A
        LD      HL,0
        LD      (KOVN),HL
        CALL    KFLUSH
        CALL    KSND
        JP      NC,KXEC
        LD      HL,(XBUF)
        LD      (XPTR),HL
        JP      RLEAVE
; data and result of a command started by KTCMD
KFIN:   CALL    RENTER
        XOR     A
        LD      (KRN),A
KXEC:   XOR     A
        LD      (XTO),A
        LD      HL,0
        LD      (KOVN),HL
        LD      A,(XTOUT)
        LD      (XTOC),A
        LD      HL,(XBUF)
        LD      (XPTR),HL
        LD      A,(XDIR)
        CP      2
        JP      Z,KND
        LD      BC,(XLEN)
        LD      A,B
        OR      C
        JP      Z,KDL0
        LD      A,C                     ; B = low byte, C = high byte rounded up
        LD      C,B
        LD      B,A
        OR      A
        JR      Z,KX1
        INC     C
KX1:    LD      DE,0
        LD      A,(XDIR)
        OR      A
        JR      NZ,KWL
KRL:
KRM1:   LD      A,(0)                   ; MSR
        ADD     A,A                     ; C = RQM
        JR      C,KRQ
        DEC     E
        JP      NZ,KRL
        DEC     D
        JP      NZ,KRL
        LD      A,(XTOC)
        DEC     A
        LD      (XTOC),A
        JP      NZ,KRL
        JP      KTO0
KRQ:    ADD     A,A                     ; C = DIO, S = NDM
        JP      P,KREND
KRD1:   LD      A,(0)                   ; data
        LD      (HL),A
        INC     HL
        LD      E,0                     ; no slow path while bytes flow
        DJNZ    KRL
        DEC     C
        JP      NZ,KRL
        JP      KFULL
KWL:
KWM1:   LD      A,(0)
        ADD     A,A
        JR      C,KWQ
        DEC     E
        JP      NZ,KWL
        DEC     D
        JP      NZ,KWL
        LD      A,(XTOC)
        DEC     A
        LD      (XTOC),A
        JP      NZ,KWL
        JP      KTO0
KWQ:    ADD     A,A
        JP      P,KREND
        LD      A,(HL)
KWD1:   LD      (0),A
        INC     HL
        LD      E,0
        DJNZ    KWL
        DEC     C
        JP      NZ,KWL
KFULL:  LD      A,(XSTOP)
        OR      A
        CALL    NZ,KTCP
KDL0:   LD      (XPTR),HL
        LD      HL,0
        LD      DE,0
KDL:
KDM1:   LD      A,(0)
        ADD     A,A
        JR      C,KDQ
        DEC     E
        JP      NZ,KDL
        DEC     D
        JP      NZ,KDL
        LD      A,(XTOC)
        DEC     A
        LD      (XTOC),A
        JP      NZ,KDL
        JR      KTOUT
KDQ:    ADD     A,A
        JP      P,KDEND
        INC     HL
        LD      E,0
        JR      C,KDR
        LD      A,(XFILL)
KDD2:   LD      (0),A
        JP      KDL
KDR:
KDD1:   LD      A,(0)
        JP      KDL
KREND:  LD      (XPTR),HL
        LD      HL,0
KDEND:  LD      (KOVN),HL
        CALL    KRSR
        JP      RLEAVE
KTO0:   LD      (XPTR),HL
        LD      HL,0
KTOUT:  LD      (KOVN),HL
        LD      A,1
        LD      (XTO),A
        CALL    KTCP
        CALL    KRSR
        JP      RLEAVE
; no execution phase for the CPU: wait for RQM without NDM, then the result
KND:    LD      DE,0
KN1:
KNM1:   LD      A,(0)
        AND     0A0h                    ; RQM, NDM
        CP      80h
        JR      Z,KN9
        DEC     E
        JR      NZ,KN1
        DEC     D
        JR      NZ,KN1
        LD      A,(XTOC)
        DEC     A
        LD      (XTOC),A
        JR      NZ,KN1
        LD      A,1
        LD      (XTO),A
KN9:    CALL    KRSR
        JP      RLEAVE

; terminal count: control 1 bit 0 (the disk ROM writes 03h, then 02h)
KTCP:   LD      A,3
KC1A:   LD      (0),A
        LD      A,2
KC1B:   LD      (0),A
        RET

; command KCB, then the timed wait of RTCMD (TADDR, TMASK, TVAL, TJPZ, TCNT, TFRM, TEVT)
KTCMD:  CALL    RENTER
        CALL    TSETUP
        XOR     A
        LD      (KERR),A
        CALL    KFLUSH
        CALL    KSND
        JP      NC,TLGO
        LD      A,1
        LD      (TEVT),A
        JP      RLEAVE

; sense interrupt status until ST0 bit 5 (seek end), loops counted in TCNT, frames down
; from TFRM. TEVT 0: KRB = ST0, PCN; 1: timeout or error
KSEEKW: CALL    RENTER
KSW1:   LD      A,8
        LD      (KCB),A
        LD      A,1
        LD      (KCL),A
        CALL    KSND
        JR      C,KSWE
        CALL    KRSR
        JR      C,KSWE
        LD      A,(KRN)
        CP      2
        JR      C,KSW2
        LD      A,(KRB)
        AND     20h
        JR      NZ,KSWH
KSW2:   LD      HL,(TCNT)
        INC     HL
        LD      (TCNT),HL
        LD      A,H
        OR      L
        JR      NZ,KSW3
        LD      HL,TCNT+2
        INC     (HL)
KSW3:   IN      A,(99h)
        RLCA
        JR      NC,KSW1
        LD      HL,(TFRM)
        DEC     HL
        LD      (TFRM),HL
        LD      A,H
        OR      L
        JR      NZ,KSW1
KSWE:   LD      A,1
        JR      KSWX
KSWH:   XOR     A
KSWX:   LD      (TEVT),A
        JP      RLEAVE

RTMP:   DW      0
        .DEPHASE
RAMEND:

        IF      $ < 8000h
        DS      8000h-$, 0FFh           ; 16 kB like a real cartridge
        ENDIF
        IF      $ > 8000h
        ERROR   "ROM larger than 16 kB"
        ENDIF
        IF      RAMEND-RAMSRC > 0C00h
        ERROR   "RAM code larger than 3 kB"
        ENDIF
