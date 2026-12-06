// dev_kanji12 against openMSX MSXKanji12: switched I/O device F7h, address = 800h +
// (row * 192 + column) * 18 from ports 47h / 48h, port 49h reads the font and increments the
// address, outside the ROM FFh; the other register is taken from the address (model below).
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_kanji12.sh [alt_kanji12.sv]
module kanji12_tb;

logic clk = 0, rst = 1;
always #5 clk = ~clk;

cpu_bus_if cpu_bus(clk, rst);
MSX::io_device_t         io_device[3];
MSX::io_device_mem_ref_t io_memory[8];
wire         ram_cs;
wire  [26:0] ram_addr;
wire   [7:0] data;

dev_kanji12 dut (.cpu_bus(cpu_bus), .io_device(io_device), .io_memory(io_memory),
                 .data(data), .ram_cs(ram_cs), .ram_addr(ram_addr));

logic [15:0] addr = '0;
logic  [7:0] dbo = '0;
logic        iorq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = dbo;
assign cpu_bus.iorq = iorq;  assign cpu_bus.mreq = 1'b0;  assign cpu_bus.m1 = 1'b0;
assign cpu_bus.rd   = rd;    assign cpu_bus.wr   = wr;    assign cpu_bus.req = req;

localparam logic [26:0] BASE = 27'h0444000;
localparam int unsigned ROM_SIZE = 32'h40000;       // 256 kB
int errors = 0;

