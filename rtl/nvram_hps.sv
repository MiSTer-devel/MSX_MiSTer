// nvram_hps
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

// HPS commands of the SRAM save on EXT_BUS of hps_io (Main_MiSTer support/msx); the top level
// connects io_* to EXT_BUS as ao486 hps_ext does:
//   0x70 read:  'NV'; {gen, 3}; per owner {vd, kind}, sectors, CRC32 low, high, 16 words of
//               the ID (low byte first)
//   0x71 write: generation the HPS has mounted
//   0x72:       hello, the HPS mounts the images (sent before it loads the first file)
//   0x73 read:  SM-X DDR3 mailbox protocol v1 (0x534D)
module nvram_hps #(parameter logic [7:0] VD_BASE = 8'd3)
(
    input               clk,
    input        [15:0] io_din,         // EXT_BUS[31:16]
    input               io_strobe,      // EXT_BUS[33]
    input               io_enable,      // |EXT_BUS[35:34]
    output logic [15:0] io_dout = '0,   // EXT_BUS[15:0]
    output logic        dout_en = 1'b0, // EXT_BUS[32]

    input         [7:0] gen,
    input         [1:0] kind[3],        // 0 none, 1 machine, 2 ROM, 3 cartridge
    input        [15:0] sectors[3],
    input        [31:0] key[3],
    input       [255:0] id[3],          // character i in [8*i +: 8]

    output logic        ack_wr = 1'b0,
    output logic  [7:0] ack_gen,
    output logic        hello = 1'b0
);

    localparam logic [15:0] CMD_INFO = 16'h70;
    localparam logic [15:0] CMD_ACK  = 16'h71;
    localparam logic [15:0] CMD_HELLO = 16'h72;
    localparam logic [15:0] CMD_SMX = 16'h73;

    logic  [7:0] byte_cnt = '0;
    logic [15:0] cmd;

    // word n of the 0x70 answer (n = 0: 'NV')
    function automatic logic [15:0] info(input logic [7:0] n);
        logic [7:0] k;
        logic [1:0] o;
        if (n == 8'd0) return 16'h4E56;
        if (n == 8'd1) return {gen, 8'd3};
        k = n - 8'd2;
        o = k < 8'd20 ? 2'd0 : k < 8'd40 ? 2'd1 : 2'd2;
        k = k - (o == 2'd0 ? 8'd0 : o == 2'd1 ? 8'd20 : 8'd40);
        case (k)
            8'd0:    return {VD_BASE + {6'd0, o}, 6'd0, kind[o]};
            8'd1:    return sectors[o];
            8'd2:    return key[o][15:0];
            8'd3:    return key[o][31:16];
            default: return k < 8'd20 ? id[o][16 * (k - 8'd4) +: 16] : 16'h0000;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        ack_wr <= 1'b0;
        hello  <= 1'b0;
        if (~io_enable) begin
            byte_cnt <= '0;
            io_dout  <= '0;
            dout_en  <= 1'b0;
        end else if (io_strobe) begin
            if (~&byte_cnt) byte_cnt <= byte_cnt + 8'd1;
            if (byte_cnt == 8'd0) begin
                cmd     <= io_din;
                dout_en <= io_din == CMD_INFO || io_din == CMD_ACK || io_din == CMD_SMX;
                io_dout <= 16'h0000;
                hello   <= io_din == CMD_HELLO;
            end else if (cmd == CMD_INFO) begin
                // the HPS gets this word in the same transfer (as hps_io): word n answers info(n - 1)
                io_dout <= info(byte_cnt - 8'd1);
            end else if (cmd == CMD_SMX && byte_cnt == 8'd1) begin
                io_dout <= 16'h534D;
            end else if (cmd == CMD_ACK && byte_cnt == 8'd1) begin
                ack_gen <= io_din[7:0];
                ack_wr  <= 1'b1;
            end
        end
    end

endmodule
