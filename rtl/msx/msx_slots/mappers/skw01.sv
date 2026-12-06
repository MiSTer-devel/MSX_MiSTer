// Yamaha SKW-01 mapper (word processor of the Yamaha YIS-805/256)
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
// As openMSX src/YamahaSKW01.cc without the Kanji font ROM (YIS-805/256). Memory of the block:
// 48 KB main ROM, then the 32 KB data ROM; 2 KB SRAM.
//   0000-BFFF  main ROM
//   7FC0-7FC7  font address / font data: write ignored, read 00h (no font ROM)
//   7FC8-7FC9  data address, low / high byte; read FFh
//   7FCA-7FCB  data: address bit 15 = 0 data ROM, 1 SRAM (2 KB, writable)
//   7FCC       printer status: FFh (no printer)
module mapper_skw01 (
    cpu_bus_if.device_mp     cpu_bus,
    input  MSX::block_info_t block_info,
    output MSX::mapper_out_t out
);

    wire cs      = block_info.typ == MAPPER_SKW01 && cpu_bus.mreq;
    wire is_reg  = cpu_bus.addr[15:4] == 12'h7FC;
    wire [3:0] r = cpu_bus.addr[3:0];
    wire is_data = is_reg && r[3:1] == 3'b101;              // 7FCA-7FCB

    logic [15:0] data_addr;

    always_ff @(posedge cpu_bus.clk) begin
        if (cpu_bus.reset)
            data_addr <= '0;
        else if (cs && cpu_bus.wr && cpu_bus.req && is_reg) begin
            if (r == 4'h8) data_addr[7:0]  <= cpu_bus.data;
            if (r == 4'h9) data_addr[15:8] <= cpu_bus.data;
        end
    end

    wire in_rom  = cpu_bus.addr[15:14] != 2'b11;
    wire ff_rd   = is_reg && (r == 4'h8 || r == 4'h9 || r == 4'hC);
    wire rom_rd  = cs && cpu_bus.rd && in_rom && !ff_rd && !(is_data && data_addr[15]);
    // Only with RD / WR: the memory latches rnw with the select
    wire sram_rw = cs && is_data && data_addr[15] && block_info.sram_size != 16'd0 && (cpu_bus.rd || cpu_bus.wr);

    assign out.ram_cs  = rom_rd;
    assign out.sram_cs = sram_rw;
    assign out.main_cs = 1'b0;
    assign out.rnw     = !(sram_rw && cpu_bus.wr);
    assign out.addr    = sram_rw ? {16'd0, data_addr[10:0]} :
                         !rom_rd ? {27{1'b1}} :
                         is_data ? {10'd0, 17'h0C000 + {2'b00, data_addr[14:0]}} :
                                   {11'd0, cpu_bus.addr};
    assign out.data    = 8'hFF;

endmodule
