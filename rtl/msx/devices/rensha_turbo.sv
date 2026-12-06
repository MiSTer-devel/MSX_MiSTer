// Ren-Sha Turbo: autofire of the Sony, Panasonic and Sanyo MSX2 / MSX2+ / turbo R machines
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
// As openMSX src/RenShaTurbo.cc / Autofire.cc (min_ints 47, max_ints 221): a clock of
// 6000 / (221 - speed * 174 / 100) Hz (integers), the signal is 1 on its odd ticks. While it
// is 1 the space key (row 8 bit 0) and trigger A of the joysticks read as released.
// speed (OSD): 0 off, 1-7 = openMSX speed 14, 28, 42, 57, 71, 85, 100.
module dev_rensha_turbo #(parameter sysCLK) (
    input                   clk,
    input  MSX::io_device_t io_device[3],       // single instance: [0], no ports
    input             [2:0] speed,
    output                  signal
);

    logic [19:0] period;                        // clk per tick
    always_comb begin
        case (speed)
            3'd1:    period = 20'(sysCLK / 30);
            3'd2:    period = 20'(sysCLK / 34);
            3'd3:    period = 20'(sysCLK / 40);
            3'd4:    period = 20'(sysCLK / 49);
            3'd5:    period = 20'(sysCLK / 61);
            3'd6:    period = 20'(sysCLK / 81);
            default: period = 20'(sysCLK / 127);
        endcase
    end

    logic [19:0] cnt = '0;
    logic        sig = 1'b0;

    always_ff @(posedge clk) begin
        if (!io_device[0].enable || speed == 3'd0) begin
            cnt <= '0;
            sig <= 1'b0;
        end else if (cnt >= period - 20'd1) begin
            cnt <= '0;
            sig <= ~sig;
        end else
            cnt <= cnt + 20'd1;
    end

    assign signal = sig;

endmodule
