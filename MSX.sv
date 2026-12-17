//============================================================================
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================
module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////
assign {UART_RTS, UART_DTR} = 0;

assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_S   = 1;
assign AUDIO_MIX = 0;

assign LED_POWER = 0;
assign BUTTONS   = 0;

localparam VDNUM = 4 + 2*MSX::N_FDC;      // SD card, 2 drives per FDC position, 3 SRAM save images

/////////////////   CLOCKS   /////////////////
wire clk_core, clk_sdram, locked_sdram;
pll pll
(
   .refclk(CLK_50M),
   .rst(RESET),
   .outclk_0(clk_sdram),   // 85.909080 MHz = 4x clk_core
   .outclk_1(clk_core),    // 21.477270 MHz = MSX::CLK_CORE_HZ
   .locked(locked_sdram)
);

clock_bus_if clock_bus(clk_core, clk_sdram);
clock #(.sysCLK(MSX::CLK_CORE_HZ)) clock
(
   .clock_bus(clock_bus)
);

/////////////////   RESET   /////////////////
// Async sources (HPS reset, PLL not locked) are synchronized per clock domain
// (async assert, sync release); the core reset is registered in msx_system.
wire rst_core_async, sdram_init, reset;
reset_sync rst_sync_core  (.clk(clk_core),  .arst(RESET || ~locked_sdram), .rst(rst_core_async));
reset_sync rst_sync_sdram (.clk(clk_sdram), .arst(~locked_sdram),          .rst(sdram_init));

