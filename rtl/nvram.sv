// nvram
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

// Battery-backed memories saved to SD images that the HPS mounts by name (doc/ukladani-sram.md).
// Owner 0 = machine, 1 = cartridge slot A, 2 = cartridge slot B; owner o uses nv_dev[o].
// Machine image: header sector, SRAM of lookup_SRAM[3], RTC memory (1 sector), Matsushita
// SRAM (4 sectors), S1985 backup RAM (1 sector), each part only when present. Cartridge image:
// the raw SRAM, then for a flash cartridge a header sector ('MSXFLASH', version, bitmap of the
// 64 kB chip blocks) and the marked blocks in ascending order (128 sectors each). A block is
// marked when the flash engine writes into it, or when it was loaded from the image.
// Every upload bumps gen. The HPS mounts the images of that gen and writes it back (ack); only
// then the images are loaded and saving is allowed (valid) until the next upload. The machine
// waits for the ack only after the HPS said hello (a HPS without support: no wait, no save).
module nvram #(parameter int CLK_HZ = 21_477_270)
(
    input                       clk,

    // configuration (memory_upload)
    input MSX::lookup_SRAM_t    lookup_SRAM[4],     // 3 machine, 1 slot A, 2 slot B
    input                       rtc_en,             // machine: RTC memory
    input                       matsu_en,           // machine: Matsushita SRAM
    input                       s1985_en,           // machine: S1985 backup RAM
    input                       upload_busy,        // memory_upload rebuilds the machine
    input                       upload_pending,     // memory_upload waits for upload_ok
    output                      upload_ok,
    input                       load_sram,          // end of an upload
    output                      hold,               // keep the machine in reset
    output                      pause,              // hold the CPU while saving
    output logic                saved = 1'b0,       // 1 clk: save_all wrote at least one image

    // requests
    input                       save_all,           // OSD button
    input                       save_dirty,         // autosave
    input                       disk_busy,          // a floppy controller runs a command: save after it
    input                 [3:0] sram_wr,            // CPU writes, per lookup_SRAM entry
    input                       dev_wr,             // write into an NVRAM of a machine device
    input MSX::flash_area_t     flash_area[4],      // flash chip memory, [{cartridge, k}]
    input                       fl_we,              // the flash engine writes the memory
    input                [26:0] fl_addr,

    // HPS
    output logic          [7:0] gen = 8'd0,
    output                [2:0] present,
    output               [15:0] sectors[3],
    input                       ack_wr,
    input                 [7:0] ack_gen,
    input                       hello,
    output                      hps_ok,             // the HPS said hello: it saves the images

    block_device_if.device_mp   nv_dev[3],

    // system memory (backup channel: 1 clk request, ready / data from the clk after)
    output logic         [26:0] ram_addr,
    output logic                ram_req = 1'b0,
    output logic                ram_rnw = 1'b1,
    input                       ram_ready,
    input                 [7:0] ram_dout,
    output logic          [7:0] ram_din,

    // NVRAM of devices: data 1 clk after the address
    output logic         [10:0] dev_addr,
    output logic          [1:0] dev_sel,            // 0 RTC, 1 Matsushita, 2 S1985
    output logic                dev_we = 1'b0,
    output logic          [7:0] dev_din,
    input                 [7:0] dev_q
);

    localparam int          T_ACK_I = CLK_HZ * 2;  // the HPS mounts within this, or no load
    localparam logic [26:0] T_ACK   = T_ACK_I[26:0];
    localparam logic [26:0] T_DISK  = CLK_HZ[26:0];     // longest wait for disk_busy to end

    // ---------------- owners ----------------
    wire [15:0] kb[3];
    wire [26:0] base[3];
    assign kb[0]   = lookup_SRAM[3].size;
    assign kb[1]   = lookup_SRAM[1].size;
    assign kb[2]   = lookup_SRAM[2].size;
    assign base[0] = lookup_SRAM[3].addr;
    assign base[1] = lookup_SRAM[1].addr;
    assign base[2] = lookup_SRAM[2].addr;

    // flash of cartridge c: flash_area {c, 0..1}; the image as if all 128 blocks were marked
    wire   [1:0] fl_on = {flash_area[2].en || flash_area[3].en, flash_area[0].en || flash_area[1].en};
    localparam logic [15:0] FL_SECTORS = 16'd1 + 16'd16384;

    assign present[0] = kb[0] != 16'd0 || rtc_en || matsu_en || s1985_en;
    assign present[1] = kb[1] != 16'd0 || fl_on[0];
    assign present[2] = kb[2] != 16'd0 || fl_on[1];
    assign sectors[0] = 16'd1 + {kb[0][14:0], 1'b0} + {15'd0, rtc_en} + {13'd0, matsu_en, 2'b00}
                      + {15'd0, s1985_en};
    assign sectors[1] = {kb[1][14:0], 1'b0} + (fl_on[0] ? FL_SECTORS : 16'd0);
    assign sectors[2] = {kb[2][14:0], 1'b0} + (fl_on[1] ? FL_SECTORS : 16'd0);

    // flash engine writes: memory address -> chip block of the cartridge (registered)
    logic        fl_we_q = 1'b0;
    logic [26:0] fl_addr_q;
    logic  [3:0] fl_hit;
    logic  [6:0] fl_blk[4];
    logic [26:0] fl_off[4];
    logic [22:0] fl_chip[4];
    always_comb
        for (int n = 0; n < 4; n++) begin
            fl_off[n]  = fl_addr_q - flash_area[n].addr;
            fl_chip[n] = flash_area[n].lo + fl_off[n][22:0];
            fl_hit[n]  = flash_area[n].en && fl_addr_q >= flash_area[n].addr
                         && {3'd0, fl_off[n]} < {flash_area[n].size, 13'd0};
            fl_blk[n]  = fl_chip[n][22:16];
        end
    always_ff @(posedge clk) begin
        fl_we_q   <= fl_we;
        fl_addr_q <= fl_addr;
    end

    // ---------------- block devices ----------------
    logic  [2:0] sd_rd = '0, sd_wr = '0;
    logic [31:0] lba;
    wire   [2:0] ack, mnt, iro;
    wire  [31:0] isz[3];
    wire   [7:0] buf_q_a;

    genvar g;
    generate
        for (g = 0; g < 3; g++) begin : g_dev
            assign nv_dev[g].rd       = sd_rd[g];
            assign nv_dev[g].wr       = sd_wr[g];
            assign nv_dev[g].lba      = lba;
            assign nv_dev[g].blk_cnt  = 6'd0;
            assign nv_dev[g].buff_din = buf_q_a;
            assign ack[g] = nv_dev[g].ack;
            assign mnt[g] = nv_dev[g].img_mounted;
            assign iro[g] = nv_dev[g].img_readonly;
            assign isz[g] = nv_dev[g].img_size[31:0];
        end
    endgenerate

    // sector buffer: port A HPS, port B this engine
    logic  [8:0] b_addr;
    logic        b_we = 1'b0;
    logic  [7:0] b_din;
    wire   [7:0] b_q;

    dpram #(.addr_width(9)) buffer (
        .clock(clk),
        .address_a(nv_dev[0].buff_addr[8:0]),
        .wren_a(nv_dev[0].buff_wr && |ack),
        .data_a(nv_dev[0].buff_dout),
        .q_a(buf_q_a),
        .address_b(b_addr),
        .wren_b(b_we),
        .data_b(b_din),
        .q_b(b_q)
    );

    // ---------------- state ----------------
    typedef enum logic [4:0] {
        S_IDLE, S_WAIT_ACK, S_OWNER, S_SEG, S_SECTOR,
        S_FILL_A, S_FILL_R, S_FILL_W, S_SD_REQ, S_SD_ACK, S_SD_END,
        S_EMPTY_A, S_EMPTY_R, S_EMPTY_D, S_EMPTY_M, S_EMPTY_W, S_BYTE, S_NEXT, S_ODONE
    } state_t;
    state_t st = S_IDLE;

    logic        job_save, job_all = 1'b0, wrote = 1'b0;
    logic  [2:0] todo;
    logic  [1:0] o;
    logic  [2:0] seg;              // 0 header, 1 SRAM, 2 RTC, 3 Matsushita, 4 S1985, 5 flash header, 6 flash blocks
    logic [15:0] sec;
    logic  [8:0] i;
    logic        hdr_bad;
    logic        fl_bad;
    logic  [7:0] blk;              // flash block (seg 6), 128 = past the last
    logic [127:0] fl_map[2] = '{default: '0};   // marked flash blocks per cartridge
    logic  [2:0] dirty = '0;
    logic        valid = 1'b0;     // the images of gen are mounted and loaded
    logic        main_seen = 1'b0;
    assign hps_ok = main_seen;
    logic  [7:0] last_ack = 8'hFF;
    logic [26:0] timer;
    logic  [2:0] img_ok = '0;
    logic [31:0] img_bytes[3] = '{default: 32'd0};
    logic        req_all = 1'b0, req_dirty = 1'b0;
    // The save stops the CPU for longer than a byte of a disk transfer takes (32 us)
    logic [26:0] disk_t = T_DISK;
    wire         disk_ok = !disk_busy || disk_t == 27'd0;
    logic        load_q = 1'b0, all_q = 1'b0, dirty_q = 1'b0;

    wire  [15:0] kb_o     = kb[o];
    wire         fl_o     = o != 2'd0 && fl_on[o[1]];
    wire   [6:0] seg_on   = {fl_o, fl_o, o == 2'd0 && s1985_en, o == 2'd0 && matsu_en, o == 2'd0 && rtc_en,
                             kb_o != 16'd0, o == 2'd0};
    wire [127:0] map_o    = fl_map[o[1]];

    // chip address of the byte of a flash block -> memory of the cartridge, or none (FFh)
    wire  [22:0] fchip    = {blk[6:0], sec[6:0], i};
    MSX::flash_area_t fa0, fa1;
    assign fa0 = flash_area[{o[1], 1'b0}];
    assign fa1 = flash_area[{o[1], 1'b1}];
    wire  [22:0] foff0 = fchip - fa0.lo;
    wire  [22:0] foff1 = fchip - fa1.lo;
    wire         fhit0 = fa0.en && fchip >= fa0.lo && {7'd0, foff0} < {fa0.size, 13'd0};
    wire         fhit1 = fa1.en && fchip >= fa1.lo && {7'd0, foff1} < {fa1.size, 13'd0};
    wire         fhit  = fhit0 || fhit1;
    wire  [26:0] fsys  = fhit0 ? fa0.addr + {4'd0, foff0} : fa1.addr + {4'd0, foff1};
    wire  [15:0] seg_len  = seg == 3'd1 ? {kb_o[14:0], 1'b0} : seg == 3'd3 ? 16'd4 : 16'd1;
    // bytes of a 1-sector device part that hold data (the rest of the sector is 0)
    wire         dev_byte = seg == 3'd2 ? i[8:6] == 3'd0 : seg == 3'd4 ? i[8:4] == 5'd0 : 1'b1;
    wire   [2:0] can_save = present & img_ok & {3{valid}};
    wire   [2:0] flush    = dirty & can_save;
    wire         load_rise = load_sram && !load_q;
    wire         acked    = last_ack == gen;

    // header of the machine image
    logic [7:0] hdr_q;
    always_comb begin
        case (i)
            9'd0: hdr_q = "M";  9'd1: hdr_q = "S";  9'd2: hdr_q = "X";  9'd3: hdr_q = "N";
            9'd4: hdr_q = "V";  9'd5: hdr_q = "R";  9'd6: hdr_q = "A";  9'd7: hdr_q = "M";
            9'd8: hdr_q = 8'd1;                                     // format version
            9'd9: hdr_q = kb[0][7:0];
            9'd10: hdr_q = kb[0][15:8];
            9'd11: hdr_q = {7'd0, rtc_en};
            9'd12: hdr_q = {7'd0, matsu_en};
            9'd13: hdr_q = {7'd0, s1985_en};
            default: hdr_q = 8'd0;
        endcase
    end

    // header of the flash part
    logic [7:0] fhdr_q;
    always_comb begin
        case (i)
            9'd0: fhdr_q = "M";  9'd1: fhdr_q = "S";  9'd2: fhdr_q = "X";  9'd3: fhdr_q = "F";
            9'd4: fhdr_q = "L";  9'd5: fhdr_q = "A";  9'd6: fhdr_q = "S";  9'd7: fhdr_q = "H";
            9'd8: fhdr_q = 8'd1;                                    // format version
            default: fhdr_q = i[8:4] == 5'd1 ? map_o[{i[3:0], 3'd0} +: 8] : 8'd0;
        endcase
    end

    assign upload_ok = st == S_IDLE && !load_rise && !(upload_pending && |flush);
    assign hold      = load_sram || st == S_WAIT_ACK || (st != S_IDLE && !job_save);
    assign pause     = st != S_IDLE && st != S_WAIT_ACK && job_save;

    always_ff @(posedge clk) begin
        load_q  <= load_sram;
        all_q   <= save_all;
        dirty_q <= save_dirty;
        if (save_all && !all_q)     req_all   <= 1'b1;
        if (save_dirty && !dirty_q) req_dirty <= 1'b1;

        if (ack_wr) last_ack <= ack_gen;
        if (hello || ack_wr) main_seen <= 1'b1;

        for (int k = 0; k < 3; k++)
            if (mnt[k]) begin
                img_ok[k]    <= ~iro[k];
                img_bytes[k] <= isz[k];
            end

        if (sram_wr[3] || dev_wr) dirty[0] <= 1'b1;
        if (sram_wr[1])           dirty[1] <= 1'b1;
        if (sram_wr[2])           dirty[2] <= 1'b1;
        if (fl_we_q)
            for (int n = 0; n < 4; n++)
                if (fl_hit[n]) begin
                    fl_map[n / 2][fl_blk[n]] <= 1'b1;
                    dirty[1 + n / 2]         <= 1'b1;
                end

        if (!req_all && !req_dirty) disk_t <= T_DISK;
        else if (disk_t != 27'd0)   disk_t <= disk_t - 27'd1;

        if (upload_busy) begin
            valid     <= 1'b0;
            req_all   <= 1'b0;                      // saved before the upload, or nothing to save
            req_dirty <= 1'b0;
        end

        ram_req <= 1'b0;
        dev_we  <= 1'b0;
        b_we    <= 1'b0;
        saved   <= 1'b0;

        case (st)
            S_IDLE: begin
                if (load_rise) begin
                    gen   <= gen + 8'd1;
                    valid <= 1'b0;
                    dirty <= '0;
                    fl_map <= '{default: '0};
                    timer <= T_ACK;
                    if (|present && main_seen) st <= S_WAIT_ACK;
                end else if (upload_pending && |flush) begin
                    job_save <= 1'b1; job_all <= 1'b0; wrote <= 1'b0; todo <= flush; st <= S_OWNER;
                end else if (req_all && disk_ok) begin
                    req_all <= 1'b0;
                    job_save <= 1'b1; job_all <= 1'b1; wrote <= 1'b0; todo <= can_save; st <= S_OWNER;
                end else if (req_dirty && disk_ok) begin
                    req_dirty <= 1'b0;
                    job_save <= 1'b1; job_all <= 1'b0; wrote <= 1'b0; todo <= flush; st <= S_OWNER;
                end
            end

            S_WAIT_ACK: begin
                timer <= timer - 27'd1;
                if (upload_pending) st <= S_IDLE;           // another upload comes first
                else if (acked) begin
                    job_save <= 1'b0;
                    for (int k = 0; k < 3; k++)
                        todo[k] <= present[k] && img_bytes[k] != 32'd0;
                    st <= S_OWNER;
                end else if (timer == 27'd0) st <= S_IDLE;
            end

            S_OWNER: begin
                if (todo == 3'd0) begin
                    if (!job_save) begin valid <= 1'b1; dirty <= '0; end
                    saved <= job_save && job_all && wrote;
                    req_all <= 1'b0; req_dirty <= 1'b0;
                    st <= S_IDLE;
                end else begin
                    o   <= todo[0] ? 2'd0 : todo[1] ? 2'd1 : 2'd2;
                    seg <= 3'd0;
                    sec <= 16'd0;
                    lba <= 32'd0;
                    blk <= 8'd0;
                    hdr_bad <= 1'b0;
                    fl_bad  <= 1'b0;
                    if (job_save) dirty[todo[0] ? 0 : todo[1] ? 1 : 2] <= 1'b0;
                    st  <= S_SEG;
                end
            end

            S_SEG: begin
                if (seg == 3'd6) begin                      // marked flash blocks, 128 sectors each
                    if (!seg_on[6] || blk[7]) st <= S_ODONE;
                    else if (!map_o[blk[6:0]] || sec == 16'd128) begin blk <= blk + 8'd1; sec <= 16'd0; end
                    else st <= S_SECTOR;
                end
                else if (seg_on[seg] && sec < seg_len) st <= S_SECTOR;
                else begin seg <= seg + 3'd1; sec <= 16'd0; end
            end

            S_SECTOR: begin
                i <= 9'd0;
                if (job_save) st <= S_FILL_A;
                else if ({lba[22:0], 9'd0} >= img_bytes[o]) st <= S_ODONE;   // image shorter
                else st <= S_SD_REQ;
            end

            // save: sector into the buffer
            S_FILL_A: begin
                case (seg)
                    3'd0: begin b_addr <= i; b_din <= hdr_q; b_we <= 1'b1; st <= S_BYTE; end
                    3'd1: begin
                        ram_addr <= base[o] + {sec[10:0], i};
                        ram_rnw  <= 1'b1;
                        ram_req  <= 1'b1;
                        st <= S_FILL_R;
                    end
                    3'd2: begin dev_sel <= 2'd0; dev_addr <= {5'd0, i[5:0]}; st <= S_FILL_R; end
                    3'd3: begin dev_sel <= 2'd1; dev_addr <= {sec[1:0], i}; st <= S_FILL_R; end
                    3'd4: begin dev_sel <= 2'd2; dev_addr <= {7'd0, i[3:0]}; st <= S_FILL_R; end
                    3'd5: begin b_addr <= i; b_din <= fhdr_q; b_we <= 1'b1; st <= S_BYTE; end
                    default: begin
                        if (fhit) begin
                            ram_addr <= fsys;
                            ram_rnw  <= 1'b1;
                            ram_req  <= 1'b1;
                            st <= S_FILL_R;
                        end else begin b_addr <= i; b_din <= 8'hFF; b_we <= 1'b1; st <= S_BYTE; end
                    end
                endcase
            end
            S_FILL_R: st <= S_FILL_W;
            S_FILL_W: begin
                if ((seg != 3'd1 && seg != 3'd6) || ram_ready) begin
                    b_addr <= i;
                    b_din  <= (seg == 3'd1 || seg == 3'd6) ? ram_dout : dev_byte ? dev_q : 8'd0;
                    b_we   <= 1'b1;
                    st     <= S_BYTE;
                end
            end

            S_BYTE: begin
                i <= i + 9'd1;
                if (i != 9'd511) st <= job_save ? S_FILL_A : S_EMPTY_A;
                else if (job_save) st <= S_SD_REQ;
                else st <= ((seg == 3'd0 && hdr_bad) || (seg == 3'd5 && fl_bad)) ? S_ODONE : S_NEXT;
            end

            S_SD_REQ: begin
                if (job_save) sd_wr[o] <= 1'b1; else sd_rd[o] <= 1'b1;
                st <= S_SD_ACK;
            end
            S_SD_ACK: if (ack[o]) begin sd_rd <= '0; sd_wr <= '0; st <= S_SD_END; end
            S_SD_END: if (!ack[o]) begin
                i  <= 9'd0;
                st <= job_save ? S_NEXT : S_EMPTY_A;
            end

            // load: buffer into the memory
            S_EMPTY_A: begin b_addr <= i; st <= S_EMPTY_R; end
            S_EMPTY_R: st <= S_EMPTY_D;
            S_EMPTY_D: begin
                case (seg)
                    3'd0: begin
                        if (i[8:4] == 5'd0 && b_q != hdr_q) hdr_bad <= 1'b1;
                        st <= S_BYTE;
                    end
                    3'd1: begin
                        ram_addr <= base[o] + {sec[10:0], i};
                        ram_din  <= b_q;
                        ram_rnw  <= 1'b0;
                        ram_req  <= 1'b1;
                        st <= S_EMPTY_M;
                    end
                    3'd2: begin
                        dev_sel <= 2'd0; dev_addr <= {5'd0, i[5:0]}; dev_din <= b_q; dev_we <= dev_byte;
                        st <= S_BYTE;
                    end
                    3'd3: begin
                        dev_sel <= 2'd1; dev_addr <= {sec[1:0], i}; dev_din <= b_q; dev_we <= 1'b1;
                        st <= S_BYTE;
                    end
                    3'd4: begin
                        dev_sel <= 2'd2; dev_addr <= {7'd0, i[3:0]}; dev_din <= b_q; dev_we <= dev_byte;
                        st <= S_BYTE;
                    end
                    3'd5: begin                             // magic and version, then the bitmap
                        if (i[8:4] == 5'd0 && b_q != fhdr_q) fl_bad <= 1'b1;
                        if (i[8:4] == 5'd1 && !fl_bad) fl_map[o[1]][{i[3:0], 3'd0} +: 8] <= b_q;
                        st <= S_BYTE;
                    end
                    default: begin
                        if (fhit) begin
                            ram_addr <= fsys;
                            ram_din  <= b_q;
                            ram_rnw  <= 1'b0;
                            ram_req  <= 1'b1;
                            st <= S_EMPTY_M;
                        end else st <= S_BYTE;
                    end
                endcase
            end
            S_EMPTY_M: st <= S_EMPTY_W;
            S_EMPTY_W: if (ram_ready) st <= S_BYTE;

            S_NEXT: begin
                lba <= lba + 32'd1;
                sec <= sec + 16'd1;
                st  <= S_SEG;
            end

            S_ODONE: begin
                todo[o] <= 1'b0;
                if (job_save) wrote <= 1'b1;
                if (job_save && img_bytes[o] < {lba[22:0], 9'd0}) img_bytes[o] <= {lba[22:0], 9'd0};
                st <= S_OWNER;
            end

            default: st <= S_IDLE;
        endcase
    end

endmodule
