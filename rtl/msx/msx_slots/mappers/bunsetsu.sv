// Bunsetsu mapper (National FS-4500 / FS-4700F)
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
// MSX Bunsetsu Henkan, as openMSX src/MSXBunsetsu.cc. Memory of the block: 32 KB ROM, then
// the 128 KB dictionary (jisyo) ROM.
//   4000-BFFF  ROM
//   BFFC-BFFE  write: dictionary address, low / high byte / bit 16
//   BFFF       read: dictionary byte, the address is incremented after the read
module mapper_bunsetsu (
    cpu_bus_if.device_mp     cpu_bus,
    input  MSX::block_info_t block_info,
    output MSX::mapper_out_t out
);

    wire cs       = block_info.typ == MAPPER_BUNSETSU && cpu_bus.mreq;
    wire page12   = cpu_bus.addr[15] ^ cpu_bus.addr[14];
    wire rd_jisyo = cs && cpu_bus.rd && cpu_bus.addr == 16'hBFFF;

    logic [16:0] jisyo;
    logic        rd_jisyo_q;

    always_ff @(posedge cpu_bus.clk) begin
        rd_jisyo_q <= rd_jisyo;
        if (cpu_bus.reset)
            jisyo <= '0;
        else if (cs && cpu_bus.wr && cpu_bus.req && cpu_bus.addr[15:2] == 14'h2FFF)
            case (cpu_bus.addr[1:0])
                2'd0:    jisyo[7:0]  <= cpu_bus.data;
                2'd1:    jisyo[15:8] <= cpu_bus.data;
                2'd2:    jisyo[16]   <= cpu_bus.data[0];
                default: ;
            endcase
        else if (rd_jisyo_q && !rd_jisyo)
            jisyo <= jisyo + 17'd1;
    end

    wire rom_rd = cs && cpu_bus.rd && page12;

    assign out.ram_cs  = rom_rd;
    assign out.sram_cs = 1'b0;
    assign out.main_cs = 1'b0;
    assign out.rnw     = 1'b1;
    assign out.addr    = !rom_rd  ? {27{1'b1}} :
                         rd_jisyo ? {9'd0, 18'h08000 + {1'b0, jisyo}} :
                                    {12'd0, cpu_bus.addr[15], cpu_bus.addr[13:0]};
    assign out.data    = 8'hFF;

endmodule