/////////////////   HPS   /////////////////
// status bits (O/T/R in CONF_STR, CONF_STR_SLOT_A/B in rtl/msx_config.sv):
//  [0]      reset (system menu)
//  [2:1]    aspect ratio
//  [5:3]    scandoubler Fx
//  [8:6]    scale
//  [9]      tape rewind
//  [10]     reset & detach ROM cartridge
//  [11]     OCM internal mapper size
//  [12]     OCM reset after SD mount
//  [13]     joysticks swap (all machines; OCM only until 2026-12)
//  [14]     free (was mouse port until 2026-12)
//  [15]     OCM CPU speed
//  [16]     OCM CPU type (R800: MULUB / MULUW)
//  [20:17]  slot A cartridge type (not OCM)
//  [21]     reset / reset and close OSD
//  [22]     OCM slot 1 (internal ESE-SCC)
//  [24:23]  OCM slot 2 (internal ESE-SCC / MegaRAM)
//  [25]     vertical crop
//  [26]     firmware switch (turbo R, Matsushita switched I/O, ROM blocks behind the switch)
//  [27]     pause when OSD open
//  [28]     SRAM autosave when the OSD opens (0 = on)
//  [32:29]  slot B cartridge type (not OCM)
//  [38]     SRAM save
//  [40]     tape input (file / ADC)
//  [41]     border
//  [42]     tape monitor (0 = on)
//  [44:43]  user port: MT32-pi / MIDI adapter / off
//  [45]     use MT32-pi (0 = yes)
//  [47:46]  MT32-pi info: none / OSD message / LCD on / LCD after an update
//  [48]     MT32-pi synth: Munt / FluidSynth
//  [50:49]  MT32-pi Munt ROM set
//  [53:51]  MT32-pi SoundFont
//  [54]     MT32-pi reset (hanging notes)
//  [56:55]  R800 speed: real / T-states / 10.7 MHz
//  [83:57]  Audio page: volume of PSG, SCC, MSX-MUSIC, SFG, MoonSound, PCM, DAC, key click,
//           tape, 3 bit each (MSX::volume_t)
//  [86:84]  Ren-Sha Turbo: off / speed 1-7
//  [90:87]  keyboard: positional / PC layout (numbers of tools/CreateKeyMap/core/kbd_tables.py)
//  [92:91]  free (was mouse port 2 / port 1 / none until 2026-12)
//  [94:93]  kana layout: machine / JIS / 50on (PSG port A bit 6)
//  [96:95]  mouse: none / port 2 / port 1 (the port always holds the mouse)
// Free: [14], [37:35], [39], [92:91], [127:97]
// status_menumask: [12:0] msx_system, [13] MT32-pi found, [14] toggles on its mode report,
// [15] msx_system (Ren-Sha Turbo)
// (the OSD is redrawn when the mask changes)
`include "build_id.v"
`define VOL_STEPS ",0dB,-3dB,-6dB,-9dB,-12dB,Off,+6dB,+3dB;"
localparam CONF_STR = {
   "MSX;UART115200,MIDI;",
   "-;",
   // load addresses = MSX::DDR3_* (package.sv)
   "FC1,MSX,Load ROM PACK,30000000;",
   "FC2,MSX,Load FW  PACK,30800000;",
   "FC6,DB,Load DB MAPPERS,31600000;",
   "-;",
   // drives of FDC position 0 (internal FDC or FDC cartridge in slot A); N_FDC = 2 would add
   // "h6S3,DSK,Mount Drive 1;" and "h7S4,DSK,Mount Drive 2;" under slot A
   "h4S1,DSK,Mount Drive 1;",
   "h5S2,DSK,Mount Drive 2;",
   "H3-;",
   CONF_STR_SLOT_A,
   "H1F3,ROM,Load,32000000;",
   "H3-;",
   CONF_STR_SLOT_B,
   "H2F4,ROM,Load,33000000;",
   "h0-;",
   "h0SC0,VHD,Load SD card;",
   "h3O[12],Reset after Mount,No,Yes;",
   "HA-;",
   "HAO[28],SRAM Autosave,On,Off;",
   "HAR[38],SRAM Save;",
   // OCM (h3): same options and order as MSX-old_MiSTer
   "h3-;",
   "h3O[15],CPU speed,Normal,Turbo(+F11);",
   "h3O[16],CPU type,Z80,R800;",
   "h3-;",
   CONF_STR_OCM_SLOTS,
   "h3-;",
   "h3O[11],Internal Mapper,2048KB RAM,4096KB RAM;",
   // firmware switch (hC): machines with the S1990, the Matsushita switched I/O or a ROM behind the switch
   "hC-;",
   "hCO[26],Firmware switch,Off,On;",
   "hCO[56:55],R800 speed,Real,T-states,10.7MHz;",
   "H3-;",
   "H3O[40],Tape Input,File,ADC;",
   "H3O[42],Tape Monitor,On,Off;",
   "HBF5,CAS,Cas File,31700000;",
   "HBT9,Tape Rewind;",
   "-;",
   "O[96:95],Mouse,None,Port 2,Port 1;",
   "O[13],Joysticks Swap,No,Yes;",
   "hFO[86:84],Ren-Sha Turbo,Off,1,2,3,4,5,6,7;",
   "H3O[90:87],Keyboard,Positional,US,UK,German,French,Spanish,Czech,Czech QWERTY,Japanese;",
   "H3O[94:93],Kana layout,Machine,JIS,50on;",
   "P2,MIDI;",
   "P2O[44:43],User Port,MT32-pi,MIDI In/Out,Off;",
   "hDP2-;",
   "hDP2O[45],Use MT32-pi,Yes,No;",
   "hDP2O[47:46],Show Info,No,Yes,LCD-On,LCD-Auto;",
   "hDP2-;",
   "hDP2-,Default Config:;",
   "hDP2O[48],Synth,Munt,FluidSynth;",
   "hDP2O[50:49],Munt ROM,MT-32 v1,MT-32 v2,CM-32L;",
   "hDP2O[53:51],SoundFont,0,1,2,3,4,5,6,7;",
   "hDP2-;",
   "hDP2R[54],Reset Hanging Notes;",
   "P1,Video settings;",
   "P1O[2:1],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
   "P1O[5:3],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
   "P1O[25],Vertical Crop,No,Yes;",
   "P1O[8:6],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer,HV-Integer;",
   "P1O[41],Border,No,Yes;",
   "P1O[34:33],Status LEDs,Off,On,Auto;",
   // volume per mixer source (sound_mix); code 0 = 0 dB, so the list starts there and goes
   // down, then wraps over Off to the gains
   "P3,Audio;",
   "P3O[59:57],PSG",          `VOL_STEPS,
   "P3O[62:60],SCC",          `VOL_STEPS,
   "P3O[65:63],MSX-MUSIC",    `VOL_STEPS,
   "P3O[68:66],SFG (OPM)",    `VOL_STEPS,
   "P3O[71:69],MoonSound",    `VOL_STEPS,
   "P3O[74:72],PCM (turbo R)",`VOL_STEPS,
   "P3O[77:75],DAC",          `VOL_STEPS,
   "P3O[80:78],Key click",    `VOL_STEPS,
   "P3O[83:81],Tape",         `VOL_STEPS,
   "-;",
   "O[27],Pause when OSD open,No,Yes;",
   "T[21],Reset;",
   "H3R[10],Reset & Detach ROM Cartridge;",
   "R[21],Reset and close OSD;",
   // joystick button names (joy bit 4 = trigger A, 5 = trigger B); not "J1", it forces
   // keyboard joystick emulation and takes the cursor keys
   "J,Fire 1,Fire 2;",
   "I,BAD MSX CONF,NOT SUPPORTED CONF,NOT SUPPORTED BLOCK,BAD MSX FW CONF,NOT FW CONF,DEVICE MISSING,Device not in this core build,No CRC32 DB,Not find CRC32 in DB,SMALL MEMORY,FDC already in machine,ROM too big,",
   // 13-24: mode reported by the MT32-pi (midi_port INFO_BASE)
   "MT32-pi: SoundFont #0,MT32-pi: SoundFont #1,MT32-pi: SoundFont #2,MT32-pi: SoundFont #3,",
   "MT32-pi: SoundFont #4,MT32-pi: SoundFont #5,MT32-pi: SoundFont #6,MT32-pi: SoundFont #7,",
   "MT32-pi: MT-32 v1,MT32-pi: MT-32 v2,MT32-pi: CM-32L,MT32-pi: Unknown mode,",
   // 25: nvram (msx_system)
   "SRAM saved;",
   // config version: a new number drops the saved OSD settings (MSX_v1.CFG). Last before V:
   // the Main counts it as a menu item when it maps a selection, but does not draw it
   "v,1;",
   "V,v",`BUILD_DATE
};

