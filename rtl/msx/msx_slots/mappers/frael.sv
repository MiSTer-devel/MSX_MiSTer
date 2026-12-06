// Frael Bruc 100 switchable BIOS / firmware ROM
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
// Bit 7 of the I/O port 90h (LATCH_PORT of the block) selects the ROM in pages 0-1:
// 0 BIOS with BASIC, 1 firmware (openMSX FraelSwitchableROM). Pack ROM: BIOS 32 KB, then the
// firmware (16 or 32 KB), repeated over the 32 KB window like openMSX.

module mapper_frael (
    cpu_bus_if.device_mp    cpu_bus,
    input  MSX::block_info_t block_info,
    output MSX::mapper_out_t out,
    input             [7:0] data_to_mapper
);

    wire cs = (block_info.typ == MAPPER_FRAEL) && cpu_bus.mreq && cpu_bus.rd;

    wire [15:0] offset   = {block_info.offset_ram, cpu_bus.addr[13:0]};
    wire [24:0] fw_size  = block_info.rom_size - 25'h8000;
    wire [14:0] fw_mask  = fw_size[14:0] - 15'd1;          // 32 KB: 0 - 1 = 7FFFh
    wire        firmware = data_to_mapper[7];

    wire [26:0] ram_addr  = firmware ? {11'd0, 1'b1, offset[14:0] & fw_mask} : {11'd0, offset};
    wire        ram_valid = cs && !offset[15] && ram_addr < {2'b00, block_info.rom_size};

    assign out.ram_cs  = ram_valid;
    assign out.addr    = ram_valid ? ram_addr : {27{1'b1}};
    assign out.rnw     = 1'b1;
    assign out.sram_cs = 1'b0;
    assign out.main_cs = 1'b0;
    assign out.data    = 8'hFF;

endmodule
