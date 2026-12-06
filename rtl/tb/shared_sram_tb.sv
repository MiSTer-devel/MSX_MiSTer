// memory_upload: two blocks of a machine with one SRAM (Panasonic FS-A1FM: <sram>8192</sram> in
// slot 3-1 page 1, <shared_memory> and <sram>SHARED</sram> in slot 3-3 pages 0-2).
// The SRAM is allocated and filled once, both blocks point to lookup_SRAM entry 3, the second
// block shows the ROM of the first, and the mapper of the first turns the firmware switch item on.
// Run: wsl.exe -- bash rtl/tb/run_shared_sram.sh <Panasonic_FS-A1FM.msx>
module shared_sram_tb;
localparam int unsigned FW_BASE = MSX::DDR3_FW_PACK;
logic clk = 0;
always #1 clk = ~clk;

// ------------------------------------------------------------------ DDR3 model + ddram
localparam int LAT = 5;
byte unsigned pack[$];
byte unsigned fw[$];

wire  [27:0] ddr3_addr;
wire   [7:0] ddr3_dout;
wire  [63:0] ddr3_dout64;
wire         ddr3_rd, ddr3_ready, ddr3_request;

logic  [7:0] DDRAM_BURSTCNT, DDRAM_BE;
logic [28:0] DDRAM_ADDR;
logic [63:0] DDRAM_DOUT, DDRAM_DIN;
logic        DDRAM_DOUT_READY = 0, DDRAM_RD, DDRAM_WE;
logic        ddr_reset = 1;

ddram ddr (
    .reset(ddr_reset), .DDRAM_CLK(clk), .DDRAM_BUSY(1'b0), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
    .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
    .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE),
    .addr(ddr3_addr), .dout(ddr3_dout), .din(8'h00), .we(1'b0), .rd(ddr3_rd), .ready(ddr3_ready),
    .dout64(ddr3_dout64)
);

