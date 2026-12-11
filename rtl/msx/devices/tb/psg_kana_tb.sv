// dev_psg kana layout jumper: register 14 bit 6 = 1 for a JIS keyboard, 0 for 50on, as openMSX
// MSXPSG keyboardlayout. The machine PSG (param bit 0) carries it in param bit 2
// (keyboardlayout="JIS"); absent = 50on. A cartridge PSG (param bit 0 = 0) does not change it.
// OSD Kana layout overrides the machine: 0 machine, 1 JIS, 2 50on.
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_psg_kana.sh      (PSG=<file>: another psg.sv)
module psg_kana_tb;

logic clk = 0, reset = 1;
always #5 clk = ~clk;

cpu_bus_if   cpu_bus(clk, reset);
clock_bus_if clock_bus(clk, clk);
clock u_clock (.clock_bus(clock_bus));
MSX::io_device_t io_device[3];
MSX::sound_t     sound;
wire  [7:0] data;
logic [5:0] joy[2];
logic [1:0] kana_layout = 2'd0;

dev_psg dut (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_device), .sound(sound),
             .joy(joy), .joy_swap(1'b0), .kana_layout(kana_layout), .ps2_mouse(25'd0), .mouse_mode(2'd2),
             .tape_in(1'b0), .rensha(1'b0), .psg_echo(1'b0), .data(data));

logic [15:0] addr = '0;
logic  [7:0] dbo = '0;
logic        iorq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = dbo;
assign cpu_bus.iorq = iorq;  assign cpu_bus.mreq = 1'b0;  assign cpu_bus.m1 = 1'b0;
assign cpu_bus.rd   = rd;    assign cpu_bus.wr   = wr;    assign cpu_bus.req = req;

int errors = 0;

task automatic io_write(input logic [7:0] port, input logic [7:0] d);
    @(negedge clk); addr = {8'h00, port}; dbo = d; iorq = 1; wr = 1; req = 1;
    @(negedge clk); req = 0;
    repeat (11) @(negedge clk); iorq = 0; wr = 0;
    repeat (2) @(negedge clk);
endtask

task automatic psg_read(input logic [7:0] r, output logic [7:0] v);
    io_write(8'hA0, r);
    @(negedge clk); addr = 16'h00A2; iorq = 1; rd = 1; req = 1;
    @(negedge clk); req = 0;
    repeat (11) @(negedge clk);
    v = data;
    iorq = 0; rd = 0;
    repeat (2) @(negedge clk);
endtask

function automatic MSX::io_device_t dev(input logic [7:0] port, input logic [7:0] param, input logic en);
    return '{mask: 8'hFC, port: port, param: param, mem_ref: 3'd0, device_ref: 3'd0, enable: en};
endfunction

// machine PSG at A0h with param psys at position sys_i, optional cartridge PSG at 10h with pcart
task automatic check(input string what, input int sys_i, input logic [7:0] psys,
                     input logic cart, input logic [7:0] pcart, input logic exp);
    logic [7:0] v;
    reset = 1;
    for (int i = 0; i < 3; i++) io_device[i] = dev(8'h00, 8'h00, 1'b0);
    io_device[sys_i] = dev(8'hA0, psys, 1'b1);
    if (cart) io_device[sys_i == 0 ? 1 : 0] = dev(8'h10, pcart, 1'b1);
    repeat (4) @(negedge clk); reset = 0;
    io_write(8'hA0, 8'd7); io_write(8'hA1, 8'hB8);
    io_write(8'hA0, 8'd15); io_write(8'hA1, 8'h0F);
    psg_read(8'd14, v);
    if (v[6] !== exp) begin errors++; $display("FAIL %s: R14 = %02h, bit 6 expected %b", what, v, exp); end
endtask

initial begin
    joy[0] = '0; joy[1] = '0;
    check("50on (attribute absent)",              0, 8'h01, 0, 8'h00, 1'b0);
    check("JIS",                                  0, 8'h05, 0, 8'h00, 1'b1);
    check("JIS, discrete AY-3-8910",              0, 8'h07, 0, 8'h00, 1'b1);
    check("JIS, machine PSG at position 1",       1, 8'h05, 1, 8'h00, 1'b1);
    check("50on, cartridge PSG param bit 2 set",  0, 8'h01, 1, 8'h04, 1'b0);
    check("JIS, cartridge PSG next to it",        0, 8'h05, 1, 8'h00, 1'b1);
    kana_layout = 2'd1;
    check("OSD JIS on a 50on machine",            0, 8'h01, 0, 8'h00, 1'b1);
    check("OSD JIS on a JIS machine",             0, 8'h05, 0, 8'h00, 1'b1);
    kana_layout = 2'd2;
    check("OSD 50on on a JIS machine",            0, 8'h05, 0, 8'h00, 1'b0);
    check("OSD 50on on a 50on machine",           0, 8'h01, 0, 8'h00, 1'b0);
    kana_layout = 2'd3;
    check("OSD value 3 = machine",                0, 8'h05, 0, 8'h00, 1'b1);

    if (errors == 0) $display("PASS psg_kana_tb");
    else             $display("FAILED psg_kana_tb: %0d errors", errors);
    $finish;
end

endmodule
