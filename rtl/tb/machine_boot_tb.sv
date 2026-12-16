// Machine boot from a floppy: msx_system with a machine pack, blockDevMux and an HPS model
// serving a DSK image on drive 1 of FDC position 0 (VD 1, msx_config.fdd[0]). Logs the floppy
// controller traffic (TC8566AF: command and result bytes, the sectors the drive loads) and
// the text screen (VDP registers and VRAM).
// Checks: the pack loads, the drive loads the boot sector (LBA 0); with a TC8566AF the disk ROM
// runs (M1 fetches in the controller's block) and Read Data ends normally (ST0 IC = 00); with
// +expect=<text> that the text appears on the screen (e.g. printed by AUTOEXEC.BAS).
// +dsk=none: no disk in the drive (the boot must not hang on the empty drive).
// +dsk_out=<file>: the disk image with the HPS writes, saved at the end.
// +key=<hex>: a key held down from the start until +key_ms (default 8000), PS/2 code with bit 8
// = extended, e.g. 171 = Delete (Panasonic FS-A1F: skips the A1 Cockpit firmware).
// +key_from=<ms>: the key goes down only at that time (e.g. +key=29 Space to start a game);
// +key2_from=<ms>: pressed once more (200 ms); +key2_every=<ms> +key2_until=<ms> repeat it.
// +key3=<hex> +key3_from=<ms> +key3_ms=<ms>: a second key held in that time (e.g. 174 = cursor right).
// +reglog=<ms>: V99x8 register writes (R#, value, V_CNT, H_CNT) from that time, 400 lines.
// +m1trace=<n>: after +reset_ms the first n instruction fetches (address, opcode, slot state).
// +satlog=<ms>: VRAM writes to 1E00h..1E7Fh (sprite attributes of Graphic 3) with the VDP line, 300.
// Cartridge: +fw=<CART_FW_EN.msx> +db=<mappers.db> +rom=<game.rom> loads a ROM into slot A as the
// OSD does (FW pack, mapper database, ROM; the mapper comes from the CRC32 in the database).
// +slotb=<n>: OSD slot B item (CONF_STR_SLOT_B, 8 = MoonSound; needs +fw). +ch4_delay=<clk>: slower
// OPL4 sample memory. +audio=<file>: the sound output as raw 16 bit stereo, 44100 Hz.
// +audio_min=<n>: the left output must swing by at least n.
// +slota=<n>: OSD slot A item (CONF_STR_SLOT_A, 1 = FDC; needs +fw). +error=<n>: the pack load
// must stop with this error_t (e.g. 11 = ERR_FDC_PRESENT), then PASS.
// +midilog=<file>: bytes on the MIDI OUT line (uart_txd, 31250 Bd 8N1), one hex byte per line.
// +frames=<prefix> +frame_ms=<ms> +frame_n=<n>: n frames of the video output (DE area) from
// frame_ms on as <prefix>_NNN.ppm; +frame_every=<ms> repeats the n frames every so many ms. +border=1: OSD Border on (status[41]).
// Turbo R: +firmware=1 turns the firmware switch on (OSD status[26]); +pause_ms=<ms> presses the
// Pause key (hps_io event 377h) at that time and checks that the BIOS lights the pause LED (A7h
// bit 0) and turns it off after a second press 500 ms later. The FS-A1ST BIOS pauses BASIC in
// software (A7h = 81h); when it enables the hardware pause (bit 1) the CPU must stop as well.
// +pcmlog=<file>: every write to the PCM ports A4h / A5h (time, port, data, last M1, then since
// the write before: M1 cycles, VDP accesses, clk held for the R800 VDP gap).
// +r800speed=<n>: OSD R800 speed (status[56:55]): 0 Real, 1 T-states, 2 10.7MHz.
// Other machines: +pause_ms=<ms> the Pause key pauses the machine (CPU stopped, sound muted,
// pause LED), the second press 500 ms later resumes it.
// +ch1_lat=2: SDRAM read data of the CPU valid on the 2nd clk_core edge (worst case of the
// controller) instead of the 1st.
// +osd_ms=<ms>: the OSD opens at that time with "Pause when OSD open" off (the machine runs),
// 200 ms later the option goes on (paused), 400 ms later the OSD closes (runs again).
// Paused (CPU held, also the turbo R hardware pause) = msx_system `pause` (HDMI freeze) on.
// +mouse_ms=<ms>: at that time the mouse must be off (OSD Mouse None by default); then OSD Mouse
// = Port 1 (status[96:95] = 2) and the PS/2 mouse moves; 100 ms later PSG port 1 must hold the mouse.
// Always: HS and VS on the video output must not stop (CRT sync), also while the pack loads.
// +reset_ms=<ms>: Reset from the OSD (status[21], 1 ms) at that time; +expect counts only once the
// screen has been without it after the reset.
// +nvtest=<machine ID>: SRAM save with a HPS that supports it (pack with ID records and an RTC):
// the RTC memory comes from the image, the OSD button saves it, the next upload loads it again.
// +nvs1985: the machine has an S1985, its backup RAM is the sector after the RTC.
// +nvkeep (with +nvtest): only that HPS, the machine runs on; +osd_ms then also starts an autosave
// (the machine image gets written, the CPU must go on after it).
// +nvflash (with +nvtest, +fw, +db, +rom): the ROM in slot A is a flash cartridge whose INIT
// programs 5Ah at chip address 10005h; SRAM Save writes its image (flash header, block 1), the
// next upload brings the byte back into the fresh flash.
// Run: wsl.exe -- bash rtl/tb/run_machine_boot.sh <machine.msx> <image.dsk> [expected text]
module machine_boot_tb;
wire            uart_txd;
localparam int unsigned FW_BASE = MSX::DDR3_FW_PACK, DB_BASE = MSX::DDR3_DB;   // DDR3 areas

// clk_sdram = 4x clk_core, phase aligned (as the PLL)
logic clk_sdram = 0, clk_core = 0;
always #1 clk_sdram = ~clk_sdram;
always #4 clk_core  = ~clk_core;

clock_bus_if clock_bus(clk_core, clk_sdram);
clock #(.sysCLK(MSX::CLK_CORE_HZ)) clock_i (.clock_bus(clock_bus));

// ------------------------------------------------------------------ files
byte unsigned pack[$], fwpk[$], db[$], rom[$];
byte unsigned dsk[];
int unsigned  dsk_bytes = 0;

// ------------------------------------------------------------------ msx_system
logic         rst_core_async = 1;
wire          reset;
logic [127:0] status = '0;
logic         ioctl_download = 0;
logic  [15:0] ioctl_index = '0;
logic  [26:0] ioctl_addr = '0;
logic   [5:0] joy[2] = '{6'd0, 6'd0};
wire   [15:0] status_menumask;
wire          info_req;
wire    [7:0] info;
MSX::msx_config_t msx_config;
MSX::video_t  video_bus;
wire   [15:0] audio_L, audio_R;
wire          led_pause, pause;
logic         osd_status = 0;
wire   [27:0] ddr3_addr;
wire          ddr3_rd, ddr3_we, ddr3_ready;
wire    [7:0] ddr3_dout, ddr3_din;

block_device_if block_device_FDD[2*MSX::N_FDC]();
block_device_if block_device_SD();
logic    [24:0] ps2_mouse = '0;                          // +mouse_ms: {toggle, dy, dx, flags}
block_device_if block_device_NV[3]();                   // SRAM save images
logic   [15:0] ext_din = '0;                            // EXT_BUS of hps_io (SRAM save commands)
logic          ext_strobe = 0, ext_enable = 0;
wire    [15:0] ext_dout;
wire           ext_dout_en;
logic    [10:0] ps2_key = '0;                           // +key: {toggle, down, extended, code}
ext_sd_card_if  ext_SD_card_bus();
memory_bus_if   sd_ch1(), sd_ch2(), sd_ch3();
wave_bus_if     sd_ch4();
wire            cpu_phase;