logic [28:0] rd_addr;
int          rd_wait = -1;
always_ff @(posedge clk) begin
    DDRAM_DOUT_READY <= 1'b0;
    if (DDRAM_RD) begin rd_addr <= DDRAM_ADDR; rd_wait <= LAT; end
    else if (rd_wait > 0) rd_wait <= rd_wait - 1;
    else if (rd_wait == 0) begin
        for (int b = 0; b < 8; b++) begin
            int unsigned a = {rd_addr[24:0], 3'(b)};
            DDRAM_DOUT[8*b +: 8] <= (a < pack.size()) ? pack[a] :
                                    (a >= FW_BASE && a - FW_BASE < fw.size()) ? fw[a - FW_BASE] : 8'hFF;
        end
        DDRAM_DOUT_READY <= 1'b1;
        rd_wait <= -1;
    end
end

// ------------------------------------------------------------------ DUT
logic        ioctl_download = 0;
logic [15:0] ioctl_index = '0;
logic [26:0] ioctl_addr = '0;
memory_bus_if mem();
MSX::kb_memory_t         kb_upload_memory;
MSX::slot_expander_t     slot_expander[4];
MSX::block_t             slot_layout[64];
MSX::lookup_RAM_t        lookup_RAM[16];
logic              [5:0] layout_id = '0;
MSX::block_t             active_block;
MSX::lookup_RAM_t        active_RAM, main_RAM;

// The tables of the loader into slot_layout / lookup_RAM: a sweep of its read port
task automatic snapshot();
`ifndef OLD_MU
    for (int i = 0; i < 64; i++) begin
        layout_id = 6'(i);
        @(negedge clk);
        slot_layout[i] = active_block;
        lookup_RAM[active_block.ref_ram] = active_RAM;
    end
`endif
endtask
MSX::lookup_SRAM_t       lookup_SRAM[4];
MSX::config_cart_t       cart_conf[2];
MSX::io_device_t         io_device[32][3];
MSX::io_device_mem_ref_t io_memory[8];
MSX::msx_config_t        msx_config;
error_t                  error;
wire                     upload, load_sram, upload_reset, fw_switch;

memory_upload dut (
    .clk(clk), .upload(upload), .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
    .ioctl_addr(ioctl_addr), .rom_eject(1'b0), .reload(1'b0),
    .ddr3_addr(ddr3_addr), .ddr3_rd(ddr3_rd), .ddr3_dout(ddr3_dout), .ddr3_ready(ddr3_ready),
    .ddr3_request(ddr3_request), .memory_bus(mem), .kb_upload_memory(kb_upload_memory),
    .slot_expander(slot_expander),
`ifdef OLD_MU                       // reference revision: the tables as arrays
    .slot_layout(slot_layout), .lookup_RAM(lookup_RAM),
`else
    .layout_id(layout_id), .active_block(active_block), .active_RAM(active_RAM), .main_RAM(main_RAM),
`endif
    .lookup_SRAM(lookup_SRAM), .cart_conf(cart_conf), .io_device(io_device), .io_memory(io_memory),
    .msx_config(msx_config), .load_sram(load_sram), .error(error), .reset(upload_reset),
    .firmware_sw(1'b0), .fw_switch(fw_switch)
);

// System memory model: always ready, writes are recorded
assign mem.sdram_ready = 1'b1;
assign mem.sdram_done  = 1'b1;
assign mem.q           = 8'hFF;
byte unsigned ram[int unsigned];
int unsigned  ram_lo = 32'hFFFF_FFFF, ram_hi = 0;
always_ff @(posedge clk)
    if (mem.ram_cs && !mem.rnw) begin
        ram[mem.addr] = mem.data;
        if (mem.addr < ram_lo) ram_lo = mem.addr;
        if (mem.addr > ram_hi) ram_hi = mem.addr;
    end

// ------------------------------------------------------------------ checks
int errors = 0;

task automatic check(input bit ok, input string what);
    if (!ok) begin errors++; $display("FAIL %s", what); end
endtask

initial begin
    string pack_name;
    int fd, c, ff;
    MSX::block_t own, b, fdc;
    int unsigned rom_a, sram_a;

    if (!$value$plusargs("pack=%s", pack_name)) begin $display("usage: +pack=<Panasonic_FS-A1FM.msx>"); $finish; end
    fd = $fopen(pack_name, "rb");
    if (fd == 0) begin $display("cannot open %s", pack_name); $finish; end
    while ((c = $fgetc(fd)) != -1) pack.push_back(8'(c));
    $fclose(fd);

    cart_conf[0].typ = CART_TYP_ROM;
    cart_conf[1].typ = CART_TYP_ROM;
    repeat (4) @(posedge clk);
    ddr_reset = 0;
    repeat (4) @(posedge clk);

    ioctl_index = 16'd1; ioctl_download = 1;
    @(posedge clk); ioctl_addr = 27'(pack.size());
    @(posedge clk); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
    wait (upload);
    wait (!upload);
    repeat (10) @(posedge clk);
    snapshot();

    check(error == ERR_NONE, "load error");
    own   = slot_layout[{2'd3, 2'd1, 2'd1}];
    fdc   = slot_layout[{2'd3, 2'd2, 2'd1}];
    rom_a = lookup_RAM[own.ref_ram].addr;
    sram_a = lookup_SRAM[3].addr;
    $display("3-1 p1: mapper=%0d ref_ram=%0d ref_sram=%0d ROM addr=%07h size=%05h; SRAM addr=%07h size=%0d kB; 3-2 p1 ROM addr=%07h",
             own.mapper, own.ref_ram, own.ref_sram, rom_a, lookup_RAM[own.ref_ram].size, sram_a, lookup_SRAM[3].size,
             lookup_RAM[fdc.ref_ram].addr);
    check(own.mapper == MAPPER_FSA1FM1 && own.ref_sram == 2'd3, "slot 3-1 page 1: FSA1FM1 with the machine SRAM");
    check(lookup_RAM[own.ref_ram].size == 17'd128, "firmware ROM of 1 MB");
    check(lookup_SRAM[3].size == 16'd8, "SRAM of 8 kB");
    check(sram_a == rom_a + 32'h100000, "SRAM right after the firmware ROM");
    check(lookup_RAM[fdc.ref_ram].addr == sram_a + 32'h2000, "disk ROM right after the SRAM: allocated once");
    ff = 0;
    for (int unsigned i = 0; i < 32'h2000; i++) if (ram.exists(sram_a + i) && ram[sram_a + i] == 8'hFF) ff++;
    check(ff == 'h2000, "SRAM filled with FFh");
    for (int p = 0; p < 4; p++) begin
        b = slot_layout[{2'd3, 2'd3, 2'(p)}];
        $display("3-3 p%0d: mapper=%0d ref_ram=%0d ref_sram=%0d addr=%07h size=%05h ro=%0d", p, b.mapper, b.ref_ram, b.ref_sram,
                 lookup_RAM[b.ref_ram].addr, lookup_RAM[b.ref_ram].size, lookup_RAM[b.ref_ram].ro);
        if (p < 3) begin
            check(b.mapper == MAPPER_FSA1FM2 && b.ref_sram == 2'd3, $sformatf("slot 3-3 page %0d: FSA1FM2 with the machine SRAM", p));
            check(lookup_RAM[b.ref_ram].addr == rom_a && lookup_RAM[b.ref_ram].size == 17'd128 && lookup_RAM[b.ref_ram].ro,
                  $sformatf("slot 3-3 page %0d: the firmware ROM of slot 3-1, read-only", p));
        end else
            check(b.mapper == MAPPER_NONE && b.ref_sram == 2'd0, "slot 3-3 page 3: empty");
    end
    b = slot_layout[{2'd3, 2'd1, 2'd0}];
    check(b.ref_sram == 2'd0, "slot 3-1 page 0 (Sub ROM): no SRAM");
    check(fw_switch === 1'b1, "firmware switch item shown");
    if (errors == 0) $display("PASS %s", pack_name);
    else             $display("FAILED %s: %0d errors", pack_name, errors);
    $finish;
end

endmodule
