// Word processor mappers against their openMSX models:
//   mapper_bunsetsu (MSXBunsetsu.cc), mapper_tcx200x (MSXToshibaTcx200x.cc) and
//   mapper_skw01 (YamahaSKW01.cc without the font ROM, printer not ready).
// Run: wsl.exe -- bash rtl/msx/msx_slots/tb/run_wp_mappers.sh
module wp_mappers_tb;

logic clk = 0, rst = 1;
always #5 clk = ~clk;

cpu_bus_if        cpu_bus(clk, rst);
MSX::block_info_t block_info;
MSX::mapper_out_t o_bun, o_tcx, o_skw, out;

mapper_bunsetsu bun (.cpu_bus(cpu_bus), .block_info(block_info), .out(o_bun));
mapper_tcx200x  tcx (.cpu_bus(cpu_bus), .block_info(block_info), .out(o_tcx));
mapper_skw01    skw (.cpu_bus(cpu_bus), .block_info(block_info), .out(o_skw));
assign out = MSX::mapper_out_merge(o_bun, MSX::mapper_out_merge(o_tcx, o_skw));

logic [15:0] addr = '0;
logic  [7:0] wdata = '0;
logic        mreq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = wdata;
assign cpu_bus.mreq = mreq;  assign cpu_bus.rd = rd;  assign cpu_bus.wr = wr;
assign cpu_bus.req  = req;   assign cpu_bus.iorq = 1'b0;  assign cpu_bus.m1 = 1'b0;

int errors = 0;

// kind: 0 ROM at offset v, 1 SRAM at offset v, 2 no memory and data v
task automatic rd_exp(input string what, input logic [15:0] a, input int kind, input int v);
    bit ok;
    @(negedge clk); addr = a; mreq = 1; rd = 1; req = 1;
    @(negedge clk); req = 0; #1;
    case (kind)
        0:       ok = out.ram_cs === 1'b1 && out.sram_cs === 1'b0 && out.addr === 27'(v) && out.rnw === 1'b1;
        1:       ok = out.ram_cs === 1'b0 && out.sram_cs === 1'b1 && out.addr === 27'(v) && out.rnw === 1'b1;
        default: ok = out.ram_cs === 1'b0 && out.sram_cs === 1'b0 && out.data === 8'(v);
    endcase
    if (!ok) begin
        errors++;
        $display("FAIL %s: read %04h -> ram_cs %b sram_cs %b addr %07h rnw %b data %02h, expected %s %0h", what, a,
                 out.ram_cs, out.sram_cs, out.addr, out.rnw, out.data, kind == 0 ? "ROM" : kind == 1 ? "SRAM" : "data", v);
    end
    @(negedge clk); mreq = 0; rd = 0;
    @(negedge clk);
endtask

