// Ren-Sha Turbo against openMSX Autofire / RenShaTurbo (min_ints 47, max_ints 221):
//   dev_rensha_turbo: a clock of 6000 / (221 - speed * 174 / 100) Hz, the signal toggles on each tick;
//   dev_ppi: the signal releases the space key (row 8 bit 0) only;
//   dev_psg: the signal releases trigger A (register 14 bit 4) of the selected joystick port only.
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_rensha_turbo.sh
module rensha_turbo_tb;

localparam int SYSCLK = 12700;      // short ticks: 423 ... 100 clk

logic clk = 0, reset = 1;
always #5 clk = ~clk;

cpu_bus_if   cpu_bus(clk, reset);
clock_bus_if clock_bus(clk, clk);
clock u_clock (.clock_bus(clock_bus));

MSX::io_device_t io_gen[3], io_ppi[3], io_psg[3];
MSX::kb_memory_t kb_mem;
MSX::sound_t     sound;
logic  [2:0] speed = '0;
logic        rs = 0;                // signal into the PPI and the PSG
logic [10:0] ps2_key = '0;
logic  [5:0] joy[2] = '{6'd0, 6'd0};
wire         signal;
wire   [7:0] ppi_data, psg_data;

dev_rensha_turbo #(.sysCLK(SYSCLK)) gen (.clk(clk), .io_device(io_gen), .speed(speed), .signal(signal));
dev_ppi ppi (.cpu_bus(cpu_bus), .io_device(io_ppi), .kb_upload_memory(kb_mem), .ps2_key(ps2_key),
             .rensha(rs), .data(ppi_data));
dev_psg psg (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .io_device(io_psg), .sound(sound),
             .joy(joy), .joy_swap(1'b0), .kana_layout(2'd0), .ps2_mouse(25'd0), .mouse_mode(2'd2),
             .tape_in(1'b0), .rensha(rs), .psg_echo(1'b0), .data(psg_data));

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
    repeat (11) @(negedge clk); last_rd = ppi_data & psg_data; iorq = 0; wr = 0; rd = 0;
    repeat (2) @(negedge clk);
endtask

task automatic chk(input string what, input logic [7:0] got, input logic [7:0] exp);
    if (got !== exp) begin errors++; $display("FAIL %s: %02h (expected %02h)", what, got, exp); end
endtask

task automatic key(input logic [8:0] code, input logic down);
    @(negedge clk); ps2_key = {~ps2_key[10], down, code};
    repeat (4) @(negedge clk);
endtask

task automatic kb_map(input logic [8:0] code, input logic [7:0] pos);
    @(negedge clk); kb_mem.addr = code; kb_mem.data = pos; kb_mem.rq = 1; kb_mem.we = 1;
    @(negedge clk); kb_mem.we = 0; kb_mem.rq = 0;
endtask


task automatic read_row(input int row, output logic [7:0] v);
    io(8'hAA, 8'(row), 1);
    io(8'hA9, 8'h00, 0); v = last_rd;
endtask

