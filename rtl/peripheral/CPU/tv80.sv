//
// Z80 compatible microprocessor core
//
// Version : 0250 (+k05) (+m01)
//
// Copyright (c) 2001-2002 Daniel Wallner (jesus@opencores.org)
//
// All rights reserved
//
// Redistribution and use in source and synthezised forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// Redistributions of source code must retain the above copyright notice,
// this list of conditions and the following disclaimer.
//
// Redistributions in synthesized form must reproduce the above copyright
// notice, this list of conditions and the following disclaimer in the
// documentation and/or other materials provided with the distribution.
//
// Neither the name of the author nor the names of other contributors may
// be used to endorse or promote products derived from this software without
// specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
// LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.
//
// Please report bugs to the author, but before you do so, please
// make sure that this is not a derivative work and that
// you have the latest version of this file.
//
// The latest version of this file can be found at:
//  http://www.opencores.org/cvsweb.shtml/t80/
//
// Limitations :
//
// File history :
//
//  0208 : First complete release
//  0210 : Fixed wait and halt
//  0211 : Fixed Refresh addition and IM 1
//  0214 : Fixed mostly flags, only the block instructions now fail the zex regression test
//  0232 : Removed refresh address output for Mode > 1 and added DJNZ M1_n fix by Mike Johnson
//  0235 : Added clock enable and IM 2 fix by Mike Johnson
//  0237 : Changed 8080 I/O address output, added IntE output
//  0238 : Fixed (IX/IY+d) timing and 16 bit ADC and SBC zero flag
//  0240 : Added interrupt ack fix by Mike Johnson, changed (IX/IY+d) timing and changed flags in GB mode
//  0242 : Added I/O wait, fixed refresh address, moved some registers to RAM
//  0247 : Fixed bus req/ack cycle
//  0248 : Added undocumented DDCB and FDCB opcodes by TobiFlex 2010.04.20
//  0249 : Added undocumented XY-Flags for CPI/CPD by TobiFlex 2012.07.22
//  0250 : Added R800 Multiplier by TobiFlex 2017.10.15
//
//  +k01 : Version alignment by KdL 2010.10.25
//  +k02 : Added R800_mode signal by KdL 2018.05.14
//  +k03 : Version alignment by KdL 2019.05.20
//  +k04 : Separation of T800 from T80 by KdL 2021.02.01, then reverted on 2023.05.15
//  +k05 : Fixed a bug in which the flag register was not changing in "LD A,I" and "LD A,R" by t.hara 2022.11.05
//
//  +m01 : Revrite to systemVerilog by Molekula 2025.01.26, original: https://github.com/gnogni/ocm-pld-dev.git 95aa5e2179f28c0d8028e17203909804ce6ff66b
//  +m02 : Savestate ports REG / DIRSet / DIR as T80.vhd of the MiSTer T80 (T80(c) version 350,
//         Sorgelig); DIRSet also clears Alternate, the pending write-back and the INT/NMI/HALT
//         state, so the core can resume fetching at the loaded PC (Z80 / R800 switch, turbo R)
//  +m04 : HINT output for the R800 pacing in msx_cpu; TRIM: machine cycles without idle T states
//  +m03 : CMOS input (Z80 inside a Toshiba MSX-Engine): OUT (C),0 writes FFh, SCF / CCF keep Y;
//         SCF / CCF take X (Y) from F | A, the R800 keeps X, Y (and H for CCF), as openMSX
//  +m05 : R800 DD / FD CB d op as the real chip (no-op forms, SLL (IX+d) flags), see TV80_MCode

