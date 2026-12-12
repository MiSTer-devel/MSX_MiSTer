`timescale 1ns/1ps

module smxwifi_tb;
    localparam logic [28:0] BASE = 29'h03FE0000;
    localparam int TX_RING = 'h200, RX_RING = 'hA00;
    logic clk = 0, reset = 1;
    always #1 clk = ~clk;
    cpu_bus_if cpu_bus(clk, reset);

    MSX::io_device_t io_device;
    smxwifi_stream_if stream();
    wire [7:0] data;
    logic [15:0] addr = 0;
    logic [7:0] cpu_data = 0;
    logic rd = 0, wr = 0;
    assign cpu_bus.addr = addr;
    assign cpu_bus.data = cpu_data;
    assign cpu_bus.iorq = rd || wr;
    assign cpu_bus.mreq = 0;
    assign cpu_bus.m1 = 0;
    assign cpu_bus.rd = rd;
    assign cpu_bus.wr = wr;
    assign cpu_bus.req = wr;

    dev_smxwifi dut (.*);

    task automatic write_port(input byte unsigned port, value);
        @(negedge clk);
        addr = {8'h00, port};
        cpu_data = value;
        wr = 1;
        @(negedge clk);
        wr = 0;
    endtask

    task automatic expect_port(input byte unsigned port, value);
        @(negedge clk);
        addr = {8'h23, port}; // INI puts the remaining count on A8–A15.
        rd = 1;
        @(negedge clk);
        if (data !== value) $fatal(1, "Port %02x returned %02x, expected %02x", port, data, value);
        rd = 0;
        @(negedge clk);
    endtask

    wire request, write, done;
    wire [28:0] address, ddr_address;
    wire [31:0] write_data, read_data;
    wire [63:0] ddr_in;
    wire [7:0] ddr_be;
    wire ddr_rd, ddr_we;
    logic [63:0] memory [0:4607];
    logic [63:0] ddr_out, legacy_word = 64'h3F;
    logic ddr_valid = 0;
    logic [3:0] cycle = 0;
    wire busy = cycle[2:0] == 3'd3 || cycle[2:0] == 3'd4;
    wire [12:0] index = 13'(ddr_address - BASE);
    wire legacy = ddr_address == 29'h06000000;
    logic legacy_we = 0, legacy_rd = 0;
    wire legacy_ready;
    wire [7:0] legacy_data;

    smxwifi_mailbox mailbox (
        .clk(clk), .enabled(io_device.enable), .stream(stream),
        .request(request), .write(write), .address(address),
        .write_data(write_data), .read_data(read_data), .done(done)
    );

    ddram #(.WORD_PORT(1)) ram (
        .reset(reset), .DDRAM_CLK(clk), .DDRAM_BUSY(busy),
        .DDRAM_BURSTCNT(), .DDRAM_ADDR(ddr_address), .DDRAM_DOUT(ddr_out),
        .DDRAM_DOUT_READY(ddr_valid), .DDRAM_RD(ddr_rd), .DDRAM_DIN(ddr_in),
        .DDRAM_BE(ddr_be), .DDRAM_WE(ddr_we), .addr(28'h0), .dout(legacy_data),
        .din(8'h5A), .we(legacy_we), .rd(legacy_rd), .ready(legacy_ready), .dout64(),
        .word_req(request), .word_we(write), .word_addr(address),
        .word_din(write_data), .word_dout(read_data), .word_done(done)
    );

    always @(posedge clk) begin
        cycle <= cycle + 1'b1;
        ddr_valid <= !busy && ddr_rd;
        if (!busy && ddr_rd) ddr_out <= legacy ? legacy_word : memory[index];
        if (!busy && ddr_we) begin
            for (int i = 0; i < 8; i++) begin
                if (ddr_be[i]) begin
                    if (legacy) legacy_word[8*i +: 8] <= ddr_in[8*i +: 8];
                    else memory[index][8*i +: 8] <= ddr_in[8*i +: 8];
                end
            end
        end
    end

    logic [15:0] tx_read = 0, rx_write = 0;
    task automatic host_push(input byte unsigned value);
        @(negedge clk);
        memory[RX_RING + int'(rx_write[10:0])] = {56'b0, value};
        rx_write++;
        memory[3] = {32'b0, rx_write, tx_read};
    endtask

    task automatic host_read(input byte unsigned value);
        while (memory[1][15:0] == tx_read) @(negedge clk);
        if (memory[TX_RING + int'(tx_read[10:0])][7:0] !== value)
            $fatal(1, "Mailbox TX byte %0d was incorrect", tx_read);
        tx_read++;
        memory[3] = {32'b0, rx_write, tx_read};
        @(negedge clk);
    endtask

    initial begin
        #20_000_000;
        $fatal(1, "SM-X test timed out");
    end

    logic [31:0] session;
    initial begin
        io_device = '{default: '0};
        io_device.port = 8'h06;
        io_device.mask = 8'hFE;
        repeat (5) @(negedge clk);
        reset = 0;
        expect_port(7, 8'hFF);
        io_device.enable = 1;
        while (memory[0][31:16] != 16'h534D) @(negedge clk);
        session = memory[0][31:0];
        expect_port(7, 0);
        expect_port(6, 8'hFF);
        expect_port(7, 8'h10);
        expect_port(7, 0);

        write_port(6, 3); // Baud commands are local and do not reach the ESP.
        write_port(7, 8'h3F);
        write_port(7, 8'h56);
        repeat (300) @(negedge clk);
        if (memory[1] != 0) $fatal(1, "TX before host acknowledgement");
        memory[2] = {32'b0, session};
        host_read(8'h3F);
        host_read(8'h56);

        host_push(8'h4F);
        host_push(8'h4B);
        while (memory[1][31:16] != rx_write) @(negedge clk);
        expect_port(7, 1);
        expect_port(6, 8'h4F);
        expect_port(6, 8'h4B);
        expect_port(7, 0);

        host_push(8'h99);
        while (memory[1][31:16] != rx_write) @(negedge clk);
        write_port(6, 20);
        expect_port(7, 0);

        // Exercise ring and 16-bit position wraps with competing access
        // from the existing eight-bit DDR client.
        for (int i = 0; i < 65_540; ++i) begin
            if (i == 32) begin
                while (!legacy_ready) @(negedge clk);
                legacy_we = 1;
                @(negedge clk);
                legacy_we = 0;
                while (legacy_word[7:0] != 8'h5A) @(negedge clk);
                while (!legacy_ready) @(negedge clk);
                legacy_rd = 1;
                @(negedge clk);
                legacy_rd = 0;
                if (legacy_data !== 8'h5A) $fatal(1, "Legacy DDR read");
            end
            write_port(7, 8'(i));
            host_read(8'(i));
            host_push(8'(~i));
            while (memory[1][31:16] != rx_write) @(negedge clk);
            expect_port(6, 8'(~i));
        end

        // A stopped host can fill the ring. The remaining bytes stay in
        // the FPGA FIFO until the host publishes its read position.
        for (int i = 0; i < 2070; ++i) write_port(7, 8'(i));
        while (memory[1][15:0] != tx_read + 16'd2048) @(negedge clk);
        repeat (300) @(negedge clk);
        if (memory[1][15:0] != tx_read + 16'd2048) $fatal(1, "TX ring overflow");
        for (int i = 0; i < 2070; ++i) host_read(8'(i));

        host_push(8'hAC);
        reset = 1;
        while (memory[0] != 0) @(negedge clk);
        reset = 0;
        while (memory[0][31:16] != 16'h534D) @(negedge clk);
        if (memory[0][31:0] == session || memory[1] != 0) $fatal(1, "Mailbox restart");
        expect_port(7, 0);
        tx_read = 0;
        rx_write = 0;
        memory[3] = 0;
        memory[2] = memory[0];
        write_port(7, 8'h3F);
        host_read(8'h3F);
        $display("SM-X ports, mailbox, ring wrap and backpressure, legacy DDR and guest reset passed");
        $finish;
    end
endmodule
