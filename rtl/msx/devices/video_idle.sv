// Idle video sync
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
// Black picture with 15 kHz sync while no VDP drives the output (pack loading, load error,
// reset): a CRT keeps its sync and shows the OSD. Line 1368 clk as both VDPs, 262 or 313 lines
// as the last frame of the VDP.

module video_idle (
    input               clk,
    input               ce,         // 1/4 of clk: 342 pixels per line
    input               vdp_live,   // an enabled VDP out of reset
    input  MSX::video_t vdp,
    output MSX::video_t video
);

    logic [8:0] h = '0, v = '0;
    logic       pal = 1'b0;

    always_ff @(posedge clk) begin
        if (ce) begin
            if (h == 9'd341) begin
                h <= '0;
                v <= v >= (pal ? 9'd312 : 9'd261) ? 9'd0 : v + 1'd1;
            end else
                h <= h + 1'd1;
        end
    end

    // lines per frame of the VDP; a frame cut short by a reset does not count
    logic       hs_q = 1'b0, vs_q = 1'b0;
    logic [8:0] lines = '0;
    always_ff @(posedge clk) begin
        hs_q <= vdp.HS;
        vs_q <= vdp.VS;
        if (~vdp_live)
            lines <= '0;
        else if (vdp.VS && ~vs_q) begin
            if (lines > 9'd200) pal <= lines > 9'd288;
            lines <= '0;
        end else if (vdp.HS && ~hs_q && lines != '1)
            lines <= lines + 1'd1;
    end

    // as vdp18: HS 26 pixels 8 into the 58 pixel blanking, VS 3 lines 3 into the 20 line blanking
    wire hblank = h < 9'd58;
    wire vblank = v < 9'd20;

    always_comb begin
        if (vdp_live)
            video = vdp;
        else begin
            video        = '0;
            video.HS     = h >= 9'd8 && h < 9'd34;
            video.VS     = v >= 9'd3 && v < 9'd6;
            video.hblank = hblank;
            video.vblank = vblank;
            video.DE     = ~(hblank | vblank);
            video.ce_pix = ce;
        end
    end

endmodule
