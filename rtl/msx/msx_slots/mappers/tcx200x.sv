// Toshiba TCX-2001 / TCX-2002 mapper (Toshiba HX-33 / HX-34)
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
// As openMSX src/MSXToshibaTcx200x.cc. Memory of the block: 16 KB RS-232C ROM, then the
// 64 KB word processor ROM; 2 KB SRAM.
//   4000-7FFE  RS-232C ROM
//   7FFF       control: bits 1:0 ROM segment of page 2, bits 6:5 = 11 SRAM in page 2;
//              read back with bit 7 = 1 (COPY key not pressed)
//   8000-BFFF  word processor ROM segment, or the SRAM mirrored every 2 KB
module mapper_tcx200x (
    cpu_bus_if.device_mp     cpu_bus,
    input  MSX::block_info_t block_info,
    output MSX::mapper_out_t out
);

    wire cs     = block_info.typ == MAPPER_TCX200X && cpu_bus.mreq;
    wire page1  = cpu_bus.addr[15:14] == 2'b01;
    wire page2  = cpu_bus.addr[15:14] == 2'b10;
    wire is_reg = cpu_bus.addr == 16'h7FFF;

    logic [1:0] seg, sram_sel;

    always_ff @(posedge cpu_bus.clk) begin
        if (cpu_bus.reset) begin
            seg      <= 2'd0;
            sram_sel <= 2'd0;
        end else if (cs && cpu_bus.wr && cpu_bus.req && is_reg) begin
            seg      <= cpu_bus.data[1:0];
            sram_sel <= cpu_bus.data[6:5];
        end
    end

    wire sram_en = &sram_sel;
    wire reg_rd  = cs && cpu_bus.rd && is_reg;
    wire rom_rd  = cs && cpu_bus.rd && ((page1 && !is_reg) || (page2 && !sram_en));
    // Only with RD / WR: the memory latches rnw with the select
    wire sram_rw = cs && page2 && sram_en && block_info.sram_size != 16'd0 && (cpu_bus.rd || cpu_bus.wr);

    assign out.ram_cs  = rom_rd;
    assign out.sram_cs = sram_rw;
    assign out.main_cs = 1'b0;
    assign out.rnw     = !(sram_rw && cpu_bus.wr);
    assign out.addr    = sram_rw ? {16'd0, cpu_bus.addr[10:0]} :
                         !rom_rd ? {27{1'b1}} :
                         page1   ? {13'd0, cpu_bus.addr[13:0]} :
                                   {10'd0, {1'b0, seg} + 3'd1, cpu_bus.addr[13:0]};
    assign out.data    = reg_rd ? {1'b1, sram_sel, 3'b000, seg} : 8'hFF;

endmodule
