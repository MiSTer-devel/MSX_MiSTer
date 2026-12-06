// Keyboard tables from the machine pack: memory_upload loads the positional table and the
// character table (record KEYBOARD_CHARS) into the memories of keyboard.sv.
//   - pack with a character table: both memories hold the tables, chars_valid is set
//   - pack without one (C-BIOS, 1chipMSX) loaded after it: chars_valid is cleared, no error
//   - the first pack again: the table is back
//   wsl.exe -- bash rtl/tb/run_kbd_upload.sh <Philips_NMS_8245.msx> <CART_FW_EN.msx> <pack without a table>
`timescale 1ns/1ps

module kbd_upload_tb;

logic clk = 0;
always #1 clk = ~clk;

// ------------------------------------------------------------------ DDR3 model + ddram
localparam int LAT = 2;
localparam int unsigned ROM_A_ADDR = MSX::DDR3_ROM_A, DB_ADDR = MSX::DDR3_DB, FW_ADDR = MSX::DDR3_FW_PACK;
byte unsigned pack[$], fw[$], rom[$], db[$];

wire  [27:0] ddr3_addr;
wire   [7:0] ddr3_dout;
wire         ddr3_rd, ddr3_ready, ddr3_request;
wire  [28:0] DDRAM_ADDR;
wire         DDRAM_RD;
logic [63:0] DDRAM_DOUT;
logic        DDRAM_DOUT_READY = 0;
logic        ddr_reset = 1;

ddram ddr (
    .reset(ddr_reset), .DDRAM_CLK(clk), .DDRAM_BUSY(1'b0), .DDRAM_BURSTCNT(), .DDRAM_ADDR(DDRAM_ADDR),
    .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(),
    .DDRAM_BE(), .DDRAM_WE(), .addr(ddr3_addr), .dout(ddr3_dout), .din(8'h00), .we(1'b0), .rd(ddr3_rd),
    .ready(ddr3_ready), .dout64()
);

function automatic byte unsigned ddr_byte(input int unsigned a);
    if (a < pack.size())                                return pack[a];
    if (a >= FW_ADDR && a - FW_ADDR < fw.size())        return fw[a - FW_ADDR];
    if (a >= ROM_A_ADDR && a - ROM_A_ADDR < rom.size()) return rom[a - ROM_A_ADDR];
    if (a >= DB_ADDR && a - DB_ADDR < db.size())        return db[a - DB_ADDR];
    return 8'hFF;
endfunction

logic [28:0] rd_addr;
int          rd_wait = -1;
always_ff @(posedge clk) begin
    DDRAM_DOUT_READY <= 1'b0;
    if (DDRAM_RD) begin rd_addr <= DDRAM_ADDR; rd_wait <= LAT; end
    else if (rd_wait > 0) rd_wait <= rd_wait - 1;
    else if (rd_wait == 0) begin
        for (int b = 0; b < 8; b++) DDRAM_DOUT[8*b +: 8] <= ddr_byte({rd_addr[24:0], 3'(b)});
        DDRAM_DOUT_READY <= 1'b1;
        rd_wait <= -1;
    end
end

// ------------------------------------------------------------------ DUT
logic        ioctl_download = 0, reload = 0;
logic [15:0] ioctl_index = '0;
logic [26:0] ioctl_addr = '0;
logic  [5:0] layout_id = '0;
memory_bus_if            mem();
MSX::kb_memory_t         kb_upload_memory;
MSX::slot_expander_t     slot_expander[4];
MSX::block_t             active_block;
MSX::lookup_RAM_t        active_RAM, main_RAM;
MSX::lookup_SRAM_t       lookup_SRAM[4];
MSX::main_ram_t          main_ram;
MSX::config_cart_t       cart_conf[2];
MSX::io_device_t         io_device[32][3];
MSX::io_device_mem_ref_t io_memory[8];
MSX::msx_config_t        msx_config;
error_t                  error;
wire                     upload, load_sram, upload_reset;

memory_upload dut (
    .clk(clk), .upload(upload), .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
    .ioctl_addr(ioctl_addr), .rom_eject(1'b0), .reload(reload),
    .ddr3_addr(ddr3_addr), .ddr3_rd(ddr3_rd), .ddr3_dout(ddr3_dout), .ddr3_ready(ddr3_ready),
    .ddr3_request(ddr3_request), .memory_bus(mem), .kb_upload_memory(kb_upload_memory),
    .slot_expander(slot_expander), .layout_id(layout_id), .active_block(active_block),
    .active_RAM(active_RAM), .main_RAM(main_RAM), .lookup_SRAM(lookup_SRAM), .main_ram(main_ram),
    .cart_conf(cart_conf), .io_device(io_device), .io_memory(io_memory),
    .msx_config(msx_config), .load_sram(load_sram), .error(error), .reset(upload_reset)
);

assign mem.sdram_ready = 1'b1;
assign mem.sdram_done  = 1'b1;
assign mem.q           = 8'hFF;

wire [7:0] kb_data;
keyboard kb (.clk(clk), .reset(1'b0), .ps2_key(11'd0), .layout(4'd0), .kb_row(4'd0), .kb_data(kb_data),
             .upload_memory(kb_upload_memory), .pause());

int idle = 0;
logic idle_clr = 0;
always_ff @(posedge clk)
    idle <= (idle_clr || ddr3_rd || mem.ram_cs || kb_upload_memory.we || !ddr3_ready) ? 0 : idle + 1;

task automatic download(input int idx, input int unsigned size);
    ioctl_index = 16'(idx); ioctl_download = 1;
    @(posedge clk); ioctl_addr = 27'(size);
    @(posedge clk); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;   // hps_io: +1 at the end
endtask

task automatic wait_done();
    idle_clr = 1;
    repeat (20) @(posedge clk);
    idle_clr = 0;
    while (upload && idle <= 3000) @(posedge clk);
    repeat (20) @(posedge clk);
endtask

int errors = 0;
logic  [7:0] postab [512];
logic [15:0] chartab [1024];
byte unsigned pack1[$], pack2[$];

task automatic load(input bit second);
    pack = second ? pack2 : pack1;
    download(1, pack.size());
    wait_done();
    if (error !== ERR_NONE) begin errors++; $display("FAIL load: error %0d", error); end
endtask

task automatic check_tables(input string what);
    int bad = 0;
    if (!kb_upload_memory.chars_valid) begin errors++; $display("FAIL %s: chars_valid not set", what); end
    for (int i = 0; i < 512; i++) if (kb.kbd_ram.mem[i] !== postab[i]) bad++;
    if (bad) begin errors++; $display("FAIL %s: %0d bytes of the positional table differ", what, bad); end
    bad = 0;
    for (int i = 0; i < 16 + 2 * int'(chartab[1]); i++) if (kb.chr_ram.mem[i] !== chartab[i]) bad++;
    if (bad) begin errors++; $display("FAIL %s: %0d words of the character table differ", what, bad); end
endtask

initial begin
    string name;
    int fd, c;
    if (!$value$plusargs("pack=%s", name)) begin $display("usage: +pack +fw +pack2 +pos +tab"); $finish; end
    fd = $fopen(name, "rb"); while ((c = $fgetc(fd)) != -1) pack1.push_back(8'(c)); $fclose(fd);
    void'($value$plusargs("pack2=%s", name));
    fd = $fopen(name, "rb"); while ((c = $fgetc(fd)) != -1) pack2.push_back(8'(c)); $fclose(fd);
    void'($value$plusargs("fw=%s", name));
    fd = $fopen(name, "rb"); while ((c = $fgetc(fd)) != -1) fw.push_back(8'(c)); $fclose(fd);
    void'($value$plusargs("pos=%s", name)); $readmemh(name, postab);
    void'($value$plusargs("tab=%s", name)); $readmemh(name, chartab);

    cart_conf[0].typ = CART_TYP_EMPTY;
    cart_conf[1].typ = CART_TYP_EMPTY;
    repeat (4) @(posedge clk);
    ddr_reset = 0;
    repeat (8) @(posedge clk);
    if (kb_upload_memory.chars_valid !== 1'b0) begin errors++; $display("FAIL chars_valid before the first load"); end

    download(2, fw.size()); wait_done();
    load(0);
    check_tables("pack with a table");
    load(1);
    if (kb_upload_memory.chars_valid !== 1'b0) begin errors++; $display("FAIL pack without a table: chars_valid set"); end
    load(0);
    check_tables("pack with a table, again");

    $display("%s kbd_upload_tb: %0d characters in the table", errors ? "FAIL" : "PASS", chartab[1]);
    $finish;
end

endmodule