// openMSX model
int unsigned m_addr = 0;
function automatic void m_write(input int port, input int unsigned v);
    int unsigned row, col;
    if (port == 7) begin
        row = v; col = ((m_addr - 32'h800) / 18) % 192;
        m_addr = 32'h800 + (row * 192 + col) * 18;
    end else if (port == 8) begin
        row = ((m_addr - 32'h800) / (18 * 192)) & 255; col = v;
        m_addr = 32'h800 + (row * 192 + col) * 18;
    end
endfunction

task automatic io_write(input logic [7:0] port, input logic [7:0] d);
    @(negedge clk); addr = {8'h00, port}; dbo = d; iorq = 1; wr = 1; req = 1;
    @(negedge clk); req = 0;
    @(negedge clk); iorq = 0; wr = 0;
endtask

// I/O read held for 3 clk (as a CPU cycle); the memory request appears during it
task automatic io_read(input string what, input logic [7:0] port, input logic exp_cs, input logic [26:0] exp_addr,
                       input logic [7:0] exp_data = 8'hFF);
    logic seen = 0;
    logic [26:0] got = '1;
    logic  [7:0] d = 8'hFF;
    @(negedge clk); addr = {8'h00, port}; iorq = 1; rd = 1; req = 1;
    @(negedge clk); req = 0;
    for (int i = 0; i < 2; i++) begin
        if (ram_cs) begin seen = 1; got = ram_addr; end
        d = data;
        @(negedge clk);
    end
    iorq = 0; rd = 0;
    if (seen !== exp_cs || (exp_cs && got !== exp_addr) || d !== exp_data) begin
        errors++;
        $display("FAIL %s: ram_cs=%b addr=%07h data=%02h (expected cs=%b addr=%07h data=%02h)", what, seen, got, d, exp_cs, exp_addr, exp_data);
    end
endtask

// a font read checked against the model
task automatic font_read(input string what);
    io_read(what, 8'h49, m_addr < ROM_SIZE, BASE + 27'(m_addr));
    m_addr++;
endtask

task automatic do_reset();
    @(negedge clk); rst = 1; @(negedge clk); rst = 0; m_addr = 0;
endtask

initial begin
    int unsigned v, row;
    for (int i = 0; i < 3; i++)
        io_device[i] = '{mask: 8'hF0, port: 8'h40, param: 8'h00, mem_ref: 3'd0, device_ref: 3'd0, enable: i == 0};
    for (int i = 0; i < 8; i++) io_memory[i] = '{memory: BASE, memory_size: 8'd16};
    repeat (3) @(negedge clk); rst = 0;

    // not selected: nothing answers, writes are ignored
    io_read("not selected: 40h",        8'h40, 0, '1);
    io_read("not selected: 49h",        8'h49, 0, '1);
    io_write(8'h47, 8'h05);
    io_write(8'h40, 8'h08);                             // another device (Matsushita)
    io_read("other device: 49h",        8'h49, 0, '1);
    io_write(8'h48, 8'h05);

    io_write(8'h40, 8'hF7);
    io_read("selected: 40h = 08h",      8'h40, 0, '1, 8'h08);
    io_read("selected: 41h = 08h",      8'h41, 0, '1, 8'h08);
    io_read("selected: 42h = FFh",      8'h42, 0, '1);
    io_read("selected: 47h = FFh",      8'h47, 0, '1);
    font_read("after reset: address 0");
    font_read("after reset: address 1");

    // row and column, a whole character and into the next one
    io_write(8'h47, 8'h03); m_write(7, 3);
    io_write(8'h48, 8'h11); m_write(8, 'h11);
    if (m_addr != 32'h800 + (3 * 192 + 17) * 18) begin errors++; $display("FAIL model address %0h", m_addr); end
    for (int i = 0; i < 40; i++) font_read($sformatf("character byte %0d", i));
    io_write(8'h47, 8'h04); m_write(7, 4);              // column kept from the address (two characters further)
    font_read("row write keeps the column");
    io_write(8'h48, 8'h00); m_write(8, 0);
    font_read("column write keeps the row");
    io_write(8'h42, 8'hFF);                             // unknown register
    io_write(8'h49, 8'hFF);
    font_read("other writes ignored");

    // end of a row of characters: column 191 -> 0, next row
    io_write(8'h47, 8'h07); m_write(7, 7);
    io_write(8'h48, 8'hBF); m_write(8, 'hBF);
    for (int i = 0; i < 20; i++) font_read($sformatf("column 191 byte %0d", i));
    io_write(8'h47, 8'h09); m_write(7, 9);
    font_read("column 0 after the wrap");
    io_write(8'h47, 8'h07); m_write(7, 7);
    io_write(8'h48, 8'hBF); m_write(8, 'hBF);
    for (int i = 0; i < 20; i++) font_read($sformatf("column 191 byte %0d", i));
    io_write(8'h48, 8'h02); m_write(8, 2);
    font_read("row 8 after the wrap");

    // column 192-255: the next row
    io_write(8'h47, 8'h02); m_write(7, 2);
    io_write(8'h48, 8'hC5); m_write(8, 'hC5);
    font_read("column C5h");
    io_write(8'h47, 8'h0A); m_write(7, 10);
    font_read("column C5h: column 5 kept");
    io_write(8'h47, 8'h02); m_write(7, 2);
    io_write(8'h48, 8'hFF); m_write(8, 'hFF);
    io_write(8'h48, 8'h01); m_write(8, 1);
    font_read("column FFh: row 3 kept");

    // outside the ROM
    io_write(8'h47, 8'hF0); m_write(7, 'hF0);
    font_read("row F0h: outside the ROM");
    io_write(8'h47, 8'h4B); m_write(7, 'h4B);           // 800h + 75 * 3456 = 3F800h, the end of 256 kB
    io_write(8'h48, 8'h70); m_write(8, 'h70);           // + 112 * 18 = 3FFE0h
    for (int i = 0; i < 40; i++) font_read($sformatf("end of the ROM byte %0d", i));

    // random rows / columns / reads
    io_write(8'h47, 8'h00); m_write(7, 0);
    io_write(8'h48, 8'h00); m_write(8, 0);
    for (int n = 0; n < 3000; n++) begin
        case ($urandom_range(0, 9))
            0: begin
                v = $urandom_range(0, 9) == 0 ? $urandom_range(0, 255) : $urandom_range(0, 80);
                io_write(8'h47, 8'(v)); m_write(7, v);
            end
            1: begin
                row = ((m_addr - 32'h800) / (18 * 192)) & 255;
                v = $urandom_range(0, row == 255 ? 191 : 255);
                io_write(8'h48, 8'(v)); m_write(8, v);
            end
            default: font_read($sformatf("random %0d", n));
        endcase
    end

    // deselect, reset
    io_write(8'h40, 8'hFE);
    io_read("deselected: 49h",          8'h49, 0, '1);
    io_read("deselected: 40h",          8'h40, 0, '1);
    io_write(8'h40, 8'hF7);
    font_read("selected again: address kept");
    do_reset();
    io_read("reset: not selected",      8'h40, 0, '1);
    io_write(8'h40, 8'hF7);
    font_read("reset: address 0");

    // disabled device
    io_device[0].enable = 0;
    io_read("disabled: 40h",            8'h40, 0, '1);
    io_read("disabled: 49h",            8'h49, 0, '1);

    if (errors == 0) $display("PASS kanji12_tb");
    else             $display("FAILED kanji12_tb: %0d errors", errors);
    $finish;
end

endmodule
