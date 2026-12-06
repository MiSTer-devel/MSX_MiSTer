// memory_upload: power-on content of the RAM blocks. The pack is built here: one RAM block per
// case, legacy patterns 1-5 (p1) and the generic fill (p2 bit 1: p1 = byte, p3/p4 = mask of
// the address bits whose parity inverts the byte).
// Run: wsl.exe -- bash rtl/tb/run_ram_fill.sh   (OLD=<git rev>: memory_upload.sv of that revision)
module ram_fill_tb;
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

typedef struct {
    int unsigned s, ss, pages;      // position, size in pages
    bit          half;              // 8 kB in the upper half of the page
    bit          gen;               // generic fill record
    int unsigned p1, mask;          // legacy: p1 = pattern; generic: p1 = byte, mask
    int unsigned fill, emask;       // expected byte and mask
    string       name;
} case_t;
case_t cases[$];

function automatic void add(input int unsigned s, ss, pages, input bit half, gen,
                            input int unsigned p1, mask, fill, emask, input string name);
    case_t c;
    c.s = s; c.ss = ss; c.pages = pages; c.half = half; c.gen = gen; c.p1 = p1; c.mask = mask;
    c.fill = fill; c.emask = emask; c.name = name;
    cases.push_back(c);
endfunction

function automatic void rec(input byte unsigned b0, b1, b2, b3, b4, b5, b6, b7);
    pack.push_back(b0); pack.push_back(b1); pack.push_back(b2); pack.push_back(b3);
    pack.push_back(b4); pack.push_back(b5); pack.push_back(b6); pack.push_back(b7);
endfunction

initial begin
    MSX::block_t b;
    int unsigned base, n, bad;

    //  s ss pages half gen   p1    mask     fill  emask
    add(0, 0, 1, 0, 0, 'h01, 'h0000, 'hFF, 'h0000, "pattern 1: FF");
    add(0, 1, 1, 0, 0, 'h02, 'h0000, 'h00, 'h0000, "pattern 2: 00");
    add(0, 2, 1, 0, 0, 'h03, 'h0000, 'hFF, 'h0102, "pattern 3: FF FF 00 00, inverted every 256");
    add(0, 3, 1, 0, 0, 'h04, 'h0000, 'h00, 'h0101, "pattern 4: 00 FF, inverted every 256");
    add(1, 0, 1, 0, 0, 'h05, 'h0000, 'h00, 'h0080, "pattern 5: 128 x 00, 128 x FF");
    add(1, 1, 1, 0, 1, 'h00, 'h0001, 'h00, 'h0001, "fill 00 mask 0001");
    add(1, 2, 1, 0, 1, 'hFF, 'h0005, 'hFF, 'h0005, "fill FF mask 0005");
    add(1, 3, 1, 0, 1, 'h00, 'h0006, 'h00, 'h0006, "fill 00 mask 0006");
    add(2, 0, 1, 0, 1, 'hF0, 'h0040, 'hF0, 'h0040, "fill F0 mask 0040");
    add(2, 1, 1, 0, 1, 'h00, 'h0800, 'h00, 'h0800, "fill 00 mask 0800");
    add(2, 2, 1, 1, 1, 'h00, 'h0010, 'h00, 'h0010, "fill 00 mask 0010, 8 kB block");
    add(2, 3, 1, 0, 1, 'h55, 'h0000, 'h55, 'h0000, "fill 55 mask 0000");
    add(3, 0, 4, 0, 1, 'hFF, 'h4140, 'hFF, 'h4140, "fill FF mask 4140, 64 kB");
    add(3, 1, 4, 0, 1, 'hFF, 'h8001, 'hFF, 'h8001, "fill FF mask 8001, 64 kB");

    rec("M", "S", "x", 8'h08, 0, 0, 0, 0);
    foreach (cases[i])
        rec(8'h00, 8'({2'(cases[i].s), 2'(cases[i].ss), 2'd0, 2'(cases[i].pages - 1)}), 8'h00,
            8'(cases[i].pages), 8'(cases[i].p1), 8'({cases[i].gen, cases[i].half}),
            8'(cases[i].mask), 8'(cases[i].mask >> 8));
    // the loader does not read a record that ends at the very end of the file (real packs
    // end with the keyboard layout): an ID record closes the list
    rec(8'h05, 8'h00, "R", "A", "M", "T", "B", 8'h00);

    cart_conf[0].typ = CART_TYP_ROM;
    cart_conf[1].typ = CART_TYP_ROM;
    repeat (4) @(posedge clk);
    ddr_reset = 0;
    repeat (4) @(posedge clk);

    ioctl_index = 16'd1; ioctl_download = 1;
    @(posedge clk); ioctl_addr = 27'(pack.size());
    @(posedge clk); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
    for (int t = 0; t < 4_000_000 && !upload; t++) @(posedge clk);
    for (int t = 0; t < 4_000_000 && upload; t++) @(posedge clk);
    if (upload) begin errors++; $display("FAIL the load did not finish"); end
    repeat (10) @(posedge clk);
    snapshot();

    if (error != ERR_NONE) begin errors++; $display("FAIL error %0d", error); end
    foreach (cases[i]) begin
        b = slot_layout[{2'(cases[i].s), 2'(cases[i].ss), 2'd0}];
        base = lookup_RAM[b.ref_ram].addr;
        n = cases[i].half ? 8192 : cases[i].pages * 16384;
        bad = 0;
        if (b.mapper == MAPPER_NONE) begin
            errors++; $display("FAIL %s: no memory in %0d-%0d", cases[i].name, cases[i].s, cases[i].ss); continue;
        end
        for (int unsigned k = 0; k < n; k++) begin
            byte unsigned want = 8'(cases[i].fill) ^ {8{^(k & cases[i].emask)}};
            if (!ram.exists(base + k) || ram[base + k] !== want) begin
                if (bad < 3) $display("  %s: byte %0d = %02h, expected %02h", cases[i].name, k,
                                      ram.exists(base + k) ? ram[base + k] : 8'hxx, want);
                bad++;
            end
        end
        if (bad != 0) begin errors++; $display("FAIL %s: %0d of %0d bytes differ", cases[i].name, bad, n); end
        else $display("ok   %s", cases[i].name);
    end
    if (errors == 0) $display("PASS ram_fill_tb");
    else             $display("FAILED ram_fill_tb: %0d errors", errors);
    $finish;
end

endmodule
