// sound_mix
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

// Sound mixer: the only place where audio is clipped.
// Each source is multiplied by its gain (x/128: OSD volume times the 1chipMSX level),
// summed at full width, then gain x2 and saturation to 16 bit. At the default volumes
// (0 dB, 1chipMSX levels 7 / master 0) the output equals the plain sum.
// Two clk of latency (three after a volume change); the output is registered: it leaves the core to the audio clock domain.
module sound_mix (
    input                      clk,
    input  MSX::sound_t        opll,
    input  MSX::sound_t        scc,
    input  MSX::sound_t        psg,
    input  MSX::sound_t        dac,
    input  MSX::sound_t        pcm,         // turbo R PCM
    input                      mute,        // turbo R PCM: all sound muted
    input  MSX::sound_t        opm_L,
    input  MSX::sound_t        opm_R,
    input  MSX::sound_t        opl4_L,      // MoonSound
    input  MSX::sound_t        opl4_R,
    input                      keybeep,
    input                      tape,        // tape monitor (gated by motor and OSD option)
    input  MSX::volume_t       volume,      // OSD Audio page
    input  MSX::ocm_volume_t   ocm_volume,  // 1chipMSX levels (7, 7, 7, master 0 without OCM)
    output logic signed [15:0] sound_L,
    output logic signed [15:0] sound_R
);

    localparam int W = 31;                   // 18 bit sample x 9 bit signed gain, 11 terms

    // OSD code -> gain x128: 0 dB, -3, -6, -9, -12 dB, off, +6, +3 dB
    function automatic logic [7:0] osd_gain(input logic [2:0] code);
        case (code)
            3'd0: return 8'd128;
            3'd1: return 8'd91;
            3'd2: return 8'd64;
            3'd3: return 8'd45;
            3'd4: return 8'd32;
            3'd5: return 8'd0;
            3'd6: return 8'd255;
            default: return 8'd181;
        endcase
    endfunction

    // 1chipMSX level -> gain x128 relative to level 7 (emsx_top.vhd: three ranges of
    // level - master, each a multiplier and a shift). SCC and OPLL; PSG has a level more.
    function automatic logic [7:0] ocm_gain_scc(input logic [2:0] vol, mstr);
        logic signed [4:0] l;
        l = $signed({2'b00, vol}) - $signed({2'b00, mstr});
        if (vol == 3'd0 || mstr == 3'd7) return 8'd0;
        case (l)
            5'sd7:  return 8'd128;          // 24 / 24
            5'sd6:  return 8'd107;          // 20
            5'sd5:  return 8'd85;           // 16
            5'sd4:  return 8'd64;           // 12
            5'sd3:  return 8'd53;           // 10
            5'sd2:  return 8'd43;           //  8
            5'sd1:  return 8'd37;           //  7
            5'sd0:  return 8'd32;           //  6
            -5'sd1: return 8'd27;           //  5
            -5'sd2: return 8'd21;           //  4
            -5'sd3: return 8'd16;           //  3
            -5'sd4: return 8'd11;           //  2
            default: return 8'd5;           //  1 (-5)
        endcase
    endfunction

    function automatic logic [7:0] ocm_gain_psg(input logic [2:0] vol, mstr);
        logic signed [4:0] l;
        l = $signed({2'b00, vol}) - $signed({2'b00, mstr});
        if (vol == 3'd0 || mstr == 3'd7) return 8'd0;
        case (l)
            5'sd7:  return 8'd128;          // 28 / 28
            5'sd6:  return 8'd110;          // 24
            5'sd5:  return 8'd91;           // 20
            5'sd4:  return 8'd64;           // 14
            5'sd3:  return 8'd55;           // 12
            5'sd2:  return 8'd46;           // 10
            5'sd1:  return 8'd37;           //  8
            5'sd0:  return 8'd32;           //  7
            -5'sd1: return 8'd27;           //  6
            -5'sd2: return 8'd23;           //  5
            -5'sd3: return 8'd18;           //  4
            -5'sd4: return 8'd14;           //  3
            default: return 8'd9;           //  2 (-5)
        endcase
    endfunction

    function automatic logic [7:0] ocm_gain_pcm(input logic [2:0] mstr);
        return mstr <= 3'd1 ? 8'd128 : mstr <= 3'd4 ? 8'd64 : mstr <= 3'd6 ? 8'd32 : 8'd0;
    endfunction

    // OSD gain x 1chipMSX gain, rounded (max 255 x 128 / 128)
    function automatic logic [7:0] combine(input logic [7:0] osd, ocm);
        logic [15:0] p;
        p = osd * ocm + 16'd64;
        return p[14:7];
    endfunction

    // Gains change only from the OSD or the 1chipMSX ports: registered
    logic [7:0] g_psg, g_scc, g_opll, g_pcm, g_kc, g_dac, g_opm, g_opl4, g_tape;
    always_ff @(posedge clk) begin
        g_psg  <= combine(osd_gain(volume.psg),      ocm_gain_psg(ocm_volume.psg,  ocm_volume.mstr));
        g_kc   <= combine(osd_gain(volume.keyclick), ocm_gain_psg(ocm_volume.psg,  ocm_volume.mstr));
        g_scc  <= combine(osd_gain(volume.scc),      ocm_gain_scc(ocm_volume.scc,  ocm_volume.mstr));
        g_opll <= combine(osd_gain(volume.opll),     ocm_gain_scc(ocm_volume.opll, ocm_volume.mstr));
        g_pcm  <= combine(osd_gain(volume.pcm),      ocm_gain_pcm(ocm_volume.mstr));
        g_dac  <= osd_gain(volume.dac);
        g_opm  <= osd_gain(volume.opm);
        g_opl4 <= osd_gain(volume.opl4);
        g_tape <= osd_gain(volume.tape);
    end

    function automatic logic signed [W-1:0] mul(input MSX::sound_t s, input logic [7:0] g);
        logic signed [26:0] p;              // 18 x 9 bit
        p = s * $signed({1'b0, g});
        return p;
    endfunction

    // Stage 1: products (DSP blocks)
    logic signed [W-1:0] m_opll, m_scc, m_psg, m_dac, m_pcm, m_opm_L, m_opm_R, m_opl4_L, m_opl4_R;
    logic signed [W-1:0] m_sys;
    logic                mute_q;
    always_ff @(posedge clk) begin
        m_opll   <= mul(opll,   g_opll);
        m_scc    <= mul(scc,    g_scc);
        m_psg    <= mul(psg,    g_psg);
        m_dac    <= mul(dac,    g_dac);
        m_pcm    <= mul(pcm,    g_pcm);
        m_opm_L  <= mul(opm_L,  g_opm);
        m_opm_R  <= mul(opm_R,  g_opm);
        m_opl4_L <= mul(opl4_L, g_opl4);
        m_opl4_R <= mul(opl4_R, g_opl4);
        // key click 512, tape 2048
        m_sys    <= {14'd0, keybeep ? g_kc : 8'd0, 9'd0} + {12'd0, tape ? g_tape : 8'd0, 11'd0};
        mute_q   <= mute;
    end

    // Stage 2: sum, back to the sample scale, clip
    wire signed [W-1:0] common = m_opll + m_scc + m_psg + m_dac + m_pcm + m_sys;
    wire signed [W-1:0] mix_L  = common + m_opm_L + m_opl4_L;
    wire signed [W-1:0] mix_R  = common + m_opm_R + m_opl4_R;

    function automatic logic signed [15:0] clip_x2(input logic signed [W-1:0] s);
        logic signed [W-8:0] v;
        v = s[W-1:7];
        if (v > 16383)       return 16'sh7FFF;
        else if (v < -16384) return 16'sh8000;
        else                 return {v[14:0], 1'b0};
    endfunction

    always_ff @(posedge clk) begin
        sound_L <= mute_q ? 16'sd0 : clip_x2(mix_L);
        sound_R <= mute_q ? 16'sd0 : clip_x2(mix_R);
    end

endmodule