module TV80#( parameter Mode      = 0,
                        R800_MULU = 1,
                        IOWait    = 0,
                        Flag_C    = 0,
                        Flag_N    = 1,
                        Flag_P    = 2,
                        Flag_X    = 3,
                        Flag_H    = 4,
                        Flag_Y    = 5,
                        Flag_Z    = 6,
                        Flag_S    = 7
)
(
    input               RESET_n,
    input               CLK_n,
    input               CEN,
    input               WAIT_n,
    input               INT_n,
    input               NMI_n,
    input               BUSRQ_n,
    output logic        M1_n,
    output              IORQ,
    output              NoRead,
    output              Write,
    output logic        RFSH_n,
    output              HALT_n,
    output              BUSAK_n,
    output logic [15:0] A,
    input         [7:0] DInst,
    input         [7:0] DI,
    output        [7:0] DO,
    output        [2:0] MC,
    output        [2:0] TS,
    output              IntCycle_n,
    input               R800_mode,
    input               CMOS,
    input               TRIM,           // no idle T states (R800 on the single phase bus)
    output        [1:0] MULU,           // R800 multiply running (bit 0), MULUW (bit 1)
    // {jump taken, IX / IY, ISet, IR, operand fetch (PC + 1), last T state of the machine cycle,
    //  last T state of the instruction}
    output       [14:0] HINT,
    output              IntE,
    output              Stop,
    // Savestate (MiSTer T80 layout): IFF2, IFF1, IM, IY, HL', DE', BC', IX, HL, DE, BC, PC, SP, R, I, F', A', F, A
    output      [211:0] REG,
    input               DIRSet,         // load DIR (has priority over CEN, works with CEN = 0)
    input       [211:0] DIR
);

    localparam          aNone = 3'b111;
    localparam          aBC   = 3'b000;
    localparam          aDE   = 3'b001;
    localparam          aXY   = 3'b010;
    localparam          aIOA  = 3'b100;
    localparam          aSP   = 3'b101;
    localparam          aZI   = 3'b110;


    // Registers
    logic         [7:0] ACC, F;
    logic         [7:0] Ap, Fp;
    logic         [7:0] I;
    logic         [7:0] R;
    logic        [15:0] SP, PC;
    logic         [7:0] RegDIH;
    logic         [7:0] RegDIL;
    logic        [15:0] RegBusA;
    logic        [15:0] RegBusB;
    logic        [15:0] RegBusC;
    logic         [2:0] RegAddrA_r;
    logic         [2:0] RegAddrA;
    logic         [2:0] RegAddrB_r;
    logic         [2:0] RegAddrB;
    logic         [2:0] RegAddrC;
    logic               RegWEH;
    logic               RegWEL;
    logic               Alternate;

    // Help Registers
    logic        [15:0] MEMPTR;                                                                    // WZ of the Z80 (BIT n,(HL))
    logic         [7:0] bio_F;                                                                     // flags of a block I/O instruction
    logic               bio_set;                                                                   // set them (the next instruction starts)
    logic        [15:0] TmpAddr;                                                                   // Temporary address register
    logic         [7:0] IR;                                                                        // Instruction register
    logic         [1:0] ISet;                                                                      // Instruction set selector
    logic        [15:0] RegBusA_r;
    logic        [31:0] MULU_Prod32;
    logic        [31:0] MULU_tmp;
    logic        [15:0] MULU_Fakt1;
    logic               MULU_W;                                                                    // 1: MULUW, 0: MULUB

    logic signed [15:0] ID16;
    logic         [7:0] Save_Mux;

    logic         [2:0] TState;
    logic         [2:0] MCycle;
    logic               IntE_FF1;
    logic               IntE_FF2;
    logic               Halt_FF;
    logic               BusReq_s;
    logic               BusAck;
    logic               ClkEn;
    logic               NMI_s;
    logic               INT_s;
    logic         [1:0] IStatus;

    logic         [7:0] DI_Reg;
    logic               T_Res;
    logic         [1:0] XY_State;
    logic         [2:0] Pre_XY_F_M;
    logic               NextIs_XY_Fetch;
    logic               XY_Ind;
    logic               No_BTR;
    logic               BTR_r;
    logic               Auto_Wait;
    logic               Auto_Wait_t1;
    logic         [1:0] IntWait;    // wait states left in the interrupt acknowledge
    logic               Wait_i;     // /WAIT only counts in cycles that use the bus
    logic               IncDecZ;

    // ALU signals
    logic         [7:0] BusB;
    logic         [7:0] BusA;
    logic         [7:0] ALU_Q;
    logic         [7:0] F_Out;

    // Registered micro code outputs
    logic         [4:0] Read_To_Reg_r;
    logic               Arith16_r;
    logic               Z16_r;
    logic         [3:0] ALU_Op_r;
    logic               ALU_cpi_r;
    logic               Save_ALU_r;
    logic               PreserveC_r;
    logic         [2:0] MCycles;

    // Micro code outputs
    wire         [2:0] MCycles_d;
    wire         [2:0] TStates_m;      // T states of the Z80
    wire         [2:0] TStates;
    logic               IntCycle;
    logic               NMICycle;
    wire               Inc_PC;
    wire               Inc_WZ;
    wire         [3:0] IncDec_16;
    wire         [1:0] Prefix;
    wire               Read_To_Acc;
    wire               Read_To_Reg;
    wire         [3:0] Set_BusB_To;
    wire         [3:0] Set_BusA_To;
    wire         [3:0] ALU_Op;
    wire               ALU_cpi;
    wire               Save_ALU;
    wire               PreserveC;
    wire               Arith16;
    wire         [2:0] Set_Addr_To;
    wire               Jump;
    wire               JumpE;
    wire               JumpXY;
    wire               Call;
    wire               RstP;
    wire               LDZ;
    wire               LDW;
    wire               LDSPHL;
    wire               IORQ_i;
    wire         [2:0] Special_LD;
    wire               ExchangeDH;
    wire               ExchangeRp;
    wire               ExchangeAF;
    wire               ExchangeRS;
    wire               I_DJNZ;
    wire               I_CPL;
    wire               I_CCF;
    wire               I_SCF;
    wire               I_RETN;
    wire               I_BT;
    wire               I_BC;
    wire               I_BTR;
    wire               I_RLD;
    wire               I_RRD;
    wire               I_INRC;
    wire               I_EXSP;
    wire               I_MULUB;
    wire               I_MULU;
    wire               I_SLL2;
    wire               SetDI;
    wire               SetEI;
    wire         [1:0] IMode;
    wire               Halt;
    wire               XYbit_undoc;

    TV80_MCode #(
        .Mode(Mode),
        .R800_MULU(R800_MULU),
        .Flag_C(Flag_C),
        .Flag_N(Flag_N),
        .Flag_P(Flag_P),
        .Flag_X(Flag_X),
        .Flag_H(Flag_H),
        .Flag_Y(Flag_Y),
        .Flag_Z(Flag_Z),
        .Flag_S(Flag_S)
    ) mcode (
        .IR(IR),
        .ISet(ISet),
        .MCycle(MCycle),
        .F(F),
        .NMICycle(NMICycle),
        .IntCycle(IntCycle),
        .XY_State(XY_State),
        .MCycles(MCycles_d),
        .TStates(TStates_m),
        .Prefix(Prefix),
        .Inc_PC(Inc_PC),
        .Inc_WZ(Inc_WZ),
        .IncDec_16(IncDec_16),
        .Read_To_Acc(Read_To_Acc),
        .Read_To_Reg(Read_To_Reg),
        .Set_BusB_To(Set_BusB_To),
        .Set_BusA_To(Set_BusA_To),
        .ALU_Op(ALU_Op),
        .ALU_cpi(ALU_cpi),
        .Save_ALU(Save_ALU),
        .PreserveC(PreserveC),
        .Arith16(Arith16),
        .Set_Addr_To(Set_Addr_To),
        .IORQ(IORQ_i),
        .Jump(Jump),
        .JumpE(JumpE),
        .JumpXY(JumpXY),
        .Call(Call),
        .RstP(RstP),
        .LDZ(LDZ),
        .LDW(LDW),
        .LDSPHL(LDSPHL),
        .Special_LD(Special_LD),
        .ExchangeDH(ExchangeDH),
        .ExchangeRp(ExchangeRp),
        .ExchangeAF(ExchangeAF),
        .ExchangeRS(ExchangeRS),
        .I_DJNZ(I_DJNZ),
        .I_CPL(I_CPL),
        .I_CCF(I_CCF),
        .I_SCF(I_SCF),
        .I_RETN(I_RETN),
        .I_BT(I_BT),
        .I_BC(I_BC),
        .I_BTR(I_BTR),
        .I_RLD(I_RLD),
        .I_RRD(I_RRD),
        .I_INRC(I_INRC),
        .I_EXSP(I_EXSP),
        .I_MULUB(I_MULUB),
        .I_MULU(I_MULU),
        .I_SLL2(I_SLL2),
        .SetDI(SetDI),
        .SetEI(SetEI),
        .IMode(IMode),
        .Halt(Halt),
        .NoRead(NoRead),
        .Write(Write),
        .XYbit_undoc(XYbit_undoc),
        .R800_mode(R800_mode)
    );

    TV80_ALU #(
        .Mode(Mode),
        .Flag_C(Flag_C),
        .Flag_N(Flag_N),
        .Flag_P(Flag_P),
        .Flag_X(Flag_X),
        .Flag_H(Flag_H),
        .Flag_Y(Flag_Y),
        .Flag_Z(Flag_Z),
        .Flag_S(Flag_S)
    ) alu (
        .Arith16(Arith16_r),
        .Z16(Z16_r),
        .ALU_cpi(ALU_cpi_r),
        .ALU_Op(ALU_Op_r),
        .IR(IR[5:0]),
        .ISet(ISet),
        .BusA(BusA),
        .BusB(BusB),
        .F_In(F),
        .R800(R800_mode),
        .MP_YX(XY_State != 2'b00 ? {TmpAddr[13], TmpAddr[11]} : {MEMPTR[13], MEMPTR[11]}),
        .XY_Ind(XY_State != 2'b00),
        .Q(ALU_Q),
        .F_Out(F_Out)
    );


    assign ClkEn           = CEN & ~BusAck;
    // TRIM: an M1 ends in T3, with the register addresses of the instruction just decoded used
    // at once (not through RegAddr*_r); an M1 with work in T4 (SP, EX DE,HL) keeps its T states.
    // Other cycles end in T3; I/O cycles, the interrupt acknowledge and the multiply keep theirs.
    wire               M1_T4    = IncDec_16[2:0] == 3'b111 || ExchangeDH;
    wire               Trim     = TRIM && ~I_MULU && ~IntCycle && ~NMICycle;
    wire               Short_M1 = Trim && MCycle == 3'd1 && ~M1_T4;
    assign TStates         = ~Trim            ? TStates_m :
                             MCycle == 3'd1   ? (M1_T4 ? TStates_m : 3'd3) :
                             IORQ_i           ? TStates_m : 3'd3;
    wire               Short_T3 = Short_M1 && TState == 3'd3;
    // in that T3 the registers below still hold what the instruction before left
    wire               No_BTR_n = (I_BT  & (~IR[4] | ~F[Flag_P])) |
                                  (I_BC  & (~IR[4] | F[Flag_Z] | ~F[Flag_P])) |
                                  (I_BTR & (~IR[4] | F[Flag_Z]));
    wire         [2:0] MCycles_e = Short_T3 ? MCycles_d : MCycles;
    wire               No_BTR_e  = Short_T3 ? No_BTR_n  : No_BTR;
    assign T_Res           = TState == TStates;
    assign NextIs_XY_Fetch = XY_State != 2'b00 && ~XY_Ind && (   (Set_Addr_To == aXY )
                                                              || (MCycle == 3'd1 && IR == 8'b11001011)
                                                              || (MCycle == 3'd1 && IR == 8'b00110110)
                                                             );
    assign Save_Mux        = ExchangeRp ? BusB   :
                             Save_ALU_r ? ALU_Q  :
                                          DI_Reg ;

    // Register file in logical order regardless of EXX (Alternate swaps pairs 0-2 with 4-6)
    wire [127:0] DOR;
    wire [127:0] DOR_logical = Alternate ? {DOR[127:112], DOR[47:0], DOR[63:48], DOR[111:64]} : DOR;
    assign REG = {IntE_FF2, IntE_FF1, IStatus, DOR_logical, PC, SP, R, I, Fp, Ap, F, ACC};

    always_ff @(negedge RESET_n or posedge CLK_n) begin
        if (~RESET_n) begin
            PC            <= '0;
            A             <= '0;
            TmpAddr       <= '0;
            IR            <= '0;
            ISet          <= '0;
            XY_State      <= '0;
            IStatus       <= '0;
            MCycles       <= '0;
            DO            <= '0;

            ACC           <= '0;
            F             <= '0;
            Ap            <= '0;
            Fp            <= '0;
            I             <= '0;
            R             <= '0;
            SP            <= '0;
            Alternate     <= '0;

            Read_To_Reg_r <= '0;
            Arith16_r     <= '0;
            BTR_r         <= '0;
            Z16_r         <= '0;
            ALU_Op_r      <= '0;
            ALU_cpi_r     <= '0;
            Save_ALU_r    <= '0;
            PreserveC_r   <= '0;
            XY_Ind        <= '0;
        end else if (DIRSet) begin
            ACC           <= DIR[7:0];
            F             <= DIR[15:8];
            Ap            <= DIR[23:16];
            Fp            <= DIR[31:24];
            I             <= DIR[39:32];
            R             <= DIR[47:40];
            SP            <= DIR[63:48];
            PC            <= DIR[79:64];
            A             <= DIR[79:64];
            IStatus       <= DIR[209:208];
            Alternate     <= '0;                // DIR is in logical order
            // drop a write-back still pending from the previous instruction (none after OUT)
            Read_To_Reg_r <= '0;
            Save_ALU_r    <= '0;
            ALU_Op_r      <= '0;
        end else begin
            if (ClkEn) begin
                ALU_Op_r      <= '0;
                ALU_cpi_r     <= '0;
                Save_ALU_r    <= '0;
                Read_To_Reg_r <= '0;
                MCycles       <= MCycles_d;
                Arith16_r     <= Arith16;
                PreserveC_r   <= PreserveC;

                if (IMode != 2'b11)
                    IStatus <= IMode;

                Z16_r <= ISet == 2'b10 && ~ALU_Op[2] && ALU_Op[0] && MCycle == 3'd3;

                if (MCycle == 3'd1 && ~TState[2] && ~Short_T3) begin
                    if (TState == 3'd2 && Wait_i && ~Auto_Wait) begin   // not in the wait states of the acknowledge (R + 1 once)
                        if (Mode < 2) begin
                            A      <= {I, R};
                            R[6:0] <= R[6:0] + 7'b1;
                        end

                        if (~Jump && ~Call && ~NMICycle && ~IntCycle && ~(Halt_FF || Halt) )
                            PC <= PC + 16'b1;

                        IR <= (IntCycle && IStatus == 2'b01)                          ? '1    :
                              (Halt_FF || (IntCycle && IStatus == 2'b10) || NMICycle) ? '0    :
                                                                                        DInst ;

                        ISet <= '0;
                        case(Prefix)
                            2'b00: begin
                                XY_State <= '0;
                                XY_Ind   <= '0;
                            end
                            2'b01: ISet     <= Prefix;
                            2'b10: begin
                                XY_State <= '0;
                                XY_Ind   <= '0;
                                ISet     <= Prefix;
                            end
                            2'b11: XY_State <= IR[5] ? 2'b10 : 2'b01;
                        endcase
                    end
                end else begin

                    if (MCycle == 3'd6) begin
                        XY_Ind <= '1;
                        if (Prefix == 2'b01) begin
                            ISet <= 2'b01;
                        end
                    end

                    if (T_Res) begin
                        BTR_r <= (I_BT || I_BC || I_BTR) && ~No_BTR;

                        if (Jump) begin
                            A  <= {DI_Reg, TmpAddr[7:0]};
                            PC <= {DI_Reg, TmpAddr[7:0]};
                        end else if (JumpXY) begin
                            A  <= RegBusC;
                            PC <= RegBusC;
                        end else if (Call || RstP) begin
                            A  <= TmpAddr;
                            PC <= TmpAddr;
                        end else if (MCycle == MCycles && NMICycle) begin
                            A  <= 16'b0000000001100110;
                            PC <= 16'b0000000001100110;
                        end else if (MCycle == 3'd3 && IntCycle && IStatus == 2'b10) begin
                            A  <= {I, TmpAddr[7:0]};
                            PC <= {I, TmpAddr[7:0]};
                        end else begin
                            case (Set_Addr_To)
                                aXY:
                                    A <= (XY_State == 2'b00) ? RegBusC :
                                        (NextIs_XY_Fetch)  ? PC : TmpAddr;
                                aIOA:
                                    A <= { (Mode == 3) ? 8'b11111111 :                          // Memory map I/O on GBZ80
                                           (Mode == 2) ? DI_Reg      :                          // Duplicate I/O address on 8080
                                                         ACC, DI_Reg };
                                aSP:
                                    A <= SP;
                                aBC:
                                    A <= (Mode == 3 && IORQ_i) ? {8'b11111111, RegBusC[7:0]} : // Memory map I/O on GBZ80
                                                                 RegBusC;
                                aDE:
                                    A <= RegBusC;
                                aZI:
                                    A <= Inc_WZ ? (TmpAddr + 16'b1) : {DI_Reg, TmpAddr[7:0]};
                                default:
                                    A <= PC;
                            endcase
                        end

                        Save_ALU_r <= Save_ALU;
                        ALU_cpi_r  <= ALU_cpi;
                        ALU_Op_r   <= ALU_Op;

                        if (I_CPL) begin
                            ACC <= ~ACC;
                            F[Flag_Y] <= ~ACC[5];
                            F[Flag_H] <= '1;
                            F[Flag_X] <= ~ACC[3];
                            F[Flag_N] <= '1;
                        end
                        if (I_CCF) begin
                            F[Flag_C] <= ~F[Flag_C];
                            if (~R800_mode) begin
                                F[Flag_H] <= F[Flag_C];
                                F[Flag_X] <= F[Flag_X] | ACC[3];
                                if (~CMOS)
                                    F[Flag_Y] <= F[Flag_Y] | ACC[5];
                            end
                            F[Flag_N] <= '0;
                        end
                        if (I_SCF) begin
                            F[Flag_C] <= '1;
                            F[Flag_H] <= '0;
                            if (~R800_mode) begin
                                F[Flag_X] <= F[Flag_X] | ACC[3];
                                if (~CMOS)
                                    F[Flag_Y] <= F[Flag_Y] | ACC[5];
                            end
                            F[Flag_N] <= '0;
                        end
                    end

                    if (TState == 3'd2 && Wait_i) begin
                        if (ISet == 2'b01 && MCycle == 3'd7)
                            IR <= DInst;
                        if (JumpE)
                            PC <= $unsigned($signed(PC) + $signed({{8{DI_Reg[7]}}, DI_Reg}));
                        else if (Inc_PC)
                            PC <= PC + 16'b1;
                        if (BTR_r)
                            PC <= PC - 16'd2;
                        if (RstP) begin
                            TmpAddr <= '0;
                            TmpAddr[5:3] <= IR[5:3];
                        end
                    end

                    if (TState == 3'd3 && MCycle == 3'd6)
                        TmpAddr <= $unsigned($signed(RegBusC) + $signed({{8{DI_Reg[7]}}, DI_Reg}));

                    if ((TState == 3'd2 && Wait_i) || (TState == 3'd4 && MCycle == 3'd1))
                        if (IncDec_16[2:0] == 3'b111)
                            SP <= IncDec_16[3] ? SP - 16'b1 : SP + 16'b1;

                    if (LDSPHL)
                        SP <= RegBusC;

                    if (ExchangeAF) begin
                        Ap  <= ACC;
                        ACC <= Ap;
                        Fp  <= F;
                        F   <= Fp;
                    end

                    if (ExchangeRS)
                        Alternate <= ~Alternate;
                end

                if (TState == 3'd3) begin
                    if (LDZ)
                        TmpAddr[7:0] <= DI_Reg;
                    if (LDW)
                        TmpAddr[15:8] <= DI_Reg;
                    if (Special_LD[2])
                        case(Special_LD[1:0])
                            2'b00: begin
                                ACC <= I;
                                F[Flag_P] <= IntE_FF2;
                                F[Flag_N] <= '0;                        // Added by t.hara, 2022/Nov/05th
                                F[Flag_H] <= '0;                        // Added by t.hara, 2022/Nov/05th
                                F[Flag_S] <= I[7];                      // Added by t.hara, 2022/Nov/05th
                                F[Flag_Z] <= I == 8'd0;                 // Added by t.hara, 2022/Nov/05th
                            end
                            2'b01: begin
                                ACC <= R;
                                F[Flag_P] <= IntE_FF2;
                                F[Flag_N] <= '0;                        // Added by t.hara, 2022/Nov/05th
                                F[Flag_H] <= '0;                        // Added by t.hara, 2022/Nov/05th
                                F[Flag_S] <= R[7];                      // Added by t.hara, 2022/Nov/05th
                                F[Flag_Z] <= R == 8'd0;                 // Added by t.hara, 2022/Nov/05th
                            end
                            2'b10: I <= ACC;
                            default: R <= ACC;
                        endcase
                end

                if ((~I_DJNZ && Save_ALU_r) || ALU_Op_r == 4'b1001) begin
                    if (Mode == 3) begin
                        F[6] <= F_Out[6];
                        F[5] <= F_Out[5];
                        F[7] <= F_Out[7];
                        if (~PreserveC_r)
                            F[4] <= F_Out[4] ;
                    end else begin
                        F[7:1] <= F_Out[7:1];
                        if (~PreserveC_r)
                            F[Flag_C] <= F_Out[0] ;
                    end
                end

                if (T_Res && I_INRC) begin
                    F[Flag_H] <= '0;
                    F[Flag_N] <= '0;
                    F[Flag_Z] <= DI_Reg == 8'd0;
                    F[Flag_S] <= DI_Reg[7];
                    F[Flag_P] <= ~(^DI_Reg);
                end

                if (T_Res && I_MULU) begin                                      // R800 MULUB / MULUW flags (openMSX)
                    F[Flag_S] <= '0;
                    F[Flag_P] <= '0;
                    F[Flag_Z] <= MULU_W ? MULU_Prod32 == '0 : MULU_Prod32[31:16] == '0;
                    F[Flag_C] <= MULU_W ? MULU_Prod32[31:16] != '0 : MULU_Prod32[31:24] != '0;
                end

                if (T_Res && I_SLL2)                                            // openMSX sll2: X, Y kept, C = A[7]
                    F <= (F & 8'h28) | {7'd0, ACC[7]};

                if (TState == 3'd1 && ~Auto_Wait_t1) begin
                    DO <= BusB;
                    if (I_RLD)
                        DO <= {BusB[3:0], BusA[3:0]};
                    if (I_RRD)
                        DO <= {BusA[3:0], BusB[7:4]};
                end

                if (T_Res) begin
                    Read_To_Reg_r[3:0] <= Set_BusA_To;
                    Read_To_Reg_r[4] <= Read_To_Reg;
                    if (Read_To_Acc) begin
                        Read_To_Reg_r[3:0] <= 4'b0111;
                        Read_To_Reg_r[4] <= '1;
                    end
                end

                if (TState == 3'd1 && I_BT) begin
                    F[Flag_X] <= ALU_Q[3];
                    F[Flag_Y] <= ALU_Q[1];
                    F[Flag_H] <= '0;
                    F[Flag_N] <= '0;
                end

                if (I_BC || I_BT)
                    F[Flag_P] <= IncDecZ;

                if ((TState == 3'd1 && ~Save_ALU_r && ~Auto_Wait_t1) || (Save_ALU_r     && ALU_Op_r != 4'b0111)) begin
                    case (Read_To_Reg_r)
                        5'b10111: ACC      <= Save_Mux;
                        5'b10110: DO       <= Save_Mux;
                        5'b11000: SP[7:0]  <= Save_Mux;
                        5'b11001: SP[15:8] <= Save_Mux;
                        5'b11011: F        <= Save_Mux;
                        default: ;
                    endcase
                    if (XYbit_undoc)
                        DO <= ALU_Q;
                end

                if (bio_set)                    // INI / OUTI ... ended: their flags (bio_F)
                    F <= bio_F;
            end
        end
    end

    // ---- MEMPTR (WZ) and the flags of block I/O -------------------------------------------
    // MEMPTR is followed per instruction as openMSX CPUCore (setMemPtr) does, from what the
    // instruction did: its reads, writes and I/O, the registers at its M1 and the address of
    // the next M1. It is set when the next instruction starts; only BIT n,(HL) reads it (and
    // DDCB BIT reads IX+d from TmpAddr). The R800 has none (openMSX R800::getMemPtr), so it is
    // kept while the R800 runs. The address and data paths of the core are not involved.
    logic [15:0] s_bc, s_hl, s_xy;          // registers at the M1 of the instruction
    logic  [7:0] s_f;
    logic [15:0] p_addr;                    // address of its first byte
    logic        p_int;                     // it is an interrupt acknowledge
    logic  [1:0] n_rd;                      // reads (non M1), counted up to 3
    logic [15:0] rd_a0, rd_a2, wr_a0, io_a;
    logic  [7:0] rd_d0, rd_d1, wr_d0, io_d;
    logic        jumped;                    // JR / DJNZ taken
    logic        wr_seen;                   // a write was done: wr_a0 / wr_d0 hold the first

    function automatic logic hl_mem(input logic [7:0] op);  // (HL) operand: (IX+d) with DD / FD
        hl_mem = op == 8'h34 || op == 8'h35 || op == 8'h36 ||
                 (op[7:6] == 2'b01 && (op[2:0] == 3'b110 || op[5:3] == 3'b110) && op != 8'h76) ||
                 (op[7:6] == 2'b10 && op[2:0] == 3'b110);
    endfunction

    // the next instruction starts (its first M1; IR, ISet, XY_State still of the one before)
    wire        ins_start = ClkEn && MCycle == 3'd1 && TState == 3'd2 && ~Short_T3 && Wait_i && ~Auto_Wait &&
                            Prefix == 2'b00;
    wire [15:0] nxt       = A;              // address of that M1
    wire [15:0] xy_d      = s_xy + {{8{rd_d0[7]}}, rd_d0};

    logic [15:0] mp_new;
    always_comb begin
        mp_new = MEMPTR;
        if (p_int && IR == 8'h00) mp_new = nxt;                     // IM2, NMI
        case (ISet)
            2'b00: begin
                if (XY_State != 2'b00 && hl_mem(IR)) mp_new = xy_d; // (IX+d)
                casez (IR)
                    8'b000?1010: mp_new = rd_a0 + 16'd1;            // LD A,(BC) / (DE)
                    8'b000?0010,
                    8'b00110010: mp_new = {wr_d0, wr_a0[7:0] + 8'd1};   // LD (BC) / (DE) / (nn),A
                    8'b00111010,
                    8'b00101010: mp_new = rd_a2 + 16'd1;            // LD A,(nn), LD HL,(nn)
                    8'b00100010: mp_new = wr_a0 + 16'd1;            // LD (nn),HL
                    8'b11000011, 8'b11???010,
                    8'b11001101, 8'b11???100: mp_new = {rd_d1, rd_d0};  // JP, CALL (taken or not)
                    8'b00011000, 8'b001??000,
                    8'b00010000: if (jumped) mp_new = nxt;          // JR, DJNZ taken
                    8'b11001001,
                    8'b11???111: mp_new = nxt;                      // RET, RST
                    8'b11???000: if (n_rd != 2'd0) mp_new = nxt;    // RET cc taken
                    8'b11100011: mp_new = {rd_d1, rd_d0};           // EX (SP),HL: the new HL
                    8'b00??1001: mp_new = (XY_State != 2'b00 ? s_xy : s_hl) + 16'd1;  // ADD HL,rp
                    8'b11011011: mp_new = io_a + 16'd1;             // IN A,(n)
                    8'b11010011: mp_new = {io_a[15:8], io_a[7:0] + 8'd1};   // OUT (n),A
                    default: ;
                endcase
            end
            2'b01: if (XY_State != 2'b00) mp_new = xy_d;            // DDCB
            2'b10:
                casez (IR)
                    8'b01???000, 8'b01???001: mp_new = s_bc + 16'd1;        // IN r,(C), OUT (C),r
                    8'b01???010:  mp_new = s_hl + 16'd1;                    // SBC / ADC HL,rp
                    8'b01??0011:  mp_new = wr_a0 + 16'd1;                   // LD (nn),rp
                    8'b01??1011:  mp_new = rd_a2 + 16'd1;                   // LD rp,(nn)
                    8'b01???101:  mp_new = nxt;                             // RETN, RETI
                    8'b0110?111:  mp_new = s_hl + 16'd1;                    // RRD, RLD
                    8'b1011?000:  if (nxt == p_addr) mp_new = p_addr + 16'd1;   // LDIR / LDDR repeat
                    8'b101??001:  mp_new = (IR[4] && nxt == p_addr) ? p_addr + 16'd1 :
                                           IR[3] ? MEMPTR - 16'd1 : MEMPTR + 16'd1; // CPI, CPD (R)
                    8'b101??010:  mp_new = IR[3] ? s_bc - 16'd1 : s_bc + 16'd1;  // INI, IND (R)
                    8'b101??011:  mp_new = IR[3] ? s_bc - 16'h0101 : s_bc - 16'h00FF;  // OUTI, OUTD: B - 1
                    default: ;
                endcase
            default: ;
        endcase
    end

    // INI / IND / OUTI / OUTD (and repeated). Z80: N = bit 7 of the data, H = C = carry of
    // data + (C +- 1) (IN) or + L after the step (OUT), P = parity of ((k & 7) ^ B), S Z X Y of B.
    // R800: only Z (of B) and N = 1 change. (openMSX CPUCore BLOCK_IN / BLOCK_OUT)
    wire        bio     = ISet == 2'b10 && IR[7:5] == 3'b101 && IR[2:1] == 2'b01;
    wire  [7:0] bio_val = IR[0] ? rd_d0 : io_d;
    wire  [7:0] bio_b   = s_bc[15:8] - 8'd1;
    wire  [7:0] bio_add = (IR[0] ? s_hl[7:0] : s_bc[7:0]) + (IR[3] ? 8'hFF : 8'h01);
    wire  [8:0] bio_k   = {1'b0, bio_val} + {1'b0, bio_add};
    always_comb begin
        bio_F = s_f;
        bio_F[Flag_Z] = bio_b == 8'd0;
        bio_F[Flag_N] = 1'b1;
        if (~R800_mode) begin
            bio_F[Flag_S] = bio_b[7];
            bio_F[Flag_Y] = bio_b[5];
            bio_F[Flag_X] = bio_b[3];
            bio_F[Flag_H] = bio_k[8];
            bio_F[Flag_C] = bio_k[8];
            bio_F[Flag_P] = ~^({5'd0, bio_k[2:0]} ^ bio_b);
            bio_F[Flag_N] = bio_val[7];
        end
    end
    assign      bio_set = ins_start && bio;

    always_ff @(posedge CLK_n) begin
        if (~RESET_n) begin
            MEMPTR  <= 16'hFFFF;
            n_rd    <= '0;
            jumped  <= '0;
            wr_seen <= '0;
            p_int   <= '0;
        end else if (DIRSet) begin              // other CPU: nothing of the last instruction
            n_rd    <= '0;
            jumped  <= '0;
            wr_seen <= '0;
            p_int   <= '0;
        end else if (ClkEn) begin
            if (ins_start) begin
                if (~R800_mode) MEMPTR <= mp_new;
                p_addr <= nxt;
                p_int  <= IntCycle || NMICycle;
                n_rd    <= '0;
                jumped  <= '0;
                wr_seen <= '0;
            end
            if (MCycle == 3'd1 && T_Res) begin
                s_bc <= DOR_logical[15:0];
                s_hl <= DOR_logical[47:32];
                s_xy <= XY_State[1] ? DOR_logical[127:112] : DOR_logical[63:48];
                s_f  <= F;
            end
            if (MCycle != 3'd1 && T_Res && ~NoRead) begin
                if (IORQ_i) begin
                    io_a <= A;
                    io_d <= Write ? DO : DI_Reg;
                end else if (Write) begin
                    if (~wr_seen) begin wr_a0 <= A; wr_d0 <= DO; end
                    wr_seen <= '1;
                end else begin
                    if (n_rd == 2'd0) begin rd_a0 <= A; rd_d0 <= DI_Reg; end
                    if (n_rd == 2'd1) rd_d1 <= DI_Reg;
                    if (n_rd == 2'd2) rd_a2 <= A;
                    if (n_rd != 2'd3) n_rd <= n_rd + 2'd1;
                end
            end
            if (JumpE && TState == 3'd2 && Wait_i && MCycle != 3'd1)
                jumped <= '1;
        end
    end

// Multiply
    assign MULU_tmp[31:12] = (MULU_Fakt1 * MULU_Prod32[3:0]) + {4'b0000, MULU_Prod32[31:16]};
    assign MULU_tmp[11:0]  = MULU_Prod32[15:4];

    always_ff @(posedge CLK_n) begin
        if (ClkEn) begin
            if (T_Res) begin
                MULU_W <= ~I_MULUB;
                if (I_MULUB) begin
                    MULU_Prod32[7:0]  <= ACC;
                    MULU_Prod32[15:8] <= 8'b0;
                    MULU_Prod32[31:16] <= 16'b0;
                    MULU_Fakt1[7:0]   <= 8'b0;
                    if (Set_BusB_To[0])
                        MULU_Fakt1[15:8] <= RegBusB[7:0];
                    else
                        MULU_Fakt1[15:8] <= RegBusB[15:8];
                end else begin
                    MULU_Prod32[15:0] <= RegBusA;
                    MULU_Prod32[31:16] <= 16'b0;
                    MULU_Fakt1 <= RegBusB;
                end
            end else begin
                MULU_Prod32 <= MULU_tmp;
            end
        end
    end

// BC('), DE('), HL('), IX and IY
    always_ff @(posedge CLK_n) begin
        if (ClkEn) begin
            RegAddrA_r <= RegAddrA_n;
            RegAddrB_r <= RegAddrB_n;
            RegAddrC   <= RegAddrC_n;

            if (I_DJNZ && Save_ALU_r && Mode < 2)
                IncDecZ <= F_Out[Flag_Z];

            if (TState == 3'd2 || (TState == 3'd3 && MCycle == 3'd1))
                if (IncDec_16[2:0] == 3'b100)
                    IncDecZ <= ID16 != 0;

            // RegBusA to RegBusA_r
            RegBusA_r <= RegBusA;
        end
    end

    // what RegAddrA_r / RegAddrB_r / RegAddrC take at the next clock
    logic [2:0] RegAddrA_n, RegAddrB_n, RegAddrC_n;
    always_comb begin
        // Bus A / Write
        RegAddrA_n = {Alternate, Set_BusA_To[2:1]};
        if (~XY_Ind && XY_State != 2'b00 && Set_BusA_To[2:1] == 2'b10)
            RegAddrA_n = {XY_State[1], 2'b11};

        // Bus B
        RegAddrB_n = {Alternate, Set_BusB_To[2:1]};
        if (~XY_Ind && XY_State != 2'b00 && Set_BusB_To[2:1] == 2'b10)
            RegAddrB_n = {XY_State[1], 2'b11};

        // Address from register
        RegAddrC_n = {Alternate, Set_Addr_To[1:0]};

        // Jump (HL), LD SP,HL
        if (JumpXY || LDSPHL)
            RegAddrC_n = {Alternate, 2'b10};

        if (((JumpXY || LDSPHL) && XY_State != 2'b00) || (MCycle == 3'd6))
            RegAddrC_n = {XY_State[1], 2'b11};
    end

    always_comb begin
        if ((TState == 3'd2) || (TState == 3'd3 && MCycle == 3'd1 && IncDec_16[2])) begin      // 16 bit increment/decrement
            if (XY_State == 2'b00)
                RegAddrA = {Alternate, IncDec_16[1:0]};
            else if (IncDec_16[1:0] == 2'b10)
                RegAddrA = {XY_State[1], 2'b11};
            else
                RegAddrA = RegAddrA_r;
        end                                                                                                 // EX HL,DL
        else if (ExchangeDH && TState == 3'd3) begin
            RegAddrA = {Alternate, 2'b10};
        end
        else if ((ExchangeDH || I_MULU) && TState == 3'd4) begin
            RegAddrA = {Alternate, 2'b01};
        end
        else begin                                                                                          // Bus A / Write
            RegAddrA = Short_T3 ? RegAddrA_n : RegAddrA_r;
        end

        RegAddrB = ExchangeDH && TState == 3'd3 ? {Alternate, 2'b01} : Short_T3 ? RegAddrB_n : RegAddrB_r;

        ID16 = IncDec_16[3] ? $signed(RegBusA) - 16'sd1 : $signed(RegBusA) + 16'sd1;
    end

    always_comb begin
        RegWEH = '0;
        RegWEL = '0;

        if ((TState == 3'd1 && ~Save_ALU_r && ~Auto_Wait_t1) ||
            (Save_ALU_r && ALU_Op_r != 4'b0111)) begin
            case (Read_To_Reg_r)
                5'b10000, 5'b10001, 5'b10010, 5'b10011, 5'b10100, 5'b10101: begin
                    RegWEH = ~Read_To_Reg_r[0];
                    RegWEL = Read_To_Reg_r[0];
                end
                default: ;
            endcase
        end

        if (I_MULU && (T_Res || TState == 3'd4)) begin                                         // TState = 4 DE write
            RegWEH = '1;
            RegWEL = '1;
        end

        if (ExchangeDH && (TState == 3'd3 || TState == 3'd4)) begin
            RegWEH = '1;
            RegWEL = '1;
        end

        if (I_EXSP && TState == 3'd3) begin                                     // EX (SP),HL: HL <= WZ
            RegWEH = '1;
            RegWEL = '1;
        end

        if (IncDec_16[2] && ((TState == 3'd2 && Wait_i && MCycle != 3'd1) || (TState == 3'd3 && MCycle == 3'd1))) begin
            case (IncDec_16[1:0])
                2'b00, 2'b01, 2'b10: begin
                    RegWEH = '1;
                    RegWEL = '1;
                end
                default: ;
            endcase
        end
    end

    always_comb begin
        RegDIH = Save_Mux;
        RegDIL = Save_Mux;

        // MULUB: HL = product; MULUW: DE = high word (TState 4), HL = low word (as openMSX;
        // the T80 of MSX-old_MiSTer / OCM-PLD writes them swapped)
        if (I_MULU) begin
            if (T_Res)
                {RegDIH, RegDIL} = MULU_W ? MULU_Prod32[15:0] : MULU_Prod32[31:16];
            else
                {RegDIH, RegDIL} = MULU_tmp[31:16];
        end

        if (ExchangeDH) begin
            if (TState == 3'd3) begin
                RegDIH = RegBusB[15:8];
                RegDIL = RegBusB[7:0];
            end
            if (TState == 3'd4) begin
                RegDIH = RegBusA_r[15:8];
                RegDIL = RegBusA_r[7:0];
            end
        end

        if (IncDec_16[2] && ((TState == 3'd2 && MCycle != 3'd1) || (TState == 3'd3 && MCycle == 3'd1))) begin
            RegDIH = ID16[15:8];
            RegDIL = ID16[7:0];
        end

        if (I_EXSP && TState == 3'd3) begin
            RegDIH = TmpAddr[15:8];
            RegDIL = TmpAddr[7:0];
        end
    end

    TV80_Reg Regs (
        .Clk(CLK_n),
        .CEN(ClkEn),
        .WEH(RegWEH),
        .WEL(RegWEL),
        .AddrA(RegAddrA),
        .AddrB(RegAddrB),
        .AddrC(Short_T3 ? RegAddrC_n : RegAddrC),
        .DIH(RegDIH),
        .DIL(RegDIL),
        .DOAH(RegBusA[15:8]),
        .DOAL(RegBusA[7:0]),
        .DOBH(RegBusB[15:8]),
        .DOBL(RegBusB[7:0]),
        .DOCH(RegBusC[15:8]),
        .DOCL(RegBusC[7:0]),
        .DOR(DOR),
        .DIRSet(DIRSet),
        .DIR(DIR[207:80])                   // logical = physical order with Alternate = 0
    );

// Buses
    always @(posedge CLK_n) begin
        if (ClkEn) begin
            case (Set_BusB_To)
                4'b0111: BusB <= ACC;
                4'b0000, 4'b0001, 4'b0010, 4'b0011, 4'b0100, 4'b0101:
                    BusB <= Set_BusB_To[0] ? RegBusB[7:0] : RegBusB[15:8];
                4'b0110: BusB <= DI_Reg;
                4'b1000: BusB <= SP[7:0];
                4'b1001: BusB <= SP[15:8];
                4'b1010: BusB <= 8'b00000001;
                4'b1011: BusB <= F;
                4'b1100: BusB <= PC[7:0];
                4'b1101: BusB <= PC[15:8];
                4'b1110: BusB <= {8{CMOS}};                 // OUT (C),0
                default: BusB <= 8'b00000000;
            endcase

            case (Set_BusA_To)
                4'b0111: BusA <= ACC;
                4'b0000, 4'b0001, 4'b0010, 4'b0011, 4'b0100, 4'b0101:
                    BusA <= Set_BusA_To[0] ? RegBusA[7:0] : RegBusA[15:8];
                4'b0110: BusA <= DI_Reg;
                4'b1000: BusA <= SP[7:0];
                4'b1001: BusA <= SP[15:8];
                4'b1010: BusA <= 8'b00000000;
                default: BusA <= 8'b00000000;
            endcase

            if (XYbit_undoc) begin
                BusA <= DI_Reg;
                BusB <= DI_Reg;
            end
        end
    end

// Generate external control signals
    always @(negedge RESET_n or posedge CLK_n) begin
        if (~RESET_n)
            RFSH_n <= '1;
        else if (CEN) begin  // was CLK_n && CEN: clock must not be used as data
            if (MCycle == 3'b001 && ((TState == 3'd2 && Wait_i && ~Auto_Wait) || TState == 3'd3))
                RFSH_n <= '0;
            else
                RFSH_n <= '1;
        end
    end

    assign MC = MCycle;
    assign TS = TState;
    assign DI_Reg = DI;
    assign HALT_n = ~Halt_FF;
    assign BUSAK_n = ~BusAck;
    assign IntCycle_n = ~IntCycle;
    assign MULU = {MULU_W, I_MULU};
    // the same condition as in the state machine below: the next CEN starts an M1 cycle
    wire End_Instr = ~NextIs_XY_Fetch && ~((MCycle == 3'd7) || (MCycle == 3'd6 && Mode == 1 && ISet != 2'b01)) &&
                     (MCycle == MCycles_e || No_BTR_e || (MCycle == 3'd2 && I_DJNZ && IncDecZ));
    assign HINT = {Jump | JumpE | JumpXY | Call | RstP, XY_State != 2'b00, ISet, IR, Inc_PC, T_Res, T_Res && End_Instr};
    assign IntE = IntE_FF1;
    assign IORQ = IORQ_i;
    assign Stop = I_DJNZ;

// Syncronise inputs
    logic OldNMI_n;
    always @(negedge RESET_n or posedge CLK_n) begin
        if (~RESET_n) begin
            BusReq_s <= '0;
            INT_s <= '0;
            NMI_s <= '0;
            OldNMI_n <= '0;
        end else if (CEN) begin
            BusReq_s <= ~BUSRQ_n;
            INT_s <= ~INT_n;

            if (NMICycle)
                NMI_s <= '0;
            else if (~NMI_n && OldNMI_n)
                NMI_s <= '1;

            OldNMI_n <= NMI_n;
        end
    end

// Main state machine

    always @(negedge RESET_n or posedge CLK_n) begin
        if (~RESET_n) begin
            MCycle <= 3'd1;
            TState <= 3'd0;
            Pre_XY_F_M <= 3'b000;
            Halt_FF <= '0;
            BusAck <= '0;
            NMICycle <= '0;
            IntCycle <= '0;
            IntE_FF1 <= '0;
            IntE_FF2 <= '0;
            No_BTR <= '0;
            Auto_Wait_t1 <= '0;
            M1_n <= '1;
        end else if (DIRSet) begin
            IntE_FF2 <= DIR[211];
            IntE_FF1 <= DIR[210];
            // the loaded context decides on INT / NMI at the end of its first instruction
            IntCycle <= '0;
            NMICycle <= '0;
            Halt_FF  <= '0;
        end else if (CEN) begin
            if (T_Res)
                Auto_Wait_t1 <= '0;
            else
                Auto_Wait_t1 <= Auto_Wait | IORQ_i;

            No_BTR <= No_BTR_n;

            if (TState == 3'd2) begin
                if (SetEI) begin
                    IntE_FF1 <= '1;
                    IntE_FF2 <= '1;
                end
                if (I_RETN)
                    IntE_FF1 <= IntE_FF2;
            end

            if (TState == 3'd3) begin
                if (SetDI) begin
                    IntE_FF1 <= '0;
                    IntE_FF2 <= '0;
                end
            end

            if (IntCycle | NMICycle)
                Halt_FF <= '0;

            // Interrupt acknowledge: TV80a latches the vector on every CE_n of T2, so M1 stays
            // low until the automatic wait states are over (else the last latch takes FF)
            if (MCycle == 3'd1 && TState == 3'd2 && Wait_i && ~Auto_Wait)
                M1_n <= '1;

            if (BusReq_s & BusAck) begin
            end else begin
                BusAck <= '0;
                if (TState == 3'd2 && ~Wait_i) begin
                end else if (T_Res) begin
                    if (Halt)
                        Halt_FF <= '1;
                    if (BusReq_s)
                        BusAck <= '1;
                    else begin
                        TState <= 3'd1;
                        if (NextIs_XY_Fetch) begin
                            MCycle <= 3'd6;
                            Pre_XY_F_M <= MCycle;
                            if (IR == 8'b00110110 && Mode == 0)
                                Pre_XY_F_M <= 3'b010;
                        end else if ((MCycle == 3'd7) || (MCycle == 3'd6 && Mode == 1 && ISet != 2'b01))
                            MCycle <= Pre_XY_F_M + 3'd1;
                        else if (MCycle == MCycles_e || No_BTR_e || (MCycle == 3'd2 && I_DJNZ && IncDecZ)) begin
                            M1_n <= '0;
                            MCycle <= 3'd1;
                            IntCycle <= '0;
                            NMICycle <= '0;
                            if (NMI_s && Prefix == 2'b00) begin
                                NMICycle <= '1;
                                IntE_FF1 <= '0;
                            end else if (IntE_FF1 && INT_s && Prefix == 2'b00 && ~SetEI) begin
                                IntCycle <= '1;
                                IntE_FF1 <= '0;
                                IntE_FF2 <= '0;
                            end
                        end else
                            MCycle <= MCycle + 3'd1;
                    end
                end else if (~(Auto_Wait || (IOWait == 1 & IORQ_i & ~Auto_Wait_t1)))
                    TState <= TState + 3'd1;
            end

            if (TState == 3'd0)
                M1_n <= '0;
        end
    end

    // Z80 samples /WAIT only in bus cycles; internal ones (JR M3, DJNZ, ADD HL, ...) run on
    assign Wait_i = WAIT_n | (NoRead & (MCycle != 3'd1));

    // Interrupt acknowledge: two wait states in M1, 13 T for IM0/IM1, 19 T for IM2; none for
    // NMI (11 T). Counted here: Auto_Wait_t1/t2 carried state from the previous cycle (also set
    // by IORQ_i), so after IN/OUT there was one wait state instead of two.
    always_ff @(negedge RESET_n or posedge CLK_n) begin
        if (~RESET_n)
            IntWait <= 2'd2;
        else if (DIRSet)
            IntWait <= 2'd2;
        else if (CEN) begin
            if (~(IntCycle && MCycle == 3'd1))
                IntWait <= 2'd2;
            else if (TState == 3'd2 && IntWait != 2'd0)     // /WAIT counts only after them
                IntWait <= IntWait - 2'd1;
        end
    end

    always_comb
        Auto_Wait = IntCycle && MCycle == 3'd1 && TState == 3'd2 && IntWait != 2'd0;


endmodule
