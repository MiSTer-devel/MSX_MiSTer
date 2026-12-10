; JOYTEST for MSX - what the joystick ports answer to a game
;
; Copyright (c) 2026 Molekula
; SPDX-License-Identifier: GPL-3.0-or-later
;
; 16 kB cartridge ROM at 4000h, runs from INIT and never returns (reset to leave).
; Every frame, for both joystick ports:
;   mouse read   the standard MSX mouse protocol: pin 8 high / low / high / low, one nibble
;                after each edge (X high, X low, Y high, Y low). Four F nibbles (X = Y = -1)
;                is what a joystick at rest or an empty port gives: games take it as "no
;                mouse". A joystick ignores the protocol: F with pin 8 high (its switches are
;                on pin 8), its directions with pin 8 low, so the two low reads are equal.
;                Anything else is a mouse (at rest 0 0 0 0).
;   joystick     R14 with pin 8 low and high (directions bits 0-3, triggers 4-5, 0 = active).
;   cursor       the mouse offsets added up as a game does (X and Y positive = left / up on
;                the MSX mouse), only in frames seen as a mouse. A game stuck in mouse mode
;                with a joystick gets X = Y = -1 every frame: its cursor drifts right / down.
;   counters     frames seen as mouse / joystick, switches between them, the last 32 frames.
; SPACE clears the counters and the cursor.
;
; Build: build.sh (pasmo).

INITXT  EQU     006Ch
LDIRVM  EQU     005Ch
SNSMAT  EQU     0141h
LINL40  EQU     0F3AEh
TXTNAM  EQU     0F3B3h
CNSDFG  EQU     0F3DEh
CSRSW   EQU     0FCA9h

BUF     EQU     8100h           ; screen copy, 40 x 21
ROWS    EQU     21
P1      EQU     8000h           ; port state, PSIZE bytes each
P2      EQU     8040h

; port state (IX)
N0      EQU     0               ; mouse nibbles X high, X low, Y high, Y low
J0      EQU     4               ; R14 with pin 8 low
J1      EQU     5               ; R14 with pin 8 high
CLS     EQU     6               ; 'M' or 'J'
PREV    EQU     7
DX      EQU     8
DY      EQU     9
POSX    EQU     10              ; word
POSY    EQU     12
CNTM    EQU     14
CNTJ    EQU     16
NSW     EQU     18
HIST    EQU     20              ; 32 bytes
ROW     EQU     52              ; first screen row of the port
R15V    EQU     53              ; R15 with pin 8 low (port select, pins 6/7 high)
PIN8    EQU     54              ; R15 bit of pin 8
PSIZE   EQU     55

        ORG     4000h
        DB      "AB"
        DW      INIT
        DW      0, 0, 0
        DS      6

INIT:   DI
        LD      SP, 0F380h
        XOR     A
        LD      (CNSDFG), A
        LD      (CSRSW), A
        LD      A, 40
        LD      (LINL40), A
        CALL    INITXT
        LD      HL, BUF                 ; clear the screen copy
        LD      (HL), ' '
        LD      DE, BUF + 1
        LD      BC, 40 * ROWS - 1
        LDIR
        LD      IX, P1
        LD      (IX + ROW), 3
        LD      (IX + R15V), 08Fh       ; port 1, pins 6/7 high, kana LED off
        LD      (IX + PIN8), 10h
        LD      DE, T_P1
        CALL    SETUP
        LD      IX, P2
        LD      (IX + ROW), 11
        LD      (IX + R15V), 0CFh       ; port 2
        LD      (IX + PIN8), 20h
        LD      DE, T_P2
        CALL    SETUP
        LD      BC, 0000h
        CALL    POS
        LD      DE, T_HEAD
        CALL    PUTS
        LD      BC, 0100h
        CALL    POS
        LD      DE, T_HEAD2
        CALL    PUTS
        LD      BC, 1300h
        CALL    POS
        LD      DE, T_FOOT
        CALL    PUTS
        LD      A, 7                    ; R7: port A input, port B output, sound off
        LD      E, 0BFh
        CALL    WRPSG
        EI

