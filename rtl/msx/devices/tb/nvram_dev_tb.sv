`timescale 1ns/1ps
// Second port of the RTC memory, the Matsushita SRAM and the S1985 backup RAM (SRAM save, nvram):
// what the CPU writes is read on the port, what the port writes the CPU reads; nv_wr only for the
// backed-up memory (RTC banks 2 and 3, Matsushita SRAM, S1985 backup RAM).
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_nvram_dev.sh
module nvram_dev_tb;

logic clk = 0, reset = 1;
always #1 clk = ~clk;

cpu_bus_if   cpu_bus(clk, reset);
clock_bus_if clock_bus(clk, clk);
assign clock_bus.ce_10hz = 1'b0;

MSX::io_device_t io_rtc[3], io_m[3], io_s[3];
wire  [7:0] data_r, data_m, data_s, data = data_r & data_m & data_s;
MSX::cpu_speed_t speed;
logic [10:0] nv_addr = '0;
logic        nv_we_r = 0, nv_we_m = 0, nv_we_s = 0;
logic  [7:0] nv_din = '0;
wire   [7:0] nv_q_r, nv_q_m, nv_q_s;
wire         nv_wr_r, nv_wr_m, nv_wr_s;

dev_rtc rtc (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_rtc), .rtc_time(65'd0), .sram_init(1'b0), .data(data_r),
             .nv_addr(nv_addr[5:0]), .nv_we(nv_we_r), .nv_din(nv_din), .nv_q(nv_q_r), .nv_wr(nv_wr_r));
dev_matsushita m (.cpu_bus(cpu_bus), .io_device(io_m), .hard_reset(reset), .sram_init(1'b0), .firmware_sw(1'b0), .data(data_m),
                  .cpu_speed(speed), .nv_addr(nv_addr), .nv_we(nv_we_m), .nv_din(nv_din), .nv_q(nv_q_m),
                  .nv_wr(nv_wr_m));
dev_s1985 s19 (.cpu_bus(cpu_bus), .io_device(io_s), .sram_init(1'b0), .data(data_s),
               .nv_addr(nv_addr[3:0]), .nv_we(nv_we_s), .nv_din(nv_din), .nv_q(nv_q_s), .nv_wr(nv_wr_s));

logic [15:0] addr = '0;
logic  [7:0] dbo = '0;
logic        iorq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = dbo;
assign cpu_bus.iorq = iorq;  assign cpu_bus.mreq = 1'b0;  assign cpu_bus.m1 = 1'b0;
assign cpu_bus.rd   = rd;    assign cpu_bus.wr   = wr;    assign cpu_bus.req = req;

int errors = 0;
task automatic check(input string what, input int got, input int exp);
    if (got !== exp) begin errors++; $display("FAIL %s: %0h, expected %0h", what, got, exp); end
    else $display("ok   %s", what);
endtask

int wr_r = 0, wr_m = 0, wr_s = 0;
always @(posedge clk) begin if (nv_wr_r) wr_r++; if (nv_wr_m) wr_m++; if (nv_wr_s) wr_s++; end

task automatic out(input logic [7:0] port, input logic [7:0] v);
    @(negedge clk); addr = {8'h00, port}; dbo = v; iorq = 1; wr = 1; req = 1;
    @(negedge clk); req = 0;
    repeat (3) @(negedge clk);
    iorq = 0; wr = 0;
    @(negedge clk);
endtask
task automatic in(input logic [7:0] port, output logic [7:0] v);
    @(negedge clk); addr = {8'h00, port}; iorq = 1; rd = 1; req = 1;
    @(negedge clk); req = 0;
    repeat (3) @(negedge clk);
    v = data;
    iorq = 0; rd = 0;
    @(negedge clk);
endtask
// sel: 0 RTC, 1 Matsushita, 2 S1985
task automatic nv_read(input logic [10:0] a, input int sel, output logic [7:0] v);
    @(negedge clk); nv_addr = a;
    repeat (2) @(negedge clk);
    v = sel == 2 ? nv_q_s : sel == 1 ? nv_q_m : nv_q_r;
endtask
task automatic nv_write(input logic [10:0] a, input int sel, input logic [7:0] v);
    @(negedge clk); nv_addr = a; nv_din = v;
    if (sel == 2) nv_we_s = 1; else if (sel == 1) nv_we_m = 1; else nv_we_r = 1;
    @(negedge clk); nv_we_m = 0; nv_we_r = 0; nv_we_s = 0;
endtask

initial begin
    logic [7:0] v;
    foreach (io_rtc[i]) begin io_rtc[i] = '{default: '0}; io_m[i] = '{default: '0}; io_s[i] = '{default: '0}; end
    io_rtc[0].enable = 1; io_rtc[0].port = 8'hB4; io_rtc[0].mask = 8'hFE;
    io_m[0].enable = 1; io_m[0].port = 8'h40; io_m[0].mask = 8'hF0; io_m[0].param = 8'h02;   // SRAM
    io_s[0].enable = 1; io_s[0].port = 8'h40; io_s[0].mask = 8'hF0;
    repeat (4) @(negedge clk); reset = 0;

    // RTC: bank 0 (clock) is not backed-up memory
    out(8'hB4, 8'd13); out(8'hB5, 8'h08);           // mode: timer on, bank 0
    out(8'hB4, 8'd2);  out(8'hB5, 8'h05);
    check("RTC: write to bank 0 is not a backup write", wr_r, 0);
    // bank 2, register 3 = 7 -> port address {10, 0011}
    out(8'hB4, 8'd13); out(8'hB5, 8'h0A);
    check("RTC: mode write is not a backup write", wr_r, 0);
    out(8'hB4, 8'd3);  out(8'hB5, 8'h07);
    check("RTC: write to bank 2 is a backup write", wr_r, 1);
    nv_read(11'h23, 0, v); check("RTC: CPU write read on the port", v, 8'h07);
    // the port writes bank 2 register 4, the CPU reads it
    nv_write(11'h24, 0, 8'h0C);
    out(8'hB4, 8'd4); in(8'hB5, v); check("RTC: port write read by the CPU", v, 8'hFC);
    // bank 3
    out(8'hB4, 8'd13); out(8'hB5, 8'h0B);
    out(8'hB4, 8'd12); out(8'hB5, 8'h09);
    nv_read(11'h3C, 0, v); check("RTC: bank 3 register 12 on the port", v, 8'h09);
    check("RTC: backup writes", wr_r, 2);

    // Matsushita: select, address 123h, data 5Ah
    out(8'h40, 8'h08);
    out(8'h47, 8'h23); out(8'h48, 8'h01); out(8'h49, 8'h5A);
    check("Matsushita: SRAM write is a backup write", wr_m, 1);
    nv_read(11'h123, 1, v); check("Matsushita: CPU write read on the port", v, 8'h5A);
    nv_write(11'h124, 1, 8'hA5);                    // the address auto-incremented to 124h
    in(8'h49, v); check("Matsushita: port write read by the CPU", v, 8'hA5);
    out(8'h47, 8'h00); out(8'h48, 8'h08); out(8'h49, 8'h11);   // 800h: outside the SRAM
    check("Matsushita: write outside the SRAM", wr_m, 1);

    // S1985: select FEh, address 3, data 5Ah
    out(8'h40, 8'hFE);
    out(8'h41, 8'h03);
    check("S1985: address write is not a backup write", wr_s, 0);
    out(8'h42, 8'h5A);
    check("S1985: backup RAM write is a backup write", wr_s, 1);
    nv_read(11'h003, 2, v); check("S1985: CPU write read on the port", v, 8'h5A);
    nv_write(11'h00C, 2, 8'hA5);
    out(8'h41, 8'h0C); in(8'h42, v); check("S1985: port write read by the CPU", v, 8'hA5);
    out(8'h40, 8'h08); out(8'h42, 8'h33);           // not selected
    check("S1985: write while not selected", wr_s, 1);
    check("Matsushita: no backup write from the S1985", wr_m, 1);

    if (errors == 0) $display("PASS nvram_dev_tb"); else $display("FAILED nvram_dev_tb: %0d errors", errors);
    $finish;
end
endmodule
