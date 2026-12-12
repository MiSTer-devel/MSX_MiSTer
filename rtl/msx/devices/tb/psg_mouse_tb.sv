// dev_psg joystick ports with the PS/2 mouse. OSD Mouse (mouse_mode): None (0, default),
// Port 2 (1), Port 1 (2). The chosen port always holds the mouse (nibbles strobed by register 15
// bit 4 / 5, pin 8), also without a mouse moving and while a joystick on that port is used;
// the other port is the joystick. None: both ports are joysticks, the mouse is ignored.
// Joysticks Swap (joy_swap): MiSTer joystick 1 to port 2 and 2 to port 1; the mouse keeps its port.
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_psg_mouse.sh      (PSG=<file>: another psg.sv)
module psg_mouse_tb;

logic clk = 0, reset = 1;
always #5 clk = ~clk;

cpu_bus_if   cpu_bus(clk, reset);
clock_bus_if clock_bus(clk, clk);
clock u_clock (.clock_bus(clock_bus));
MSX::io_device_t io_device[3];
MSX::sound_t     sound;
wire  [7:0] data;
logic [5:0] joy[2];
logic [24:0] ps2_mouse = '0;
logic  [1:0] mouse_mode = 2'd0;
logic        joy_swap = 1'b0;

dev_psg dut (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_device), .sound(sound),
             .joy(joy), .joy_swap(joy_swap), .kana_layout(2'd0), .ps2_mouse(ps2_mouse), .mouse_mode(mouse_mode),
             .tape_in(1'b0), .rensha(1'b0), .data(data));

logic [15:0] addr = '0;
logic  [7:0] dbo = '0;
logic        iorq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = dbo;
assign cpu_bus.iorq = iorq;  assign cpu_bus.mreq = 1'b0;  assign cpu_bus.m1 = 1'b0;
assign cpu_bus.rd   = rd;    assign cpu_bus.wr   = wr;    assign cpu_bus.req = req;

int errors = 0;

// I/O cycle held for 12 clk (> one 3.58 MHz clock enable period)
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