LOOP:   HALT
        LD      IX, P1
        CALL    PROBE
        CALL    ANALYZE
        CALL    RENDER
        LD      IX, P2
        CALL    PROBE
        CALL    ANALYZE
        CALL    RENDER
        LD      A, 8                    ; SPACE: clear
        CALL    SNSMAT
        RRCA
        JR      C, SHOW
        LD      IX, P1
        CALL    CLEAR
        LD      IX, P2
        CALL    CLEAR
SHOW:   LD      HL, BUF
        LD      DE, (TXTNAM)
        LD      BC, 40 * ROWS
        CALL    LDIRVM
        JR      LOOP

; ------------------------------------------------------------------------- port access
WRPSG:  OUT     (0A0h), A               ; A = register, E = value
        LD      A, E
        OUT     (0A1h), A
        RET

RD14:   LD      A, 14
        OUT     (0A0h), A
        IN      A, (0A2h)
        RET

DLY:    LD      B, 40                   ; about 150 us at 3.58 MHz
DLY1:   DJNZ    DLY1
        RET

SETPIN: LD      A, (IX + R15V)          ; Z: pin 8 low, NZ: high
        JR      Z, SETP1
        OR      (IX + PIN8)
SETP1:  LD      E, A
        LD      A, 15
        JP      WRPSG

; mouse read first (pin 8 stays low between frames, longer than the mouse timeout),
; then the joystick with pin 8 low and high, pin 8 low again at the end
PROBE:  DI
        XOR     A
        CALL    SETPIN
        CALL    DLY
        OR      1
        CALL    SETPIN
        CALL    DLY
        CALL    RD14
        AND     0Fh
        LD      (IX + N0), A
        XOR     A
        CALL    SETPIN
        CALL    DLY
        CALL    RD14
        AND     0Fh
        LD      (IX + N0 + 1), A
        OR      1
        CALL    SETPIN
        CALL    DLY
        CALL    RD14
        AND     0Fh
        LD      (IX + N0 + 2), A
        XOR     A
        CALL    SETPIN
        CALL    DLY
        CALL    RD14
        AND     0Fh
        LD      (IX + N0 + 3), A
        CALL    DLY
        CALL    RD14
        AND     3Fh
        LD      (IX + J0), A
        OR      1
        CALL    SETPIN
        CALL    DLY
        CALL    RD14
        AND     3Fh
        LD      (IX + J1), A
        XOR     A
        CALL    SETPIN
        EI
        RET

; ------------------------------------------------------------------------- analysis
ANALYZE:
        LD      A, (IX + N0)
        RLCA
        RLCA
        RLCA
        RLCA
        OR      (IX + N0 + 1)
        LD      (IX + DX), A
        LD      A, (IX + N0 + 2)
        RLCA
        RLCA
        RLCA
        RLCA
        OR      (IX + N0 + 3)
        LD      (IX + DY), A
        LD      B, 'M'                  ; joystick: F with pin 8 high, equal low reads
        LD      A, (IX + N0)
        AND     (IX + N0 + 2)
        CP      0Fh
        JR      NZ, AN1
        LD      A, (IX + N0 + 1)
        CP      (IX + N0 + 3)
        JR      NZ, AN1
        LD      B, 'J'                  ; at rest / empty
        CP      0Fh
        JR      Z, AN1
        LD      B, 'P'                  ; joystick, pressed
AN1:    LD      (IX + CLS), B
        LD      A, B
        LD      C, CNTM
        CP      'M'
        JR      Z, AN2
        LD      C, CNTJ
        LD      A, 'J'                  ; switches count mouse <-> joystick only
AN2:    PUSH    AF
        CALL    INCW
        POP     AF
        LD      B, A
        LD      A, (IX + PREV)
        OR      A
        JR      Z, AN3
        CP      B
        JR      Z, AN3
        PUSH    BC
        LD      C, NSW
        CALL    INCW
        POP     BC
AN3:    LD      (IX + PREV), B
        LD      A, B                    ; cursor only for a mouse
        CP      'M'
        JR      NZ, AN4
        LD      A, (IX + DX)            ; cursor: X -= dx, Y -= dy
        LD      C, POSX
        CALL    SUBW
        LD      A, (IX + DY)
        LD      C, POSY
        CALL    SUBW
AN4:    PUSH    IX                      ; history: shift left, append
        POP     HL
        LD      DE, HIST + 1
        ADD     HL, DE
        LD      D, H
        LD      E, L
        DEC     DE
        LD      BC, 31
        LDIR
        LD      A, (IX + CLS)
        LD      (DE), A
        RET

