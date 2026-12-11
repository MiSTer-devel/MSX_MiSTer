// dev_psg I/O decoding against openMSX MSXPSG: write port & 3 = 0 latches the register number,
// 1 writes the register; read port & 3 = 2 reads the register, 0, 1 and 3 give FFh. A read never
// latches or writes. Mask F8h mirrors the PSG on A4h-A7h; with FCh (turbo R, PCM on A4h-A5h,
// pause on A7h) A4h-A7h do not touch it.
// Joystick pins 6/7 as outputs (R15): bit 0 / 2 drive pin 6 (R14 bit 4, trigger A) of port 1 / 2,
// bit 1 / 3 pin 7 (R14 bit 5, trigger B); a low output reads 0 (OCM psg.vhd, openMSX writeB).
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_psg_io.sh
module psg_io_tb;

logic clk = 0, reset = 1;
always #5 clk = ~clk;

cpu_bus_if   cpu_bus(clk, reset);
clock_bus_if clock_bus(clk, clk);
clock u_clock (.clock_bus(clock_bus));
MSX::io_device_t io_device[3];
MSX::sound_t     sound;
wire  [7:0] data;
logic [5:0] joy[2] = '{6'd0, 6'd0};

dev_psg dut (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_device), .sound(sound),
             .joy(joy), .joy_swap(1'b0), .kana_layout(2'd0), .ps2_mouse(25'd0), .mouse_mode(2'd2),
             .tape_in(1'b0), .rensha(1'b0), .psg_echo(1'b0), .data(data));

logic [15:0] addr = '0;
logic  [7:0] dbo = '0;
logic        iorq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = dbo;
assign cpu_bus.iorq = iorq;  assign cpu_bus.mreq = 1'b0;  assign cpu_bus.m1 = 1'b0;
assign cpu_bus.rd   = rd;    assign cpu_bus.wr   = wr;    assign cpu_bus.req = req;

int errors = 0;

logic [7:0] last_rd;
task automatic io(input logic [7:0] port, input logic [7:0] d, input logic is_wr);
    @(negedge clk); addr = {8'h00, port}; dbo = d; iorq = 1; wr = is_wr; rd = ~is_wr; req = 1;
    @(negedge clk); req = 0;
    repeat (11) @(negedge clk); last_rd = data; iorq = 0; wr = 0; rd = 0;
    repeat (2) @(negedge clk);
endtask

function automatic logic [7:0] reg_(input int r); return dut.PSG_INSTANCES[0].inst.psg_i.u_jt49.regarray[r]; endfunction
function automatic logic [3:0] latch(); return dut.PSG_INSTANCES[0].inst.psg_i.addr; endfunction

task automatic chk(input string what, input logic [7:0] got, input logic [7:0] exp);
    if (got !== exp) begin errors++; $display("FAIL %s: %02h (expected %02h)", what, got, exp); end
endtask

task automatic set_mask(input logic [7:0] mask);
    io_device[0] = '{mask: mask, port: 8'hA0, param: 8'h01, mem_ref: 3'd0, device_ref: 3'd0, enable: 1'b1};
endtask

initial begin
    set_mask(8'hF8);
    io_device[1] = '{mask: 8'h00, port: 8'h00, param: 8'h00, mem_ref: 3'd0, device_ref: 3'd0, enable: 1'b0};
    io_device[2] = '{mask: 8'h00, port: 8'h00, param: 8'h00, mem_ref: 3'd0, device_ref: 3'd0, enable: 1'b0};
    repeat (4) @(negedge clk); reset = 0;
    repeat (4) @(negedge clk);

    // A0h / A1h / A2h
    io(8'hA0, 8'd8, 1); io(8'hA1, 8'h05, 1);
    chk("reg 8 via A0h/A1h", reg_(8), 8'h05);
    io(8'hA2, 8'h00, 0);
    chk("A2h reads reg 8", last_rd, 8'h05);

    // reads of A0h, A1h, A3h: FFh, no latch, no write
    io(8'hA0, 8'd3, 0);
    chk("A0h read gives FFh", last_rd, 8'hFF);
    chk("A0h read does not latch", 8'(latch()), 8'd8);
    io(8'hA1, 8'h0C, 0);
    chk("A1h read gives FFh", last_rd, 8'hFF);
    chk("A1h read does not write reg 8", reg_(8), 8'h05);
    io(8'hA3, 8'h00, 0);
    chk("A3h read gives FFh", last_rd, 8'hFF);

    // mask F8h: mirror on A4h-A7h as openMSX <io base="0xA0" num="8">
    io(8'hA4, 8'h00, 0);
    chk("F8h: A4h read gives FFh", last_rd, 8'hFF);
    io(8'hA6, 8'h00, 0);
    chk("F8h: A6h reads reg 8", last_rd, 8'h05);
    io(8'hA7, 8'h00, 0);
    chk("F8h: A7h read gives FFh", last_rd, 8'hFF);

    // pins 6/7 driven by R15, joysticks released (pins high); R7 = BFh: port A in, B out
    io(8'hA0, 8'd7, 1); io(8'hA1, 8'hBF, 1);
    io(8'hA0, 8'd15, 1); io(8'hA1, 8'h02, 1);          // port 1: pin 6 low, pin 7 high
    io(8'hA0, 8'd14, 1); io(8'hA2, 8'h00, 0);
    chk("R15 b0=0: port 1 pin 6 low",  last_rd & 8'h30, 8'h20);
    io(8'hA0, 8'd15, 1); io(8'hA1, 8'h01, 1);          // port 1: pin 6 high, pin 7 low
    io(8'hA0, 8'd14, 1); io(8'hA2, 8'h00, 0);
    chk("R15 b1=0: port 1 pin 7 low",  last_rd & 8'h30, 8'h10);
    io(8'hA0, 8'd15, 1); io(8'hA1, 8'h48, 1);          // port 2: pin 6 low, pin 7 high
    io(8'hA0, 8'd14, 1); io(8'hA2, 8'h00, 0);
    chk("R15 b2=0: port 2 pin 6 low",  last_rd & 8'h30, 8'h20);
    io(8'hA0, 8'd15, 1); io(8'hA1, 8'h44, 1);          // port 2: pin 6 high, pin 7 low
    io(8'hA0, 8'd14, 1); io(8'hA2, 8'h00, 0);
    chk("R15 b3=0: port 2 pin 7 low",  last_rd & 8'h30, 8'h10);
    io(8'hA0, 8'd15, 1); io(8'hA1, 8'h0F, 1);
    io(8'hA0, 8'd14, 1); io(8'hA2, 8'h00, 0);
    chk("R15 0Fh: port 1 pins 6/7 high", last_rd & 8'h3F, 8'h3F);
    io(8'hA0, 8'd8, 1);

    // mask FCh (turbo R): PCM and pause ports leave the PSG alone
    set_mask(8'hFC);
    io(8'hA0, 8'd8, 1);
    io(8'hA4, 8'd2, 1);                                 // PCM sample
    chk("FCh: A4h write does not latch", 8'(latch()), 8'd8);
    io(8'hA5, 8'h03, 1);                                // PCM control
    chk("FCh: A5h write does not write reg 8", reg_(8), 8'h05);
    io(8'hA4, 8'h00, 0);
    chk("FCh: A4h read gives FFh", last_rd, 8'hFF);
    io(8'hA6, 8'h00, 0);
    chk("FCh: A6h read gives FFh", last_rd, 8'hFF);
    io(8'hA2, 8'h00, 0);
    chk("FCh: A2h still reads reg 8", last_rd, 8'h05);

    if (errors == 0) $display("PASS psg_io_tb");
    else             $display("FAILED psg_io_tb: %0d errors", errors);
    $finish;
end

endmodule
