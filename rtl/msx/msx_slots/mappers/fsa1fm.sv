// Panasonic FS-A1FM firmware ROM mappers (slot 3-1 and slot 3-3)
//
// Copyright (c) 2026 Molekula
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
//
// As openMSX src/memory/RomFSA1FM.cc. Both blocks use the same firmware ROM and the same 8 KB SRAM.
// FSA1FM1 (slot 3-1, page 1):
//   4000-5FFF  ROM, 8 KB bank = low nibble of the SRAM byte 1FC4h
//   6000-7FFF  SRAM; of 7FC0-7FCF (modem I/O) only 7FC4 reads the SRAM, 7FC6 reads the
//              firmware switch (FBh on), the others FFh. Writes go to the SRAM everywhere.
// FSA1FM2 (slot 3-3, pages 0-2): six 8 KB regions, bank registers A8h after reset
//   6000-7FEF  write: bank of region 2, 0, 3, 1, 4, -, 5, - by address bits 12:10
//   7FF9       write: control; bit 2 makes 7FF0-7FF7 read the bank registers (6, 7 read 0)
//   bank 80h-8Fh: SRAM when bit 2 is set, else empty; other values ROM bank (7 bits)
module mapper_fsa1fm (
    cpu_bus_if.device_mp     cpu_bus,
    input  MSX::block_info_t block_info,
    input                    firmware_sw,
    output MSX::mapper_out_t out
);

    wire [15:0] a   = cpu_bus.addr;
    wire        cs1 = block_info.typ == MAPPER_FSA1FM1 && cpu_bus.mreq && a[15:14] == 2'b01;
    wire        cs2 = block_info.typ == MAPPER_FSA1FM2 && cpu_bus.mreq && a[15:14] != 2'b11;
    wire        wr  = cpu_bus.wr && cpu_bus.req;

    logic [7:0] bank[8];
    logic       readback;
    logic [3:0] bank1 = 4'hF;           // shadow of the SRAM byte 1FC4h (the loader fills the SRAM with FFh)

    wire        sw_area = a[15:13] == 3'b011 && a[12:4] != 9'h1FF;      // 6000-7FEF
    wire        rb_area = a[15:3] == 13'h0FFE;                          // 7FF0-7FF7
    wire        io_area = a[12:4] == 9'h1FC;                            // 7FC0-7FCF of slot 3-1
    wire  [7:0] cur     = bank[a[15:13]];
    wire        special = cur[7:4] == 4'h8;
    wire        is_ram  = special && cur[2];

    always_ff @(posedge cpu_bus.clk) begin
        if (cpu_bus.reset) begin
            readback <= 1'b0;
            for (int i = 0; i < 8; i++) bank[i] <= i < 6 ? 8'hA8 : 8'h00;
        end else if (cs2 && wr) begin
            if (sw_area)
                case (a[12:10])
                    3'd0: bank[2] <= cpu_bus.data;
                    3'd1: bank[0] <= cpu_bus.data;
                    3'd2: bank[3] <= cpu_bus.data;
                    3'd3: bank[1] <= cpu_bus.data;
                    3'd4: bank[4] <= cpu_bus.data;
                    3'd6: bank[5] <= cpu_bus.data;
                    default: ;
                endcase
            else if (a == 16'h7FF9)
                readback <= cpu_bus.data[2];
        end
        // not reset: the bank of slot 3-1 lives in the SRAM
        if (wr && a[12:0] == 13'h1FC4 && ((cs1 && a[13]) || (cs2 && !sw_area && a != 16'h7FF9 && is_ram)))
            bank1 <= cpu_bus.data[3:0];
    end

    wire has_sram = block_info.sram_size != 16'd0;
    wire rw       = cpu_bus.rd || cpu_bus.wr;      // the memory latches rnw with the select

    // slot 3-1
    wire rom1  = cs1 && cpu_bus.rd && !a[13];
    wire sram1 = cs1 && a[13] && has_sram && rw && (cpu_bus.wr || !io_area || a[3:0] == 4'd4);
    wire fw_rd = cs1 && a[13] && cpu_bus.rd && io_area && a[3:0] == 4'd6;

    // slot 3-3
    wire rb_rd = cs2 && cpu_bus.rd && readback && rb_area;
    wire rom2  = cs2 && cpu_bus.rd && !rb_rd && !special;
    wire sram2 = cs2 && is_ram && has_sram && rw && !rb_rd
                 && !(cpu_bus.wr && (sw_area || a == 16'h7FF9));

    wire sram_rw = sram1 || sram2;

    assign out.ram_cs  = rom1 || rom2;
    assign out.sram_cs = sram_rw;
    assign out.main_cs = 1'b0;
    assign out.rnw     = !(sram_rw && cpu_bus.wr);
    assign out.addr    = sram_rw ? {14'd0, a[12:0]} :
                         rom1    ? {10'd0, bank1, a[12:0]} :
                         rom2    ? {7'd0, cur[6:0], a[12:0]} : {27{1'b1}};
    assign out.data    = rb_rd ? bank[a[2:0]] :
                         fw_rd ? (firmware_sw ? 8'hFB : 8'hFF) : 8'hFF;

endmodule
