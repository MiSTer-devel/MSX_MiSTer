// memory_upload: the disk ROM and the FDC registers of a machine pack in every page of the FDC
// slot that openMSX maps them to (registers outside page 1: National, Sony, Philips, TC8566AF;
// ROM outside page 1: Canon V-30F, upper 8 KB in pages 0 and 2).
// +slot=<s> +sub=<ss>: the FDC block; +rom=<mask>: pages with the same ROM view as page +romref
// (default 1); +dev=<mask>: pages with the FDC device of page 1; +own=<mask>: pages with their own
// memory (not checked against +romref, only mapper != NONE); +high=<mask>: pages showing their
// memory only in the upper 8 KB (OFFSET mapper_param[0]); +none=<mask>: pages without memory;
// +xdev=<slot*16 + subslot*4 + page>: a block of another slot with its own memory and the FDC
// device of page 1 (Victor HC-90A / HC-95A: registers also in slot 0-1).
// Run: wsl.exe -- bash rtl/tb/run_fdc_pages.sh  (packs and expectations in the script)
module fdc_pages_tb;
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
wire                     upload, load_sram, upload_reset;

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
    .msx_config(msx_config), .load_sram(load_sram), .error(error), .reset(upload_reset)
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

function automatic int unsigned page_addr(input int s, input int ss, input int p);
    MSX::block_t b = slot_layout[{2'(s), 2'(ss), 2'(p)}];
    return lookup_RAM[b.ref_ram].addr + 32'(b.offset_ram) * 16384;
endfunction

function automatic int unsigned bits(input string name, input int unsigned dflt);
    int unsigned v = dflt;
    void'($value$plusargs({name, "=%d"}, v));
    return v;
endfunction

initial begin
    string pack_name;
    int fd, c;
    int unsigned s, ss, rom, dev, own, romref, high, none, xdev;
    MSX::block_t b, r, d1;

    if (!$value$plusargs("pack=%s", pack_name)) begin
        $display("usage: +pack=<file.msx> +slot=s +sub=ss +rom=mask +dev=mask [+own +high +none=mask +romref=p]"); $finish;
    end
    s = bits("slot", 3); ss = bits("sub", 0); rom = bits("rom", 0); dev = bits("dev", 0);
    own = bits("own", 0); romref = bits("romref", 1); high = bits("high", 0); none = bits("none", 0);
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

    if (error != ERR_NONE) begin errors++; $display("FAIL error %0d", error); end
    r  = slot_layout[{2'(s), 2'(ss), 2'(romref)}];
    d1 = slot_layout[{2'(s), 2'(ss), 2'd1}];
    for (int p = 0; p < 4; p++) begin
        b = slot_layout[{2'(s), 2'(ss), 2'(p)}];
        $display("%0d-%0d p%0d: mapper=%0d param=%0d ref_ram=%0d offset=%0d dev_ref=%0d addr=%07h size=%05h",
                 s, ss, p, b.mapper, b.mapper_param, b.ref_ram, b.offset_ram, b.device_ref,
                 page_addr(s, ss, p), lookup_RAM[b.ref_ram].size);
        if (own[p] && b.mapper == MAPPER_NONE) begin
            errors++; $display("FAIL page %0d: no memory", p);
        end
        if (none[p] && b.mapper != MAPPER_NONE) begin
            errors++; $display("FAIL page %0d: memory, expected none", p);
        end
        if (high[p] && (b.mapper != MAPPER_OFFSET || !b.mapper_param[0])) begin
            errors++; $display("FAIL page %0d: not the upper 8 KB (OFFSET param 1)", p);
        end
        if (rom[p] && (b.mapper !== r.mapper || b.mapper_param !== r.mapper_param || b.ref_ram !== r.ref_ram
                       || b.offset_ram !== r.offset_ram || r.mapper == MAPPER_NONE)) begin
            errors++; $display("FAIL page %0d: not the ROM view of page %0d", p, romref);
        end
        if (dev[p] && (b.device_ref !== d1.device_ref || d1.device_ref == '0)) begin
            errors++; $display("FAIL page %0d: not the FDC device of page 1 (dev_ref %0d)", p, d1.device_ref);
        end
    end
    if ($value$plusargs("xdev=%d", xdev)) begin
        b = slot_layout[6'(xdev)];
        $display("%0d-%0d p%0d: mapper=%0d ref_ram=%0d dev_ref=%0d", xdev[5:4], xdev[3:2], xdev[1:0], b.mapper, b.ref_ram, b.device_ref);
        if (b.device_ref !== d1.device_ref || d1.device_ref == '0 || b.mapper == MAPPER_NONE || b.ref_ram === d1.ref_ram) begin
            errors++; $display("FAIL block %0d-%0d page %0d: not its own memory with the FDC device (dev_ref %0d)", xdev[5:4], xdev[3:2], xdev[1:0], d1.device_ref);
        end
    end
    if (errors == 0) $display("PASS %s", pack_name);
    else             $display("FAILED %s: %0d errors", pack_name, errors);
    $finish;
end

endmodule
