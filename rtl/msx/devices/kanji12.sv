// Kanji 12x12 font ROM (National FS-4600F), switched I/O device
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
// As openMSX src/MSXKanji12.cc. Switched I/O (40h-4Fh), device ID F7h:
//   40h  write: device select; read: 08h (complement of the ID) when selected
//   41h  read:  08h
//   47h  write: row, 48h write: column; address = 800h + (row * 192 + column) * 18
//   49h  read:  font byte, the address increments; outside the ROM FFh
// The address after a reset is 0. openMSX takes row / column of the other register from the
// address; here they are kept beside it (the same while the address is 800h or above).
module dev_kanji12 (
    cpu_bus_if.device_mp            cpu_bus,
    input  MSX::io_device_t         io_device[3],       // single instance: [0]
    input  MSX::io_device_mem_ref_t io_memory[8],
    output                    [7:0] data,
    output                          ram_cs,
    output                   [26:0] ram_addr
);

    localparam logic [7:0] ID = 8'hF7;

    wire [26:0] memory      = io_memory[io_device[0].mem_ref].memory;
    wire  [7:0] memory_size = io_memory[io_device[0].mem_ref].memory_size;    // 16 kB units

    wire        en   = io_device[0].enable;
    wire        cs   = en && cpu_bus.iorq && ~cpu_bus.m1
                       && (cpu_bus.addr[7:0] & io_device[0].mask) == io_device[0].port;
    wire        wr   = cs && cpu_bus.wr && cpu_bus.req;
    wire  [3:0] port = cpu_bus.addr[3:0];

    logic  [7:0] select;
    wire         active = select == ID;

    logic  [7:0] row, col;
    logic  [4:0] cnt;                   // byte in the character, 0-17
    logic [19:0] address, rd_addr;
    logic        ram_en;

    // 800h + (row * 192 + col) * 18
    function automatic logic [19:0] char_addr(input logic [7:0] r, input logic [7:0] c);
        return 20'h00800 + {1'b0, r, 11'd0} + {2'b0, r, 10'd0} + {4'b0, r, 8'd0} + {5'b0, r, 7'd0}
                         + {8'd0, c, 4'd0} + {11'd0, c, 1'd0};
    endfunction

    wire in_rom = {2'b00, address} < {memory_size, 14'd0};

    always_ff @(posedge cpu_bus.clk) begin
        if (cpu_bus.reset) begin
            select  <= 8'h00;
            row     <= 8'd0;
            col     <= 8'd0;
            cnt     <= 5'd0;
            address <= 20'd0;
            ram_en  <= 1'b0;
        end else begin
            if (!cpu_bus.rd) ram_en <= 1'b0;        // held to the end of the read: q is valid only with ram_cs
            if (wr && port == 4'd0)
                select <= cpu_bus.data;
            if (wr && active && port == 4'd7) begin
                row     <= cpu_bus.data;
                cnt     <= 5'd0;
                address <= char_addr(cpu_bus.data, col);
            end
            if (wr && active && port == 4'd8) begin
                // a column of 192 or more is the next row
                col     <= cpu_bus.data >= 8'd192 ? cpu_bus.data - 8'd192 : cpu_bus.data;
                row     <= cpu_bus.data >= 8'd192 ? row + 8'd1 : row;
                cnt     <= 5'd0;
                address <= char_addr(row, cpu_bus.data);
            end
            if (cs && cpu_bus.req && cpu_bus.rd && active && port == 4'd9) begin
                rd_addr <= address;
                ram_en  <= in_rom;
                address <= address + 20'd1;
                if (cnt == 5'd17) begin
                    cnt <= 5'd0;
                    col <= col == 8'd191 ? 8'd0 : col + 8'd1;
                    if (col == 8'd191) row <= row + 8'd1;
                end else
                    cnt <= cnt + 5'd1;
            end
        end
    end

    assign ram_cs   = cs && cpu_bus.rd && ram_en;
    assign ram_addr = ram_cs ? memory + {7'd0, rd_addr} : {27{1'b1}};
    assign data     = cs && cpu_bus.rd && active && (port == 4'd0 || port == 4'd1) ? ~ID : 8'hFF;

endmodule
