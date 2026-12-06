// mapper_msxmusic_wx against openMSX MSXMusicWX (Panasonic FS-A1WX / FS-A1WSX):
// 7FF0h-7FFFh read control | FCh, write control = value & 3; control bit 0 = 1 hides the ROM
// (FFh); reset control = 0. ROM 16 KB in page 1, never written.
// Run: wsl.exe -- bash rtl/msx/msx_slots/tb/run_msxmusic_wx.sh [alt_msxmusic_wx.sv]
module msxmusic_wx_tb;

logic clk = 0, rst = 1;
always #5 clk = ~clk;

cpu_bus_if        cpu_bus(clk, rst);
MSX::block_info_t block_info;
MSX::mapper_out_t out;

mapper_msxmusic_wx dut (.cpu_bus(cpu_bus), .block_info(block_info), .out(out));

logic [15:0] addr = '0;
logic  [7:0] wdata = '0;
logic        mreq = 0, rd = 0, wr = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = wdata;
assign cpu_bus.mreq = mreq;  assign cpu_bus.rd = rd;  assign cpu_bus.wr = wr;
assign cpu_bus.req  = wr;    assign cpu_bus.iorq = 1'b0;  assign cpu_bus.m1 = 1'b0;

int errors = 0;

// rom >= 0: ROM read at that offset; rom < 0: no ROM access, the mapper drives data
task automatic expect_rd(input string what, input logic [15:0] a, input int rom, input logic [7:0] data = 8'hFF);
    @(negedge clk); addr = a; block_info.offset_ram = a[15:14] - 2'd1; mreq = 1; rd = 1; #1;
    if (rom >= 0 ? (out.ram_cs !== 1'b1 || out.addr !== 27'(rom) || out.rnw !== 1'b1)
                 : (out.ram_cs !== 1'b0 || out.data !== data)) begin
        errors++; $display("FAIL %s: read %04h -> ram_cs %b addr %07h data %02h, expected %s", what, a,
                           out.ram_cs, out.addr, out.data,
                           rom >= 0 ? $sformatf("ROM %04h", rom) : $sformatf("data %02h", data));
    end
    @(negedge clk); mreq = 0; rd = 0;
endtask

task automatic write(input logic [15:0] a, input logic [7:0] d);
    @(negedge clk); addr = a; block_info.offset_ram = a[15:14] - 2'd1; wdata = d; mreq = 1; wr = 1; #1;
    if (out.ram_cs === 1'b1 && out.rnw === 1'b0) begin
        errors++; $display("FAIL write %04h: written into the ROM", a);
    end
    @(negedge clk); mreq = 0; wr = 0;
endtask

initial begin
    block_info = '0;
    block_info.typ      = MAPPER_MSXMUSIC_WX;
    block_info.rom_size = 25'h4000;
    repeat (3) @(negedge clk); rst = 0;

    expect_rd("reset: ROM 4000",        16'h4000, 'h0000);
    expect_rd("reset: ROM 7FEF",        16'h7FEF, 'h3FEF);
    expect_rd("reset: control 7FF0",    16'h7FF0, -1, 8'hFC);
    expect_rd("reset: control 7FFF",    16'h7FFF, -1, 8'hFC);

    write(16'h7FF5, 8'hFF);                              // control = 3
    expect_rd("control 3 read",         16'h7FF0, -1, 8'hFF);
    expect_rd("bit 0: ROM hidden",      16'h4000, -1, 8'hFF);
    write(16'h7FF0, 8'h02);                              // control = 2
    expect_rd("control 2 read",         16'h7FF3, -1, 8'hFE);
    expect_rd("bit 0 = 0: ROM",         16'h5123, 'h1123);
    write(16'h7FFF, 8'h01);                              // control = 1
    expect_rd("control 1 read",         16'h7FF8, -1, 8'hFD);
    write(16'h4000, 8'h00);                              // outside the register: ignored
    write(16'h7FEF, 8'h00);
    expect_rd("other writes ignored",   16'h7FF0, -1, 8'hFD);
    expect_rd("still hidden",           16'h6000, -1, 8'hFF);

    @(negedge clk); rst = 1; repeat (2) @(negedge clk); rst = 0;
    expect_rd("reset clears control",   16'h7FF0, -1, 8'hFC);
    expect_rd("reset shows the ROM",    16'h4000, 'h0000);

    block_info.typ = MAPPER_OFFSET;
    expect_rd("other mapper: none",     16'h7FF0, -1, 8'hFF);

    if (errors == 0) $display("PASS msxmusic_wx_tb");
    else             $display("FAILED msxmusic_wx_tb: %0d errors", errors);
    $finish;
end

endmodule