task automatic read_joy(input logic port2, output logic [7:0] v);
    io(8'hA0, 8'd15, 1); io(8'hA1, port2 ? 8'h4F : 8'h0F, 1);
    io(8'hA0, 8'd14, 1); io(8'hA2, 8'h00, 0); v = last_rd;
endtask

// clk between two changes of the signal, 0 = no change within the limit
task automatic tick_len(output int n);
    logic s0;
    int   guard = 0;
    s0 = signal;
    while (signal === s0 && guard < 5000) begin @(posedge clk); guard++; end
    if (guard >= 5000) begin n = 0; return; end
    s0 = signal; n = 0;
    while (signal === s0 && n < 5000) begin @(posedge clk); n++; end
endtask

initial begin
    int n, f, sp;
    logic [7:0] v;
    int exp_f[8] = '{0, 30, 34, 40, 49, 61, 81, 127};

    for (int i = 0; i < 3; i++) begin
        io_gen[i] = '{mask: 8'h00, port: 8'h00, param: 8'h00, mem_ref: 3'd0, device_ref: 3'd0, enable: i == 0};
        io_ppi[i] = '{mask: 8'hF8, port: 8'hA8, param: 8'h00, mem_ref: 3'd0, device_ref: 3'd0, enable: i == 0};
        io_psg[i] = '{mask: 8'hF8, port: 8'hA0, param: 8'h01, mem_ref: 3'd0, device_ref: 3'd0, enable: i == 0};
    end
    kb_mem = '{addr: 11'd0, data: 8'hFF, we: 1'b0, rq: 1'b0, chars: 1'b0, chars_valid: 1'b0};
    repeat (4) @(negedge clk); reset = 0;
    repeat (4) @(negedge clk);

    // ---------------------------------------------------------------- generator
    tick_len(n);
    if (n != 0 || signal !== 1'b0) begin errors++; $display("FAIL speed 0: the signal changes"); end
    for (int lv = 1; lv <= 7; lv++) begin
        sp = lv * 100 / 7;                              // openMSX speed setting, 0-100
        f  = 6000 / (221 - sp * 174 / 100);             // Autofire::setClock
        if (f != exp_f[lv]) begin errors++; $display("FAIL level %0d: model %0d Hz, expected %0d", lv, f, exp_f[lv]); end
        speed = 3'(lv);
        tick_len(n);
        tick_len(n);
        if (n != SYSCLK / f) begin errors++; $display("FAIL level %0d: tick %0d clk, expected %0d", lv, n, SYSCLK / f); end
    end
    speed = 3'd0; repeat (2) @(posedge clk);
    if (signal !== 1'b0) begin errors++; $display("FAIL speed 0: the signal stays 1"); end
    speed = 3'd7; io_gen[0].enable = 0;
    tick_len(n);
    if (n != 0 || signal !== 1'b0) begin errors++; $display("FAIL machine without Ren-Sha Turbo: the signal changes"); end

    // ---------------------------------------------------------------- space key (PPI)
    kb_map(9'h029, 8'h80);                              // space: row 8 bit 0
    kb_map(9'h00C, 8'h70);                              // F4: row 7 bit 0
    io(8'hAB, 8'h82, 1);                                // port B input, A and C output
    read_row(8, v); chk("row 8, no key", v, 8'hFF);
    key(9'h029, 1); key(9'h00C, 1);
    rs = 0;
    read_row(8, v); chk("space held, signal 0", v, 8'hFE);
    read_row(7, v); chk("F4 held, signal 0", v, 8'hFE);
    rs = 1;
    read_row(8, v); chk("space held, signal 1", v, 8'hFF);
    read_row(7, v); chk("F4 held, signal 1", v, 8'hFE);
    read_row(0, v); chk("row 0, signal 1", v, 8'hFF);
    rs = 0;
    read_row(8, v); chk("space held, signal 0 again", v, 8'hFE);
    key(9'h029, 0); key(9'h00C, 0);

    // ---------------------------------------------------------------- trigger A (PSG)
    read_joy(0, v); chk("port 1, nothing pressed", v & 8'h3F, 8'h3F);
    joy[0] = 6'b011000;                                 // trigger A and up
    joy[1] = 6'b110000;                                 // trigger A and trigger B
    read_joy(0, v); chk("port 1, signal 0", v & 8'h3F, 8'h2E);
    read_joy(1, v); chk("port 2, signal 0", v & 8'h3F, 8'h0F);
    rs = 1;
    read_joy(0, v); chk("port 1, signal 1", v & 8'h3F, 8'h3E);
    read_joy(1, v); chk("port 2, signal 1", v & 8'h3F, 8'h1F);
    rs = 0;
    read_joy(0, v); chk("port 1, signal 0 again", v & 8'h3F, 8'h2E);

    if (errors == 0) $display("PASS rensha_turbo_tb");
    else             $display("FAILED rensha_turbo_tb: %0d errors", errors);
    $finish;
end

endmodule
