// Round trip of the old nvram_backup (C11): save lookup_SRAM entry 1 into image 1, wipe the
// memory, load it back. Memory model = system_memory BRAM port B (ready 1, data 1 clk later),
// SD model = hps_io: ack after the request, sector through sd_buff_* while ack is high.
`timescale 1ns/1ps
module nvram_backup_tb;
    logic clk = 0;
    always #23 clk = ~clk;

    MSX::lookup_SRAM_t lookup_SRAM[4];
    logic        load_req = 0, save_req = 0;
    logic  [3:0] img_mounted = 0;
    logic        img_readonly = 0;
    logic [31:0] img_size = 0;
    logic [31:0] sd_lba[4];
    logic  [3:0] sd_rd, sd_wr, sd_ack = 0;
    logic        sd_buff_wr = 0;
    logic [13:0] sd_buff_addr = 0;
    logic  [7:0] sd_buff_dout = 0;
    logic  [7:0] sd_buff_din[4];
    logic [26:0] ram_addr;
    logic        ram_req, ram_rnw;
    logic  [7:0] ram_dout, ram_din;

    nvram_backup dut (
        .clk, .lookup_SRAM, .load_req, .save_req, .img_mounted, .img_readonly, .img_size,
        .sd_lba, .sd_rd, .sd_wr, .sd_ack, .sd_buff_wr, .sd_buff_addr, .sd_buff_dout, .sd_buff_din,
        .ram_addr, .ram_req, .ram_rnw, .ram_ready(1'b1), .ram_dout, .ram_din);

    // memory: BRAM port B
    localparam BASE = 27'h1000, SIZE = 8192;
    logic [7:0] mem [0:65535];
    always_ff @(posedge clk) begin
        ram_dout <= mem[ram_addr[15:0]];
        if (ram_req && !ram_rnw) mem[ram_addr[15:0]] <= ram_din;
    end

    // SD image 1
    logic [7:0] img [0:65535];
    int rd_cnt = 0, wr_cnt = 0;
    always begin
        @(posedge clk);
        if (sd_rd[1] || sd_wr[1]) begin
            automatic bit wr = sd_wr[1];
            automatic int lba = sd_lba[1];
            repeat (20) @(posedge clk);
            sd_ack[1] <= 1;
            for (int i = 0; i < 512; i++) begin
                sd_buff_addr <= 14'(i);
                if (!wr) begin sd_buff_dout <= img[lba*512 + i]; sd_buff_wr <= 1; end
                @(posedge clk);
                sd_buff_wr <= 0;
                repeat (3) @(posedge clk);
                if (wr) img[lba*512 + i] = sd_buff_din[1];
            end
            if (wr) wr_cnt++; else rd_cnt++;
            sd_ack[1] <= 0;
            repeat (4) @(posedge clk);
        end
    end

    int errors = 0;
    task check(string what, bit ok); if (ok) $display("ok   %s", what); else begin $display("FAIL %s", what); errors++; end endtask

    initial begin
        for (int i = 0; i < 4; i++) begin lookup_SRAM[i].addr = '0; lookup_SRAM[i].size = '0; end
        lookup_SRAM[1].addr = BASE;
        lookup_SRAM[1].size = 16'(SIZE / 1024);
        for (int i = 0; i < 65536; i++) begin mem[i] = 8'hFF; img[i] = 8'h00; end
        for (int i = 0; i < SIZE; i++) mem[BASE + i] = 8'(i * 7 + (i >> 8));
        repeat (10) @(posedge clk);
        // image 1 mounted writable, empty
        img_size <= 0; img_readonly <= 0; img_mounted <= 4'b0010;
        repeat (5) @(posedge clk); img_mounted <= 0;
        // save
        save_req <= 1; repeat (2) @(posedge clk); save_req <= 0;
        repeat (400000) @(posedge clk);
        begin
            automatic int bad = 0;
            for (int i = 0; i < SIZE; i++) if (img[i] !== 8'(i * 7 + (i >> 8))) bad++;
            check($sformatf("save: %0d sectors written, %0d of %0d bytes wrong", wr_cnt, bad, SIZE), wr_cnt == SIZE/512 && bad == 0);
        end
        // wipe, load
        for (int i = 0; i < SIZE; i++) mem[BASE + i] = 8'hFF;
        for (int i = 0; i < SIZE; i++) img[i] = 8'(i * 7 + (i >> 8));
        load_req <= 1; repeat (2) @(posedge clk); load_req <= 0;
        repeat (400000) @(posedge clk);
        begin
            automatic int bad = 0;
            for (int i = 0; i < SIZE; i++) if (mem[BASE + i] !== 8'(i * 7 + (i >> 8))) bad++;
            check($sformatf("load: %0d sectors read, %0d of %0d bytes wrong", rd_cnt, bad, SIZE), rd_cnt == SIZE/512 && bad == 0);
        end
        if (errors == 0) $display("PASS nvram_backup_tb"); else $display("FAILED nvram_backup_tb: %0d errors", errors);
        $finish;
    end
endmodule
