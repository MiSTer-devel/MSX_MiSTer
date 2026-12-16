// WD2793 device
//
// Copyright (c) 2024-2025 Molekula
//
// This program is free software: you can redistribute it and/or modify it under the terms of
// the GNU General Public License as published by the Free Software Foundation, either version 3
// of the License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
// without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
// See the GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with this program.
// If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

module dev_WD2793 #(parameter sysCLK)
(
   cpu_bus_if.device_mp    cpu_bus,
   input             [2:0] model,
   input             [1:0] floppy_drive_en,
   input                   density,     // XML density: 0 MFM, 1 FM (the DDEN pin of the interface)
   FDD_if.FDC_mp           FDD_bus,
   input                   cs,
   output logic      [7:0] data,
   output logic            data_oe_rq
);

typedef enum logic [1:0] {DRIVE_NONE, DRIVE_A, DRIVE_B} drive_t;

// model = XML style (openMSX connectionstyle); Sony has the Philips registers
localparam logic [2:0] PHILIPS = 3'd0, NATIONAL = 3'd1, SONY = 3'd2, CANON = 3'd3,
                       SANYO = 3'd4, TOSHIBA = 3'd5, VICTOR = 3'd6;

logic [7:0] philips_sideReg, philips_driveReg;
logic [4:0] ctrl_reg;                   // Canon [3:0], Victor [4:0]
logic [5:0] victor_sysctl;              // Victor HC-9x system control 7FFDh (openMSX mirrors it into the FDC slot)

wire [2:0] a      = cpu_bus.addr[2:0];
wire       area_8 = cpu_bus.addr[13:3] == 11'h7FF;      // x7F8h-x7FFh of every page
logic area_device;
always_comb begin
   case (model)
      PHILIPS, SONY, SANYO: area_device = area_8;
      NATIONAL:             area_device = cpu_bus.addr[13:6] == 8'hFE;   // x780h-x7BFh (openMSX: address & 3FC7h)
      CANON:                area_device = area_8 && a <= 3'd4;
      VICTOR:               area_device = area_8 && a <= 3'd5;
      TOSHIBA:              area_device = cpu_bus.addr[13:3] == 11'h7FE;
      default:              area_device = 1'b0;
   endcase
end
wire device_cs = cs && area_device && cpu_bus.mreq;
wire wdcs      = device_cs && !a[2];
wire wr_ctrl   = cpu_bus.wr && cpu_bus.req && device_cs && a[2];

logic motor, side;
drive_t drive;

assign FDD_bus.USEL   = drive == DRIVE_B;
assign FDD_bus.MOTORn = ~(motor && drive != DRIVE_NONE);       // no drive selected: no motor, not ready
assign FDD_bus.SIDEn  = ~side;
assign FDD_bus.WRITE_GATEn = ~wg;
assign FDD_bus.WRITE_DATAn = ~wd;
assign FDD_bus.MFM         = ~density;