// +rtc=<hex>: time from the HPS as Main sends it (MSM6242B BCD: 40 wday year mon mday hour min sec)
logic [64:0] rtc_hps = '0;
initial begin
    logic [63:0] v;
    if ($value$plusargs("rtc=%h", v)) rtc_hps = {1'b1, v};
end

msx_system sys (
    .clock_bus(clock_bus), .rst_core_async(rst_core_async), .reset(reset),
    .status(status), .status_menumask(status_menumask), .info_req(info_req), .info(info),
    .ps2_key(ps2_key), .ps2_mouse(ps2_mouse), .joy(joy), .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
    .ioctl_addr(ioctl_addr), .rtc(rtc_hps), .sdram_sz(16'h8002), .uart_speed(32'd115200),
    .img_readonly(1'b0), .img_size(64'd0), .sd_img_mounted(1'b0),
    .block_device_FDD(block_device_FDD), .msx_config(msx_config),
    .block_device_NV(block_device_NV), .hps_ext_din(ext_din), .hps_ext_strobe(ext_strobe), .hps_ext_enable(ext_enable),
    .hps_ext_dout(ext_dout), .hps_ext_dout_en(ext_dout_en),
    .video_bus(video_bus), .audio_L(audio_L), .audio_R(audio_R), .uart_rxd(1'b1), .uart_txd(uart_txd), .tape_adc(1'b0),
    .led_pause(led_pause), .pause(pause), .osd_status(osd_status),
    .ext_SD_card_bus(ext_SD_card_bus),
    .memory_bus_sdram_ch1(sd_ch1), .memory_bus_sdram_ch2(sd_ch2), .memory_bus_sdram_ch3(sd_ch3),
    .wave_bus_sdram_ch4(sd_ch4), .cpu_phase(cpu_phase),
    .ddr3_addr(ddr3_addr), .ddr3_rd(ddr3_rd), .ddr3_we(ddr3_we), .ddr3_din(ddr3_din), .ddr3_dout(ddr3_dout),
    .ddr3_ready(ddr3_ready)
);
assign ext_SD_card_bus.data_from_SD = 8'hFF;  assign ext_SD_card_bus.busy = 1'b0;

// ------------------------------------------------------------------ DDR3 (pack) via ddram
logic  [7:0] DDRAM_BURSTCNT, DDRAM_BE;
logic [28:0] DDRAM_ADDR;
logic [63:0] DDRAM_DOUT, DDRAM_DIN;
logic        DDRAM_DOUT_READY = 0, DDRAM_RD, DDRAM_WE;

ddram ddr (
    .reset(reset), .DDRAM_CLK(clk_core), .DDRAM_BUSY(1'b0), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
    .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
    .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE),
    .addr(ddr3_addr), .dout(ddr3_dout), .din(ddr3_din), .we(ddr3_we), .rd(ddr3_rd), .ready(ddr3_ready),
    .dout64()
);

// configuration report written by the core (cfg_report)
byte unsigned report[20];
always_ff @(posedge clk_core)
    if (DDRAM_WE) for (int b = 0; b < 8; b++)
        if (DDRAM_BE[b] && {DDRAM_ADDR[24:0], 3'(b)} - MSX::DDR3_INFO < 20)
            report[{DDRAM_ADDR[24:0], 3'(b)} - MSX::DDR3_INFO] <= DDRAM_DIN[8*b +: 8];

logic [28:0] ddr_rd_addr;
int          ddr_wait = -1;
always_ff @(posedge clk_core) begin
    DDRAM_DOUT_READY <= 1'b0;
    if (DDRAM_RD) begin ddr_rd_addr <= DDRAM_ADDR; ddr_wait <= 5; end
    else if (ddr_wait > 0) ddr_wait <= ddr_wait - 1;
    else if (ddr_wait == 0) begin
        for (int b = 0; b < 8; b++) begin
            int unsigned a = {ddr_rd_addr[24:0], 3'(b)};
            DDRAM_DOUT[8*b +: 8] <= (a < pack.size()) ? pack[a] :
                (a >= FW_BASE  && a - FW_BASE  < fwpk.size())  ? fwpk[a - FW_BASE] :
                (a >= MSX::DDR3_ROM_A && a - MSX::DDR3_ROM_A < rom.size()) ? rom[a - MSX::DDR3_ROM_A] :
                (a >= DB_BASE && a - DB_BASE < db.size())  ? db[a - DB_BASE] : 8'hFF;
        end
        DDRAM_DOUT_READY <= 1'b1;
        ddr_wait <= -1;
    end
end

// ------------------------------------------------------------------ SDRAM channels
logic [7:0] sdram [0:(1<<25)-1];
// ch1 read data is valid on the 1st clk_core edge after the request; +ch1_lat=2: on the 2nd,
// the longest the SDRAM controller takes (rtl/peripheral/tb/sdram_tb.sv)
logic ch1_q = 0; logic [7:0] ch1_data = 0, ch1_data2 = 0;
bit   ch1_lat2 = 0;
always @(posedge clk_core) begin
    ch1_q <= sd_ch1.ram_cs;
    if (sd_ch1.ram_cs && !ch1_q && !sd_ch1.rnw) sdram[sd_ch1.addr[24:0]] = sd_ch1.data;
    ch1_data  <= sdram[sd_ch1.addr[24:0]];
    ch1_data2 <= ch1_data;
end
assign sd_ch1.q = ch1_lat2 ? ch1_data2 : ch1_data;
assign sd_ch1.sdram_ready = 1'b1; assign sd_ch1.sdram_done = 1'b0;
initial begin
    int n;
    if ($value$plusargs("ch1_lat=%d", n)) ch1_lat2 = n == 2;
end

typedef struct { logic q; int busy; logic done; logic ready; logic [7:0] data; } chan_t;
chan_t c2 = '{0, 0, 0, 1, 0}, c3 = '{0, 0, 0, 1, 0};
always @(posedge clk_core) begin
    c2.q <= sd_ch2.ram_cs;
    if (!sd_ch2.ram_cs) c2.done <= 0;
    if (sd_ch2.ram_cs && !c2.q) begin c2.busy <= 3; c2.ready <= 0; end
    else if (c2.busy == 1) begin
        if (!sd_ch2.rnw) begin sdram[sd_ch2.addr[24:0]] = sd_ch2.data; c2.done <= 1; end
        c2.data <= sdram[sd_ch2.addr[24:0]]; c2.ready <= 1; c2.busy <= 0;
    end else if (c2.busy > 1) c2.busy <= c2.busy - 1;
    c3.q <= sd_ch3.ram_cs;
    if (sd_ch3.ram_cs && !c3.q) begin c3.busy <= 3; c3.ready <= 0; end
    else if (c3.busy == 1) begin
        if (!sd_ch3.rnw) sdram[sd_ch3.addr[24:0]] = sd_ch3.data;
        c3.data <= sdram[sd_ch3.addr[24:0]]; c3.ready <= 1; c3.busy <= 0;
    end else if (c3.busy > 1) c3.busy <= c3.busy - 1;
end
assign sd_ch2.q = c2.data; assign sd_ch2.sdram_ready = c2.ready; assign sd_ch2.sdram_done = c2.done;
assign sd_ch3.q = c3.data; assign sd_ch3.sdram_ready = c3.ready; assign sd_ch3.sdram_done = 1'b0;

// OPL4 sample memory (ch4): word read / byte write, done held until the request falls
int         ch4_delay = 2, ch4_cnt = 0, ch4_reads = 0, ch4_writes = 0;
logic       ch4_done = 0;
logic [15:0] ch4_data = 0;
always @(posedge clk_core) begin
    if (!sd_ch4.req) begin ch4_done <= 0; ch4_cnt <= 0; end
    else if (!ch4_done) begin
        if (ch4_cnt == ch4_delay) begin
            if (sd_ch4.we) begin sdram[sd_ch4.addr[24:0]] = sd_ch4.wdata; ch4_writes++; end
            else ch4_reads++;
            ch4_data <= {sdram[sd_ch4.addr[24:0] | 25'd1], sdram[sd_ch4.addr[24:0] & ~25'd1]};
            ch4_done <= 1;
        end else ch4_cnt <= ch4_cnt + 1;
    end
end
assign sd_ch4.ack = ch4_done; assign sd_ch4.rdata = ch4_data;

// the SDRAM controller starts ch4 accesses between the points where the CPU can ask for
// memory: every ch1 request of the running machine must begin in a cpu_phase cycle
// Not held to it: the first access after a reset (the OPL4 is still clearing its memories).
// (A write to FFFFh that mapped RAM into page 3 used to reach that RAM a clk later: C1.)
int  ch1_reqs = 0, ch1_off_phase = 0, ch1_at_reset = 0, since_reset = 0;
always @(posedge clk_core) begin
    since_reset <= reset ? 0 : since_reset + 1;
    if (!sys.upload && !reset && sd_ch1.ram_cs && !ch1_q) begin
        ch1_reqs++;
        if (!cpu_phase && since_reset < 16) ch1_at_reset++;
        else if (!cpu_phase) begin
            ch1_off_phase++;
            if (ch1_off_phase < 10) $display("%0t FAIL ch1 %s outside cpu_phase, address %h, %0d clk after the reset, CPU address %h mreq %b iorq %b rd %b wr %b m1 %b",
                $time, sd_ch1.rnw ? "read" : "write", sd_ch1.addr, since_reset, sys.MSX.cpu_bus.addr, sys.MSX.cpu_bus.mreq, sys.MSX.cpu_bus.iorq, sys.MSX.cpu_bus.rd, sys.MSX.cpu_bus.wr, sys.MSX.cpu_bus.m1);
        end
    end
end

// sound output: range, and every 487th clk into a file (44.1 kHz); pause window: clk with sound
int audio_fd = 0, audio_min = 0, audio_lo = 0, audio_hi = 0, audio_div = 0;
bit pause_window = 0;
int pause_sound = 0;
always @(posedge clk_core) if (!reset) begin
    if (pause_window && (audio_L != 0 || audio_R != 0)) pause_sound++;
    if ($signed(audio_L) < audio_lo) audio_lo = $signed(audio_L);
    if ($signed(audio_L) > audio_hi) audio_hi = $signed(audio_L);
    audio_div <= audio_div == 486 ? 0 : audio_div + 1;
    if (audio_fd != 0 && audio_div == 0)
        $fwrite(audio_fd, "%c%c%c%c", audio_L[7:0], audio_L[15:8], audio_R[7:0], audio_R[15:8]);
end

// ------------------------------------------------------------------ floppy images: blockDevMux + HPS
localparam int VDNUM = 4 + 2*MSX::N_FDC;
localparam int VD    = 1;                               // drive 1 of FDC position 0 (msx_config.fdd[0])
wire [31:0] sd_lba[VDNUM];
wire  [5:0] sd_blk_cnt[VDNUM];
wire [VDNUM-1:0] sd_rd, sd_wr;
logic [VDNUM-1:0] sd_ack = '0;
logic [13:0] sd_buff_addr = '0;
logic  [7:0] sd_buff_dout = '0;
wire   [7:0] sd_buff_din[VDNUM];
logic        sd_buff_wr = 0;
logic [VDNUM-1:0] img_mounted = '0;
logic [63:0] img_size = '0;
logic        img_ro = 1'b0;

blockDevMux #(.VDNUM(VDNUM), .NVNUM(3)) bdmux (
    .clk(clk_core), .reset(reset), .msx_config(msx_config),
    .sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
    .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_din(sd_buff_din),
    .sd_buff_wr(sd_buff_wr), .img_mounted(img_mounted), .img_size(img_size),
    .img_readonly(img_ro), .block_device_FDD(block_device_FDD), .block_device_SD(block_device_SD),
    .block_device_NV(block_device_NV)
);
assign block_device_SD.rd = 1'b0;  assign block_device_SD.wr = 1'b0;  assign block_device_SD.lba = '0;
assign block_device_SD.blk_cnt = '0;  assign block_device_SD.buff_din = '0;

int lba_reads = 0, lba0_reads = 0, lba_writes = 0;
initial forever begin                                   // HPS: one request at a time
    @(posedge clk_core);
    if (sd_rd[VD]) begin
        int lba, cnt;
        lba = int'(sd_lba[VD]);
        cnt = (int'(sd_blk_cnt[VD]) + 1) * 512;
        if (lba_reads < 40) $display("%0t HPS read VD%0d LBA %0d, %0d sectors", $time, VD, lba, cnt / 512);
        lba_reads++;
        if (lba == 0) lba0_reads++;
        repeat (2000) @(posedge clk_core);
        sd_ack[VD] <= 1'b1;
        for (int i = 0; i < cnt; i++) begin
            int a = lba * 512 + i;
            @(posedge clk_core);
            sd_buff_addr <= 14'(i);
            sd_buff_dout <= a < dsk_bytes ? dsk[a] : 8'hFF;
            sd_buff_wr   <= 1'b1;
            @(posedge clk_core);
            sd_buff_wr   <= 1'b0;
        end
        @(posedge clk_core); sd_ack[VD] <= 1'b0;
    end else if (sd_wr[VD]) begin
        int lba, cnt;
        lba = int'(sd_lba[VD]);
        cnt = (int'(sd_blk_cnt[VD]) + 1) * 512;
        if (lba_writes < 40) $display("%0t HPS write VD%0d LBA %0d, %0d sectors", $time, VD, lba, cnt / 512);
        lba_writes++;
        repeat (2000) @(posedge clk_core);
        sd_ack[VD] <= 1'b1;
        for (int i = 0; i < cnt; i++) begin
            int a = lba * 512 + i;
            @(posedge clk_core);
            sd_buff_addr <= 14'(i);
            repeat (2) @(posedge clk_core);             // buffer RAM read latency
            if (a < dsk_bytes) dsk[a] = sd_buff_din[VD];
        end
        @(posedge clk_core); sd_ack[VD] <= 1'b0;
    end
end

// ------------------------------------------------------------------ SRAM save: HPS with support/msx
// +nvtest=<machine ID>: Main says hello before the pack, reads the description (EXT_BUS 0x70),
// mounts one image per owner from nv_files (saves/MSX1/<kind>/<name>), acks (0x71) and serves the
// sectors (a missing file is created by the write of sector 0, a file grows).
localparam int NVB = 1 + 2*MSX::N_FDC;                  // VD of owner 0
bit           nv_main = 0;
bit           nv_s1985 = 0, nv_flash = 0;
initial begin nv_s1985 = $test$plusargs("nvs1985"); nv_flash = $test$plusargs("nvflash"); end
byte unsigned nv_files[string][$];
string        nv_mnt[3] = '{"", "", ""};
int           nv_reads[3] = '{0, 0, 0}, nv_writes[3] = '{0, 0, 0}, nv_acks = 0;
int           nv_kind[3], nv_vd[3], nv_sect[3];
string        nv_idstr[3];
logic   [7:0] nv_gen_seen = 0;
bit           nv_have = 0, hps_busy = 0;
int           nv_msgs = 0;                              // "SRAM saved" (info 25) as hps_io sees it
logic         info_q = 0;
always @(posedge clk_core) begin info_q <= info_req; if (info_req && !info_q && info == 8'd25) nv_msgs++; end

task automatic ext_cmd(input logic [15:0] cmd, input int n, input logic [15:0] wdata, output logic [15:0] rd[$]);
    rd = {};
    @(posedge clk_core); ext_enable <= 1'b1;
    for (int k = 0; k <= n; k++) begin
        repeat (3) @(posedge clk_core);
        ext_din <= k == 0 ? cmd : wdata; ext_strobe <= 1'b1;
        @(posedge clk_core); ext_strobe <= 1'b0;
        // as hps_io: the HPS gets what the core set at the strobe of this same word
        repeat (2) @(posedge clk_core);
        rd.push_back(ext_dout_en ? ext_dout : 16'h0000);
    end
    repeat (3) @(posedge clk_core); ext_enable <= 1'b0;
    repeat (3) @(posedge clk_core);
endtask

task automatic nv_poll();
    logic [15:0] r[$];
    logic  [7:0] g;
    string       path[3];
    ext_cmd(16'h70, 62, 16'h0000, r);
    if (r[1] != 16'h4E56 || r[2][7:0] != 8'd3) return;
    g = r[2][15:8];
    if (nv_have && g == nv_gen_seen) return;
    for (int o = 0; o < 3; o++) begin
        int b;
        string id;
        b = 3 + 20 * o;
        id = "";
        nv_kind[o] = int'(r[b][7:0]); nv_vd[o] = int'(r[b][15:8]); nv_sect[o] = int'(r[b + 1]);
        for (int k = 0; k < 16; k++) begin
            if (r[b + 4 + k][7:0] != 0) id = {id, string'(r[b + 4 + k][7:0])};
            if (r[b + 4 + k][15:8] != 0) id = {id, string'(r[b + 4 + k][15:8])};
        end
        nv_idstr[o] = id;
        case (nv_kind[o])
            1: path[o] = {"machine/", id};
            2: path[o] = $sformatf("rom/%08X", {r[b + 3], r[b + 2]});
            3: path[o] = {"cart/", id, o == 2 ? "_B" : "_A"};
            default: path[o] = "";
        endcase
        for (int p = 0; p < o; p++) if (path[o] != "" && path[o] == path[p]) path[o] = "";
    end
    for (int o = 0; o < 3; o++) begin
        nv_mnt[o] = path[o];
        @(posedge clk_core);
        img_size = path[o] != "" && nv_files.exists(path[o]) ? 64'(nv_files[path[o]].size()) : 64'd0;
        img_ro   = path[o] == "";
        img_mounted[nv_vd[o]] = 1'b1;
        repeat (4) @(posedge clk_core);
        img_mounted = '0; img_ro = 1'b0;
    end
    ext_cmd(16'h71, 1, {8'h00, g}, r);
    nv_gen_seen = g; nv_have = 1; nv_acks++;
    $display("%0t HPS: SRAM gen %0d mounted: '%s' '%s' '%s'", $time, g, path[0], path[1], path[2]);
endtask

int nv_stop = 0, nv_stop_max = 0;                       // clk the save holds the CPU
always @(posedge clk_core) begin
    nv_stop <= sys.nv_wait ? nv_stop + 1 : 0;
    if (nv_stop > nv_stop_max) nv_stop_max = nv_stop;
end

initial forever begin                                   // Main: msx_poll
    repeat (20000) @(posedge clk_core);
    if (nv_main && !hps_busy) begin hps_busy = 1; nv_poll(); hps_busy = 0; end
end

initial forever begin                                   // sectors of the SRAM images
    @(posedge clk_core);
    for (int o = 0; o < 3; o++) if (!hps_busy && (sd_rd[NVB + o] || sd_wr[NVB + o])) begin
        automatic bit    w = sd_wr[NVB + o];
        automatic int    lba = int'(sd_lba[NVB + o]);
        automatic string p = nv_mnt[o];
        hps_busy = 1;
        repeat (200) @(posedge clk_core);
        sd_ack[NVB + o] <= 1'b1;
        if (w && p != "" && !nv_files.exists(p) && lba == 0) nv_files[p] = {};
        for (int i = 0; i < 512; i++) begin
            automatic int a = lba * 512 + i;
            sd_buff_addr <= 14'(i);
            if (!w) begin
                sd_buff_dout <= (p != "" && nv_files.exists(p) && a < nv_files[p].size()) ? nv_files[p][a] : 8'h00;
                sd_buff_wr   <= 1'b1;
            end
            @(posedge clk_core); sd_buff_wr <= 1'b0;
            repeat (2) @(posedge clk_core);
            if (w && p != "" && nv_files.exists(p) && a <= nv_files[p].size()) begin
                if (a == nv_files[p].size()) nv_files[p].push_back(sd_buff_din[NVB + o]);
                else nv_files[p][a] = sd_buff_din[NVB + o];
            end
        end
        if (w) nv_writes[o]++; else nv_reads[o]++;
        sd_ack[NVB + o] <= 1'b0;
        repeat (4) @(posedge clk_core);
        hps_busy = 0;
    end
end

function automatic logic [7:0] nv_pat(int i); return 8'((i * 7 + 3) & 15); endfunction

// RTC memory of the machine through the SRAM save: loaded at the upload, saved by the OSD button,
// loaded again at the next upload
task automatic nv_scenario(input string id, input bit s19, inout int errors);
    string f;
    int bad, sects;
    f = {"machine/", id};
    bad = 0;
    sects = s19 ? 3 : 2;
    if (nv_kind[0] != 1 || nv_vd[0] != NVB || nv_sect[0] != sects || nv_idstr[0] != id || nv_kind[1] != 0 || nv_kind[2] != 0) begin
        errors++; $display("FAIL SRAM description: kinds %0d %0d %0d, VD %0d, %0d sectors, ID '%s'", nv_kind[0], nv_kind[1], nv_kind[2], nv_vd[0], nv_sect[0], nv_idstr[0]);
    end else $display("%0t SRAM description: machine '%s', VD %0d, %0d sectors", $time, nv_idstr[0], nv_vd[0], nv_sect[0]);
    for (int i = 0; i < 64; i++) if (sys.MSX.devices.dev_rtc.rtc_i.u_mem.blkram[i] !== nv_pat(i)) bad++;
    if (bad != 0 || nv_reads[0] != sects) begin errors++; $display("FAIL RTC memory loaded: %0d of 64 bytes differ, %0d sectors read", bad, nv_reads[0]); end
    else $display("%0t RTC memory loaded from %s", $time, f);
    if (s19) begin
        bad = 0;
        for (int i = 0; i < 16; i++) if (sys.MSX.devices.dev_s1985.sram[i] !== nv_pat(i + 5)) bad++;
        if (bad != 0) begin errors++; $display("FAIL S1985 backup RAM loaded: %0d of 16 bytes differ", bad); end
        else $display("%0t S1985 backup RAM loaded", $time);
        sys.MSX.devices.dev_s1985.sram[9] = 8'hC3;
    end
    if (status_menumask[10]) begin errors++; $display("FAIL SRAM Save hidden in the OSD"); end

    sys.MSX.devices.dev_rtc.rtc_i.u_mem.blkram[40] = 8'h0A;
    status[38] = 1; repeat (2000) @(posedge clk_core); status[38] = 0;
    repeat (20) begin wait (!sys.nv_pause); repeat (5000) @(posedge clk_core); end
    if (nv_writes[0] != sects || nv_files[f].size() != sects * 512 || nv_files[f][512 + 40] != 8'h0A || nv_files[f][0] != 8'h4D
        || (s19 && nv_files[f][1024 + 9] != 8'hC3)) begin
        errors++; $display("FAIL SRAM Save: %0d sectors written, file %0d B, byte 40 = %02h", nv_writes[0], nv_files[f].size(), nv_files[f][512 + 40]);
    end else $display("%0t SRAM Save: %s written", $time, f);
    if (nv_msgs != 1) begin errors++; $display("FAIL SRAM Save: %0d 'SRAM saved' messages", nv_msgs); end

    sys.MSX.devices.dev_rtc.rtc_i.u_mem.blkram[40] = 8'h00;
    if (s19) sys.MSX.devices.dev_s1985.sram[9] = 8'h00;
    ioctl_index = 16'd1; ioctl_download = 1;
    @(posedge clk_core); ioctl_addr = 27'(pack.size());
    @(posedge clk_core); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;
    wait (sys.upload); wait (!sys.upload); wait (!reset);
    if (sys.MSX.devices.dev_rtc.rtc_i.u_mem.blkram[40] !== 8'h0A || nv_gen_seen != 8'd2) begin
        errors++; $display("FAIL second upload: byte 40 = %02h, gen %0d", sys.MSX.devices.dev_rtc.rtc_i.u_mem.blkram[40], nv_gen_seen);
    end else $display("%0t second upload: RTC memory loaded again (gen %0d)", $time, nv_gen_seen);
    if (s19 && sys.MSX.devices.dev_s1985.sram[9] !== 8'hC3) begin
        errors++; $display("FAIL second upload: S1985 byte 9 = %02h", sys.MSX.devices.dev_s1985.sram[9]);
    end
endtask

task automatic nv_flash_scenario(inout int errors);
    string f;
    int unsigned a;
    int t, w0;
    logic [7:0] g0;
    f = nv_mnt[1];
    if (nv_kind[1] != 2 || nv_sect[1] != 16385 || !sys.flash_area[0].en || sys.flash_area[0].lo != 0) begin
        errors++; $display("FAIL flash description: kind %0d, %0d sectors, flash_area en %b lo %06h", nv_kind[1], nv_sect[1], sys.flash_area[0].en, sys.flash_area[0].lo);
        return;
    end
    $display("%0t flash cartridge: %s, memory %07h", $time, f, sys.flash_area[0].addr);
    a = 32'(sys.flash_area[0].addr) + 32'h10005 - (32'd1 << MSX::BRAM_WIDTH);
    t = 0;
    while (sdram[25'(a)] != 8'h5A && t < 6000) begin repeat (MSX::CLK_CORE_HZ / 1000) @(posedge clk_core); t++; end
    if (sdram[25'(a)] != 8'h5A) begin errors++; $display("FAIL flash: chip 10005h = %02h after %0d ms", sdram[25'(a)], t); return; end
    $display("%0t flash: the ROM programmed chip 10005h after %0d ms", $time, t);

    w0 = nv_writes[1];
    status[38] = 1; repeat (2000) @(posedge clk_core); status[38] = 0;
    t = 0;
    while (nv_writes[1] - w0 < 129 && t < 20000) begin repeat (1000) @(posedge clk_core); t++; end
    repeat (20000) @(posedge clk_core);
    if (nv_writes[1] - w0 != 129 || !nv_files.exists(f) || nv_files[f].size() != 129 * 512 || nv_files[f][3] != "F"
        || nv_files[f][16] != 8'h02 || nv_files[f][17] != 8'h00 || nv_files[f][512 + 5] != 8'h5A || nv_files[f][512 + 6] != 8'hFF) begin
        errors++; $display("FAIL flash SRAM Save: %0d sectors written, file %0d B", nv_writes[1] - w0, nv_files.exists(f) ? nv_files[f].size() : -1);
    end else $display("%0t flash SRAM Save: %s, header and block 1 written", $time, f);

    g0 = nv_gen_seen;
    ioctl_index = 16'd1; ioctl_download = 1;
    @(posedge clk_core); ioctl_addr = 27'(pack.size());
    @(posedge clk_core); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;
    wait (sys.upload); wait (!sys.upload); wait (!reset);
    a = 32'(sys.flash_area[0].addr) + 32'h10005 - (32'd1 << MSX::BRAM_WIDTH);
    if (sdram[25'(a)] != 8'h5A || sdram[25'(a + 1)] != 8'hFF || nv_gen_seen != g0 + 8'd1) begin
        errors++; $display("FAIL flash second upload: chip 10005h = %02h, 10006h = %02h, gen %0d", sdram[25'(a)], sdram[25'(a + 1)], nv_gen_seen);
    end else $display("%0t flash second upload: chip 10005h loaded from the image (gen %0d)", $time, nv_gen_seen);
endtask

// ------------------------------------------------------------------ monitors
// +kanjilog: memory reads of the Kanji device (address of the device, merged bus address), 80
logic kanjilog = 1'b0;
int   kj_n = 0;
initial kanjilog = $test$plusargs("kanjilog");
always @(posedge clk_core)
    if (kanjilog && kj_n < 80 && sys.MSX.devices.kanji_ram_cs) begin
        kj_n++;
        $display("%0t kanji read: device addr %07h, bus addr %07h, slots addr %07h", $time,
                 sys.MSX.devices.kanji_ram_addr, sys.memory_bus_msx.addr, sys.MSX.memory_bus_slots.addr);
    end

logic req_q = 0;
always @(posedge clk_core) req_q <= sys.MSX.cpu_bus.req;
wire  access = sys.MSX.cpu_bus.req && !req_q && !reset;

// Turbo R: writes to the S1990 (E5h) with the last M1 fetch, CPU / DRAM mode changes, accesses
// to the main RAM through main_cs (Panasonic RAM banks, DRAM mode)
logic [15:0] last_m1 = '0;
bit          m1_hist_on = 0;     // instruction fetch histogram (after +reset_ms)
int          m1_hist [int];
int          s1990_wr = 0, main_rd = 0, main_wr = 0, a7_wr = 0, m1_all = 0, vdp_wr = 0;
logic        r800_q = 0, dram_q = 0, hold_q = 0;
logic  [1:0] sel_q = '0;
int          sel_log = 0, io_holds = 0;

// +pcmlog=<file>: every write to the turbo R PCM (A4h / A5h): time, port, data, last M1, and since
// the write before: M1 cycles, VDP port accesses, clk the CPU was held for the VDP gap (io_hold)
int          pcmlog_fd = 0;
int          pcm_m1 = 0, pcm_vdp = 0, pcm_hold = 0;
initial begin string f; if ($value$plusargs("pcmlog=%s", f)) pcmlog_fd = $fopen(f, "w"); end

// +pcmtrace=<n> +pcmtrace_ms=<ms>: from the first A5h write after that time, n M1 fetches and
// I/O cycles (data the CPU got, PCM device output, its tick count)
int          pcmtrace_n = 0, pcmtrace_ms = 0, pcmtrace_cnt = 0, now_ms = 0;
bit          pcmtrace_on = 0, ptr_io_q = 0;
logic  [7:0] ptr_port, ptr_d, ptr_dev;
logic  [1:0] ptr_ticks;
bit          ptr_wr;
initial begin void'($value$plusargs("pcmtrace=%d", pcmtrace_n)); void'($value$plusargs("pcmtrace_ms=%d", pcmtrace_ms)); end
always @(posedge clk_core) begin
    if (pcmtrace_n > 0 && !pcmtrace_on && now_ms >= pcmtrace_ms && access && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1
        && sys.MSX.cpu_bus.wr && sys.MSX.cpu_bus.addr[7:0] == 8'hA5) pcmtrace_on = 1;
    ptr_io_q <= sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && (sys.MSX.cpu_bus.rd || sys.MSX.cpu_bus.wr);
    if (sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && (sys.MSX.cpu_bus.rd || sys.MSX.cpu_bus.wr)) begin
        ptr_port <= sys.MSX.cpu_bus.addr[7:0]; ptr_wr <= sys.MSX.cpu_bus.wr;
        ptr_d <= sys.MSX.cpu_bus.wr ? sys.MSX.cpu_bus.data : sys.MSX.d_to_cpu;
        ptr_dev <= sys.MSX.devices.turbor_pcm_data; ptr_ticks <= sys.MSX.devices.dev_turbor_pcm.ticks;
    end
    if (pcmtrace_on && pcmtrace_cnt < pcmtrace_n) begin
        if (access && sys.MSX.cpu_bus.mreq && sys.MSX.cpu_bus.m1) begin
            $display("%0t TR M1 %04h r800 %0d", $time, sys.MSX.cpu_bus.addr, sys.MSX.turbor_r800); pcmtrace_cnt++;
        end
        if (ptr_io_q && !(sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && (sys.MSX.cpu_bus.rd || sys.MSX.cpu_bus.wr))) begin
            $display("%0t TR IO %s %02h = %02h  pcm dev %02h ticks %0d", $time, ptr_wr ? "wr" : "rd", ptr_port, ptr_d, ptr_dev, ptr_ticks);
            pcmtrace_cnt++;
        end
    end
end

// +sramlog=<n>: the first n writes to the SRAM of a mapper (CPU address, SRAM offset, data)
int   sramlog_n = 0, sram_wr = 0;
initial void'($value$plusargs("sramlog=%d", sramlog_n));
always @(posedge clk_core)
    if (sys.MSX.msx_slots.memory_bus_mappers.sram_cs && !sys.MSX.msx_slots.memory_bus_mappers.rnw && access) begin
        sram_wr++;
        if (sram_wr <= sramlog_n)
            $display("%0t sram write %04h -> %05h = %02h (last M1 %04h) bus %07h cs %b rnw %b ref_sram %0d base %07h", $time,
                     sys.MSX.cpu_bus.addr, sys.MSX.msx_slots.memory_bus_mappers.addr[16:0], sys.MSX.cpu_bus.data, last_m1,
                     sys.memory_bus_msx.addr, sys.memory_bus_msx.ram_cs, sys.memory_bus_msx.rnw,
                     sys.MSX.msx_slots.active_block.ref_sram, sys.MSX.msx_slots.base_sram);
    end

// +sramrd_ms=<ms>: reads of the SRAM of a mapper from that time on (data as the CPU gets it), 20000
int          sramrd_ms = -1, sramrd_n = 0;
logic        srd_pend = 0;
logic [15:0] srd_a, srd_m1;
logic [16:0] srd_o;
logic  [7:0] srd_d;
initial void'($value$plusargs("sramrd_ms=%d", sramrd_ms));
always @(posedge clk_core)
    if (sys.MSX.msx_slots.memory_bus_mappers.sram_cs && sys.MSX.cpu_bus.rd) begin
        if (!srd_pend) begin
            srd_pend <= 1'b1; srd_a <= sys.MSX.cpu_bus.addr; srd_m1 <= last_m1;
            srd_o <= sys.MSX.msx_slots.memory_bus_mappers.addr[16:0];
        end
        srd_d <= sys.MSX.d_to_cpu;
    end else if (srd_pend) begin
        srd_pend <= 1'b0;
        if (sramrd_ms >= 0 && now_ms >= sramrd_ms && sramrd_n < 20000) begin
            sramrd_n++;
            $display("%0t sram read %04h -> %05h = %02h (last M1 %04h)", $time, srd_a, srd_o, srd_d, srd_m1);
        end
    end

always @(posedge clk_core) begin
    if (access && sys.MSX.cpu_bus.mreq && sys.MSX.cpu_bus.m1) begin
        last_m1 <= sys.MSX.cpu_bus.addr; m1_all++;
        if (m1_hist_on) m1_hist[sys.MSX.cpu_bus.addr]++;
    end
    if (access && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.wr && sys.MSX.cpu_bus.addr[7:2] == 6'b100110) vdp_wr++;
    if (access && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.wr && sys.MSX.cpu_bus.addr[7:0] == 8'hA7
        && sys.io_device[DEV_TURBOR_PAUSE][0].enable) begin
        a7_wr++;
        if (a7_wr <= 20) $display("%0t pause A7 <= %02h (last M1 %04h)", $time, sys.MSX.cpu_bus.data, last_m1);
    end
    if (access && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.wr && sys.MSX.cpu_bus.addr[7:0] == 8'hE5
        && sys.io_device[DEV_S1990][0].enable) begin
        s1990_wr++;
        if (s1990_wr <= 40) $display("%0t S1990 E5 <= %02h (last M1 %04h)", $time, sys.MSX.cpu_bus.data, last_m1);
    end
    if (access && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.addr[7:2] == 6'b100110) pcm_vdp++;
    if (access && sys.MSX.cpu_bus.mreq && sys.MSX.cpu_bus.m1) pcm_m1++;
    if (sys.MSX.cpu.io_hold) pcm_hold++;
    if (pcmlog_fd != 0 && access && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.wr
        && sys.MSX.cpu_bus.addr[7:1] == 7'h52) begin
        $fwrite(pcmlog_fd, "%0t %02h %02h %04h %0d %0d %0d\n", $time, sys.MSX.cpu_bus.addr[7:0], sys.MSX.cpu_bus.data,
                last_m1, pcm_m1, pcm_vdp, pcm_hold);
        pcm_m1 = 0; pcm_vdp = 0; pcm_hold = 0;
    end
    if (access && sys.MSX.msx_slots.main_cs) begin
        if (sys.MSX.cpu_bus.wr) main_wr++; else main_rd++;
    end
    r800_q <= sys.MSX.turbor_r800;
    dram_q <= sys.MSX.turbor_dram;
    // machine turbo (OCM, Matsushita, CIEL) and VDP accesses held back by msx_cpu
    sel_q  <= sys.MSX.cpu_speed.clock_sel;
    hold_q <= sys.MSX.io_hold;
    if (!reset && sel_q != sys.MSX.cpu_speed.clock_sel && sel_log < 40) begin
        sel_log++;
        $display("%0t CPU clock select %0d (0 3.58, 1 10.7, 2 5.37, 3 7.16 MHz)", $time, sys.MSX.cpu_speed.clock_sel);
    end
    if (!reset && sys.MSX.io_hold && !hold_q) io_holds++;
    if (!reset && r800_q != sys.MSX.turbor_r800) $display("%0t S1990: %s", $time, sys.MSX.turbor_r800 ? "R800" : "Z80");
    if (!reset && dram_q != sys.MSX.turbor_dram) $display("%0t S1990: %s mode", $time, sys.MSX.turbor_dram ? "DRAM" : "ROM");
end

// Floppy controller (TC8566AF at its fixed position): bytes written to / read from the data
// register; M1 fetches in its block (the disk ROM runs)
wire        tc_cs   = sys.MSX.devices.FDC.FDC_INSTANCES[0].tc.cs_dev;
wire [3:0]  tc_a    = sys.MSX.cpu_bus.addr[3:0];
wire        tc_win  = tc_cs && sys.MSX.cpu_bus.mreq && sys.MSX.cpu_bus.addr[13:4] == 10'h3FF;
int         disk_m1 = 0, fdc_log = 0, fdc_lines = 0, fdc_rep = 0, reads_ok = 0, reads_bad = 0;
string      fdc_last = "";
logic [7:0] cmd[$], res[$];
always @(posedge clk_core) begin
    if (access && tc_cs && sys.MSX.cpu_bus.mreq && sys.MSX.cpu_bus.m1) disk_m1++;
    // command byte (7FFB / 7FF5 write)
    if (access && tc_win && sys.MSX.cpu_bus.wr && (tc_a == 4'hB || tc_a == 4'h5))
        cmd.push_back(sys.MSX.cpu_bus.data);
end
// data register reads: sampled at the end of the read (data valid then)
logic rd_dat_q = 0;
wire  rd_dat = tc_win && sys.MSX.cpu_bus.rd && (tc_a == 4'hB || tc_a == 4'h5);
wire  [7:0] tc_dout = sys.MSX.devices.FDC.FDC_INSTANCES[0].tc_data;
logic [7:0] dat_q;
always @(posedge clk_core) begin
    rd_dat_q <= rd_dat;
    if (rd_dat) dat_q <= tc_dout;
    // result bytes (RD_CMD); sector data of the execution phase is not logged
    if (rd_dat_q && !rd_dat && sys.MSX.devices.FDC.FDC_INSTANCES[0].tc.TC8566AF.fdc.RD_CMD)
        res.push_back(dat_q);
end
// log a command with its result once the controller is idle again (MSR = 80h)
wire idle = sys.MSX.devices.FDC.FDC_INSTANCES[0].tc.TC8566AF.fdc.datnum == 0;
logic idle_q = 1;
always @(posedge clk_core) begin
    idle_q <= idle;
    if (!idle_q && idle && cmd.size() > 0) begin
        string s = "";
        foreach (cmd[i]) s = {s, $sformatf(" %02h", cmd[i])};
        s = {s, " ->"};
        foreach (res[i]) s = {s, $sformatf(" %02h", res[i])};
        // a repeated line (Sense Interrupt polling) is only counted
        if (s == fdc_last) fdc_rep++;
        else begin
            if (fdc_rep > 0) $display("%0t FDC (previous line %0d times more)", $time, fdc_rep);
            if (fdc_lines < 400) $display("%0t FDC%s", $time, s);
            fdc_lines++;
            fdc_last = s;
            fdc_rep  = 0;
        end
        fdc_log++;
        if ((cmd[0] & 8'h1F) == 8'h06 && res.size() == 7) begin
            if (res[0][7:6] == 2'b00) reads_ok++; else reads_bad++;
        end
        cmd.delete(); res.delete();
    end
end

// Text screen of a TMS99xx (VDP18): Text 40 / Graphic 1-2 32 columns, name table R#2
function automatic string tms_text();
    logic [7:0]  r1   = sys.MSX.devices.tms.tms_i.cpu_io_b.ctrl_reg_q[1];
    logic [7:0]  r2   = sys.MSX.devices.tms.tms_i.cpu_io_b.ctrl_reg_q[2];
    int          cols = r1[4] ? 40 : 32;
    int unsigned base = {r2[3:0], 10'h000};
    string       txt  = "";
    if (r1[3]) return "";                                   // multicolor
    for (int r = 0; r < 24; r++) begin
        string line = "";
        int    last = -1;
        for (int c = 0; c < cols; c++) begin
            logic [7:0] ch = sys.vram_lo.mem[base + r * cols + c];
            line = {line, string'((ch >= 8'h20 && ch < 8'h7F) ? ch : 8'h20)};
            if (ch > 8'h20 && ch < 8'h7F) last = c;
        end
        if (last >= 0) txt = {txt, $sformatf("  |%s\n", line.substr(0, last))};
    end
    return txt;
endfunction

// Text screen from the VDP (mode, name table register) and the physical VRAM (vram_lo holds
// 0000-FFFF outside GRAPHIC 6 / 7); TEXT1 40, TEXT2 80, GRAPHIC 1-3 32 columns, else empty
function automatic string screen_text();
    bit          t1   = sys.MSX.devices.v99.VDP_i.VDPMODETEXT1;
    bit          t2   = sys.MSX.devices.v99.VDP_i.VDPMODETEXT2;
    bit          g13  = sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC1 || sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC2 ||
                        sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC3;
    logic [6:0]  r2   = sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R2_PT_NAM_ADDR;
    int          cols = t2 ? 80 : t1 ? 40 : 32;
    int unsigned base = t2 ? {r2[6:2], 12'h000} : {r2, 10'h000};
    string       txt  = "";
    if (sys.MSX.devices.tms.io_device[0].enable) return tms_text();
    if (!(t1 || t2 || g13)) return "";
    for (int r = 0; r < 24; r++) begin
        string line = "";
        int    last = -1;
        for (int c = 0; c < cols; c++) begin
            int unsigned a  = base + r * cols + c;
            logic  [7:0] ch = a < 65536 ? sys.vram_lo.mem[a] : sys.vram_hi.mem[a - 65536];
            line = {line, string'((ch >= 8'h20 && ch < 8'h7F) ? ch : 8'h20)};
            if (ch > 8'h20 && ch < 8'h7F) last = c;
        end
        if (last >= 0) txt = {txt, $sformatf("  |%s\n", line.substr(0, last))};
    end
    return txt;
endfunction

// Text in the physical VRAM (as written, any text mode): 64 kB banks vram_lo / vram_hi and the
// linear view (GRAPHIC 6 / 7 interleave the banks)
function automatic bit vram_has(input string k);
    int n = k.len();
    for (int a = 0; a + n <= 131072; a++) begin
        bit lo = a + n <= 65536, hi = a + n <= 65536, li = 1;
        for (int i = 0; i < n && (lo || hi || li); i++) begin
            if (lo && sys.vram_lo.mem[a + i] != k[i]) lo = 0;
            if (hi && sys.vram_hi.mem[a + i] != k[i]) hi = 0;
            if (li && (((a + i) & 1) ? sys.vram_hi.mem[(a + i) >> 1] : sys.vram_lo.mem[(a + i) >> 1]) != k[i]) li = 0;
        end
        if (lo || hi || li) return 1;
    end
    return 0;
endfunction

// +vram_dump=<prefix>: VRAM as hex text and the VDP mode, for an offline render
task automatic dump_vram(input string prefix);
    int fd;
    fd = $fopen({prefix, ".hex"}, "w");
    for (int i = 0; i < 65536; i++) $fwrite(fd, "%02x", sys.vram_lo.mem[i]);
    for (int i = 0; i < 65536; i++) $fwrite(fd, "%02x", sys.vram_hi.mem[i]);
    $fclose(fd);
    fd = $fopen({prefix, ".txt"}, "w");
    $fdisplay(fd, "T1 %0d T2 %0d G1 %0d G2 %0d G3 %0d G4 %0d G5 %0d G6 %0d G7 %0d",
              sys.MSX.devices.v99.VDP_i.VDPMODETEXT1, sys.MSX.devices.v99.VDP_i.VDPMODETEXT2,
              sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC1, sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC2,
              sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC3, sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC4,
              sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC5, sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC6,
              sys.MSX.devices.v99.VDP_i.VDPMODEGRAPHIC7);
    $fdisplay(fd, "R2 %02h R4 %02h R10R3 %03h R7 %02h DISP %0d YDOTS %0d R23 %02h YJK %0d YAE %0d",
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R2_PT_NAM_ADDR,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R4_PT_GEN_ADDR,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R10R3_COL_ADDR,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R7_FRAME_COL,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R1_DISP_ON,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R9_Y_DOTS,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R23_VSTART_LINE,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R25_YJK,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R25_YAE);
    $fdisplay(fd, "R11R5 %03h R6 %02h SP_OFF %0d SP_SIZE %0d SP_ZOOM %0d COL0 %0d R18 %02h",
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R11R5_SP_ATR_ADDR,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R6_SP_GEN_ADDR,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R8_SP_OFF,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R1_SP_SIZE,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R1_SP_ZOOM,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R8_COL0_ON,
              sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.REG_R18_ADJ);
    $fclose(fd);
endtask

// Video capture: frames of the DE area as PPM
localparam int FR_W = 640, FR_H = 300;   // frame size of the dump (with the border)
string      frame_prefix = "";
int         frame_left = 0, frame_idx = 0, fr_w = 0, fr_h = 0, fr_x = 0;
bit         frame_arm = 0, fr_on = 0, prev_vbl = 1;
int         frame_fd;
// +cmdlog: V99x8 command engine start / end (CE) with the command register R#46
bit cmdlog, ce_q;
initial cmdlog = $test$plusargs("cmdlog");
always @(posedge clk_core) if (cmdlog) begin
    if (sys.MSX.cpu_bus.req && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.wr &&
        sys.MSX.cpu_bus.addr[7:2] == 6'b100110 && sys.MSX.cpu_bus.addr[1:0] != 2'd0)
        $display("%0t OUT (%02hh),%02hh", $time, sys.MSX.cpu_bus.addr[7:0], sys.MSX.cpu_bus.data);
    if (sys.MSX.devices.v99.VDP_i.VDPCMDCE != ce_q)
        $display("%0t CE %0d", $time, sys.MSX.devices.v99.VDP_i.VDPCMDCE);
    ce_q <= sys.MSX.devices.v99.VDP_i.VDPCMDCE;
end

// Times since the core start (rst_core_async), in clk_core = openMSX emulation time * 21477270.
// +keyseq=<file>: PS/2 key events "<ms> <d|u> <hex code>", one per line, in time order.
// +expect_hex=<hex bytes>: character codes that must be in the VRAM at the end (text outside ASCII).
// +vdptrace=<file> +vdptrace_from=<ms> +vdptrace_to=<ms>: CPU accesses to 98h-9Bh in the format of
// the openMSX watchpoint trace ("<clk> W <port> <data>", "<clk> R 99 <data> S<n>", "<clk> R <port> --").
// +vramsnap=<prefix> +vramsnap_at=<ms>,<ms>,...: VRAM (128 kB binary, low bank then high) at those times.
// +watchw=<hex>: CPU memory writes to that address (the first 50).
bit              sync_on = 0;
longint unsigned abs_clk = 0;
always @(posedge clk_core) if (sync_on) abs_clk <= abs_clk + 1;
localparam longint unsigned CLK_PER_MS = MSX::CLK_CORE_HZ / 1000;

int   watchw = -1, watchw_n = 0;
initial void'($value$plusargs("watchw=%h", watchw));
always @(posedge clk_core)
    if (watchw >= 0 && watchw_n < 50 && sys.MSX.cpu_bus.req && sys.MSX.cpu_bus.mreq && sys.MSX.cpu_bus.wr &&
        sys.MSX.cpu_bus.addr == 16'(watchw)) begin
        $display("%0t %0d ms since the start: write %04h = %02h", $time, abs_clk / CLK_PER_MS, watchw, sys.MSX.cpu_bus.data);
        watchw_n++;
    end

// +rtclog: CPU writes to the RTC, its time after every reset and then every second (month-day)
wire rl_on = $test$plusargs("rtclog") && sync_on;
logic rl_req_q = 0, rl_rst_q = 1;
longint unsigned rl_next = 0;
task automatic rtc_show(input string why);
    $display("%0t %0d ms RTC %s: year 1980+%1h%1h, %1h%1h-%1h%1h %1h%1h:%1h%1h:%1h%1h wday %0d mode %h 12/24 %b",
        $time, abs_clk / CLK_PER_MS, why,
        sys.MSX.devices.dev_rtc.rtc_i.reg_yea_h, sys.MSX.devices.dev_rtc.rtc_i.reg_yea_l,
        sys.MSX.devices.dev_rtc.rtc_i.reg_mon_h, sys.MSX.devices.dev_rtc.rtc_i.reg_mon_l,
        sys.MSX.devices.dev_rtc.rtc_i.reg_day_h, sys.MSX.devices.dev_rtc.rtc_i.reg_day_l,
        sys.MSX.devices.dev_rtc.rtc_i.reg_hou_h, sys.MSX.devices.dev_rtc.rtc_i.reg_hou_l,
        sys.MSX.devices.dev_rtc.rtc_i.reg_min_h, sys.MSX.devices.dev_rtc.rtc_i.reg_min_l,
        sys.MSX.devices.dev_rtc.rtc_i.reg_sec_h, sys.MSX.devices.dev_rtc.rtc_i.reg_sec_l,
        sys.MSX.devices.dev_rtc.rtc_i.reg_wee, sys.MSX.devices.dev_rtc.rtc_i.reg_mode,
        sys.MSX.devices.dev_rtc.rtc_i.reg_1224);
endtask
always @(posedge clk_core) if (rl_on) begin
    rl_req_q <= sys.MSX.devices.dev_rtc.rtc_i.req;
    rl_rst_q <= sys.MSX.devices.dev_rtc.rtc_i.setup;
    if (sys.MSX.devices.dev_rtc.rtc_i.req && !rl_req_q && sys.MSX.devices.dev_rtc.rtc_i.wrt)
        $display("%0t %0d ms RTC write port %02h = %02h (block %0d, reg %0d)", $time, abs_clk / CLK_PER_MS,
            sys.MSX.cpu_bus.addr[7:0], sys.MSX.cpu_bus.data,
            sys.MSX.devices.dev_rtc.rtc_i.reg_mode[1:0], sys.MSX.devices.dev_rtc.rtc_i.reg_ptr);
    if (rl_rst_q && !sys.MSX.devices.dev_rtc.rtc_i.setup) rtc_show("after reset");
    if (abs_clk / CLK_PER_MS >= rl_next) begin rl_next = abs_clk / CLK_PER_MS + 1000; rtc_show("time"); end
end

// +fddlog[=<ms>]: from that MSX time, events of drive 0: WD2793 commands and INTRQ, head steps,
// track buffer loads and flushes, write stream (gate, marks, sector written / broken)
int fddlog_ms = -1, fddlog_n = 0;
initial if ($test$plusargs("fddlog") && !$value$plusargs("fddlog=%d", fddlog_ms)) fddlog_ms = 0;
wire        fl_on   = fddlog_ms >= 0 && sync_on && abs_clk / CLK_PER_MS >= longint'(fddlog_ms) && fddlog_n < 5000;
wire        wd_cmdw = sys.MSX.devices.FDC.FDC_INSTANCES[0].wd.WD2793.wdcs && sys.MSX.cpu_bus.wr &&
                      sys.MSX.cpu_bus.addr[1:0] == 2'd0;
wire        wd_irq  = sys.MSX.devices.FDC.FDC_INSTANCES[0].wd.WD2793.intrq;
wire  [6:0] fl_trk  = sys.g_fdd[0].fdd_i.head_track;
wire        fl_rd   = sys.g_fdd[0].fdd_i.FDD_buffer.rd[0];
wire        fl_wr   = sys.g_fdd[0].fdd_i.FDD_buffer.wr[0];
wire        fl_busy = sys.g_fdd[0].fdd_i.FDD_buffer.busy;
wire        fl_rdy  = sys.g_fdd[0].fdd_i.track_ready;
wire        fl_wg   = sys.g_fdd[0].fdd_i.wg;
wire  [1:0] fl_rst  = sys.g_fdd[0].fdd_i.FDD_receive.state;
wire        fl_done = sys.g_fdd[0].fdd_i.FDD_receive.wr_done;
wire        fl_bad  = sys.g_fdd[0].fdd_i.FDD_receive.wr_bad;
logic wd_cmdw_q, wd_irq_q, fl_rd_q, fl_wr_q, fl_busy_q, fl_rdy_q, fl_wg_q;
logic [6:0] fl_trk_q;
logic [1:0] fl_rst_q;
always @(posedge clk_core) begin
    {wd_cmdw_q, wd_irq_q, fl_rd_q, fl_wr_q, fl_busy_q, fl_rdy_q, fl_wg_q} <=
        {wd_cmdw, wd_irq, fl_rd, fl_wr, fl_busy, fl_rdy, fl_wg};
    fl_trk_q <= fl_trk;
    fl_rst_q <= fl_rst;
    if (fl_on) begin
        if (wd_cmdw && !wd_cmdw_q) begin
            $display("%0t fdd: WD command %02h (track %0d)", $time, sys.MSX.cpu_bus.data, fl_trk); fddlog_n++;
        end
        if (wd_irq && !wd_irq_q) begin $display("%0t fdd: INTRQ", $time); fddlog_n++; end
        if (fl_trk != fl_trk_q) begin $display("%0t fdd: head track %0d", $time, fl_trk); fddlog_n++; end
        if (fl_rd && !fl_rd_q) begin
            $display("%0t fdd: buffer load LBA %0d", $time, sys.g_fdd[0].fdd_i.FDD_buffer.rq_lba); fddlog_n++;
        end
        if (fl_wr && !fl_wr_q) begin
            $display("%0t fdd: buffer flush LBA %0d", $time, sys.g_fdd[0].fdd_i.FDD_buffer.rq_lba); fddlog_n++;
        end
        if (!fl_busy && fl_busy_q) begin $display("%0t fdd: buffer idle", $time); fddlog_n++; end
        if (fl_rdy != fl_rdy_q) begin $display("%0t fdd: track ready %0d", $time, fl_rdy); fddlog_n++; end
        if (fl_wg != fl_wg_q) begin
            $display("%0t fdd: write gate %0d (sector slot %0d)", $time, fl_wg, sys.g_fdd[0].fdd_i.tx_sector); fddlog_n++;
        end
        if (fl_rst != fl_rst_q) begin
            $display("%0t fdd: receive state %0d slot %0d slot_ok %0d", $time, fl_rst,
                     sys.g_fdd[0].fdd_i.FDD_receive.wr_sector, sys.g_fdd[0].fdd_i.FDD_receive.slot_ok); fddlog_n++;
        end
        if (fl_done) begin $display("%0t fdd: sector written, slot %0d", $time, sys.g_fdd[0].fdd_i.FDD_receive.wr_sector); fddlog_n++; end
        if (fl_bad)  begin $display("%0t fdd: write broken", $time); fddlog_n++; end
    end
end

initial begin
    string fn, ud;
    int    fd, ms, code, n = 0;
    if ($value$plusargs("keyseq=%s", fn)) begin
        fd = $fopen(fn, "r");
        wait (sync_on);
        while ($fscanf(fd, "%d %s %h\n", ms, ud, code) == 3) begin
            while (abs_clk < longint'(ms) * CLK_PER_MS) @(posedge clk_core);
            ps2_key = {~ps2_key[10], ud == "d", 9'(code)};
            $display("%0t %0d ms since the start: key %03h %s", $time, ms, code, ud == "d" ? "down" : "up");
            n++;
        end
        $fclose(fd);
    end
end

int          vdptrace_fd = 0, vdptrace_rd = 0;
longint unsigned vdptrace_from = 0, vdptrace_to = 0;
logic  [7:0] vdptrace_port;
longint unsigned vdptrace_t;
initial begin
    string fn;
    int    a = 0, b = 0;
    if ($value$plusargs("vdptrace=%s", fn)) begin
        void'($value$plusargs("vdptrace_from=%d", a));
        void'($value$plusargs("vdptrace_to=%d", b));
        vdptrace_from = longint'(a) * CLK_PER_MS; vdptrace_to = longint'(b) * CLK_PER_MS;
        vdptrace_fd = $fopen(fn, "w");
        wait (abs_clk >= vdptrace_from);
        $fdisplay(vdptrace_fd, "START %0d", abs_clk);
        wait (abs_clk >= vdptrace_to);
        $fdisplay(vdptrace_fd, "END %0d", abs_clk);
        $fclose(vdptrace_fd); vdptrace_fd = 0;
    end
end
always @(posedge clk_core) if (vdptrace_fd != 0 && abs_clk >= vdptrace_from) begin
    if (sys.MSX.cpu_bus.req && sys.MSX.cpu_bus.iorq && !sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.addr[7:2] == 6'b100110) begin
        if (sys.MSX.cpu_bus.wr)
            $fdisplay(vdptrace_fd, "%0d W %02X %02X", abs_clk, sys.MSX.cpu_bus.addr[7:0], sys.MSX.cpu_bus.data);
        else begin
            vdptrace_rd = 3; vdptrace_port = sys.MSX.cpu_bus.addr[7:0]; vdptrace_t = abs_clk;
        end
    end
    if (vdptrace_rd > 0) begin
        vdptrace_rd--;
        if (vdptrace_rd == 0) begin
            if (vdptrace_port == 8'h99)
                $fdisplay(vdptrace_fd, "%0d R 99 %02X S%0d", vdptrace_t, sys.MSX.devices.v99.VDP_i.DBI,
                          sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.VDPR15STATUSREGNUM);
            else
                $fdisplay(vdptrace_fd, "%0d R %02X --", vdptrace_t, vdptrace_port);
        end
    end
end

initial begin
    string prefix, at, part;
    int    ms, fd;
    if ($value$plusargs("vramsnap=%s", prefix) && $value$plusargs("vramsnap_at=%s", at)) begin
        at = {at, ","};
        part = "";
        for (int i = 0; i < at.len(); i++) begin
            if (at[i] != ",") begin part = {part, string'(at[i])}; continue; end
            ms = part.atoi(); part = "";
            while (abs_clk < longint'(ms) * CLK_PER_MS) @(posedge clk_core);
            fd = $fopen($sformatf("%s_%0d.vram", prefix, ms), "wb");
            for (int a = 0; a < 65536; a++) $fwrite(fd, "%c", sys.vram_lo.mem[a]);
            for (int a = 0; a < 65536; a++) $fwrite(fd, "%c", sys.vram_hi.mem[a]);
            $fclose(fd);
            $display("%0t %0d ms since the start: VRAM snapshot %s_%0d.vram", $time, ms, prefix, ms);
        end
    end
end

// CRT sync: HS and VS on the video output all the time, also while a pack loads, after a load
// error and across a reset (a 15 kHz screen shows no OSD without them). Longest gap since the
// first clk_core after rst_core_async; limits 2 lines (1368 clk each) and 2 PAL frames.
localparam int unsigned HS_GAP_LIMIT = 2 * 1368, VS_GAP_LIMIT = 2 * 313 * 1368;
int unsigned hs_gap = 0, vs_gap = 0, hs_gap_max = 0, vs_gap_max = 0;
time         hs_gap_at = 0, vs_gap_at = 0;
bit          hs_q = 0, vs_q = 0;
always @(posedge clk_core) if (sync_on) begin
    if (video_bus.HS && !hs_q) hs_gap = 0; else hs_gap++;
    if (video_bus.VS && !vs_q) vs_gap = 0; else vs_gap++;
    if (hs_gap > hs_gap_max) begin hs_gap_max = hs_gap; hs_gap_at = $time; end
    if (vs_gap > vs_gap_max) begin vs_gap_max = vs_gap; vs_gap_at = $time; end
    hs_q = video_bus.HS; vs_q = video_bus.VS;
end
task automatic check_sync(inout int errors);
    $display("CRT sync: longest gap HS %0d clk (at %0t), VS %0d clk (at %0t)", hs_gap_max, hs_gap_at, vs_gap_max, vs_gap_at);
    if (hs_gap_max > HS_GAP_LIMIT) begin errors++; $display("FAIL no HS for %0d clk (limit %0d)", hs_gap_max, HS_GAP_LIMIT); end
    if (vs_gap_max > VS_GAP_LIMIT) begin errors++; $display("FAIL no VS for %0d clk (limit %0d)", vs_gap_max, VS_GAP_LIMIT); end
endtask

always @(posedge clk_core) if (video_bus.ce_pix) begin
    if (video_bus.vblank && !prev_vbl && fr_on) begin            // frame done
        for (int y = fr_h; y < FR_H; y++) for (int i = 0; i < FR_W; i++) $fwrite(frame_fd, "0 0 0\n");
        $fclose(frame_fd);
        $display("%0t frame %0d: %0dx%0d", $time, frame_idx, fr_w, fr_h);
        frame_idx++; frame_left--; fr_on = 0;
    end
    if (!video_bus.vblank && prev_vbl && frame_arm && frame_left > 0) begin   // frame starts
        frame_fd = $fopen($sformatf("%s_%03d.ppm", frame_prefix, frame_idx), "wb");
        $fwrite(frame_fd, "P3\n%0d %0d\n255\n", FR_W, FR_H);
        fr_on = 1; fr_w = 0; fr_h = 0; fr_x = 0;
    end
    prev_vbl = video_bus.vblank;
    if (fr_on && !video_bus.vblank) begin
        if (!video_bus.hblank) begin
            if (fr_x < FR_W && fr_h < FR_H) $fwrite(frame_fd, "%0d %0d %0d\n", video_bus.R, video_bus.G, video_bus.B);
            fr_x++;
        end else if (fr_x > 0) begin
            for (int i = fr_x; i < FR_W; i++) if (fr_h < FR_H) $fwrite(frame_fd, "0 0 0\n");
            if (fr_x > fr_w) fr_w = fr_x;
            fr_h++; fr_x = 0;
        end
    end
end
final if (fr_on) begin
    for (int y = fr_h; y < FR_H; y++) for (int i = 0; i < FR_W; i++) $fwrite(frame_fd, "0 0 0\n");
    $fclose(frame_fd);
end

// +midilog: UART receiver on uart_txd
localparam int MIDI_BIT = MSX::CLK_CORE_HZ / 31250;
int         midi_fd = 0, midi_cnt = 0, midi_n = 0;
bit         midi_busy = 0;
logic [7:0] midi_sh;
initial begin string f; if ($value$plusargs("midilog=%s", f)) midi_fd = $fopen(f, "w"); end
always @(posedge clk_core) if (midi_fd != 0) begin
    if (!midi_busy) begin
        if (!uart_txd) begin midi_busy = 1; midi_cnt = MIDI_BIT * 3 / 2; midi_n = 0; end   // middle of bit 0
    end else if (--midi_cnt == 0) begin
        if (midi_n < 8) begin midi_sh = {uart_txd, midi_sh[7:1]}; midi_n++; midi_cnt = MIDI_BIT; end
        else begin
            if (uart_txd) $fdisplay(midi_fd, "%02x", midi_sh);
            else          $display("%0t MIDI framing error", $time);
            midi_busy = 0;
        end
    end
end
final if (midi_fd != 0) $fclose(midi_fd);

// V99x8 register writes with the beam position
bit reglog_on = 0, regwr_q;
int reglog_n = 0;
always @(posedge clk_core) begin
    regwr_q <= sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.VDPREGWRPULSE;
    if (reglog_on && reglog_n < 400 && sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.VDPREGWRPULSE && !regwr_q &&
        !sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.VDPREGPTR[5]) begin
        $display("%0t R#%0d <= %02h  V_CNT %0d H_CNT %0d", $time, sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.VDPREGPTR,
                 sys.MSX.devices.v99.VDP_i.U_VDP_REGISTER.VDPP1DATA, sys.MSX.devices.v99.VDP_i.V_CNT, sys.MSX.devices.v99.VDP_i.H_CNT);
        reglog_n++;
    end
end

// instruction fetches after the OSD reset
bit m1trace_on = 0, m1t_q;
int m1trace_n = 0, m1trace_cnt = 0;
always @(posedge clk_core) begin
    m1t_q <= sys.MSX.cpu_bus.req && sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.mreq;
    if (m1trace_on && !reset && m1trace_cnt < m1trace_n && sys.MSX.cpu_bus.req && sys.MSX.cpu_bus.m1 && sys.MSX.cpu_bus.mreq && !m1t_q) begin
        $display("%0t M1 %04h  r800 %0d dram %0d", $time, sys.MSX.cpu_bus.addr, sys.MSX.turbor_r800, sys.MSX.turbor_dram);
        m1trace_cnt++;
    end
end

// VRAM writes to the Graphic 3 sprite attribute table with the beam position
bit satlog_on = 0, satwe_q = 1;
int satlog_ms = -1, satlog_n = 0;
always @(posedge clk_core) begin
    satwe_q <= sys.MSX.devices.v99.VDP_i.VDPVRAMWRACK;     // toggles with every CPU write, address and data set with it
    if (satlog_on && satlog_n < 300 && sys.MSX.devices.v99.VDP_i.VDPVRAMWRACK != satwe_q && sys.MSX.devices.v99.VDP_i.PRAMADR[16:7] == 10'h03C) begin
        $display("%0t SAT %04h <= %02h  line %0d H_CNT %0d", $time, sys.MSX.devices.v99.VDP_i.PRAMADR[15:0], sys.MSX.devices.v99.VDP_i.PRAMDBO,
                 $signed(sys.MSX.devices.v99.VDP_i.U_SSG.FF_MONITOR_LINE), sys.MSX.devices.v99.VDP_i.H_CNT);
        satlog_n++;
    end
end

function automatic bit contains(input string s, input string k);
    for (int i = 0; i + k.len() <= s.len(); i++) if (s.substr(i, i + k.len() - 1) == k) return 1;
    return 0;
endfunction

// ------------------------------------------------------------------ machine pause (key / OSD)
// m1_from: M1 count at the start of the window
task automatic check_paused(input string what, input int m1_from, inout int errors);
    if (m1_all != m1_from)           begin errors++; $display("FAIL %s: CPU runs in the pause (%0d M1)", what, m1_all - m1_from); end
    if (!led_pause)                  begin errors++; $display("FAIL %s: pause LED off", what); end
    if (!sys.MSX.devices.sound_mix.mute) begin errors++; $display("FAIL %s: sound not muted", what); end
    if (pause_sound != 0)            begin errors++; $display("FAIL %s: sound output in the pause (%0d clk)", what, pause_sound); end
    if (!pause)                      begin errors++; $display("FAIL %s: picture not frozen", what); end
    $display("%0t %s: paused, %0d M1, %0d clk with sound", $time, what, m1_all - m1_from, pause_sound);
endtask
task automatic check_running(input string what, input int m1_from, inout int errors);
    if (m1_all == m1_from)           begin errors++; $display("FAIL %s: CPU does not run", what); end
    if (led_pause)                   begin errors++; $display("FAIL %s: pause LED on", what); end
    if (sys.MSX.devices.sound_mix.mute) begin errors++; $display("FAIL %s: sound muted", what); end
    if (pause)                       begin errors++; $display("FAIL %s: picture frozen", what); end
    $display("%0t %s: runs, %0d M1", $time, what, m1_all - m1_from);
endtask

// ------------------------------------------------------------------ run
initial begin
    string pack_name, dsk_name, expect_txt = "", last = "", now, dump, fname, nv_id = "";
    int frame_ms = 0, frame_every = 0, frame_n = 10;
    int fd, c, errors = 0, run_ms = 15000, found_ms = -1, key_ms = 8000, pause_ms = -1, mouse_ms = -1, fw = 0, m1_paused = 0;
    int slota = 0, slotb = 0, r800speed = 0, want_err = 0, osd_ms = -1, reset_ms = -1, key_from = 0, key2_from = -1, key2_every = 0, key2_until = 0, k2 = 0, key3_from = -1, key3_ms = 0, reglog_ms = -1;
    logic [8:0] key3 = 9'h174;
    logic [8:0] key = '0;
    bit         use_key, no_disk, tc_used, turbor_pause, expect_armed = 1;

    if (!$value$plusargs("pack=%s", pack_name) || !$value$plusargs("dsk=%s", dsk_name)) begin
        $display("usage: +pack=<machine.msx> +dsk=<image.dsk> [+expect=<text>] [+run_ms=<ms>]"); $finish;
    end
    void'($value$plusargs("expect=%s", expect_txt));
    void'($value$plusargs("run_ms=%d", run_ms));
    void'($value$plusargs("key_ms=%d", key_ms));
    void'($value$plusargs("key_from=%d", key_from));
    void'($value$plusargs("key2_from=%d", key2_from));
    void'($value$plusargs("key2_every=%d", key2_every));
    void'($value$plusargs("key2_until=%d", key2_until));
    void'($value$plusargs("key3=%h", key3));
    void'($value$plusargs("key3_from=%d", key3_from));
    void'($value$plusargs("key3_ms=%d", key3_ms));
    void'($value$plusargs("reglog=%d", reglog_ms));
    void'($value$plusargs("m1trace=%d", m1trace_n));
    void'($value$plusargs("satlog=%d", satlog_ms));
    use_key = $value$plusargs("key=%h", key);
    void'($value$plusargs("pause_ms=%d", pause_ms));
    void'($value$plusargs("mouse_ms=%d", mouse_ms));
    void'($value$plusargs("osd_ms=%d", osd_ms));
    void'($value$plusargs("reset_ms=%d", reset_ms));
    expect_armed = reset_ms < 0;
    if ($value$plusargs("firmware=%d", fw)) status[26] = fw[0];
    if ($test$plusargs("border=1")) status[41] = 1;
    if ($value$plusargs("r800speed=%d", r800speed)) status[56:55] = 2'(r800speed);   // 0 Real, 1 T-states, 2 10.7MHz
    if ($value$plusargs("slota=%d", slota)) status[20:17] = 4'(slota);
    if ($value$plusargs("slotb=%d", slotb)) status[32:29] = 4'(slotb);
    // +kbd_layout=<n> +kbd_rom=<kbd_pc.hex of kbd_tables.py --tb>: keyboard in the character mode
    begin
        int    kl;
        string kr;
        if ($value$plusargs("kbd_layout=%d", kl)) status[90:87] = 4'(kl);
        if ($value$plusargs("kbd_rom=%s", kr)) $readmemh(kr, sys.MSX.devices.dev_ppi.msx_key.pc_rom.mem);
    end
    void'($value$plusargs("ch4_delay=%d", ch4_delay));
    void'($value$plusargs("audio_min=%d", audio_min));
    if ($value$plusargs("audio=%s", fname)) audio_fd = $fopen(fname, "wb");
    void'($value$plusargs("error=%d", want_err));
    fd = $fopen(pack_name, "rb"); while ((c = $fgetc(fd)) != -1) pack.push_back(8'(c)); $fclose(fd);
    if ($value$plusargs("fw=%s", fname))  begin fd = $fopen(fname, "rb"); while ((c = $fgetc(fd)) != -1) fwpk.push_back(8'(c));  $fclose(fd); end
    if ($value$plusargs("db=%s", fname))  begin fd = $fopen(fname, "rb"); while ((c = $fgetc(fd)) != -1) db.push_back(8'(c));  $fclose(fd); end
    if ($value$plusargs("rom=%s", fname)) begin fd = $fopen(fname, "rb"); while ((c = $fgetc(fd)) != -1) rom.push_back(8'(c)); $fclose(fd); end
    if ($value$plusargs("frames=%s", frame_prefix)) begin
        void'($value$plusargs("frame_ms=%d", frame_ms));
        void'($value$plusargs("frame_n=%d", frame_n)); frame_left = frame_n;
        void'($value$plusargs("frame_every=%d", frame_every));
    end
    if (rom.size() > 0) $display("FW pack %0d B, mapper DB %0d B, ROM %0d B", fwpk.size(), db.size(), rom.size());
    no_disk = dsk_name == "none";
    dsk = new[2 * 1024 * 1024];
    if (!no_disk) begin
        fd = $fopen(dsk_name, "rb");
        while (dsk_bytes < dsk.size() && (c = $fgetc(fd)) != -1) begin dsk[dsk_bytes] = 8'(c); dsk_bytes++; end
        $fclose(fd);
    end
    $display("pack %0d B, disk image %0d B", pack.size(), dsk_bytes);

    repeat (8) @(posedge clk_core);
    rst_core_async = 0;
    sync_on = 1;
    if ($value$plusargs("nvtest=%s", nv_id)) begin       // HPS with SRAM support: hello, image of the machine
        logic [15:0] r[$];
        string f, h;
        f = {"machine/", nv_id};
        h = "MSXNVRAM";
        nv_main = 1;
        ext_cmd(16'h72, 0, 16'h0000, r);
        nv_files[f] = {};
        for (int i = 0; i < 1024; i++) nv_files[f].push_back(8'h00);
        for (int i = 0; i < 8; i++) nv_files[f][i] = h[i];
        nv_files[f][8] = 8'd1; nv_files[f][11] = 8'd1;   // version, RTC
        for (int i = 0; i < 64; i++) nv_files[f][512 + i] = nv_pat(i);
        if (nv_s1985) begin
            nv_files[f][13] = 8'd1;
            for (int i = 0; i < 512; i++) nv_files[f].push_back(i < 16 ? nv_pat(i + 5) : 8'h00);
        end
    end
    // HPS downloads as at the core start (FW pack, mapper DB), the MSX pack, then the ROM (OSD)
    if (fwpk.size() > 0) begin
        ioctl_index = 16'd2; ioctl_download = 1;
        @(posedge clk_core); ioctl_addr = 27'(fwpk.size());
        @(posedge clk_core); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
        wait (sys.upload); wait (!sys.upload);
        repeat (10) @(posedge clk_core);
    end
    if (db.size() > 0) begin
        ioctl_index = 16'd6; ioctl_download = 1;
        @(posedge clk_core); ioctl_addr = 27'(db.size());
        @(posedge clk_core); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
        repeat (10) @(posedge clk_core);
    end
    ioctl_index = 16'd1; ioctl_download = 1;
    @(posedge clk_core); ioctl_addr = 27'(pack.size());
    @(posedge clk_core); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
    wait (sys.upload);
    wait (!sys.upload);
    if (rom.size() > 0) begin
        repeat (10) @(posedge clk_core);
        ioctl_index = 16'd3; ioctl_download = 1;
        @(posedge clk_core); ioctl_addr = 27'(rom.size());
        @(posedge clk_core); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
        wait (sys.upload); wait (!sys.upload);
    end
    $display("%0t pack loaded, error=%0d, msx_config.fdd=%b, CMOS Z80 %0d, VDP I/O wait %0d", $time, sys.error,
             msx_config.fdd, msx_config.cmos_z80, msx_config.vdp_io_wait);
`ifdef MSX_CFG_REPORT
    repeat (5) @(posedge clk_core);
    wait (!sys.cfg_report.ddr3_request && !sys.cfg_report.pending);
    repeat (20) @(posedge clk_core);
    $display("REPORT %s valid %0d gen %0d error %0d A %0d/%0d %02h%02h%02h%02h B %0d/%0d %02h%02h%02h%02h",
             {report[0], report[1], report[2], report[3]}, report[4], report[6], report[7], report[8], report[9],
             report[15], report[14], report[13], report[12], report[10], report[11], report[19], report[18], report[17], report[16]);
`else
    if (report[0] != 0) $display("FAILED machine_boot_tb: configuration report written without MSX_CFG_REPORT");
`endif
    if (want_err != 0) begin
        // the machine stays in reset: the picture (OSD with the error) must keep its sync
        repeat (MSX::CLK_CORE_HZ / 25) @(posedge clk_core);
        check_sync(errors);
        if (int'(sys.error) != want_err) $display("FAILED machine_boot_tb: pack error %0d, expected %0d", sys.error, want_err);
        else if (errors != 0)            $display("FAILED machine_boot_tb: %0d errors", errors);
        else                             $display("PASS machine_boot_tb: pack error %0d as expected", want_err);
        $finish;
    end else if (sys.error != ERR_NONE) begin $display("FAILED machine_boot_tb: pack error"); $finish; end
    turbor_pause = sys.io_device[DEV_TURBOR_PAUSE][0].enable;
    if (nv_main && !$test$plusargs("nvkeep")) begin
        wait (!reset);
        if (nv_flash) nv_flash_scenario(errors);
        else nv_scenario(nv_id, nv_s1985, errors);
        if (errors == 0) $display("PASS machine_boot_tb SRAM save");
        else             $display("FAILED machine_boot_tb: %0d errors", errors);
        $finish;
    end
    if (!no_disk && !msx_config.fdd[VD - 1]) begin errors++; $display("FAIL msx_config.fdd[%0d] = 0: VD %0d not enabled", VD - 1, VD); end

    // key down once the keyboard map of the pack is loaded
    if (use_key && key_from == 0) begin
        ps2_key = {1'b1, 1'b1, key};
        $display("%0t key %03h down", $time, key);
    end

    // image into the internal drive (as the OSD mount)
    if (!no_disk) begin
        @(posedge clk_core); img_size = 64'(dsk_bytes); img_mounted[VD] = 1'b1;
        @(posedge clk_core); img_mounted = '0;
    end

    for (int ms = 0; ms < run_ms; ms += 100) begin
        now_ms = ms;
        repeat (MSX::CLK_CORE_HZ / 10) @(posedge clk_core);
        if (frame_prefix != "" && ms + 100 >= frame_ms) frame_arm = 1;
        if (frame_every > 0 && ms > frame_ms && (ms - frame_ms) % frame_every == 0) frame_left = frame_n;
        if (reglog_ms >= 0 && ms >= reglog_ms) reglog_on = 1;
        if (satlog_ms >= 0 && ms >= satlog_ms) satlog_on = 1;
        if (reset_ms >= 0 && ms == reset_ms + 1000) m1_hist_on = 1;
        if (reset_ms >= 0 && ms == reset_ms + 1100) begin
            int top [$];
            m1_hist_on = 0;
            $display("%0t fetches 1000..1100 ms after the reset (address: count), r800 %0d dram %0d:", $time,
                     sys.MSX.turbor_r800, sys.MSX.turbor_dram);
            foreach (m1_hist[a]) top.push_back(a);
            top.sort() with (-m1_hist[item]);
            foreach (top[i]) if (i < 40) $display("  %04h: %0d", top[i], m1_hist[top[i]]);
        end
        k2 = (key2_every > 0 && ms >= key2_from && ms <= key2_until + 200) ? key2_from + (ms - key2_from) / key2_every * key2_every : key2_from;
        if (key2_from >= 0 && (ms == k2 || ms == k2 + 200)) begin
            ps2_key = {~ps2_key[10], ms == k2, key};
            $display("%0t %0d ms: key %03h %s", $time, ms, key, ms == k2 ? "down" : "up  ");
        end
        if (key3_from >= 0 && (ms == key3_from || ms == key3_ms)) begin
            ps2_key = {~ps2_key[10], ms == key3_from, key3};
            $display("%0t %0d ms: key %03h %s", $time, ms, key3, ms == key3_from ? "down" : "up  ");
        end
        if (use_key && key_from > 0 && ms == key_from) begin
            ps2_key = {~ps2_key[10], 1'b1, key};
            $display("%0t %0d ms: key %03h down", $time, ms, key);
        end
        if (use_key && ps2_key[9] && ms + 100 >= key_ms && ms > key_from) begin
            ps2_key = {~ps2_key[10], 1'b0, ps2_key[8:0]};
            use_key = 0;
            $display("%0t %0d ms: key %03h released", $time, ms, ps2_key[8:0]);
        end
        // hardware pause: Pause key, the CPU must stop; the key again, it must run
        if (pause_ms >= 0 && (ms == pause_ms || ms == pause_ms + 500)) begin
            ps2_key = {~ps2_key[10], 10'h377};
            $display("%0t %0d ms: Pause key, A7 = %02h", $time, ms, sys.MSX.devices.dev_turbor_pause.status);
        end
        if (pause_ms >= 0 && !turbor_pause) begin
            // machine without A7h: the Pause key pauses the whole machine
            if (ms == pause_ms + 100) begin m1_paused = m1_all; pause_sound = 0; pause_window = 1; end
            if (ms == pause_ms + 400) begin
                pause_window = 0;
                check_paused("Pause key", m1_paused, errors);
                m1_paused = m1_all;
            end
            if (ms == pause_ms + 800) check_running("second Pause key", m1_paused, errors);
        end
        if (osd_ms >= 0) begin
            if (ms == osd_ms) begin osd_status = 1; m1_paused = m1_all; $display("%0t %0d ms: OSD open, pause option off", $time, ms); end
            if (ms == osd_ms + 100) begin
                check_running("OSD open, option off", m1_paused, errors);
                if (nv_main) begin
                    $display("%0t autosave: %0d sectors written, R800 %0d, longest stop of the CPU %0d us", $time,
                             nv_writes[0], sys.MSX.cpu.r800_active, nv_stop_max / (MSX::CLK_CORE_HZ / 1_000_000));
                    if (nv_writes[0] == 0)             begin errors++; $display("FAIL autosave: nothing written"); end
                    if (sys.nv_wait || m1_all - m1_paused < 1000) begin errors++; $display("FAIL autosave: the CPU stands"); end
                end
            end
            if (ms == osd_ms + 200) begin status[27] = 1; $display("%0t %0d ms: pause option on", $time, ms); end
            if (ms == osd_ms + 300) begin m1_paused = m1_all; pause_sound = 0; pause_window = 1; end
            if (ms == osd_ms + 500) begin pause_window = 0; check_paused("OSD open, option on", m1_paused, errors); end
            if (ms == osd_ms + 600) begin osd_status = 0; m1_paused = m1_all; $display("%0t %0d ms: OSD closed", $time, ms); end
            if (ms == osd_ms + 800) check_running("OSD closed", m1_paused, errors);
        end
        if (mouse_ms >= 0 && ms == mouse_ms) begin
            if (!sys.MSX.devices.dev_psg.mouse_on) $display("ok   mouse off by default (OSD Mouse None)");
            else begin $display("FAIL mouse on by default"); errors++; end
            status[96:95] = 2'd2;
            ps2_mouse = {~ps2_mouse[24], 8'd0, 8'd4, 8'h00};
            $display("%0t %0d ms: OSD Mouse Port 1, mouse moves", $time, ms);
        end
        if (mouse_ms >= 0 && ms == mouse_ms + 100) begin
            if (sys.MSX.devices.dev_psg.mouse_on && !sys.MSX.devices.dev_psg.mouse_port) $display("ok   mouse on PSG port 1");
            else begin $display("FAIL mouse ignored, PSG port 1 stays joystick"); errors++; end
        end
        if (ms == reset_ms) begin
            $display("%0t %0d ms: Reset from the OSD", $time, ms);
            expect_armed = 0;
            m1trace_on = 1;
            status[21] = 1; repeat (MSX::CLK_CORE_HZ / 1000) @(posedge clk_core); status[21] = 0;
        end
        if (pause_ms >= 0 && turbor_pause && ms == pause_ms + 100) m1_paused = m1_all;
        if (pause_ms >= 0 && turbor_pause && ms == pause_ms + 400) begin
            if (!sys.MSX.devices.dev_turbor_pause.paused) begin errors++; $display("FAIL the Pause key did not set the pause"); end
            if (!sys.MSX.devices.dev_turbor_pause.pause_led) begin errors++; $display("FAIL pause LED off after the Pause key (A7 = %02h)", sys.MSX.devices.dev_turbor_pause.status); end
            if (sys.MSX.devices.dev_turbor_pause.status[1]) begin
                if (!sys.MSX.devices.dev_turbor_pause.hw_pause) begin errors++; $display("FAIL no hardware pause with A7 bit 1"); end
                if (m1_all != m1_paused) begin errors++; $display("FAIL CPU runs in the hardware pause (%0d M1)", m1_all - m1_paused); end
                else $display("%0t %0d ms: hardware pause, CPU stopped", $time, ms);
                if (!pause) begin errors++; $display("FAIL picture not frozen in the hardware pause"); end
            end else begin
                $display("%0t %0d ms: software pause by the BIOS (A7 = %02h), %0d M1 in 300 ms", $time, ms,
                         sys.MSX.devices.dev_turbor_pause.status, m1_all - m1_paused);
                if (pause) begin errors++; $display("FAIL picture frozen in the software pause"); end
            end
            m1_paused = m1_all;
        end
        if (pause_ms >= 0 && turbor_pause && ms == pause_ms + 800) begin
            if (sys.MSX.devices.dev_turbor_pause.paused) begin errors++; $display("FAIL still paused after the second Pause key"); end
            if (sys.MSX.devices.dev_turbor_pause.pause_led) begin errors++; $display("FAIL pause LED on after the second Pause key (A7 = %02h)", sys.MSX.devices.dev_turbor_pause.status); end
            if (m1_all == m1_paused) begin errors++; $display("FAIL CPU does not run after the pause"); end
            else $display("%0t %0d ms: CPU runs again (%0d M1)", $time, ms, m1_all - m1_paused);
        end
        now = screen_text();
        if (now != last) begin $display("%0t screen (%0d ms):\n%s", $time, ms, now); last = now; end
        if (ms % 1000 == 0)
            $display("%0t %0d ms: M1 %0d, VDP writes %0d, disk ROM M1 %0d, FDC commands %0d, reads ok %0d bad %0d, HPS reads %0d writes %0d",
                     $time, ms, m1_all, vdp_wr, disk_m1, fdc_log, reads_ok, reads_bad, lba_reads, lba_writes);
        if (!expect_armed && reset_ms >= 0 && ms > reset_ms && !contains(now, expect_txt) && !vram_has(expect_txt)) expect_armed = 1;
        if (expect_txt != "" && expect_armed && (contains(now, expect_txt) || (ms % 500 == 0 && vram_has(expect_txt)))) begin
            found_ms = ms; break;
        end
    end
    $display("%0t final screen:\n%s", $time, screen_text());
    if (found_ms < 0 && expect_txt != "" && expect_armed && vram_has(expect_txt)) found_ms = run_ms;
    if ($value$plusargs("expect_hex=%s", dump)) begin
        string k = "";
        for (int i = 0; i + 1 < dump.len(); i += 2) k = {k, string'(8'(dump.substr(i, i + 1).atohex()))};
        if (vram_has(k)) $display("bytes %s in the VRAM", dump);
        else begin errors++; $display("FAIL bytes %s not in the VRAM", dump); end
    end
    if ($value$plusargs("vram_dump=%s", dump)) dump_vram(dump);
    if ($value$plusargs("sram_dump=%s", dump)) begin   // SRAM of the machine (lookup_SRAM[3])
        fd = $fopen(dump, "wb");
        for (int i = 0; i < int'(sys.lookup_SRAM[3].size) * 1024; i++) $fwrite(fd, "%c", sdram[25'(sys.lookup_SRAM[3].addr - (27'd1 << MSX::BRAM_WIDTH)) + 25'(i)]);
        $fclose(fd);
        $display("SRAM %0d kB at %07h dumped, %0d writes", sys.lookup_SRAM[3].size, sys.lookup_SRAM[3].addr, sram_wr);
    end
    if ($value$plusargs("dsk_out=%s", dump)) begin
        fd = $fopen(dump, "wb");
        for (int unsigned i = 0; i < dsk_bytes; i++) $fwrite(fd, "%c", dsk[i]);
        $fclose(fd);
        $display("disk image %0d B saved to %s", dsk_bytes, dump);
    end
    $display("disk ROM M1 %0d, FDC commands %0d, Read Data ok %0d / abnormal %0d, HPS reads %0d (LBA 0: %0d) writes %0d",
             disk_m1, fdc_log, reads_ok, reads_bad, lba_reads, lba0_reads, lba_writes);
    if (io_holds != 0) $display("VDP accesses held back: %0d", io_holds);
    $display("LEDs (led_overlay): FDD %0d CAPS %0d KANA %0d PAUSE %0d TURBO %0d R800 %0d",
             sys.leds.fdd, sys.leds.caps, sys.leds.kana, sys.leds.pause, sys.leds.turbo, sys.leds.r800);
    $display("OSD: Mount Drive 1 %0s, Mount Drive 2 %0s (menu mask %04h)",
             status_menumask[4] ? "on" : "off", status_menumask[5] ? "on" : "off", status_menumask);
    if (!no_disk && !status_menumask[4]) begin errors++; $display("FAIL disk given, but Mount Drive 1 hidden in the OSD"); end
    if (!nv_main && !status_menumask[10]) begin errors++; $display("FAIL SRAM Save shown in the OSD, but Main did not say hello"); end
    if (sys.io_device[DEV_S1990][0].enable)
        $display("turbo R: S1990 E5 writes %0d, A7 writes %0d, main RAM via main_cs: %0d reads, %0d writes", s1990_wr, a7_wr, main_rd, main_wr);

    // controller checks only for the TC8566AF (a WD2793 machine checks the drive and the screen)
    tc_used = sys.io_device[DEV_TC8566AF][0].enable;
    if (!tc_used) $display("no TC8566AF in this machine: controller checks skipped");
    if (tc_used && disk_m1 < 1000) begin errors++; $display("FAIL disk ROM does not run (%0d M1)", disk_m1); end
    if (!no_disk && lba0_reads == 0) begin errors++; $display("FAIL boot sector (LBA 0) not loaded"); end
    if (tc_used && !no_disk && reads_ok == 0) begin errors++; $display("FAIL no Read Data with a normal end"); end
    $display("SDRAM ch1 requests of the machine: %0d, outside cpu_phase: %0d (right after a reset: %0d)",
             ch1_reqs, ch1_off_phase, ch1_at_reset);
    if (ch1_off_phase != 0) errors++;
    if (sys.io_device[DEV_OPL4][0].enable)
        $display("OPL4: %0d sample memory reads, %0d writes, sound output %0d .. %0d", ch4_reads, ch4_writes, audio_lo, audio_hi);
    if (audio_min > 0 && audio_hi - audio_lo < audio_min) begin
        errors++; $display("FAIL sound output %0d .. %0d, expected a swing of %0d", audio_lo, audio_hi, audio_min);
    end
    if (audio_fd != 0) $fclose(audio_fd);
    if (pcmlog_fd != 0) $fclose(pcmlog_fd);
    if (expect_txt != "") begin
        if (found_ms < 0) begin errors++; $display("FAIL \"%s\" not on the screen", expect_txt); end
        else $display("\"%s\" on the screen at %0d ms", expect_txt, found_ms);
    end
    check_sync(errors);
    if (errors == 0) $display("PASS machine_boot_tb");
    else             $display("FAILED machine_boot_tb: %0d errors", errors);
    $finish;
end

endmodule