wire             forced_scandoubler;
wire      [21:0] gamma_bus;
wire       [1:0] buttons;
wire     [127:0] status;
wire      [15:0] sys_menumask;
wire             sys_info_req, mt32_info_req;
wire       [7:0] sys_info, mt32_info;
wire             mt32_available, mt32_newmode;
wire      [10:0] ps2_key;
wire      [24:0] ps2_mouse;
wire      [31:0] joy0, joy1;
wire             ioctl_download;
wire      [15:0] ioctl_index;
wire             ioctl_wr;
wire      [26:0] ioctl_addr;
wire       [7:0] ioctl_dout;
wire      [31:0] sd_lba[0:VDNUM-1];
wire       [5:0] sd_blk_cnt[0:VDNUM-1];
wire [VDNUM-1:0] sd_rd;
wire [VDNUM-1:0] sd_wr;
wire [VDNUM-1:0] sd_ack;
wire      [13:0] sd_buff_addr;
wire       [7:0] sd_buff_dout;
wire       [7:0] sd_buff_din[0:VDNUM-1];
wire             sd_buff_wr;
wire [VDNUM-1:0] img_mounted;
wire      [63:0] img_size;
wire             img_readonly;
wire      [15:0] sdram_sz;
wire      [64:0] rtc;
wire      [31:0] uart_speed;
wire      [35:0] EXT_BUS;                  // SRAM save commands (msx_system, rtl/nvram_hps.sv)
wire       [7:0] uart_mode;

hps_io #(.CONF_STR(CONF_STR),.VDNUM(VDNUM)) hps_io
(
   .clk_sys(clock_bus.clk),
   .HPS_BUS(HPS_BUS),
   .EXT_BUS(EXT_BUS),
   .gamma_bus(gamma_bus),
   .forced_scandoubler(forced_scandoubler),
   .buttons(buttons),
   .status(status),
   .status_menumask({sys_menumask[15], mt32_newmode, mt32_available, sys_menumask[12:0]}),
   .ps2_key(ps2_key),
   .ps2_mouse(ps2_mouse),
   .joystick_0(joy0),
   .joystick_1(joy1),
   .ioctl_download(ioctl_download),
   .ioctl_index(ioctl_index),
   .ioctl_wr(ioctl_wr),
   .ioctl_addr(ioctl_addr),
   .ioctl_dout(ioctl_dout),
   .img_mounted(img_mounted),
   .img_size(img_size),
   .img_readonly(img_readonly),
   .sd_lba(sd_lba),
   .sd_blk_cnt(sd_blk_cnt),
   .sd_rd(sd_rd),
   .sd_wr(sd_wr),
   .sd_ack(sd_ack),
   .sd_buff_addr(sd_buff_addr),
   .sd_buff_dout(sd_buff_dout),
   .sd_buff_din(sd_buff_din),
   .sd_buff_wr(sd_buff_wr),
   .sdram_sz(sdram_sz),
   .RTC(rtc),
   .info_req(sys_info_req | mt32_info_req),      // a machine error has priority
   .info(sys_info_req ? sys_info : mt32_info),
   .uart_mode(uart_mode),
   .uart_speed(uart_speed)
);