; word at IX + C: +1
INCW:   PUSH    IX
        POP     HL
        LD      B, 0
        ADD     HL, BC
        INC     (HL)
        RET     NZ
        INC     HL
        INC     (HL)
        RET

; word at IX + C -= signed A
SUBW:   LD      E, A
        ADD     A, A
        SBC     A, A
        LD      D, A
        PUSH    IX
        POP     HL
        LD      B, 0
        ADD     HL, BC
        PUSH    HL
        LD      A, (HL)
        INC     HL
        LD      H, (HL)
        LD      L, A
        OR      A
        SBC     HL, DE
        EX      DE, HL
        POP     HL
        LD      (HL), E
        INC     HL
        LD      (HL), D
        RET

CLEAR:  PUSH    IX
        POP     HL
        LD      DE, PREV
        ADD     HL, DE
        LD      B, NSW + 2 - PREV
CL1:    LD      (HL), 0
        INC     HL
        DJNZ    CL1
        LD      B, 32
CL2:    LD      (HL), '.'
        INC     HL
        DJNZ    CL2
        RET

; ------------------------------------------------------------------------- screen
; static texts of a port block, DE = title
SETUP:  PUSH    DE
        CALL    CLEAR
        LD      BC, 0000h
        CALL    PROW
        POP     DE
        CALL    PUTS
        LD      BC, 0101h
        CALL    PROW
        LD      DE, T_L1
        CALL    PUTS
        LD      BC, 0201h
        CALL    PROW
        LD      DE, T_L2
        CALL    PUTS
        LD      BC, 0301h
        CALL    PROW
        LD      DE, T_L3
        CALL    PUTS
        LD      BC, 0401h
        CALL    PROW
        LD      DE, T_L4
        CALL    PUTS
        LD      BC, 0501h
        CALL    PROW
        LD      DE, T_L5
        CALL    PUTS
        LD      BC, 0601h
        CALL    PROW
        LD      DE, T_L6
        JP      PUTS

RENDER: LD      BC, 0109h               ; pin 8 low / high
        CALL    PROW
        LD      A, (IX + J0)
        CALL    PHEX
        LD      BC, 0115h
        CALL    PROW
        LD      A, (IX + J1)
        CALL    PHEX
        LD      BC, 0120h               ; directions and triggers (pin 8 low)
        CALL    PROW
        LD      DE, T_DIR
        LD      C, (IX + J0)
        LD      B, 6
RD1:    LD      A, (DE)
        RR      C
        JR      NC, RD2
        LD      A, '.'
RD2:    LD      (HL), A
        INC     HL
        INC     DE
        DJNZ    RD1
        LD      BC, 020Dh               ; mouse nibbles
        CALL    PROW
        LD      A, (IX + N0)
        CALL    PNIB
        LD      A, (IX + N0 + 1)
        CALL    PNIB
        LD      A, (IX + N0 + 2)
        CALL    PNIB
        LD      A, (IX + N0 + 3)
        CALL    PNIB
        LD      BC, 0218h
        CALL    PROW
        LD      A, (IX + DX)
        CALL    PSB
        LD      BC, 0220h
        CALL    PROW
        LD      A, (IX + DY)
        CALL    PSB
        LD      BC, 030Ah               ; seen as
        CALL    PROW
        LD      DE, T_JOY
        LD      A, (IX + CLS)
        CP      'J'
        JR      Z, RN1
        LD      DE, T_PRESS
        CP      'P'
        JR      Z, RN1
        LD      DE, T_MOUSE
RN1:    CALL    PUTS
        LD      BC, 040Ah               ; cursor
        CALL    PROW
        LD      E, (IX + POSX)
        LD      D, (IX + POSX + 1)
        CALL    PSDEC
        LD      BC, 0412h
        CALL    PROW
        LD      E, (IX + POSY)
        LD      D, (IX + POSY + 1)
        CALL    PSDEC
        LD      BC, 050Ah               ; counters
        CALL    PROW
        LD      E, (IX + CNTM)
        LD      D, (IX + CNTM + 1)
        CALL    PDEC5
        LD      BC, 0512h
        CALL    PROW
        LD      E, (IX + CNTJ)
        LD      D, (IX + CNTJ + 1)
        CALL    PDEC5
        LD      BC, 0521h
        CALL    PROW
        LD      E, (IX + NSW)
        LD      D, (IX + NSW + 1)
        CALL    PDEC5
        LD      BC, 0607h               ; history
        CALL    PROW
        EX      DE, HL
        PUSH    IX
        POP     HL
        LD      BC, HIST
        ADD     HL, BC
        LD      BC, 32
        LDIR
        RET