// Disk change of the selected drive (openMSX: the read clears it): Philips/Sony 7FFDh bit 2,
// Canon x7FCh bit 4, Toshiba 7FF6h bit 0. Acknowledged at the end of the read cycle.
wire       dskchg_n  = drive == DRIVE_NONE ? 1'b1 : FDD_bus.DSKCHGn[drive == DRIVE_B];
wire       rd_dskchg = cpu_bus.rd && device_cs && (((model == PHILIPS || model == SONY) && a == 3'd5)
                                                || (model == CANON && a == 3'd4)
                                                || (model == TOSHIBA && a == 3'd6));
logic       rd_dskchg_q = 1'b0;
logic [1:0] ack_mask    = 2'b00;                // drive read: A 01, B 10, none 00
always_ff @(posedge cpu_bus.clk) begin
   rd_dskchg_q <= rd_dskchg;
   if (rd_dskchg) ack_mask <= {drive == DRIVE_B, drive == DRIVE_A};
end
assign FDD_bus.DSKCHG_ACK = rd_dskchg_q && !rd_dskchg ? ack_mask : 2'b00;

always_ff @(posedge cpu_bus.clk) begin
   if (cpu_bus.reset) begin
      philips_sideReg  <= 8'd0;
      philips_driveReg <= 8'd0;
      ctrl_reg <= model == VICTOR ? 5'h10 : 5'h00;              // Victor: drives disabled
      victor_sysctl <= 6'd0;
      drive    <= model == VICTOR ? DRIVE_NONE : DRIVE_A;
      side     <= 0;
      motor    <= 0;
   end else if (wr_ctrl) begin
      case (model)
         PHILIPS, SONY: begin
            if (a == 3'd4) begin
               philips_sideReg <= cpu_bus.data;
               side            <= cpu_bus.data[0];
            end
            if (a == 3'd5) begin
               philips_driveReg <= cpu_bus.data;
               motor            <= cpu_bus.data[7];
               case (cpu_bus.data[1:0])
                  0, 2: drive <= DRIVE_A;
                  1:    drive <= DRIVE_B;
                  3:    drive <= DRIVE_NONE;
               endcase
            end
         end
         NATIONAL, SANYO: begin
            case (cpu_bus.data[1:0])
               1:       drive <= DRIVE_A;
               2:       drive <= DRIVE_B;
               default: drive <= DRIVE_NONE;
            endcase
            side  <= cpu_bus.data[2];
            motor <= cpu_bus.data[3];
         end
         CANON: begin
            ctrl_reg <= {1'b0, cpu_bus.data[3:0]};
            case (cpu_bus.data[1:0])
               0:       drive <= DRIVE_A;
               1:       drive <= DRIVE_B;
               default: drive <= DRIVE_NONE;
            endcase
            side  <= cpu_bus.data[2];
            motor <= cpu_bus.data[3];
         end
         TOSHIBA: begin
            if (a == 3'd4) begin
               side  <= cpu_bus.data[0];
               motor <= cpu_bus.data[1];
            end
            if (a == 3'd5) drive <= cpu_bus.data[0] ? DRIVE_B : DRIVE_A;
         end
         VICTOR:
            if (a == 3'd5)
               victor_sysctl <= cpu_bus.data[5:0];
            else begin
               // bit 0/1 motor of drive A/B, 2 drive B, 3 side, 4 drives disabled
               ctrl_reg <= cpu_bus.data[4:0];
               drive    <= cpu_bus.data[4] ? DRIVE_NONE : cpu_bus.data[2] ? DRIVE_B : DRIVE_A;
               side     <= cpu_bus.data[3];
               motor    <= cpu_bus.data[2] ? cpu_bus.data[1] : cpu_bus.data[0];
            end
         default: ;
      endcase
   end
end

always_comb begin
   data = 8'hFF;
   data_oe_rq = 0;

   if (cpu_bus.rd && device_cs) begin
      data_oe_rq = 1;
      if (!a[2])
         data = d_from_wd17;
      else
         case (model)
            PHILIPS, SONY:
               case (a[1:0])
                  0: data = philips_sideReg;
                  1: data = {philips_driveReg[7:3], dskchg_n, philips_driveReg[1:0]};
                  2: data_oe_rq = 0;
                  3: data = {~drq, ~intrq, 6'b111111};
               endcase
            NATIONAL: data = {intrq, ~drq, 6'b111111};
            CANON:    data = {drq, intrq, 1'b1, dskchg_n, ctrl_reg[3:0]};
            SANYO:    data = {intrq, drq, 6'b111111};
            TOSHIBA:
               case (a[1:0])
                  0: data = {6'b111111, motor, side};
                  1: data = {7'b1111111, drive == DRIVE_B};
                  2: data = {7'b1111111, dskchg_n};
                  3: data = {~drq, ~intrq, 6'b111111};
               endcase
            VICTOR:   data = a[0] ? {2'b10, victor_sysctl}
                                  : {intrq, drq, 1'b0, ctrl_reg[4], ~ctrl_reg[3], ctrl_reg[2:0]};   // side reads inverted
            default:  data_oe_rq = 0;
         endcase
   end
end

logic [15:0] crc;
//logic fdc_we;
//assign fdc_we = data_oe_rq && wdcs && drq;

wire [7:0] d_from_wd17;
wire drq, intrq, wg, wd;
wd279x #(.WD279_57(0),.sysCLK(sysCLK)) wd2793_i
(
   .clk(cpu_bus.clk),
   .MRn(~cpu_bus.reset),
   .CSn(~wdcs),
   .REn(~cpu_bus.rd),
   .WEn(~cpu_bus.wr),
   .A(cpu_bus.addr[1:0]),
   .DIN(cpu_bus.data),
   .DOUT(d_from_wd17),
   .DRQ(drq),
   .INTRQ(intrq),
   .BUSY(FDD_bus.BUSY),
   
   //FDD
   .STEPn(FDD_bus.STEPn),
   .SDIRn(FDD_bus.SDIRn),
   .INDEXn(FDD_bus.INDEXn),
   .TRK00n(FDD_bus.TRACK0n),
   .READYn(FDD_bus.READYn),
   .WPROTn(FDD_bus.WPROTn),
   .RAWRDn(FDD_bus.READ_DATAn),
   .DDENn(density),       // MSX interfaces wire DDEN to MFM; XML density="FM" for others
   .SSO(),                // WD2795/7 only (side select output)
   .WG(wg),
   .WD(wd)
);

endmodule