// HPS image slots: 0 virtual SD card, 1..2*N_FDC floppy drives, then the SRAM save images
block_device_if block_device_FDD[2*MSX::N_FDC]();
block_device_if block_device_SD();
block_device_if block_device_NV[3]();
MSX::msx_config_t msx_config;

blockDevMux #(.VDNUM(VDNUM), .NVNUM(3)) blockDevMux
(
   .clk(clock_bus.clk),
   .reset(reset),
   .msx_config(msx_config),
   .block_device_FDD(block_device_FDD),
   .block_device_SD(block_device_SD),
   .block_device_NV(block_device_NV),
   .sd_rd(sd_rd),
   .sd_wr(sd_wr),
   .sd_ack(sd_ack),
   .sd_lba(sd_lba),
   .sd_blk_cnt(sd_blk_cnt),
   .sd_buff_din(sd_buff_din),
   .sd_buff_addr(sd_buff_addr),
   .sd_buff_dout(sd_buff_dout),
   .sd_buff_wr(sd_buff_wr),
   .img_mounted(img_mounted),
   .img_size(img_size),
   .img_readonly(img_readonly)
);

/////////////////   MSX SYSTEM   /////////////////
MSX::video_t     video_core, video_mt32, video_bus;
MSX::leds_t      leds;
wire      [15:0] core_audio_l, core_audio_r;
wire             midi_tx, midi_rx;
wire      [31:0] midi_rx_speed;
smxwifi_stream_if smxwifi_stream();
wire             smxwifi_active;
ext_sd_card_if   ext_SD_card_bus();
memory_bus_if    memory_bus_sdram_ch1();
memory_bus_if    memory_bus_sdram_ch2();
memory_bus_if    memory_bus_sdram_ch3();
wave_bus_if      wave_bus_sdram_ch4();
wire             cpu_phase_next, cpu_acc_start, cpu_mem_free;
wire             pause;
wire       [5:0] joy[2];

// paused machine: the scaler keeps the last frame (HDMI only, the OSD is drawn after it)
assign HDMI_FREEZE = pause;
wire             tape_in;
wire      [27:0] ddr3_addr;
wire       [7:0] ddr3_dout, ddr3_din;
wire             ddr3_rd, ddr3_we, ddr3_ready;

assign joy[0] = joy0[5:0];
assign joy[1] = joy1[5:0];

msx_system msx_system
(
   .clock_bus(clock_bus),
   .rst_core_async(rst_core_async),
   .reset(reset),
   .status(status),
   .status_menumask(sys_menumask),
   .info_req(sys_info_req),
   .info(sys_info),
   .ps2_key(ps2_key),
   .ps2_mouse(ps2_mouse),
   .joy(joy),
   .ioctl_download(ioctl_download),
   .ioctl_index(ioctl_index),
   .ioctl_addr(ioctl_addr),
   .rtc(rtc),
   .sdram_sz(sdram_sz),
   .uart_speed(midi_rx_speed),
   .img_readonly(img_readonly),
   .img_size(img_size),
   .sd_img_mounted(block_device_SD.img_mounted),
   .osd_status(OSD_STATUS),
   .block_device_FDD(block_device_FDD),
   .block_device_NV(block_device_NV),
   .hps_ext_din(EXT_BUS[31:16]),
   .hps_ext_strobe(EXT_BUS[33]),
   .hps_ext_enable(|EXT_BUS[35:34]),
   .hps_ext_dout(EXT_BUS[15:0]),
   .hps_ext_dout_en(EXT_BUS[32]),
   .msx_config(msx_config),
   .video_bus(video_core),
   .audio_L(core_audio_l),
   .audio_R(core_audio_r),
   .led_turbo(led_turbo),
   .led_pause(led_pause),
   .leds(leds),
   .pause(pause),
   .uart_rxd(midi_rx),
   .uart_txd(midi_tx),
   .smxwifi_active(smxwifi_active),
   .smxwifi_stream(smxwifi_stream),
   .tape_adc(tape_in),
   .ext_SD_card_bus(ext_SD_card_bus),
   .memory_bus_sdram_ch1(memory_bus_sdram_ch1),
   .memory_bus_sdram_ch2(memory_bus_sdram_ch2),
   .memory_bus_sdram_ch3(memory_bus_sdram_ch3),
   .wave_bus_sdram_ch4(wave_bus_sdram_ch4),
   .cpu_phase(),
   .cpu_phase_next(cpu_phase_next),
   .cpu_acc_start(cpu_acc_start),
   .cpu_mem_free(cpu_mem_free),
   .ddr3_addr(ddr3_addr),
   .ddr3_rd(ddr3_rd),
   .ddr3_we(ddr3_we),
   .ddr3_din(ddr3_din),
   .ddr3_dout(ddr3_dout),
   .ddr3_ready(ddr3_ready)
);

