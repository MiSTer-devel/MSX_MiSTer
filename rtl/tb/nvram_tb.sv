// nvram: owners, images, load after the HPS ack, save, flush before an upload.
// Models: system memory (+sdram: random latency like SDRAM ch3, else BRAM port B), RTC,
// Matsushita and S1985 memories, hps_io block devices with the image rules of Main_MiSTer (a missing
// file is created by a write of sector 0 and grows), Main (+nomain: none) that mounts the
// images of a new gen and acks it (after a hello).
// Flash of cartridge A (flash_area 0: chip 10000h, 64 kB; flash_area 1: chip 700000h, 32 kB): the
// writes of the flash engine (fl_we) mark 64 kB chip blocks, the image gets a header sector and
// the marked blocks after the SRAM.
// Timeout for the ack: 40000 clk.
`timescale 1ns/1ps
module nvram_tb;
    localparam int CLK_HZ = 20000;
    logic clk = 0;
    always #23 clk = ~clk;

    MSX::lookup_SRAM_t lookup_SRAM[4];
    logic        rtc_en = 1, matsu_en = 1, s1985_en = 1;
    logic        upload_busy = 0, upload_pending = 0, load_sram = 0;
    wire         upload_ok, hold, pause, saved;
    logic        save_all = 0, save_dirty = 0, dev_wr = 0, disk_busy = 0;
    logic  [3:0] sram_wr = 0;
    MSX::flash_area_t flash_area[4];
    logic        fl_we = 0;
    logic [26:0] fl_addr = '0;
    wire   [7:0] gen;
    wire   [2:0] present;
    wire  [15:0] sectors[3];
    logic        ack_wr = 0, hello = 0;
    wire         hps_ok;
    logic  [7:0] ack_gen = 0;
    wire  [26:0] ram_addr;
    wire         ram_req, ram_rnw;
    logic        ram_ready = 1;
    logic  [7:0] ram_dout;
    wire   [7:0] ram_din;
    wire  [10:0] dev_addr;
    wire   [1:0] dev_sel;
    wire         dev_we;
    wire   [7:0] dev_din;
    logic  [7:0] dev_q;

    block_device_if nv[3]();

    nvram #(.CLK_HZ(CLK_HZ)) dut (
`ifndef NO_BUSY
        .disk_busy,