// sram >= 0: the write goes to the SRAM at that offset; -1: no memory is written
task automatic wr_exp(input string what, input logic [15:0] a, input logic [7:0] d, input int sram = -1);
    @(negedge clk); addr = a; wdata = d; mreq = 1; wr = 1; req = 1;
    @(negedge clk); req = 0; #1;
    if (out.ram_cs === 1'b1 || (sram < 0 ? out.sram_cs === 1'b1
                                         : (out.sram_cs !== 1'b1 || out.rnw !== 1'b0 || out.addr !== 27'(sram)))) begin
        errors++;
        $display("FAIL %s: write %04h -> ram_cs %b sram_cs %b addr %07h rnw %b", what, a, out.ram_cs, out.sram_cs, out.addr, out.rnw);
    end
    @(negedge clk); mreq = 0; wr = 0;
    @(negedge clk);
endtask

task automatic do_reset();
    @(negedge clk); rst = 1; repeat (2) @(negedge clk); rst = 0;
endtask

initial begin
    block_info = '0;
    block_info.sram_size = 16'd2;
    repeat (3) @(negedge clk); rst = 0;

    // ---------------------------------------------------------------- Bunsetsu
    block_info.typ = MAPPER_BUNSETSU;
    rd_exp("bun ROM 4000",            16'h4000, 0, 'h0000);
    rd_exp("bun ROM 7FFF",            16'h7FFF, 0, 'h3FFF);
    rd_exp("bun ROM 8000",            16'h8000, 0, 'h4000);
    rd_exp("bun ROM BFFE",            16'hBFFE, 0, 'h7FFE);
    rd_exp("bun page 0",              16'h3FFF, 2, 'hFF);
    rd_exp("bun page 3",              16'hC000, 2, 'hFF);
    rd_exp("bun jisyo 0 after reset", 16'hBFFF, 0, 'h08000);
    rd_exp("bun jisyo increments",    16'hBFFF, 0, 'h08001);
    rd_exp("bun other read: no inc",  16'hBFFE, 0, 'h7FFE);
    rd_exp("bun jisyo 2",             16'hBFFF, 0, 'h08002);
    wr_exp("bun address low",         16'hBFFC, 8'hFE);
    wr_exp("bun address high",        16'hBFFD, 8'hFF);
    wr_exp("bun address bit 16",      16'hBFFE, 8'h01);          // only bit 0 is used
    rd_exp("bun jisyo 1FFFE",         16'hBFFF, 0, 'h27FFE);
    rd_exp("bun jisyo 1FFFF",         16'hBFFF, 0, 'h27FFF);
    rd_exp("bun jisyo wraps",         16'hBFFF, 0, 'h08000);
    wr_exp("bun bit 16 set",          16'hBFFE, 8'h01);
    wr_exp("bun bit 16 cleared",      16'hBFFE, 8'hFE);
    wr_exp("bun low keeps the rest",  16'hBFFC, 8'h34);
    wr_exp("bun high keeps the rest", 16'hBFFD, 8'h12);
    rd_exp("bun jisyo 01234",         16'hBFFF, 0, 'h09234);
    wr_exp("bun 7FFC is not a reg",   16'h7FFC, 8'h00);
    wr_exp("bun BFFF write ignored",  16'hBFFF, 8'h00);
    rd_exp("bun jisyo 01235",         16'hBFFF, 0, 'h09235);
    do_reset();
    rd_exp("bun reset: jisyo 0",      16'hBFFF, 0, 'h08000);

    // ---------------------------------------------------------------- Toshiba TCX-200x
    block_info.typ = MAPPER_TCX200X;
    rd_exp("tcx RS-232C ROM 4000",    16'h4000, 0, 'h0000);
    rd_exp("tcx RS-232C ROM 7FFE",    16'h7FFE, 0, 'h3FFE);
    rd_exp("tcx control after reset", 16'h7FFF, 2, 'h80);
    rd_exp("tcx segment 0",           16'h8000, 0, 'h04000);
    rd_exp("tcx segment 0 end",       16'hBFFF, 0, 'h07FFF);
    rd_exp("tcx page 0",              16'h0000, 2, 'hFF);
    rd_exp("tcx page 3",              16'hFFFF, 2, 'hFF);
    wr_exp("tcx control = FF",        16'h7FFF, 8'hFF);
    rd_exp("tcx control reads E3",    16'h7FFF, 2, 'hE3);
    rd_exp("tcx SRAM 8000",           16'h8000, 1, 'h000);
    rd_exp("tcx SRAM mirrored",       16'hBFFF, 1, 'h7FF);
    wr_exp("tcx SRAM write",          16'h8805, 8'h5A, 'h005);
    wr_exp("tcx control = 02",        16'h7FFF, 8'h02);
    rd_exp("tcx segment 2",           16'h9234, 0, 'h0D234);
    wr_exp("tcx ROM write ignored",   16'h8000, 8'h00);
    wr_exp("tcx control = 23",        16'h7FFF, 8'h23);          // one SRAM bit: still ROM
    rd_exp("tcx control reads A3",    16'h7FFF, 2, 'hA3);
    rd_exp("tcx segment 3",           16'h8000, 0, 'h10000);
    wr_exp("tcx control = 41",        16'h7FFF, 8'h41);
    rd_exp("tcx segment 1",           16'hBFFF, 0, 'h0BFFF);
    wr_exp("tcx 7FFE is not a reg",   16'h7FFE, 8'h60);
    rd_exp("tcx control still C1",    16'h7FFF, 2, 'hC1);
    do_reset();
    rd_exp("tcx reset: control",      16'h7FFF, 2, 'h80);
    rd_exp("tcx reset: segment 0",    16'h8000, 0, 'h04000);

    // ---------------------------------------------------------------- Yamaha SKW-01
    block_info.typ = MAPPER_SKW01;
    rd_exp("skw main ROM 0000",       16'h0000, 0, 'h0000);
    rd_exp("skw main ROM 7FBF",       16'h7FBF, 0, 'h7FBF);
    rd_exp("skw main ROM BFFF",       16'hBFFF, 0, 'hBFFF);
    rd_exp("skw page 3",              16'hC000, 2, 'hFF);
    rd_exp("skw font ready: ROM 00",  16'h7FC0, 0, 'h7FC0);
    rd_exp("skw font data: ROM 00",   16'h7FC7, 0, 'h7FC7);
    rd_exp("skw 7FC8 reads FF",       16'h7FC8, 2, 'hFF);
    rd_exp("skw 7FC9 reads FF",       16'h7FC9, 2, 'hFF);
    rd_exp("skw printer not ready",   16'h7FCC, 2, 'hFF);
    rd_exp("skw 7FCD: ROM",           16'h7FCD, 0, 'h7FCD);
    rd_exp("skw data ROM 0000",       16'h7FCA, 0, 'h0C000);
    rd_exp("skw no increment",        16'h7FCB, 0, 'h0C000);
    wr_exp("skw data address low",    16'h7FC8, 8'h34);
    wr_exp("skw data address high",   16'h7FC9, 8'h72);
    rd_exp("skw data ROM 7234",       16'h7FCA, 0, 'h13234);
    wr_exp("skw data ROM write",      16'h7FCA, 8'h00);
    wr_exp("skw font address write",  16'h7FC1, 8'hFF);
    rd_exp("skw data ROM 7234 again", 16'h7FCB, 0, 'h13234);
    wr_exp("skw data address high",   16'h7FC9, 8'hFA);          // bit 15: SRAM
    rd_exp("skw SRAM 234",            16'h7FCA, 1, 'h234);
    wr_exp("skw SRAM write",          16'h7FCB, 8'hA5, 'h234);
    wr_exp("skw printer writes",      16'h7FCC, 8'h01);
    wr_exp("skw printer data",        16'h7FCE, 8'h41);
    rd_exp("skw SRAM 234 again",      16'h7FCB, 1, 'h234);
    do_reset();
    rd_exp("skw reset: data ROM 0",   16'h7FCA, 0, 'h0C000);

    block_info.typ = MAPPER_OFFSET;
    rd_exp("other mapper: none",      16'hBFFF, 2, 'hFF);
    rd_exp("other mapper: none",      16'h7FFF, 2, 'hFF);

    if (errors == 0) $display("PASS wp_mappers_tb");
    else             $display("FAILED wp_mappers_tb: %0d errors", errors);
    $finish;
end

endmodule
