// dev_psg port directions (register 7 bits 6 / 7), as openMSX MSXPSG ignorePortDirections.
// param bit 1 = 0 (default, MSX-Engine machines): port A always input, port B always output,
// whatever the software writes to register 7 (it reads back adjusted). param bit 1 = 1
// (ignorePortDirections="false", discrete AY-3-8910): register 7 sets the directions.
// Case: J.B. Harold 2 writes R7 = 38h (port B input); the BIOS mouse strobe on R15 must still work.
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_psg_portdir.sh      (PSG=<file>: another psg.sv)
module psg_portdir_tb;

logic clk = 0, reset = 1;
always #5 clk = ~clk;

cpu_bus_if   cpu_bus(clk, reset);
clock_bus_if clock_bus(clk, clk);
clock u_clock (.clock_bus(clock_bus));
MSX::io_device_t io_device[3];
MSX::sound_t     sound;
wire  [7:0] data;
wire        kana_led;
logic [5:0] joy[2];
logic [24:0] ps2_mouse = '0;

dev_psg dut (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_device), .sound(sound),
             .joy(joy), .joy_swap(1'b0), .kana_layout(2'd0), .ps2_mouse(ps2_mouse), .mouse_mode(2'd1),
             .tape_in(1'b0), .rensha(1'b0), .psg_echo(1'b0), .kana_led(kana_led), .data(data));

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

task automatic psg_write(input logic [7:0] r, input logic [7:0] v);
    io_write(8'hA0, r); io_write(8'hA1, v);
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

task automatic expect_reg(input string what, input logic [7:0] r, input logic [7:0] exp);
    logic [7:0] v;
    psg_read(r, v);
    if (v !== exp) begin errors++; $display("FAIL %s: R%0d = %02h, expected %02h", what, r, v, exp); end
endtask

task automatic expect_bit(input string what, input logic v, input logic exp);
    if (v !== exp) begin errors++; $display("FAIL %s: %b, expected %b", what, v, exp); end
endtask

// mouse on port 1 at rest: X = Y = 0 only if pin 8 (R15 bit 4) reaches the port
task automatic expect_mouse(input string what, input logic [7:0] exp);
    logic [7:0] xh, xl, yh, yl;
    psg_write(8'd15, 8'h8F); repeat (40000) @(negedge clk);
    psg_write(8'd15, 8'h9F); psg_read(8'd14, xh);
    psg_write(8'd15, 8'h8F); psg_read(8'd14, xl);
    psg_write(8'd15, 8'h9F); psg_read(8'd14, yh);
    psg_write(8'd15, 8'h8F); psg_read(8'd14, yl);
    if ({xh[3:0], xl[3:0]} !== exp || {yh[3:0], yl[3:0]} !== exp) begin
        errors++;
        $display("FAIL %s: X=%02h Y=%02h, expected %02h", what, {xh[3:0], xl[3:0]}, {yh[3:0], yl[3:0]}, exp);
    end
endtask

task automatic run(input logic [7:0] param);
    for (int i = 0; i < 3; i++)
        io_device[i] = '{mask: 8'hF8, port: 8'hA0, param: param, mem_ref: 3'd0, device_ref: 3'd0, enable: i == 0};
    reset = 1; repeat (4) @(negedge clk); reset = 0;
    psg_write(8'd7, 8'hB8);                              // BIOS value
endtask

initial begin
    joy[0] = '0; joy[1] = '0;

    // ---- default (param 01h): directions fixed, port A input, port B output
    run(8'h01);
    psg_write(8'd7, 8'h38);                              // game: port B input
    expect_reg("default: R7 reads back adjusted", 8'd7, 8'hB8);
    psg_write(8'd15, 8'h0F);
    expect_reg("default: R15 written after R7 = 38h", 8'd15, 8'h0F);
    expect_bit("default: port B bit 7 drives the kana LED", kana_led, 1'b1);
    expect_mouse("default: mouse on port 1 strobed after R7 = 38h", 8'h00);
    psg_write(8'd7, 8'h78);                              // port A output, B input
    expect_reg("default: R7 = 78h reads back B8h", 8'd7, 8'hB8);
    joy[1] = 6'b001000;                                  // joystick 2 up (port 2: mouse is on port 1)
    psg_write(8'd15, 8'hCF);
    expect_reg("default: port A stays input (joystick 2 up)", 8'd14, 8'h3E);
    joy[1] = '0;

    // ---- ignorePortDirections="false" (param 03h): register 7 sets the directions
    run(8'h03);
    psg_write(8'd15, 8'h0F);
    expect_bit("discrete AY: kana LED with port B output", kana_led, 1'b1);
    psg_write(8'd7, 8'h38);
    expect_reg("discrete AY: R7 reads back as written", 8'd7, 8'h38);
    expect_bit("discrete AY: port B input, pins high", kana_led, 1'b0);
    expect_mouse("discrete AY: mouse not strobed (port 2 selected by the pull-ups)", 8'hFF);

    if (errors == 0) $display("PASS psg_portdir_tb");
    else             $display("FAILED psg_portdir_tb: %0d errors", errors);
    $finish;
end

endmodule