`endif
        .clk, .lookup_SRAM, .rtc_en, .matsu_en, .s1985_en, .upload_busy, .upload_pending, .upload_ok,
        .load_sram, .hold, .pause, .saved, .save_all, .save_dirty, .sram_wr, .dev_wr, .gen, .present,
        .sectors, .ack_wr, .ack_gen, .hello, .hps_ok, .flash_area, .fl_we, .fl_addr, .nv_dev(nv), .ram_addr, .ram_req, .ram_rnw, .ram_ready,
        .ram_dout, .ram_din, .dev_addr, .dev_sel, .dev_we, .dev_din, .dev_q);

    // ---------------- memory ----------------
    bit sdram;
    logic [7:0] mem [0:1048575];
    always @(posedge clk) begin
        if (!sdram) begin
            ram_dout <= mem[ram_addr[19:0]];
            if (ram_req && !ram_rnw) mem[ram_addr[19:0]] <= ram_din;
        end
    end
    always begin
        @(posedge clk);
        if (sdram && ram_req) begin
            automatic logic [19:0] a = ram_addr[19:0];
            automatic bit w = !ram_rnw;
            automatic logic [7:0] d = ram_din;
            ram_ready <= 0;
            repeat ($urandom_range(2, 12)) @(posedge clk);
            if (w) mem[a] = d; else ram_dout <= mem[a];
            ram_ready <= 1;
        end
    end

    // ---------------- devices ----------------
    logic [7:0] rtc [0:63];
    logic [7:0] mat [0:2047];
    logic [7:0] s19 [0:15];
    always @(posedge clk) begin
        dev_q <= dev_sel == 2'd2 ? s19[dev_addr[3:0]] : dev_sel == 2'd1 ? mat[dev_addr] : rtc[dev_addr[5:0]];
        if (dev_we) begin
            case (dev_sel)
                2'd0: rtc[dev_addr[5:0]] <= dev_din;
                2'd1: mat[dev_addr] <= dev_din;
                default: s19[dev_addr[3:0]] <= dev_din;
            endcase
        end
    end

    // ---------------- hps_io block devices + Main ----------------
    logic  [2:0] ack = 0, mnt = 0;
    logic [63:0] isz = 0;
    logic        iro = 0;
    logic [13:0] buff_addr = 0;
    logic  [7:0] buff_dout = 0;
    logic        buff_wr = 0;
    wire   [2:0] rd, wr;
    wire  [31:0] lba[3];
    wire   [7:0] bdin[3];
    genvar g;
    generate for (g = 0; g < 3; g++) begin : g_nv
        assign nv[g].ack = ack[g];
        assign nv[g].buff_addr = buff_addr;
        assign nv[g].buff_dout = buff_dout;
        assign nv[g].buff_wr = buff_wr;
        assign nv[g].img_mounted = mnt[g];
        assign nv[g].img_size = isz;
        assign nv[g].img_readonly = iro;
        assign rd[g] = nv[g].rd;
        assign wr[g] = nv[g].wr;
        assign lba[g] = nv[g].lba;
        assign bdin[g] = nv[g].buff_din;
    end endgenerate

    logic [7:0] img [3][0:262143];
    bit         exists [3];
    int         fsize [3];
    int         rd_cnt [3], wr_cnt [3];
    bit         spi_busy = 0;                       // one HPS transaction at a time

    always begin
        @(posedge clk);
        for (int n = 0; n < 3; n++) if (!spi_busy && (rd[n] || wr[n])) begin
            automatic bit w = wr[n];
            automatic int l = lba[n];
            spi_busy = 1;
            repeat ($urandom_range(5, 40)) @(posedge clk);
            ack[n] <= 1;
            for (int k = 0; k < 512; k++) begin
                buff_addr <= 14'(k);
                if (!w) begin
                    buff_dout <= (l * 512 + k < fsize[n]) ? img[n][l*512 + k] : 8'h00;
                    buff_wr <= 1;
                end
                @(posedge clk);
                buff_wr <= 0;
                repeat (2) @(posedge clk);
                if (w) begin
                    // Main_MiSTer: a missing file is created by sector 0, a file grows
                    if ((exists[n] && l * 512 <= fsize[n]) || (!exists[n] && l == 0))
                        img[n][l*512 + k] = bdin[n];
                end
            end
            if (w) begin
                if (!exists[n] && l == 0) begin exists[n] = 1; fsize[n] = 512; end
                else if (exists[n] && l * 512 <= fsize[n] && (l + 1) * 512 > fsize[n]) fsize[n] = (l + 1) * 512;
                wr_cnt[n]++;
            end else rd_cnt[n]++;
            ack[n] <= 0;
            repeat (3) @(posedge clk);
            spi_busy = 0;
        end
    end

    bit main_on, main_arg;
    int main_delay = 300;
    logic [7:0] main_gen = 0;
    always begin
        @(posedge clk);
        if (main_on && gen != main_gen && !spi_busy) begin
            automatic logic [7:0] gg = gen;
            spi_busy = 1;
            repeat (main_delay) @(posedge clk);
            for (int n = 0; n < 3; n++) begin
                isz <= present[n] && exists[n] ? 64'(fsize[n]) : 64'd0;
                iro <= !present[n];                 // unmounted: size 0, read-only
                mnt[n] <= 1;
                repeat (6) @(posedge clk);
                mnt[n] <= 0;
                repeat (2) @(posedge clk);
            end
            ack_gen <= gg; ack_wr <= 1;
            @(posedge clk); ack_wr <= 0;
            main_gen = gg;
            spi_busy = 0;
        end
    end

    // ---------------- helpers ----------------
    bit pause_seen = 0;
    int saved_cnt = 0;
    always @(posedge clk) begin if (pause) pause_seen = 1; if (saved) saved_cnt++; end
    int errors = 0;
    task automatic check(string what, bit ok);
        if (ok) $display("ok   %s", what); else begin $display("FAIL %s", what); errors++; end
    endtask

    localparam MBASE = 18'h10000, ABASE = 18'h20000, BBASE = 18'h30000;
    localparam int F0 = 32'h40000, F1 = 32'h80000;     // memory of flash_area 0 / 1
    function automatic logic [7:0] pat(int seed, int k); return 8'(k * 13 + seed + (k >> 9)); endfunction

    task automatic fill_mem(int base, int size, int seed);
        for (int k = 0; k < size; k++) mem[base + k] = seed < 0 ? 8'hFF : pat(seed, k);
    endtask
    function automatic int mem_bad(int base, int size, int seed);
        int bad = 0;
        for (int k = 0; k < size; k++) if (mem[base + k] !== (seed < 0 ? 8'hFF : pat(seed, k))) bad++;
        return bad;
    endfunction
    function automatic int img_bad(int n, int off, int size, int seed);
        int bad = 0;
        for (int k = 0; k < size; k++) if (img[n][off + k] !== pat(seed, k)) bad++;
        return bad;
    endfunction

    task automatic pulse_load();                    // memory_upload: load_sram 2 clk at the end
        upload_busy <= 1; repeat (20) @(posedge clk); upload_busy <= 0;
        load_sram <= 1; repeat (2) @(posedge clk); load_sram <= 0;
    endtask
    task automatic wait_hold_low(int max, output int clks);
        clks = 0;
        do begin @(posedge clk); clks++; end while ((hold || load_sram) && clks < max);
    endtask
    task automatic wait_idle();                     // a save job: pause from start to end
        repeat (5) @(posedge clk);
        while (pause) @(posedge clk);
        repeat (5) @(posedge clk);
    endtask
    task automatic flash_write(int a);              // the flash engine writes the memory
        fl_addr <= 27'(a); fl_we <= 1; @(posedge clk); fl_we <= 0; repeat (2) @(posedge clk);
    endtask
    task automatic flash_areas(bit on);
        for (int k = 0; k < 4; k++) flash_area[k] = '0;
        if (on) begin
            flash_area[0] = '{en: 1'b1, addr: 27'(F0), lo: 23'h10000, size: 17'd8};
            flash_area[1] = '{en: 1'b1, addr: 27'(F1), lo: 23'h700000, size: 17'd4};
        end
    endtask
    // 0..3 sram_wr[n], 4 dev_wr, 5 save_dirty, 6 save_all
    task automatic pulse(int n);
        case (n) 4: dev_wr <= 1; 5: save_dirty <= 1; 6: save_all <= 1; default: sram_wr[n] <= 1; endcase
        repeat (3) @(posedge clk);
        dev_wr <= 0; save_dirty <= 0; save_all <= 0; sram_wr <= 0;
    endtask

    // ---------------- test ----------------
    initial begin
        int clks, wa;
        bit saw_pause;
        sdram   = $test$plusargs("sdram");
        main_on = !$test$plusargs("nomain");
        main_arg = main_on;
        for (int k = 0; k < 4; k++) begin lookup_SRAM[k].addr = '0; lookup_SRAM[k].size = '0; end
        lookup_SRAM[3].addr = MBASE; lookup_SRAM[3].size = 16;
        lookup_SRAM[1].addr = ABASE; lookup_SRAM[1].size = 8;
        lookup_SRAM[2].addr = BBASE; lookup_SRAM[2].size = 2;
        for (int k = 0; k < 1048576; k++) mem[k] = 8'hFF;
        flash_areas(0);
        for (int k = 0; k < 64; k++) rtc[k] = 8'h00;
        for (int k = 0; k < 2048; k++) mat[k] = 8'hFF;
        for (int k = 0; k < 16; k++) s19[k] = 8'hFF;
        for (int n = 0; n < 3; n++) begin exists[n] = 0; fsize[n] = 0; rd_cnt[n] = 0; wr_cnt[n] = 0; end
        exists[1] = 1; fsize[1] = 8192;
        for (int k = 0; k < 8192; k++) img[1][k] = pat(1, k);
        repeat (10) @(posedge clk);
        check($sformatf("present %b, sectors %0d %0d %0d", present, sectors[0], sectors[1], sectors[2]),
              present == 3'b111 && sectors[0] == 16'd39 && sectors[1] == 16'd16 && sectors[2] == 16'd4);

        if (!main_on) begin
            // HPS without support: no wait, nothing saved
            pulse_load(); wait_hold_low(200000, clks);
            check($sformatf("no HPS: upload held %0d clk", clks), clks < 5);
            pulse_load(); wait_hold_low(200000, clks);
            check($sformatf("no HPS: second upload held %0d clk", clks), clks < 5);
            fill_mem(MBASE, 16384, 9); pulse(3); pulse(5); repeat (2000) @(posedge clk);
            check("no HPS: nothing saved", wr_cnt[0] == 0 && wr_cnt[1] == 0 && wr_cnt[2] == 0);
            check("no HPS: hps_ok 0 (SRAM items hidden)", !hps_ok);
        end else begin
            // 1: power-up, the HPS says hello before the first upload; image A exists
            check("before hello: hps_ok 0", !hps_ok);
            hello <= 1; @(posedge clk); hello <= 0;
            @(posedge clk); check("after hello: hps_ok 1", hps_ok);
            pulse_load(); wait_hold_low(2000000, clks);
            check($sformatf("upload 1: held %0d clk, gen %0d, A loaded (%0d bad), machine untouched", clks, gen, mem_bad(ABASE, 8192, 1)),
                  gen == 8'd1 && mem_bad(ABASE, 8192, 1) == 0 && mem_bad(MBASE, 16384, -1) == 0 && rd_cnt[0] == 0 && rd_cnt[2] == 0);

            // 2: CPU writes machine SRAM, RTC, Matsushita, S1985 and B; autosave saves the dirty owners
            fill_mem(MBASE, 16384, 2); fill_mem(BBASE, 2048, 3);
            for (int k = 0; k < 64; k++) rtc[k] = 8'(k + 5);
            for (int k = 0; k < 2048; k++) mat[k] = pat(4, k);
            for (int k = 0; k < 16; k++) s19[k] = pat(7, k);
            pulse(3); pulse(2); pulse(4);
            pause_seen = 0;
            pulse(5); wait_idle();
            saw_pause = pause_seen;
            begin
                automatic int hb = 0, rb = 0, sb = 0;
                automatic string h = "MSXNVRAM";
                for (int k = 0; k < 8; k++) if (img[0][k] !== h[k]) hb++;
                if (img[0][8] !== 1 || img[0][9] !== 16 || img[0][10] !== 0 || img[0][11] !== 1 || img[0][12] !== 1 || img[0][13] !== 1) hb++;
                for (int k = 0; k < 64; k++) if (img[0][512 + 16384 + k] !== 8'(k + 5)) rb++;
                for (int k = 64; k < 512; k++) if (img[0][512 + 16384 + k] !== 8'h00) rb++;
                for (int k = 0; k < 512; k++) if (img[0][512 + 16384 + 512 + 2048 + k] !== (k < 16 ? pat(7, k) : 8'h00)) sb++;
                check($sformatf("autosave: pause %0d, machine %0d B (header %0d, SRAM %0d, RTC %0d, Matsushita %0d, S1985 %0d bad), B %0d bad, A not written",
                                saw_pause, fsize[0], hb, img_bad(0, 512, 16384, 2), rb, img_bad(0, 512 + 16384 + 512, 2048, 4), sb, img_bad(2, 0, 2048, 3)),
                      saw_pause && fsize[0] == 39 * 512 && hb == 0 && rb == 0 && sb == 0 && img_bad(0, 512, 16384, 2) == 0 &&
                      img_bad(0, 512 + 16384 + 512, 2048, 4) == 0 && img_bad(2, 0, 2048, 3) == 0 && wr_cnt[1] == 0);
            end
            pulse(5); repeat (3000) @(posedge clk);
            check("autosave again: nothing dirty, nothing written", wr_cnt[0] == 39 && wr_cnt[2] == 4 && wr_cnt[1] == 0);

            // 3: OSD button saves every owner
            pulse(6); wait_idle();
            check($sformatf("save all: writes %0d %0d %0d, 'saved' %0d (autosave none)", wr_cnt[0], wr_cnt[1], wr_cnt[2], saved_cnt),
                  wr_cnt[0] == 78 && wr_cnt[1] == 16 && wr_cnt[2] == 8 && saved_cnt == 1);

            // 3b: a save waits for the end of a disk command, 1 s (CLK_HZ) at most
            fill_mem(BBASE, 2048, 5); pulse(2);
            wa = wr_cnt[2];
            disk_busy <= 1; pause_seen = 0;
            pulse(5); repeat (CLK_HZ / 2) @(posedge clk);
            saw_pause = pause_seen;
            disk_busy <= 0; repeat (3) @(posedge clk); wait_idle();
            check($sformatf("disk command: CPU held during it %0d, B saved after it %0d sectors", saw_pause, wr_cnt[2] - wa),
                  !saw_pause && wr_cnt[2] - wa == 4 && img_bad(2, 0, 2048, 5) == 0);
            fill_mem(BBASE, 2048, 3); pulse(2);
            wa = wr_cnt[2];
            disk_busy <= 1; pause_seen = 0;
            pulse(6);
            clks = 0;
            while (!pause && clks < 3 * CLK_HZ) begin @(posedge clk); clks++; end
            wait_idle();
            check($sformatf("disk command without an end: save after %0d clk, B %0d sectors", clks, wr_cnt[2] - wa),
                  clks > CLK_HZ - 100 && clks < CLK_HZ + 100 && wr_cnt[2] - wa == 4 && img_bad(2, 0, 2048, 3) == 0);
            pulse(2); upload_pending <= 1; pause_seen = 0;
            repeat (5) @(posedge clk);
            check("disk command: the save before an upload does not wait", pause_seen);
            while (!upload_ok) @(posedge clk);
            upload_pending <= 0; disk_busy <= 0;
            repeat (5) @(posedge clk);

            // 4: new upload wipes everything, the load brings it back
            fill_mem(MBASE, 16384, -1); fill_mem(ABASE, 8192, -1); fill_mem(BBASE, 2048, -1);
            for (int k = 0; k < 64; k++) rtc[k] = 8'h55;
            for (int k = 0; k < 2048; k++) mat[k] = 8'h55;
            for (int k = 0; k < 16; k++) s19[k] = 8'h55;
            pulse_load(); wait_hold_low(4000000, clks);
            begin
                automatic int rb = 0, tb = 0, sb = 0;
                for (int k = 0; k < 64; k++) if (rtc[k] !== 8'(k + 5)) rb++;
                for (int k = 0; k < 2048; k++) if (mat[k] !== pat(4, k)) tb++;
                for (int k = 0; k < 16; k++) if (s19[k] !== pat(7, k)) sb++;
                check($sformatf("upload 2: gen %0d, machine %0d / RTC %0d / Matsushita %0d / S1985 %0d / A %0d / B %0d bad",
                                gen, mem_bad(MBASE, 16384, 2), rb, tb, sb, mem_bad(ABASE, 8192, 1), mem_bad(BBASE, 2048, 3)),
                      gen == 8'd2 && mem_bad(MBASE, 16384, 2) == 0 && rb == 0 && tb == 0 && sb == 0 &&
                      mem_bad(ABASE, 8192, 1) == 0 && mem_bad(BBASE, 2048, 3) == 0);
            end

            // 5: flush before an upload: memory_upload waits until B is saved
            fill_mem(BBASE, 2048, 6); pulse(2);
            wa = wr_cnt[2];
            upload_pending <= 1;
            @(posedge clk); #1;
            check("flush: upload_ok 0 while B is dirty", !upload_ok);
            clks = 0;
            while (!upload_ok && clks < 400000) begin @(posedge clk); #1; clks++; end
            check($sformatf("flush: upload_ok after %0d clk, B written %0d sectors, %0d bad", clks, wr_cnt[2] - wa, img_bad(2, 0, 2048, 6)),
                  upload_ok && wr_cnt[2] - wa == 4 && img_bad(2, 0, 2048, 6) == 0 && wr_cnt[1] == 32);
            @(posedge clk); upload_pending <= 0;

            // 6: the machine changed (no RTC): its image header does not match, it is not loaded
            rtc_en = 0;
            fill_mem(MBASE, 16384, -1); fill_mem(ABASE, 8192, -1);
            pulse_load(); wait_hold_low(4000000, clks);
            check($sformatf("upload 3, other machine layout: machine %0d B not FF, A %0d bad", 16384 - mem_bad(MBASE, 16384, -1), mem_bad(ABASE, 8192, 1)),
                  mem_bad(MBASE, 16384, -1) == 0 && mem_bad(ABASE, 8192, 1) == 0);
            rtc_en = 1;

            // 7: another upload request while waiting for the ack
            main_delay = 30000;
            pulse_load();
            repeat (500) @(posedge clk);
            check("waiting for the ack: hold", hold);
            upload_pending <= 1;
            repeat (3) @(posedge clk); #1;
            check("upload request while waiting: hold released, upload_ok", !hold && upload_ok);
            upload_pending <= 0;
            main_delay = 300;
            repeat (60000) @(posedge clk);

            // 9: flash of cartridge A; its image holds 8 kB of SRAM (16 sectors) and nothing else
            flash_areas(1);
            for (int k = 0; k < 65536; k++) mem[F0 + k] = 8'h11;
            for (int k = 0; k < 32768; k++) mem[F1 + k] = 8'h22;
            pulse_load(); wait_hold_low(4000000, clks);
            check($sformatf("flash: sectors of A %0d, old image: SRAM %0d bad, flash untouched %0d %0d",
                            sectors[1], mem_bad(ABASE, 8192, 1), mem[F0], mem[F1 + 32767]),
                  sectors[1] == 16'd16401 && mem_bad(ABASE, 8192, 1) == 0 && mem[F0] == 8'h11 && mem[F1 + 32767] == 8'h22);
            fill_mem(F0, 65536, 8); fill_mem(F1, 32768, 9);
            wa = wr_cnt[1];
            flash_write(F0 + 32'h123); flash_write(F1 + 32'h10); flash_write(32'h50000);
            pulse(5); wait_idle();
            begin
                automatic int hb = 0, b0 = 0, b1 = 0;
                automatic string h = "MSXFLASH";
                automatic int o = 16 * 512;
                for (int k = 0; k < 8; k++) if (img[1][o + k] !== h[k]) hb++;
                if (img[1][o + 8] !== 8'd1) hb++;
                for (int k = 16; k < 32; k++)
                    if (img[1][o + k] !== (k == 16 ? 8'h02 : k == 16 + 14 ? 8'h01 : 8'h00)) hb++;
                for (int k = 0; k < 65536; k++) if (img[1][o + 512 + k] !== pat(8, k)) b0++;
                for (int k = 0; k < 65536; k++) if (img[1][o + 512 + 65536 + k] !== (k < 32768 ? pat(9, k) : 8'hFF)) b1++;
                check($sformatf("flash autosave: A %0d sectors written, file %0d B, header %0d, block 1 %0d, block 70h %0d bad",
                                wr_cnt[1] - wa, fsize[1], hb, b0, b1),
                      wr_cnt[1] - wa == 273 && fsize[1] == 273 * 512 && hb == 0 && b0 == 0 && b1 == 0);
            end
            for (int k = 0; k < 65536; k++) mem[F0 + k] = 8'h55;
            for (int k = 0; k < 32768; k++) mem[F1 + k] = 8'h55;
            mem[F0 + 65536] = 8'h77; mem[F1 + 32768] = 8'h77; mem[32'h50000] = 8'h77;
            pulse_load(); wait_hold_low(4000000, clks);
            check($sformatf("flash load: block 1 %0d, block 70h %0d bad, around %02h %02h %02h, SRAM %0d bad",
                            mem_bad(F0, 65536, 8), mem_bad(F1, 32768, 9), mem[F0 + 65536], mem[F1 + 32768], mem[32'h50000], mem_bad(ABASE, 8192, 1)),
                  mem_bad(F0, 65536, 8) == 0 && mem_bad(F1, 32768, 9) == 0 && mem[F0 + 65536] == 8'h77 &&
                  mem[F1 + 32768] == 8'h77 && mem[32'h50000] == 8'h77 && mem_bad(ABASE, 8192, 1) == 0);
            wa = wr_cnt[1];
            pulse(6); wait_idle();
            check($sformatf("flash: save all after the load writes the loaded blocks again (%0d sectors)", wr_cnt[1] - wa),
                  wr_cnt[1] - wa == 273);
            img[1][16 * 512] = 8'h00;                       // header of the flash destroyed
            for (int k = 0; k < 65536; k++) mem[F0 + k] = 8'h55;
            pulse_load(); wait_hold_low(4000000, clks);
            begin
                automatic int ch = 0;
                for (int k = 0; k < 65536; k++) if (mem[F0 + k] !== 8'h55) ch++;
                check($sformatf("flash: bad header, nothing loaded (%0d bytes changed), SRAM %0d bad", ch, mem_bad(ABASE, 8192, 1)),
                      ch == 0 && mem_bad(ABASE, 8192, 1) == 0);
            end
            flash_areas(0);

            // 8: the HPS does not ack: the machine starts after the timeout, nothing is saved
            main_on = 0;
            wa = wr_cnt[0] + wr_cnt[1] + wr_cnt[2];
            pulse_load(); wait_hold_low(200000, clks);
            check($sformatf("no ack: held %0d clk", clks), clks > 39000 && clks < 41000);
            pulse(6); repeat (3000) @(posedge clk);
            check("no ack: nothing saved", wr_cnt[0] + wr_cnt[1] + wr_cnt[2] == wa);
        end

        if (errors == 0) $display("PASS nvram_tb%s%s", sdram ? " sdram" : "", main_arg ? "" : " nomain");
        else $display("FAILED nvram_tb: %0d errors", errors);
        $finish;
    end
endmodule