; HL = screen copy at row (IX + ROW) + B, column C
PROW:   LD      A, (IX + ROW)
        ADD     A, B
        LD      B, A
; HL = screen copy at row B, column C
POS:    LD      L, B
        LD      H, 0
        ADD     HL, HL
        ADD     HL, HL
        ADD     HL, HL
        LD      D, H
        LD      E, L
        ADD     HL, HL
        ADD     HL, HL
        ADD     HL, DE
        LD      E, C
        LD      D, 0
        ADD     HL, DE
        LD      DE, BUF
        ADD     HL, DE
        RET

PUTS:   LD      A, (DE)                 ; DE = text (0 ends), HL = screen copy
        OR      A
        RET     Z
        LD      (HL), A
        INC     HL
        INC     DE
        JR      PUTS

PHEX:   PUSH    AF
        RRCA
        RRCA
        RRCA
        RRCA
        CALL    PDIG
        POP     AF
PDIG:   AND     0Fh
        ADD     A, '0'
        CP      3Ah                     ; '9' + 1 (pasmo: no characters in expressions)
        JR      C, PD1
        ADD     A, 7                    ; 'A' - '9' - 1
PD1:    LD      (HL), A
        INC     HL
        RET

PNIB:   CALL    PDIG
        INC     HL
        RET

; signed byte A: sign and 3 digits
PSB:    LD      E, A
        LD      D, 0
        LD      (HL), '+'
        BIT     7, A
        JR      Z, PSB1
        LD      (HL), '-'
        NEG
        LD      E, A
PSB1:   INC     HL
        PUSH    HL
        EX      DE, HL
        POP     DE
        LD      BC, -100
        CALL    DIG
        LD      BC, -10
        CALL    DIG
        LD      BC, -1
        JR      DIG

; signed word DE: sign and 5 digits
PSDEC:  LD      (HL), '+'
        BIT     7, D
        JR      Z, PSD1
        LD      (HL), '-'
        XOR     A
        SUB     E
        LD      E, A
        SBC     A, A
        SUB     D
        LD      D, A
PSD1:   INC     HL
; unsigned word DE: 5 digits
PDEC5:  PUSH    HL
        EX      DE, HL
        POP     DE
        LD      BC, -10000
        CALL    DIG
        LD      BC, -1000
        CALL    DIG
        LD      BC, -100
        CALL    DIG
        LD      BC, -10
        CALL    DIG
        LD      BC, -1
DIG:    LD      A, 2Fh                  ; '0' - 1; HL = value, BC = -10^n, DE = screen copy
DIG1:   INC     A
        ADD     HL, BC
        JR      C, DIG1
        SBC     HL, BC
        LD      (DE), A
        INC     DE
        RET

; ------------------------------------------------------------------------- texts
T_HEAD: DB      "JOYTEST  joystick port / mouse probe", 0
T_HEAD2:DB      "last: M mouse, J joystick, P pressed", 0
T_FOOT: DB      "SPACE clears. Cursor moves in M frames", 0
T_P1:   DB      "PORT 1", 0
T_P2:   DB      "PORT 2", 0
T_L1:   DB      "pin8=0:    pin8=1:    UDLRAB:", 0
T_L2:   DB      "mouse read:          X=     Y=", 0
T_L3:   DB      "seen as:", 0
T_L4:   DB      "cursor X=      Y=", 0
T_L5:   DB      "frames M=      J=      switches=", 0
T_L6:   DB      "last:", 0
T_DIR:  DB      "UDLRAB"
T_JOY:  DB      "JOYSTICK / EMPTY ", 0
T_PRESS:DB      "JOYSTICK, PRESSED", 0
T_MOUSE:DB      "MOUSE            ", 0

        DS      8000h - $, 0FFh