task automatic set_b(input logic [7:0] v);  // register 15: port B (pins 6/7/8, port select)
    io_write(8'hA0, 8'd15); io_write(8'hA1, v);
endtask

task automatic move(input int dx, input int dy);
    @(negedge clk);
    ps2_mouse = {~ps2_mouse[24], 8'(dy), 8'(dx), 2'b00, 1'(dy < 0), 1'(dx < 0), 4'b0000};
    repeat (2) @(negedge clk);
endtask

// joystick read of a port: pins 8 low, pins 6/7 high, port selected by bit 6
task automatic expect_joy(input string what, input int port, input logic [5:0] exp);
    logic [7:0] v;
    set_b(port == 2 ? 8'h4F : 8'h0F);
    psg_read(8'd14, v);
    if (v[5:0] !== exp) begin errors++; $display("FAIL %s: port %0d reg 14 = %02h, expected %02h", what, port, v[5:0], exp); end
endtask

// mouse protocol on a port: pin 8 high / low / high / low, one nibble after each edge
task automatic read_mouse(input string what, input int port, input logic [7:0] ex, input logic [7:0] ey);
    logic [7:0] xh, xl, yh, yl, lo, hi;
    lo = port == 2 ? 8'h4F : 8'h0F;
    hi = lo | (port == 2 ? 8'h20 : 8'h10);
    set_b(lo); repeat (40000) @(negedge clk);       // > 1.5 ms since the last latch
    set_b(hi); psg_read(8'd14, xh);
    set_b(lo); psg_read(8'd14, xl);
    set_b(hi); psg_read(8'd14, yh);
    set_b(lo); psg_read(8'd14, yl);
    if ({xh[3:0], xl[3:0]} !== ex || {yh[3:0], yl[3:0]} !== ey) begin
        errors++;
        $display("FAIL %s: port %0d X=%02h Y=%02h, expected X=%02h Y=%02h", what, port,
                 {xh[3:0], xl[3:0]}, {yh[3:0], yl[3:0]}, ex, ey);
    end
endtask

initial begin
    for (int i = 0; i < 3; i++)
        io_device[i] = '{mask: 8'hFC, port: 8'hA0, param: 8'h01, mem_ref: 3'd0, device_ref: 3'd0, enable: i == 0};
    joy[0] = '0; joy[1] = '0;
    repeat (4) @(negedge clk); reset = 0;
    io_write(8'hA0, 8'd7); io_write(8'hA1, 8'h80);      // port A input, port B output

    // ---- None (default): both ports joysticks, the mouse is ignored
    move(10, 10);
    expect_joy("default none: port 1 joystick after a mouse move", 1, 6'b111111);
    read_mouse("default none: port 1 read as a mouse gives F F F F", 1, 8'hFF, 8'hFF);
    read_mouse("default none: port 2 read as a mouse gives F F F F", 2, 8'hFF, 8'hFF);

    // ---- Port 2: port 1 joystick, port 2 mouse
    mouse_mode = 2'd1;
    joy[0] = 6'b011000;                                  // up + fire 1 (MiSTer bits 3, 4)
    expect_joy("port 2 mode: joystick 1", 1, 6'b101110);
    joy[0] = '0;
    read_mouse("port 2 mode: mouse at rest, no movement yet", 2, 8'h00, 8'h00);
    move(-8, 6);
    expect_joy("port 2 mode: port 1 stays joystick after a mouse move", 1, 6'b111111);
    read_mouse("port 2 mode: mouse moved", 2, 8'h04, 8'h03);
    joy[1] = 6'b000001;                                  // joystick 2 right: the mouse keeps port 2
    read_mouse("port 2 mode: mouse has priority over joystick 2", 2, 8'h00, 8'h00);
    joy[1] = '0;
    read_mouse("port 1 read as a mouse: joystick, F F F F", 1, 8'hFF, 8'hFF);

    // ---- Port 1: port 1 mouse (also while joystick 1 is used), port 2 joystick
    mouse_mode = 2'd2;
    read_mouse("port 1 mode: mouse at rest", 1, 8'h00, 8'h00);
    joy[0] = 6'b000001;
    move(4, -2);
    read_mouse("port 1 mode: mouse has priority over joystick 1", 1, 8'hFE, 8'hFF);
    joy[0] = '0;
    joy[1] = 6'b010000;                                  // fire 1 on joystick 2
    expect_joy("port 1 mode: port 2 joystick", 2, 6'b101111);
    joy[1] = '0;

    // ---- None: both ports joysticks, the mouse is ignored
    mouse_mode = 2'd0;
    move(10, 10);
    expect_joy("none: port 1 joystick after a mouse move", 1, 6'b111111);
    expect_joy("none: port 2 joystick", 2, 6'b111111);
    read_mouse("none: port 1 read as a mouse gives F F F F", 1, 8'hFF, 8'hFF);
    read_mouse("none: port 2 read as a mouse gives F F F F", 2, 8'hFF, 8'hFF);
    joy[0] = 6'b000010;                                  // left
    expect_joy("none: joystick 1", 1, 6'b111011);
    joy[0] = '0;

    // ---- Joysticks Swap
    joy_swap = 1'b1;
    joy[0] = 6'b000010;                                  // MiSTer 1: left
    joy[1] = 6'b001000;                                  // MiSTer 2: up
    expect_joy("swap, none: port 1 = MiSTer joystick 2", 1, 6'b111110);
    expect_joy("swap, none: port 2 = MiSTer joystick 1", 2, 6'b111011);
    mouse_mode = 2'd1;
    expect_joy("swap, mouse port 2: port 1 = MiSTer joystick 2", 1, 6'b111110);
    read_mouse("swap, mouse port 2: mouse stays in port 2", 2, 8'h00, 8'h00);
    mouse_mode = 2'd2;
    expect_joy("swap, mouse port 1: port 2 = MiSTer joystick 1", 2, 6'b111011);
    read_mouse("swap, mouse port 1: mouse stays in port 1", 1, 8'h00, 8'h00);
    joy[0] = '0; joy[1] = '0;
    joy_swap = 1'b0;

    if (errors == 0) $display("PASS psg_mouse_tb");
    else             $display("FAILED psg_mouse_tb: %0d errors", errors);
    $finish;
end

endmodule
