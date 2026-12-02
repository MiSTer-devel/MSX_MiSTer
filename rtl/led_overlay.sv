// Status LEDs in the picture (as openMSX): a bar with the labels FDD CAPS KANA PAUSE TURBO R800
// in the bottom left corner, a lit LED in its colour, an unlit one grey, the picture under
// the bar darkened.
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
// The labels are one ROM (M10K) addressed by the column of a 256 pixel line: {in the bar,
// LED, 8 rows}; the V99x8 (ce_pix every 2 clk, 512 per line) takes two ce_pix for a column,
// the TMS9918 (every 4 clk) one.
// mode: 0 off, 1 on, 2 auto (shown for AUTO_FRAMES fields after an LED changes).

module led_overlay #(parameter logic [7:0] AUTO_FRAMES = 8'd180) (
    input                clk,
    input                reset,
    input          [1:0] mode,
    input  MSX::leds_t   leds,
    input  MSX::video_t  video_in,
    output MSX::video_t  video_out
);

    localparam logic [8:0] BAR_UP = 9'd13;      // line above the bar, from the last line (4 lines under it)

    // BEGIN labels: led_overlay_gen.py, do not edit.
    (* romstyle = "M10K" *) logic [11:0] rom_q;
    logic [7:0] rom_a;
    always_ff @(posedge clk)
        case (rom_a)
            8'd4: rom_q <= 12'hF00;
            8'd5: rom_q <= 12'hF00;
            8'd6: rom_q <= 12'h8FE;
            8'd7: rom_q <= 12'h812;
            8'd8: rom_q <= 12'h812;
            8'd9: rom_q <= 12'h812;
            8'd10: rom_q <= 12'h802;
            8'd11: rom_q <= 12'h800;
            8'd12: rom_q <= 12'h8FE;
            8'd13: rom_q <= 12'h882;
            8'd14: rom_q <= 12'h882;
            8'd15: rom_q <= 12'h882;
            8'd16: rom_q <= 12'h87C;
            8'd17: rom_q <= 12'h800;
            8'd18: rom_q <= 12'h8FE;
            8'd19: rom_q <= 12'h882;
            8'd20: rom_q <= 12'h882;
            8'd21: rom_q <= 12'h882;
            8'd22: rom_q <= 12'h87C;
            8'd23: rom_q <= 12'h800;
            8'd24: rom_q <= 12'hF00;
            8'd25: rom_q <= 12'hF00;
            8'd26: rom_q <= 12'hF00;
            8'd27: rom_q <= 12'hF00;
            8'd28: rom_q <= 12'hF00;
            8'd29: rom_q <= 12'hF00;
            8'd30: rom_q <= 12'h97C;
            8'd31: rom_q <= 12'h982;
            8'd32: rom_q <= 12'h982;
            8'd33: rom_q <= 12'h982;
            8'd34: rom_q <= 12'h944;
            8'd35: rom_q <= 12'h900;
            8'd36: rom_q <= 12'h9FC;
            8'd37: rom_q <= 12'h912;
            8'd38: rom_q <= 12'h912;
            8'd39: rom_q <= 12'h912;
            8'd40: rom_q <= 12'h9FC;
            8'd41: rom_q <= 12'h900;
            8'd42: rom_q <= 12'h9FE;
            8'd43: rom_q <= 12'h912;
            8'd44: rom_q <= 12'h912;
            8'd45: rom_q <= 12'h912;
            8'd46: rom_q <= 12'h90C;
            8'd47: rom_q <= 12'h900;
            8'd48: rom_q <= 12'h98C;
            8'd49: rom_q <= 12'h992;
            8'd50: rom_q <= 12'h992;
            8'd51: rom_q <= 12'h992;
            8'd52: rom_q <= 12'h962;
            8'd53: rom_q <= 12'h900;
            8'd54: rom_q <= 12'hF00;
            8'd55: rom_q <= 12'hF00;
            8'd56: rom_q <= 12'hF00;
            8'd57: rom_q <= 12'hF00;
            8'd58: rom_q <= 12'hF00;
            8'd59: rom_q <= 12'hF00;
            8'd60: rom_q <= 12'hAFE;
            8'd61: rom_q <= 12'hA10;
            8'd62: rom_q <= 12'hA28;
            8'd63: rom_q <= 12'hA44;
            8'd64: rom_q <= 12'hA82;
            8'd65: rom_q <= 12'hA00;
            8'd66: rom_q <= 12'hAFC;
            8'd67: rom_q <= 12'hA12;
            8'd68: rom_q <= 12'hA12;
            8'd69: rom_q <= 12'hA12;
            8'd70: rom_q <= 12'hAFC;
            8'd71: rom_q <= 12'hA00;
            8'd72: rom_q <= 12'hAFE;
            8'd73: rom_q <= 12'hA04;
            8'd74: rom_q <= 12'hA08;
            8'd75: rom_q <= 12'hA10;
            8'd76: rom_q <= 12'hAFE;
            8'd77: rom_q <= 12'hA00;
            8'd78: rom_q <= 12'hAFC;
            8'd79: rom_q <= 12'hA12;
            8'd80: rom_q <= 12'hA12;
            8'd81: rom_q <= 12'hA12;
            8'd82: rom_q <= 12'hAFC;
            8'd83: rom_q <= 12'hA00;
            8'd84: rom_q <= 12'hF00;
            8'd85: rom_q <= 12'hF00;
            8'd86: rom_q <= 12'hF00;
            8'd87: rom_q <= 12'hF00;
            8'd88: rom_q <= 12'hF00;
            8'd89: rom_q <= 12'hF00;
            8'd90: rom_q <= 12'hBFE;
            8'd91: rom_q <= 12'hB12;
            8'd92: rom_q <= 12'hB12;
            8'd93: rom_q <= 12'hB12;
            8'd94: rom_q <= 12'hB0C;
            8'd95: rom_q <= 12'hB00;
            8'd96: rom_q <= 12'hBFC;
            8'd97: rom_q <= 12'hB12;
            8'd98: rom_q <= 12'hB12;
            8'd99: rom_q <= 12'hB12;
            8'd100: rom_q <= 12'hBFC;
            8'd101: rom_q <= 12'hB00;
            8'd102: rom_q <= 12'hB7E;
            8'd103: rom_q <= 12'hB80;
            8'd104: rom_q <= 12'hB80;
            8'd105: rom_q <= 12'hB80;
            8'd106: rom_q <= 12'hB7E;
            8'd107: rom_q <= 12'hB00;
            8'd108: rom_q <= 12'hB8C;
            8'd109: rom_q <= 12'hB92;
            8'd110: rom_q <= 12'hB92;
            8'd111: rom_q <= 12'hB92;
            8'd112: rom_q <= 12'hB62;
            8'd113: rom_q <= 12'hB00;
            8'd114: rom_q <= 12'hBFE;
            8'd115: rom_q <= 12'hB92;
            8'd116: rom_q <= 12'hB92;
            8'd117: rom_q <= 12'hB92;
            8'd118: rom_q <= 12'hB82;
            8'd119: rom_q <= 12'hB00;
            8'd120: rom_q <= 12'hF00;
            8'd121: rom_q <= 12'hF00;
            8'd122: rom_q <= 12'hF00;
            8'd123: rom_q <= 12'hF00;
            8'd124: rom_q <= 12'hF00;
            8'd125: rom_q <= 12'hF00;
            8'd126: rom_q <= 12'hC02;
            8'd127: rom_q <= 12'hC02;
            8'd128: rom_q <= 12'hCFE;
            8'd129: rom_q <= 12'hC02;
            8'd130: rom_q <= 12'hC02;
            8'd131: rom_q <= 12'hC00;
            8'd132: rom_q <= 12'hC7E;
            8'd133: rom_q <= 12'hC80;
            8'd134: rom_q <= 12'hC80;
            8'd135: rom_q <= 12'hC80;
            8'd136: rom_q <= 12'hC7E;
            8'd137: rom_q <= 12'hC00;
            8'd138: rom_q <= 12'hCFE;
            8'd139: rom_q <= 12'hC12;
            8'd140: rom_q <= 12'hC32;
            8'd141: rom_q <= 12'hC52;
            8'd142: rom_q <= 12'hC8C;
            8'd143: rom_q <= 12'hC00;
            8'd144: rom_q <= 12'hCFE;
            8'd145: rom_q <= 12'hC92;
            8'd146: rom_q <= 12'hC92;
            8'd147: rom_q <= 12'hC92;
            8'd148: rom_q <= 12'hC6C;
            8'd149: rom_q <= 12'hC00;
            8'd150: rom_q <= 12'hC7C;
            8'd151: rom_q <= 12'hC82;
            8'd152: rom_q <= 12'hC82;
            8'd153: rom_q <= 12'hC82;
            8'd154: rom_q <= 12'hC7C;
            8'd155: rom_q <= 12'hC00;
            8'd156: rom_q <= 12'hF00;
            8'd157: rom_q <= 12'hF00;
            8'd158: rom_q <= 12'hF00;
            8'd159: rom_q <= 12'hF00;
            8'd160: rom_q <= 12'hF00;
            8'd161: rom_q <= 12'hF00;
            8'd162: rom_q <= 12'hDFE;
            8'd163: rom_q <= 12'hD12;
            8'd164: rom_q <= 12'hD32;
            8'd165: rom_q <= 12'hD52;
            8'd166: rom_q <= 12'hD8C;
            8'd167: rom_q <= 12'hD00;
            8'd168: rom_q <= 12'hD6C;
            8'd169: rom_q <= 12'hD92;
            8'd170: rom_q <= 12'hD92;
            8'd171: rom_q <= 12'hD92;
            8'd172: rom_q <= 12'hD6C;
            8'd173: rom_q <= 12'hD00;
            8'd174: rom_q <= 12'hD7C;
            8'd175: rom_q <= 12'hDA2;
            8'd176: rom_q <= 12'hD92;
            8'd177: rom_q <= 12'hD8A;
            8'd178: rom_q <= 12'hD7C;
            8'd179: rom_q <= 12'hD00;
            8'd180: rom_q <= 12'hD7C;
            8'd181: rom_q <= 12'hDA2;
            8'd182: rom_q <= 12'hD92;
            8'd183: rom_q <= 12'hD8A;
            8'd184: rom_q <= 12'hD7C;
            8'd185: rom_q <= 12'hF00;
            8'd186: rom_q <= 12'hF00;
            default: rom_q <= 12'h700;
        endcase
    // END labels

    // ---------------------------------------------------------------- position
    logic       ce_q = 1'b0, hb_q = 1'b0, vb_q = 1'b0;
    wire        ce = video_in.ce_pix & ~ce_q;   // ce_pix of the V99x8 is a square wave
    logic [8:0] px = '0;                        // column since the start of the active line
    logic       half = 1'b0;                    // wide: second ce_pix of the column
    logic [1:0] ce_gap = '0;                    // clk since the last ce_pix
    logic [8:0] line = '0;                      // active line of the field (counted at its start)
    logic [8:0] bar_top = '0;                   // line above the bar (from the last field)
    logic [3:0] row = 4'd15;                    // row of the bar (0 .. 8) on this line, 15 none
    logic       wide = 1'b0;                    // ce_pix every 2 clk (V99x8)

    always_ff @(posedge clk) begin
        ce_q <= video_in.ce_pix;
        hb_q <= video_in.hblank;
        vb_q <= video_in.vblank;
        if (ce) begin
            ce_gap <= '0;
            wide   <= !ce_gap[1];          // 1 clk between ce_pix: V99x8, 3: TMS9918
        end else if (ce_gap != 2'd3)
            ce_gap <= ce_gap + 1'd1;
        if (video_in.hblank) begin
            px   <= '0;
            half <= 1'b0;
        end else if (ce) begin
            half <= wide && !half;
            if (!wide || half) px <= px + 1'd1;
        end
        if (video_in.vblank) begin
            line <= '1;
            row  <= 4'd15;
        end else if (!video_in.hblank && hb_q) begin
            line <= line + 1'd1;
            if (line == bar_top)    row <= 4'd0;
            else if (row == 4'd8)   row <= 4'd15;
            else if (row != 4'd15)  row <= row + 1'd1;
        end
        if (video_in.vblank && !vb_q) bar_top <= line - BAR_UP;
    end

    // the next pixel (column px): into the ROM now, its overlay latched with ce
    assign rom_a = px[7:0];
    logic      x_hi_q = 1'b0;
    always_ff @(posedge clk) x_hi_q <= px[8];

    wire       box_now = rom_q[11] && !x_hi_q && row != 4'd15;
    logic      in_box = 1'b0, glyph_n = 1'b0;
    logic [2:0] led_n = 3'd7;
    wire       box_d   = ce ? box_now : in_box;
    wire [7:0] rows    = rom_q[7:0];
    wire       glyph_d = ce ? box_now && !row[3] && rows[row[2:0]] : glyph_n;
    wire [2:0] led_d   = ce ? rom_q[10:8] : led_n;

    always_ff @(posedge clk) begin
        in_box  <= box_d;
        glyph_n <= glyph_d;
        led_n   <= led_d;
    end

    wire [7:0] on = {2'b00, leds.r800, leds.turbo, leds.pause, leds.kana, leds.caps, leds.fdd};

    // ---------------------------------------------------------------- auto mode
    logic [7:0] on_q = '0;
    logic [7:0] auto_cnt = '0;
    always_ff @(posedge clk) begin
        on_q <= on;
        if (reset)                         auto_cnt <= '0;
        else if (on != on_q)               auto_cnt <= AUTO_FRAMES;
        else if (video_in.vblank && !vb_q && auto_cnt != 0) auto_cnt <= auto_cnt - 1'd1;
    end
    wire shown = mode == 2'd1 || (mode == 2'd2 && auto_cnt != 0);

    // ---------------------------------------------------------------- colours
    // lit: a channel FFh or 40h; unlit: grey 60h
    function automatic logic [2:0] led_rgb(input logic [2:0] i);
        case (i)
            3'd0:    return 3'b010;         // FDD green
            3'd3:    return 3'b100;         // PAUSE red
            3'd5:    return 3'b011;         // R800 cyan
            default: return 3'b110;         // CAPS, KANA, TURBO yellow
        endcase
    endfunction

    wire        lit = on[led_d];
    wire  [2:0] rgb = led_rgb(led_d);
    function automatic logic [7:0] ink(input logic l, input logic c);
        return l ? (c ? 8'hFF : 8'h40) : 8'h60;
    endfunction

    always_ff @(posedge clk) begin
        video_out <= video_in;
        if (shown && box_d) begin
            if (glyph_d)
                {video_out.R, video_out.G, video_out.B} <= {ink(lit, rgb[2]), ink(lit, rgb[1]), ink(lit, rgb[0])};
            else begin
                video_out.R <= {2'b00, video_in.R[7:2]};
                video_out.G <= {2'b00, video_in.G[7:2]};
                video_out.B <= {2'b00, video_in.B[7:2]};
            end
        end
    end

endmodule