/////////////////   MIDI, MT32-pi   /////////////////
// MIDI of the machine (YM2148, MSX-MIDI) to the HPS UART and the user port; audio and LCD
// of the MT32-pi into the sound and the picture
midi_port midi_port
(
   .clk(clock_bus.clk),
   .reset(reset),
   .CLK_AUDIO(CLK_AUDIO),
   .port_mode(status[44:43]),
   .mt32_disable(status[45]),
   .mt32_info(status[47:46]),
   .mt32_mode_req(status[48]),
   .mt32_rom_req(status[50:49]),
   .mt32_sf_req(status[53:51]),
   .mt32_reset_req(status[54]),
   .mt32_available(mt32_available),
   .mt32_newmode(mt32_newmode),
   .info_req(mt32_info_req),
   .info(mt32_info),
   .uart_mode(uart_mode),
   .uart_speed(uart_speed),
   .UART_RXD(UART_RXD),
   .UART_TXD(UART_TXD),
   .USER_IN(USER_IN),
   .USER_OUT(USER_OUT),
   .midi_tx(midi_tx),
   .midi_rx(midi_rx),
   .midi_rx_speed(midi_rx_speed),
   .pause(pause),
   .core_audio_l(core_audio_l),
   .core_audio_r(core_audio_r),
   .audio_l(AUDIO_L),
   .audio_r(AUDIO_R),
   .video_in(video_core),
   .video_out(video_mt32)
);

/////////////////   SD CARD   /////////////////
// Ext SD card of the MSX cartridges: real SD card on the SD-SPI pins,
// or the virtual SD image (block_device_SD) once one is mounted.
wire sdclk;
wire sdmosi;
wire vsdmiso;
wire sdmiso = vsd_sel ? vsdmiso : SD_MISO;

logic vsd_sel = 0;
// img_mounted is a level for the rest of the HPS transaction, img_size comes in an earlier
// one and stays stable: no edge detection needed (doc/top-level.md)
always_ff @(posedge clock_bus.clk) if(block_device_SD.img_mounted) vsd_sel <= |img_size;

wire   sd_ss_n;                       // /CS of the current SPI transfer (MegaFlashROM 5000h-57FFh)
assign SD_CS   = vsd_sel | sd_ss_n;
assign SD_SCK  = sdclk  & ~vsd_sel;
assign SD_MOSI = sdmosi & ~vsd_sel;

logic sd_act;
logic [31:0] timeout = 0;
always_ff @(posedge clock_bus.clk) begin
    logic old_mosi, old_miso;

    old_mosi <= sdmosi;
    old_miso <= sdmiso;

    sd_act <= 0;
    if(timeout < 1000000) begin
        timeout <= timeout + 1;
        sd_act <= 1;
    end

    if((old_mosi ^ sdmosi) || (old_miso ^ sdmiso)) timeout <= 0;
end

// status LEDs in the picture; FDD also lights on SD card / VHD activity (openMSX: IDE)
MSX::leds_t leds_all;
always_comb begin
   leds_all     = leds;
   leds_all.fdd = leds.fdd | sd_act;
end

led_overlay led_overlay
(
   .clk(clock_bus.clk),
   .reset(reset),
   .mode(status[34:33]),
   .leds(leds_all),
   .video_in(video_mt32),
   .video_out(video_bus)
);

