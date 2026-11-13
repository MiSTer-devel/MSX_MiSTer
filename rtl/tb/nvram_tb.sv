// nvram: owners, images, load after the HPS ack, save, flush before an upload.
// Models: system memory (+sdram: random latency like SDRAM ch3, else BRAM port B), RTC and
// Matsushita memories, hps_io block devices with the image rules of Main_MiSTer (a missing
// file is created by a write of sector 0 and grows), Main (+nomain: none) that mounts the
// images of a new gen and acks it (after a hello).
// Timeout for the ack: 40000 clk.
`timescale 1ns/1ps
module nvram_tb;
    localparam int CLK_HZ = 20000;
    logic clk = 0;
    always #23 clk = ~clk;

    MSX::lookup_SRAM_t lookup_SRAM[4];
    logic        rtc_en = 1, matsu_en = 1;
    logic        upload_busy = 0, upload_pending = 0, load_sram = 0;
    wire         upload_ok, hold, pause, saved;
    logic        save_all = 0, save_dirty = 0, dev_wr = 0;
    logic  [3:0] sram_wr = 0;
    wire   [7:0] gen;
    wire   [2:0] present;
    wire  [15:0] sectors[3];
    logic        ack_wr = 0, hello = 0;
    logic  [7:0] ack_gen = 0;
    wire  [26:0] ram_addr;
    wire         ram_req, ram_rnw;
    logic        ram_ready = 1;
    logic  [7:0] ram_dout;
    wire   [7:0] ram_din;
    wire  [10:0] dev_addr;
    wire         dev_sel, dev_we;
    wire   [7:0] dev_din;
    logic  [7:0] dev_q;

    block_device_if nv[3]();

    nvram #(.CLK_HZ(CLK_HZ)) dut (
        .clk, .lookup_SRAM, .rtc_en, .matsu_en, .upload_busy, .upload_pending, .upload_ok,
        .load_sram, .hold, .pause, .saved, .save_all, .save_dirty, .sram_wr, .dev_wr, .gen, .present,
        .sectors, .ack_wr, .ack_gen, .hello, .nv_dev(nv), .ram_addr, .ram_req, .ram_rnw, .ram_ready,
        .ram_dout, .ram_din, .dev_addr, .dev_sel, .dev_we, .dev_din, .dev_q);

    // ---------------- memory ----------------
    bit sdram;
    logic [7:0] mem [0:262143];
    always @(posedge clk) begin
        if (!sdram) begin
            ram_dout <= mem[ram_addr[17:0]];
            if (ram_req && !ram_rnw) mem[ram_addr[17:0]] <= ram_din;
        end
    end
    always begin
        @(posedge clk);
        if (sdram && ram_req) begin
            automatic logic [17:0] a = ram_addr[17:0];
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
    always @(posedge clk) begin
        dev_q <= dev_sel ? mat[dev_addr] : rtc[dev_addr[5:0]];
        if (dev_we) begin
            if (dev_sel) mat[dev_addr] <= dev_din; else rtc[dev_addr[5:0]] <= dev_din;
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

    logic [7:0] img [3][0:65535];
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
        for (int k = 0; k < 262144; k++) mem[k] = 8'hFF;
        for (int k = 0; k < 64; k++) rtc[k] = 8'h00;
        for (int k = 0; k < 2048; k++) mat[k] = 8'hFF;
        for (int n = 0; n < 3; n++) begin exists[n] = 0; fsize[n] = 0; rd_cnt[n] = 0; wr_cnt[n] = 0; end
        exists[1] = 1; fsize[1] = 8192;
        for (int k = 0; k < 8192; k++) img[1][k] = pat(1, k);
        repeat (10) @(posedge clk);
        check($sformatf("present %b, sectors %0d %0d %0d", present, sectors[0], sectors[1], sectors[2]),
              present == 3'b111 && sectors[0] == 16'd38 && sectors[1] == 16'd16 && sectors[2] == 16'd4);

        if (!main_on) begin
            // HPS without support: no wait, nothing saved
            pulse_load(); wait_hold_low(200000, clks);
            check($sformatf("no HPS: upload held %0d clk", clks), clks < 5);
            pulse_load(); wait_hold_low(200000, clks);
            check($sformatf("no HPS: second upload held %0d clk", clks), clks < 5);
            fill_mem(MBASE, 16384, 9); pulse(3); pulse(5); repeat (2000) @(posedge clk);
            check("no HPS: nothing saved", wr_cnt[0] == 0 && wr_cnt[1] == 0 && wr_cnt[2] == 0);
        end else begin
            // 1: power-up, the HPS says hello before the first upload; image A exists
            hello <= 1; @(posedge clk); hello <= 0;
            pulse_load(); wait_hold_low(2000000, clks);
            check($sformatf("upload 1: held %0d clk, gen %0d, A loaded (%0d bad), machine untouched", clks, gen, mem_bad(ABASE, 8192, 1)),
                  gen == 8'd1 && mem_bad(ABASE, 8192, 1) == 0 && mem_bad(MBASE, 16384, -1) == 0 && rd_cnt[0] == 0 && rd_cnt[2] == 0);

            // 2: CPU writes machine SRAM, RTC, Matsushita and B; autosave saves the dirty owners
            fill_mem(MBASE, 16384, 2); fill_mem(BBASE, 2048, 3);
            for (int k = 0; k < 64; k++) rtc[k] = 8'(k + 5);
            for (int k = 0; k < 2048; k++) mat[k] = pat(4, k);
            pulse(3); pulse(2); pulse(4);
            pause_seen = 0;
            pulse(5); wait_idle();
            saw_pause = pause_seen;
            begin
                automatic int hb = 0, rb = 0;
                automatic string h = "MSXNVRAM";
                for (int k = 0; k < 8; k++) if (img[0][k] !== h[k]) hb++;
                if (img[0][8] !== 1 || img[0][9] !== 16 || img[0][10] !== 0 || img[0][11] !== 1 || img[0][12] !== 1) hb++;
                for (int k = 0; k < 64; k++) if (img[0][512 + 16384 + k] !== 8'(k + 5)) rb++;
                for (int k = 64; k < 512; k++) if (img[0][512 + 16384 + k] !== 8'h00) rb++;
                check($sformatf("autosave: pause %0d, machine %0d B (header %0d, SRAM %0d, RTC %0d, Matsushita %0d bad), B %0d bad, A not written",
                                saw_pause, fsize[0], hb, img_bad(0, 512, 16384, 2), rb, img_bad(0, 512 + 16384 + 512, 2048, 4), img_bad(2, 0, 2048, 3)),
                      saw_pause && fsize[0] == 38 * 512 && hb == 0 && rb == 0 && img_bad(0, 512, 16384, 2) == 0 &&
                      img_bad(0, 512 + 16384 + 512, 2048, 4) == 0 && img_bad(2, 0, 2048, 3) == 0 && wr_cnt[1] == 0);
            end
            pulse(5); repeat (3000) @(posedge clk);
            check("autosave again: nothing dirty, nothing written", wr_cnt[0] == 38 && wr_cnt[2] == 4 && wr_cnt[1] == 0);

            // 3: OSD button saves every owner
            pulse(6); wait_idle();
            check($sformatf("save all: writes %0d %0d %0d, 'saved' %0d (autosave none)", wr_cnt[0], wr_cnt[1], wr_cnt[2], saved_cnt),
                  wr_cnt[0] == 76 && wr_cnt[1] == 16 && wr_cnt[2] == 8 && saved_cnt == 1);

            // 4: new upload wipes everything, the load brings it back
            fill_mem(MBASE, 16384, -1); fill_mem(ABASE, 8192, -1); fill_mem(BBASE, 2048, -1);
            for (int k = 0; k < 64; k++) rtc[k] = 8'h55;
            for (int k = 0; k < 2048; k++) mat[k] = 8'h55;
            pulse_load(); wait_hold_low(4000000, clks);
            begin
                automatic int rb = 0, tb = 0;
                for (int k = 0; k < 64; k++) if (rtc[k] !== 8'(k + 5)) rb++;
                for (int k = 0; k < 2048; k++) if (mat[k] !== pat(4, k)) tb++;
                check($sformatf("upload 2: gen %0d, machine %0d / RTC %0d / Matsushita %0d / A %0d / B %0d bad",
                                gen, mem_bad(MBASE, 16384, 2), rb, tb, mem_bad(ABASE, 8192, 1), mem_bad(BBASE, 2048, 3)),
                      gen == 8'd2 && mem_bad(MBASE, 16384, 2) == 0 && rb == 0 && tb == 0 &&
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
                  upload_ok && wr_cnt[2] - wa == 4 && img_bad(2, 0, 2048, 6) == 0 && wr_cnt[1] == 16);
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
