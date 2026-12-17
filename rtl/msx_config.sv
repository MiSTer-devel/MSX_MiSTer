// msx_config
//
// Copyright (c) 2023-2026 Molekula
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

// Generic cartridge slots are hidden for OCM (H3), which has its own slot options (MSX-old_MiSTer).
// An FDC cartridge only in slot A (MSX::N_FDC).
parameter CONF_STR_SLOT_A = {
    "H3O[20:17],Slot1,ROM,FDC,SCC,SCC+,FM-PAC,MegaSCC+ 1MB, MegaFlashROM SCC+ SD,GameMaster2,Empty,MoonSound,MSX-MIDI,SM-X WiFi;"
};
parameter CONF_STR_SLOT_B = {
    "H3O[32:29],Slot2,ROM,SCC,SCC+,FM-PAC,MegaSCC+ 2MB,MegaRAM ASCII-8K 1MB,MegaRAM ASCII-16K 2MB,Empty,MoonSound,MSX-MIDI,SM-X WiFi;"
};
parameter CONF_STR_OCM_SLOTS = {
    "h3O[22],Slot1,Empty,MegaSCC+ 2MB;",
    "h3O[24:23],Slot2,Empty,MegaSCC+ 2MB,MegaRAM ASCII-8K 1MB,MegaRAM ASCII-16K 2MB;"
};

module user_config
(
    input                     clk,
    input                     reset,
    input             [127:0] HPS_status,
    input                     osd_status,       // OSD open (sys osd.v, other clock domain)
    input               [1:0] sdram_size,
    output MSX::config_cart_t cart_conf[2],
    output                    ROM_A_load_hide, //3 
    output                    ROM_B_load_hide, //4
    output MSX::user_config_t msx_user_config,
    output                    reload,
    input                     ocmMode
);

wire [3:0] slot_A_select   = HPS_status[20:17];
wire [3:0] slot_B_select   = HPS_status[32:29];

    cart_typ_t cart_A;
    always_comb begin : Slot1
        case(slot_A_select)
            4'd0: cart_conf[0].typ = CART_TYP_ROM;
            4'd1: cart_conf[0].typ = CART_TYP_FDC;
            4'd2: cart_conf[0].typ = CART_TYP_SCC;
            4'd3: cart_conf[0].typ = CART_TYP_SCC2;
            4'd4: cart_conf[0].typ = CART_TYP_FM_PAC;
            4'd5: cart_conf[0].typ = CART_MEGASCC1;
            4'd6: cart_conf[0].typ = CART_TYP_MFRSD;
            4'd7: cart_conf[0].typ = CART_TYP_GM2;
            4'd9: cart_conf[0].typ = CART_TYP_MOONSOUND;
            4'd10: cart_conf[0].typ = CART_TYP_MSX_MIDI;
            4'd11: cart_conf[0].typ = CART_TYP_SMXWIFI;
            default: cart_conf[0].typ = CART_TYP_EMPTY;
        endcase
    end

    cart_typ_t cart_B;
    always_comb begin : Slot2
        case(slot_B_select)
            4'd0: cart_conf[1].typ = CART_TYP_ROM;
            4'd1: cart_conf[1].typ = CART_TYP_SCC;
            4'd2: cart_conf[1].typ = CART_TYP_SCC2;
            4'd3: cart_conf[1].typ = CART_TYP_FM_PAC;
            4'd4: cart_conf[1].typ = CART_MEGASCC2;
            4'd5: cart_conf[1].typ = CART_MEGA_ASCII_8;
            4'd6: cart_conf[1].typ = CART_MEGA_ASCII_16;
            4'd8: cart_conf[1].typ = CART_TYP_MOONSOUND;
            4'd9: cart_conf[1].typ = CART_TYP_MSX_MIDI;
            4'd10: cart_conf[1].typ = CART_TYP_SMXWIFI;
            default: cart_conf[1].typ = CART_TYP_EMPTY;
        endcase
    end
    

assign msx_user_config.cas_audio_src         = cas_audio_src_t'(HPS_status[40]);
assign msx_user_config.border                = HPS_status[41];
assign msx_user_config.tape_monitor          = ~HPS_status[42];   // 0 = On (default)
assign msx_user_config.joy_swap              = HPS_status[13];
assign msx_user_config.mouse_mode            = HPS_status[96:95];
assign msx_user_config.kbd_layout            = HPS_status[90:87];
assign msx_user_config.kana_layout           = HPS_status[94:93];
assign msx_user_config.volume                = HPS_status[83:57];  // OSD Audio page


// OCM DIP-SW as MSX-old_MiSTer pDip: 7 MegaSD on, 6 mapper 4096 kB, 5:4 slot 2 option
// (Slot2Mode = {bit 4, bit 5}), 3 slot 1 option, 2:1 display (11), 0 turbo
assign msx_user_config.ocm_dip  = {1'b1, HPS_status[11], HPS_status[24:23], HPS_status[22], 2'b11, HPS_status[15]};
assign msx_user_config.ocm_r800 = ocmMode && HPS_status[16];
assign msx_user_config.firmware_sw = HPS_status[26];
assign msx_user_config.rensha_speed = HPS_status[86:84];
// OSD R800 speed: Real, T-states, 10.7MHz
assign msx_user_config.r800_fast   = HPS_status[56:55] == 2'd0 ? 2'd2 : HPS_status[56:55] == 2'd1 ? 2'd1 : 2'd0;

logic [1:0] osd_sync = '0;
always_ff @(posedge clk) osd_sync <= {osd_sync[0], osd_status};
assign msx_user_config.osd_pause = HPS_status[27] && osd_sync[1];

assign ROM_A_load_hide    = cart_conf[0].typ != CART_TYP_ROM;
assign ROM_B_load_hide    = cart_conf[1].typ != CART_TYP_ROM;

logic  [7:0] lastConfig;
wire [7:0] act_config = {cart_conf[1].typ, cart_conf[0].typ};

always_ff @(posedge clk) begin
    if (reload) lastConfig <= act_config;
end

// 1chipMSX: a cold reset (MiSTer menu, status[0]) loads the configuration again, so the RAM
// blocks are filled as after power-on. OCM / MSX-old_MiSTer clear ESE-SCC1/2 and ESE-RAM on a cold
// reset: no ROM left by SofaRun starts by its "AB", the IPL loads the BIOS from the SD again.
logic cold_pend = 1'b0;
always_ff @(posedge clk) begin
    if (HPS_status[0] && ocmMode) cold_pend <= 1'b1;
    else if (reload)              cold_pend <= 1'b0;
end

assign reload = ~reset & (lastConfig != act_config || (cold_pend && ~HPS_status[0]));

endmodule