// turbo R: R800 on the user LED; machine pause / turbo R pause LED on the disk LED (VHD / SD activity otherwise)
wire   led_turbo, led_pause;
assign LED_USER = (vsd_sel & sd_act) | led_turbo;
assign LED_DISK = {1'b1, (~vsd_sel & sd_act) | led_pause};

spi_divmmc spi
(
   .clk_sys(clock_bus.clk),
   .ext_SD_card_bus(ext_SD_card_bus),
   .ready(),

   .spi_ce(1'b1),
   .spi_clk(sdclk),
   .spi_di(sdmiso),
   .spi_do(sdmosi),
   .spi_ss_n(sd_ss_n)
);

sd_card sd_card
(
    .reset(reset),
    .clk_sys(clock_bus.clk),
    .img_mounted(block_device_SD.img_mounted),
    .img_size(img_size),
    .sd_lba(block_device_SD.lba),
    .sd_rd(block_device_SD.rd),
    .sd_wr(block_device_SD.wr),
    .sd_ack(block_device_SD.ack),
    .sd_buff_addr(block_device_SD.buff_addr[8:0]),
    .sd_buff_dout(block_device_SD.buff_dout),
    .sd_buff_din(block_device_SD.buff_din),
    .sd_buff_wr(block_device_SD.buff_wr),

    .clk_spi(clk_sdram),
    .sdhc(1),
    .sck(sdclk),
    .ss(~vsd_sel | sd_ss_n),
    .mosi(sdmosi),
    .miso(vsdmiso)
);

/////////////////   VIDEO   /////////////////
wire       vga_de;
wire       scandoubler;
wire [1:0] ar    = status[2:1];
wire [2:0] scale = status[5:3];
wire [2:0] sl    = scale != 0 ? scale - 1'd1 : 3'd0;

assign VGA_SL = sl[1:0];
assign CLK_VIDEO   = clk_sdram;
// interlaced: the scaler weaves both fields, a doubled field would not fit (as Minimig)
assign scandoubler = (forced_scandoubler || scale != 0) && ~video_bus.interlace;
assign VGA_F1      = video_bus.f1;

// Vertical crop as MSX-old_MiSTer: 216 lines on a 1080 line output, else 240, 480 with the scandoubler
logic [11:0] vcrop;
always_ff @(posedge CLK_VIDEO) begin
	vcrop <= (HDMI_HEIGHT == 12'd1080) ? 12'd216 : 12'd240;
	if (scandoubler) vcrop <= 12'd480;
end

video_freak video_freak
(
   .CLK_VIDEO(CLK_VIDEO),
   .CE_PIXEL(CE_PIXEL),
   .VGA_VS(video_bus.VS),
   .HDMI_WIDTH(HDMI_WIDTH),
   .HDMI_HEIGHT(HDMI_HEIGHT),
   .VGA_DE(VGA_DE),
   .VIDEO_ARX(VIDEO_ARX),
   .VIDEO_ARY(VIDEO_ARY),
   .VGA_DE_IN(vga_de),
   .ARX((ar == 0) ? 12'd4 : {10'b0, (ar - 1'd1)}),
   .ARY((ar == 0) ? 12'd3 : 12'd0),
   .CROP_SIZE(status[25] ? vcrop : 12'd0),
   .CROP_OFF(0),
   .SCALE(status[8:6])
);

video_mixer #(.GAMMA(1), .LINE_LENGTH(582)) video_mixer
(
   .CLK_VIDEO(CLK_VIDEO),
   .hq2x(scale==1),
   .scandoubler(scandoubler),
   .gamma_bus(gamma_bus),

   .ce_pix(video_bus.ce_pix),
   .R(video_bus.R),
   .G(video_bus.G),
   .B(video_bus.B),
   .HSync(video_bus.HS),
   .VSync(video_bus.VS),
   .HBlank(video_bus.hblank),
   .VBlank(video_bus.vblank),

   .HDMI_FREEZE(0),
   .freeze_sync(),

   .CE_PIXEL(CE_PIXEL),
   .VGA_R(VGA_R),
   .VGA_G(VGA_G),
   .VGA_B(VGA_B),
   .VGA_VS(VGA_VS),
   .VGA_HS(VGA_HS),
   .VGA_DE(vga_de)
);

/////////////////   TAPE INPUT (ADC)   /////////////////
wire tape_adc, tape_adc_act;
assign tape_in = tape_adc_act & tape_adc;

ltc2308_tape #(.ADC_RATE(120000), .CLK_RATE(MSX::CLK_CORE_HZ)) tape
(
   .clk(clock_bus.clk),
   .ADC_BUS(ADC_BUS),
   .dout(tape_adc),
   .active(tape_adc_act)
);

/////////////////   DDR3 (configuration packs, cassette images, configuration report)   /////////////////
assign DDRAM_CLK = clock_bus.clk;

wire        smx_ddr_req, smx_ddr_we, smx_ddr_done;
wire [28:0] smx_ddr_addr;
wire [31:0] smx_ddr_din, smx_ddr_dout;

smxwifi_mailbox smx_mailbox (
   .clk(DDRAM_CLK), .enabled(smxwifi_active), .stream(smxwifi_stream),
   .request(smx_ddr_req), .write(smx_ddr_we), .address(smx_ddr_addr),
   .write_data(smx_ddr_din), .read_data(smx_ddr_dout), .done(smx_ddr_done)
);

ddram #(.WORD_PORT(1)) buffer
(
   .reset(reset),
   .DDRAM_CLK(DDRAM_CLK),
   .DDRAM_BUSY(DDRAM_BUSY),
   .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
   .DDRAM_ADDR(DDRAM_ADDR),
   .DDRAM_DOUT(DDRAM_DOUT),
   .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
   .DDRAM_RD(DDRAM_RD),
   .DDRAM_DIN(DDRAM_DIN),
   .DDRAM_BE(DDRAM_BE),
   .DDRAM_WE(DDRAM_WE),
   .addr(ddr3_addr),
   .dout(ddr3_dout),
   .din(ddr3_din),
   .we(ddr3_we),
   .rd(ddr3_rd),
   .ready(ddr3_ready),
   .dout64(),
   .word_req(smx_ddr_req), .word_we(smx_ddr_we), .word_addr(smx_ddr_addr),
   .word_din(smx_ddr_din), .word_dout(smx_ddr_dout), .word_done(smx_ddr_done)
);

/////////////////   SDRAM   /////////////////
sdram sdram
(
   .init(sdram_init),
   .clk(clk_sdram),
   .core_phase(clock_bus.ce_10m7_p),   // clkdiv4[0]: register toggling every clk_core cycle
   .doRefresh(1'd0),

   .SDRAM_DQ(SDRAM_DQ),
   .SDRAM_A(SDRAM_A),
   .SDRAM_DQML(SDRAM_DQML),
   .SDRAM_DQMH(SDRAM_DQMH),
   .SDRAM_BA(SDRAM_BA),
   .SDRAM_nCS(SDRAM_nCS),
   .SDRAM_nWE(SDRAM_nWE),
   .SDRAM_nRAS(SDRAM_nRAS),
   .SDRAM_nCAS(SDRAM_nCAS),
   .SDRAM_CKE(SDRAM_CKE),
   .SDRAM_CLK(SDRAM_CLK),

   .memory_bus_ch1(memory_bus_sdram_ch1),

   .ch2_dout (memory_bus_sdram_ch2.q),
   .ch2_din  (memory_bus_sdram_ch2.data),
   .ch2_addr (memory_bus_sdram_ch2.addr),
   .ch2_req  (memory_bus_sdram_ch2.ram_cs),
   .ch2_rnw  (memory_bus_sdram_ch2.rnw),
   .ch2_ready(memory_bus_sdram_ch2.sdram_ready),
   .ch2_done (memory_bus_sdram_ch2.sdram_done),

   .ch3_dout (memory_bus_sdram_ch3.q),
   .ch3_din  (memory_bus_sdram_ch3.data),
   .ch3_addr (memory_bus_sdram_ch3.addr),
   .ch3_req  (memory_bus_sdram_ch3.ram_cs),
   .ch3_rnw  (memory_bus_sdram_ch3.rnw),
   .ch3_ready(memory_bus_sdram_ch3.sdram_ready),
   .ch3_done (memory_bus_sdram_ch3.sdram_done),

   .ch4_dout (wave_bus_sdram_ch4.rdata),
   .ch4_din  (wave_bus_sdram_ch4.wdata),
   .ch4_addr (wave_bus_sdram_ch4.addr),
   .ch4_req  (wave_bus_sdram_ch4.req),
   .ch4_rnw  (~wave_bus_sdram_ch4.we),
   .ch4_done (wave_bus_sdram_ch4.ack),
   .cpu_phase_next(cpu_phase_next),
   .ch1_new(cpu_acc_start),
   .ch1_free(cpu_mem_free)
);

endmodule
