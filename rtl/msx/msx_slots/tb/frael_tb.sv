// mapper_frael against openMSX FraelSwitchableROM (Frael Bruc 100): port 90h bit 7 = 0 BIOS,
// 1 firmware; firmware read as firmwareRom[addr & (size - 1)]. Pack ROM: BIOS 32 KB, then the
// firmware (16 or 32 KB). Read only, pages 0-1.
// Run: wsl.exe -- bash rtl/msx/msx_slots/tb/run_frael.sh [alt_frael.sv]
module frael_tb;

logic clk = 0, rst = 1;
always #5 clk = ~clk;

cpu_bus_if        cpu_bus(clk, rst);
MSX::block_info_t block_info;
MSX::mapper_out_t out;
logic [7:0]       port90 = '0;

mapper_frael dut (.cpu_bus(cpu_bus), .block_info(block_info), .out(out), .data_to_mapper(port90));

logic [15:0] addr = '0;
logic        mreq = 0, rd = 0, wr = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = 8'h00;
assign cpu_bus.mreq = mreq;  assign cpu_bus.rd = rd;  assign cpu_bus.wr = wr;
assign cpu_bus.req  = wr;    assign cpu_bus.iorq = 1'b0;  assign cpu_bus.m1 = 1'b0;

int errors = 0;

// expected < 0: no ROM access (FFh)
task automatic expect_rd(input string what, input logic [15:0] a, input int expected, input logic write = 0);
    @(negedge clk); addr = a; block_info.offset_ram = a[15:14]; mreq = 1; rd = !write; wr = write; #1;
    if (expected < 0 ? out.ram_cs !== 1'b0
                     : (out.ram_cs !== 1'b1 || out.addr !== 27'(expected) || out.rnw !== 1'b1)) begin
        errors++; $display("FAIL %s: port 90h %02h %s %04h -> ram_cs %b addr %07h, expected %s", what, port90,
                           write ? "write" : "read", a, out.ram_cs, out.addr,
                           expected < 0 ? "none" : $sformatf("%05h", expected));
    end
    @(negedge clk); mreq = 0; rd = 0; wr = 0;
endtask

initial begin
    block_info = '0;
    block_info.typ      = MAPPER_FRAEL;
    block_info.rom_size = 25'h10000;                     // BIOS 32 KB + firmware 32 KB
    repeat (3) @(negedge clk); rst = 0;

    port90 = 8'h00;
    expect_rd("BIOS 0000",              16'h0000, 'h00000);
    expect_rd("BIOS 7FFF",              16'h7FFF, 'h07FFF);
    port90 = 8'h7F;                                      // other bits (printer strobe) do not switch
    expect_rd("bit 7 = 0: BIOS",        16'h1234, 'h01234);
    port90 = 8'h80;
    expect_rd("firmware 0000",          16'h0000, 'h08000);
    expect_rd("firmware 7FFF",          16'h7FFF, 'h0FFFF);
    expect_rd("write: no access",       16'h0000, -1, 1'b1);

    block_info.rom_size = 25'h0C000;                     // 16 KB firmware (8 KB repeated by the pack)
    expect_rd("16 KB firmware 0000",    16'h0000, 'h08000);
    expect_rd("16 KB firmware 4000",    16'h4000, 'h08000);
    expect_rd("16 KB firmware 6123",    16'h6123, 'h0A123);
    port90 = 8'h00;
    expect_rd("16 KB: BIOS 4000",       16'h4000, 'h04000);

    block_info.rom_size = 25'h08000;                     // no firmware in the pack
    port90 = 8'h80;
    expect_rd("no firmware: none",      16'h0000, -1);

    block_info.rom_size = 25'h10000;
    block_info.typ      = MAPPER_OFFSET;
    expect_rd("other mapper: none",     16'h0000, -1);

    if (errors == 0) $display("PASS frael_tb");
    else             $display("FAILED frael_tb: %0d errors", errors);
    $finish;
end

endmodule
