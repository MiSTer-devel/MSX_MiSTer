// MSX-MUSIC of the Panasonic FS-A1WX / FS-A1WSX with its control register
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
// openMSX MSXMusicWX: 7FF0h-7FFFh read control | FCh, write control = value & 3; control
// bit 0 = 1 hides the FM-BASIC ROM. The OPLL ports 7Ch-7Dh are not affected.

module mapper_msxmusic_wx (
    cpu_bus_if.device_mp    cpu_bus,
    input  MSX::block_info_t block_info,
    output MSX::mapper_out_t out
);

    wire cs     = (block_info.typ == MAPPER_MSXMUSIC_WX) && cpu_bus.mreq;
    wire ctrl_a = cpu_bus.addr[13:4] == 10'h3FF;

    logic [1:0] control;

    always_ff @(posedge cpu_bus.clk) begin
        if (cpu_bus.reset)
            control <= 2'd0;
        else if (cs && ctrl_a && cpu_bus.wr && cpu_bus.req)
            control <= cpu_bus.data[1:0];
    end

    wire        ctrl_rd   = cs && ctrl_a && cpu_bus.rd;
    wire [26:0] ram_addr  = {11'd0, block_info.offset_ram, cpu_bus.addr[13:0]};
    wire        ram_valid = cs && cpu_bus.rd && !ctrl_a && !control[0] && ram_addr < {2'b00, block_info.rom_size};

    assign out.ram_cs  = ram_valid;
    assign out.addr    = ram_valid ? ram_addr : {27{1'b1}};
    assign out.rnw     = 1'b1;
    assign out.sram_cs = 1'b0;
    assign out.main_cs = 1'b0;
    assign out.data    = ctrl_rd ? {6'b111111, control} : 8'hFF;

endmodule
