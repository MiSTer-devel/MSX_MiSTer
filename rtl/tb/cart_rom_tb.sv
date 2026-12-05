// memory_upload: cartridge ROM in slot A (Philips VG 8020: slot 1) with and without a mapper
// database entry. A ROM whose CRC32 is not in the database (or with no database loaded) is a
// plain ROM, read linearly and placed by its MSX header (FW pack configurations 0x0000 /
// 0x4000 / 0x8000); a ROM above 64 kB still needs the database. A database entry still wins.
// Two ROMs with SRAM in slots A and B each get their own SRAM; blocks without SRAM see none (C9).
// Flash cartridges (ASCII16-X, KUC, Yamanooto, MegaFlashROM SCC+ SD) report the memory of their
// flash chip in flash_area (SRAM save of the flash).
// DDR3 as the HPS fills it: every file whole at its OSD address (CONF_STR of MSX.sv, given by
// run_cart_rom.sh), the later download wins where two overlap. A ROM A over 5 MB must not
// destroy ROM B, a ROM over the area of its slot is refused (C8). Without an SDRAM module
// (sdram_sz of the Menu core) memory above the BRAM stops the load with ERR_NO_MEMORY.
// Run: wsl.exe -- bash rtl/tb/run_cart_rom.sh <Philips_VG_8020-00.msx> <CART_FW_EN.msx>
//   OLD=<git rev>: memory_upload.sv of that revision
//   NOSZ=1: memory_upload without the sdram_sz port (before the memory check)
//   +busy: DDR3 randomly busy (Avalon waitrequest), a read is taken only when not busy
module cart_rom_tb;

logic clk = 0;
always #1 clk = ~clk;

// ------------------------------------------------------------------ DDR3 model + ddram
localparam int LAT = 5;
int unsigned ROM_A_ADDR, ROM_B_ADDR, DB_ADDR, FW_ADDR;        // from the OSD strings
byte unsigned pack[$], fw[$], rom[$], rom_b[$], db[$];
int          stamp_fw = 0, stamp_a = 0, stamp_b = 0, stamp_db = 0, stamp_n = 0;   // download order

wire  [27:0] ddr3_addr;
wire   [7:0] ddr3_dout;
wire  [63:0] ddr3_dout64;
wire         ddr3_rd, ddr3_ready, ddr3_request;
logic  [7:0] DDRAM_BURSTCNT, DDRAM_BE;
logic [28:0] DDRAM_ADDR;
logic [63:0] DDRAM_DOUT, DDRAM_DIN;
logic        DDRAM_DOUT_READY = 0, DDRAM_RD, DDRAM_WE;
logic        ddr_reset = 1;
logic        busy_en = 0, DDRAM_BUSY = 0;

ddram ddr (
    .reset(ddr_reset), .DDRAM_CLK(clk), .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
    .DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY),
    .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE),
    .addr(ddr3_addr), .dout(ddr3_dout), .din(8'h00), .we(1'b0), .rd(ddr3_rd), .ready(ddr3_ready),
    .dout64(ddr3_dout64)
);

function automatic byte unsigned ddr_byte(input int unsigned a);
    int best = 0;
    byte unsigned v = 8'hFF;
    if (a < pack.size()) return pack[a];
    if (a >= FW_ADDR    && a - FW_ADDR    < fw.size()    && stamp_fw > best) begin best = stamp_fw; v = fw[a - FW_ADDR];       end
    if (a >= ROM_A_ADDR && a - ROM_A_ADDR < rom.size()   && stamp_a  > best) begin best = stamp_a;  v = rom[a - ROM_A_ADDR];   end
    if (a >= ROM_B_ADDR && a - ROM_B_ADDR < rom_b.size() && stamp_b  > best) begin best = stamp_b;  v = rom_b[a - ROM_B_ADDR]; end
    if (a >= DB_ADDR    && a - DB_ADDR    < db.size()    && stamp_db > best) begin best = stamp_db; v = db[a - DB_ADDR];       end
    return v;
endfunction

logic [28:0] rd_addr;
int          rd_wait = -1;
always_ff @(posedge clk) begin
    DDRAM_DOUT_READY <= 1'b0;
    DDRAM_BUSY <= busy_en && $urandom_range(3) == 0;
    if (DDRAM_RD && !DDRAM_BUSY) begin rd_addr <= DDRAM_ADDR; rd_wait <= LAT; end
    else if (rd_wait > 0) rd_wait <= rd_wait - 1;
    else if (rd_wait == 0) begin
        for (int b = 0; b < 8; b++) DDRAM_DOUT[8*b +: 8] <= ddr_byte({rd_addr[24:0], 3'(b)});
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
logic             [15:0] sdram_sz = '0;    // hps_io: unset
wire                     upload, load_sram, upload_reset;
wire             [255:0] machine_id;
wire              [31:0] rom_crc[2];
MSX::flash_area_t        flash_area[4];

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
`ifndef NO_SDRAM_SZ
    .sdram_sz(sdram_sz),
`endif
    .msx_config(msx_config), .load_sram(load_sram), .error(error), .reset(upload_reset)
`ifndef NO_NV_ID
    , .machine_id(machine_id), .rom_crc(rom_crc)
`endif
`ifndef NO_FLASH_AREA
    , .flash_area(flash_area)
`endif
);

assign mem.sdram_ready = 1'b1;
assign mem.sdram_done  = 1'b1;
assign mem.q           = 8'hFF;
byte unsigned ram[int unsigned];
// pad_mode: FF writes are not stored (a missing byte reads FF), only their runs are kept
bit          pad_mode = 0;
int unsigned ff_lo[$], ff_hi[$];
always_ff @(posedge clk) if (mem.ram_cs && !mem.rnw) begin
    if (pad_mode && mem.data == 8'hFF) begin
        if (ff_hi.size() > 0 && ff_hi[$] + 1 == mem.addr) ff_hi[$] = mem.addr;
        else begin ff_lo.push_back(mem.addr); ff_hi.push_back(mem.addr); end
    end else ram[mem.addr] = mem.data;
end

// ------------------------------------------------------------------ helpers
int errors = 0;

function automatic logic [31:0] crc32(input byte unsigned d[$]);
    logic [31:0] c = '1;
    foreach (d[i]) begin
        c ^= 32'(d[i]);
        for (int k = 0; k < 8; k++) c = c[0] ? (c >> 1) ^ 32'hEDB88320 : c >> 1;
    end
    return ~c;
endfunction

task automatic download(input int idx, input int unsigned size, input bit wait_upload);
    stamp_n++;
    case (idx)
        2: stamp_fw = stamp_n;
        3: stamp_a  = stamp_n;
        4: stamp_b  = stamp_n;
        6: stamp_db = stamp_n;
        default: ;
    endcase
    ioctl_index = 16'(idx); ioctl_download = 1;
    @(posedge clk); ioctl_addr = 27'(size);
    // hps_io (2026): the end of a download adds 1 to ioctl_addr, also with no data sent
    @(posedge clk); ioctl_download = 0; ioctl_addr = ioctl_addr + 1'd1;
    if (wait_upload) begin wait (upload); wait (!upload); end
    repeat (10) @(posedge clk);
endtask

// ROM of size bytes: 'AB' + INIT at offset hdr (-1: none), a pattern elsewhere
// After an error the machine must stay in reset with the error shown, until the next load
task automatic check_held(input string what, input error_t err);
    repeat (2000) @(posedge clk);
    if (!upload_reset || error !== err) begin
        errors++; $display("FAIL %s: after error %0d the reset is %b, error %0d", what, err, upload_reset, error);
    end
endtask

// flash_area[n] = {en, memory, chip address, size}; the other entries off
task automatic check_flash_area(input string what, input int n, input int unsigned addr, input int unsigned lo,
                                input int unsigned size8k, input int n2 = -1, input int unsigned addr2 = 0,
                                input int unsigned lo2 = 0, input int unsigned size2 = 0);
`ifndef NO_FLASH_AREA
    for (int k = 0; k < 4; k++) begin
        MSX::flash_area_t f = flash_area[k];
        if (k == n || k == n2) begin
            int unsigned ea = k == n ? addr : addr2, el = k == n ? lo : lo2, es = k == n ? size8k : size2;
            if (!f.en || 32'(f.addr) != ea || 32'(f.lo) != el || 32'(f.size) != es) begin
                errors++; $display("FAIL %s: flash_area[%0d] en %b memory %07h chip %06h size %0d x 8 kB (expected %07h %06h %0d)",
                                   what, k, f.en, f.addr, f.lo, f.size, ea, el, es);
            end
        end else if (f.en) begin
            errors++; $display("FAIL %s: flash_area[%0d] on (memory %07h)", what, k, f.addr);
        end
    end
`endif
endtask

task automatic make_rom(input int size, input int hdr, input logic [15:0] init);
    rom = {};
    for (int i = 0; i < size; i++) rom.push_back(8'(i * 7 + (i >> 9) + 3));
    for (int i = 0; i < size; i += 16384) begin rom[i] = 8'h00; rom[i + 1] = 8'h00; end   // no stray 'AB'
    if (hdr >= 0) begin rom[hdr] = 8'h41; rom[hdr + 1] = 8'h42; rom[hdr + 2] = init[7:0]; rom[hdr + 3] = init[15:8]; end
endtask

// Database with one entry: the CRC32 of rom as KONAMI (cart_device.json 52)
task automatic db_konami();
    logic [31:0] crc = crc32(rom);
    db = {crc[7:0], crc[15:8], crc[23:16], crc[31:24], 8'd52, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
endtask

// Load ROM A; expect the pages of slot 1-0 (-1: no ROM there, else ROM offset in kB / 16)
task automatic check(input string what, input int p0, input int p1, input int p2, input int p3,
                     input mapper_typ_t m = MAPPER_OFFSET, input error_t err = ERR_NONE);
    int exp[4] = '{p0, p1, p2, p3};
    download(3, rom.size(), 0);
    wait (upload);
    wait (!upload || error != ERR_NONE);                // an error leaves the loader stopped
    repeat (10) @(posedge clk);
    snapshot();
    if (error !== err) begin
        errors++; $display("FAIL %s: error %0d (expected %0d)", what, error, err);
        return;
    end
    if (err != ERR_NONE) begin
        check_held(what, err);
        $display("ok   %s: error %0d", what, error); return;
    end
    for (int p = 0; p < 4; p++) begin
        MSX::block_t b = slot_layout[{2'd1, 2'd0, 2'(p)}];
        if (exp[p] < 0) begin                           // empty, or past the ROM end (OFFSET reads FFh there)
            if (b.mapper == MAPPER_OFFSET && 32'(b.offset_ram) * 16384 < rom.size())
                begin errors++; $display("FAIL %s: page %0d maps ROM offset %0d", what, p, b.offset_ram); end
        end else if (b.mapper !== m) begin
            errors++; $display("FAIL %s: page %0d mapper %0d (expected %0d)", what, p, b.mapper, m);
        end else if (m == MAPPER_OFFSET) begin
            int unsigned a = lookup_RAM[b.ref_ram].addr + 32'(b.offset_ram) * 16384;
            int bad = 0;
            for (int i = 0; i < 16384 && exp[p] * 16384 + i < rom.size(); i += 61)
                if (!ram.exists(a + i) || ram[a + i] !== rom[exp[p] * 16384 + i]) bad++;
            if (bad || lookup_RAM[b.ref_ram].ro !== 1'b1)
                begin errors++; $display("FAIL %s: page %0d content (%0d bytes differ, ro %b)", what, p, bad, lookup_RAM[b.ref_ram].ro); end
        end
    end
    $display("ok   %s", what);
endtask

// ROM in the database as ASCII16-X (cart_device.json 57): the mapper in all four pages, the ROM
// image at the start of an 8 MB flash, the rest erased, nothing else in those 8 MB
task automatic check_ascii16x(input string what);
    localparam int unsigned FLASH = 32'h800000;
    logic [31:0] crc = crc32(rom);
    MSX::block_t b;
    int unsigned base;
    int bad = 0, pad = 0;
    db = {crc[7:0], crc[15:8], crc[23:16], crc[31:24], 8'd57, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
    ram.delete(); ff_lo = {}; ff_hi = {}; pad_mode = 1;
    download(3, rom.size(), 0);
    wait (upload);
    wait (!upload || error != ERR_NONE);
    repeat (10) @(posedge clk);
    snapshot();
    pad_mode = 0;
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); return; end
    b = slot_layout[{2'd1, 2'd0, 2'd0}];
    base = lookup_RAM[b.ref_ram].addr;
    for (int p = 0; p < 4; p++) begin
        MSX::block_t q = slot_layout[{2'd1, 2'd0, 2'(p)}];
        if (q.mapper !== MAPPER_ASCII16X || q.ref_ram !== b.ref_ram) begin
            errors++; $display("FAIL %s: page %0d mapper %0d ref %0d", what, p, q.mapper, q.ref_ram);
        end
    end
    if (lookup_RAM[b.ref_ram].size !== 17'(FLASH / 8192) || lookup_RAM[b.ref_ram].ro !== 1'b1) begin
        errors++; $display("FAIL %s: memory size %0d x 8 kB, ro %b", what, lookup_RAM[b.ref_ram].size, lookup_RAM[b.ref_ram].ro);
    end
    for (int i = 0; i < rom.size(); i += 53)
        if ((ram.exists(base + i) ? ram[base + i] : 8'hFF) !== rom[i]) bad++;
    if (bad) begin errors++; $display("FAIL %s: %0d bytes of the image differ", what, bad); end
    foreach (ff_lo[i])                                  // the run of FF up to the end of the flash
        if (ff_lo[i] <= base + rom.size() && ff_hi[i] == base + FLASH - 1) pad = 1;
    if (!pad) begin
        errors++; $display("FAIL %s: no FF fill from %07h to %07h", what, base + rom.size(), base + FLASH - 1);
    end
    for (int i = 0; i < 64; i++) begin                  // other blocks lie outside the flash
        MSX::block_t q = slot_layout[i];
        int unsigned a = lookup_RAM[q.ref_ram].addr;
        if (q.ref_ram !== b.ref_ram && q.mapper !== MAPPER_NONE && lookup_RAM[q.ref_ram].size != 0 && a >= base && a < base + FLASH) begin
            errors++; $display("FAIL %s: block %0d memory %07h inside the flash", what, i, a);
        end
    end
    check_flash_area(what, 0, base, 0, FLASH / 8192);
    $display("ok   %s", what);
endtask

// ROM in the database as KUC (cart_device.json 24): the mapper in all four pages on an 8 MB
// flash, two devices of the block (SCC and the DAC written by the mapper) with its device_ref
task automatic check_kuc(input string what);
    logic [31:0] crc = crc32(rom);
    MSX::block_t b;
    int scc = -1, dac = -1, err0 = errors;
    db = {crc[7:0], crc[15:8], crc[23:16], crc[31:24], 8'd24, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
    download(3, rom.size(), 0);
    wait (upload);
    wait (!upload || error != ERR_NONE);
    repeat (10) @(posedge clk);
    snapshot();
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); return; end
    b = slot_layout[{2'd1, 2'd0, 2'd0}];
    for (int p = 0; p < 4; p++) begin
        MSX::block_t q = slot_layout[{2'd1, 2'd0, 2'(p)}];
        if (q.mapper !== MAPPER_KUC || q.ref_ram !== b.ref_ram || q.device_ref !== b.device_ref) begin
            errors++; $display("FAIL %s: page %0d mapper %0d ref %0d device_ref %0d", what, p, q.mapper, q.ref_ram, q.device_ref);
        end
    end
    if (lookup_RAM[b.ref_ram].size !== 17'(32'h800000 / 8192)) begin
        errors++; $display("FAIL %s: memory size %0d x 8 kB", what, lookup_RAM[b.ref_ram].size);
    end
    if (b.device_ref == '0) begin errors++; $display("FAIL %s: block without device_ref", what); end
    for (int k = 0; k < 3; k++) begin
        if (io_device[DEV_SCC][k].enable && io_device[DEV_SCC][k].device_ref == b.device_ref) scc = k;
        if (io_device[DEV_DAC][k].enable && io_device[DEV_DAC][k].device_ref == b.device_ref) dac = k;
    end
    if (scc < 0) begin errors++; $display("FAIL %s: no SCC with the device_ref %0d of the block", what, b.device_ref); end
    if (dac < 0) begin errors++; $display("FAIL %s: no DAC with the device_ref %0d of the block", what, b.device_ref); end
    else if (io_device[DEV_DAC][dac].param[0] !== 1'b1) begin
        errors++; $display("FAIL %s: DAC param %02h (expected bit 0: written by the mapper)", what, io_device[DEV_DAC][dac].param);
    end
    check_flash_area(what, 0, lookup_RAM[b.ref_ram].addr, 0, 1024);
    if (errors == err0) $display("ok   %s", what);
endtask

// ROM in the database as Yamanooto (cart_device.json 37): the mapper on an 8 MB flash, SCC and a
// second PSG at 10h-11h (cartridge PSG: param bit 0 = 0) on the block
task automatic check_yamanooto(input string what);
    logic [31:0] crc = crc32(rom);
    MSX::block_t b;
    int scc = -1, psg = -1, err0 = errors;
    db = {crc[7:0], crc[15:8], crc[23:16], crc[31:24], 8'd37, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
    download(3, rom.size(), 0);
    wait (upload);
    wait (!upload || error != ERR_NONE);
    repeat (10) @(posedge clk);
    snapshot();
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); return; end
    b = slot_layout[{2'd1, 2'd0, 2'd0}];
    for (int p = 0; p < 4; p++) begin
        MSX::block_t q = slot_layout[{2'd1, 2'd0, 2'(p)}];
        if (q.mapper !== MAPPER_YAMANOOTO || q.ref_ram !== b.ref_ram || q.device_ref !== b.device_ref) begin
            errors++; $display("FAIL %s: page %0d mapper %0d ref %0d device_ref %0d", what, p, q.mapper, q.ref_ram, q.device_ref);
        end
    end
    if (lookup_RAM[b.ref_ram].size !== 17'(32'h800000 / 8192)) begin
        errors++; $display("FAIL %s: memory size %0d x 8 kB", what, lookup_RAM[b.ref_ram].size);
    end
    if (b.device_ref == '0) begin errors++; $display("FAIL %s: block without device_ref", what); end
    for (int k = 0; k < 3; k++) begin
        if (io_device[DEV_SCC][k].enable && io_device[DEV_SCC][k].device_ref == b.device_ref) scc = k;
        if (io_device[DEV_PSG][k].enable && io_device[DEV_PSG][k].device_ref == b.device_ref) psg = k;
    end
    if (scc < 0) begin errors++; $display("FAIL %s: no SCC with the device_ref %0d of the block", what, b.device_ref); end
    if (psg < 0) begin errors++; $display("FAIL %s: no PSG with the device_ref %0d of the block", what, b.device_ref); end
    else if (io_device[DEV_PSG][psg].port !== 8'h10 || io_device[DEV_PSG][psg].mask !== 8'hFE || io_device[DEV_PSG][psg].param[0] !== 1'b0) begin
        errors++; $display("FAIL %s: PSG port %02h mask %02h param %02h", what, io_device[DEV_PSG][psg].port, io_device[DEV_PSG][psg].mask, io_device[DEV_PSG][psg].param);
    end
    if (!io_device[DEV_PSG][0].enable || io_device[DEV_PSG][0].param[0] !== 1'b1) begin
        errors++; $display("FAIL %s: system PSG lost (enable %b param %02h)", what, io_device[DEV_PSG][0].enable, io_device[DEV_PSG][0].param);
    end
    check_flash_area(what, 0, lookup_RAM[b.ref_ram].addr, 0, 1024);
    if (errors == err0) $display("ok   %s", what);
endtask

// Machine pack with an SRAM block (FS-A1ST: 16 kB on the Panasonic mapper in slot 3-3, FS-4600F:
// 4 kB on the National mapper): its
// blocks point to entry 3, filled with FF, outside every other memory; no other block sees it
task automatic check_machine_sram(input string what, input string name);
    int fd, c, err0 = errors, n3 = 0;
    int unsigned a, sz;
    pack = {};
    fd = $fopen(name, "rb"); while ((c = $fgetc(fd)) != -1) pack.push_back(8'(c)); $fclose(fd);
    ram.delete();
    download(1, pack.size(), 1);
    snapshot();
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); return; end
    a = lookup_SRAM[3].addr; sz = 32'(lookup_SRAM[3].size) * 1024;
    if (sz == 0) begin errors++; $display("FAIL %s: lookup_SRAM[3] empty", what); return; end
    for (int i = 0; i < 64; i++) begin
        MSX::block_t q = slot_layout[i];
        if (q.mapper == MAPPER_NONE) continue;
        if (q.ref_sram == 2'd3) begin
            n3++;
            if (q.mapper != MAPPER_PANASONIC && q.mapper != MAPPER_NATIONAL) begin errors++; $display("FAIL %s: block %0d (mapper %0d) sees the machine SRAM", what, i, q.mapper); end
        end
        if (lookup_RAM[q.ref_ram].size != 0) begin
            int unsigned ra = lookup_RAM[q.ref_ram].addr, rs = 32'(lookup_RAM[q.ref_ram].size) * 8192;
            if (ra < a + sz && a < ra + rs) begin errors++; $display("FAIL %s: block %0d memory %07h+%0d overlaps the SRAM", what, i, ra, rs); end
        end
    end
    if (n3 == 0) begin errors++; $display("FAIL %s: no block points to entry 3", what); end
    for (int unsigned k = 0; k < sz; k += 97)
        if (!ram.exists(a + k) || ram[a + k] !== 8'hFF) begin errors++; $display("FAIL %s: SRAM byte %0d not FF", what, k); break; end
`ifndef NO_NV_ID
    begin                                   // ID records: the pack file name (+pack2_id=<expected>)
        string want, got = "";
        for (int i = 0; i < 32 && machine_id[8*i +: 8] != 0; i++) got = {got, string'(machine_id[8*i +: 8])};
        if ($value$plusargs("pack2_id=%s", want) && got != want) begin
            errors++; $display("FAIL %s: machine ID '%s', expected '%s'", what, got, want);
        end else $display("ok   machine ID '%s'", got);
    end
`endif
    if (errors == err0) $display("ok   %s: %0d kB at %07h, %0d blocks", what, sz / 1024, a, n3);
endtask

// ROM A and ROM B in the database as ASCII8 with 8 kB SRAM (cart_device.json 36): slot 1 and
// slot 2 blocks of the mapper point to two different SRAM entries of 8 kB, the other blocks to an
// entry without SRAM
task automatic check_sram_ab(input string what);
    logic [31:0] ca, cb;
    int ra = -1, rb = -1, bad = 0, err0 = errors;
    make_rom(32768, 0, 16'h4010);
    rom_b = rom;
    foreach (rom_b[i]) rom_b[i] = rom_b[i] ^ 8'hA5;
    ca = crc32(rom); cb = crc32(rom_b);
    db = {ca[7:0], ca[15:8], ca[23:16], ca[31:24], 8'd36, 8'h00, 8'h00, 8'h00,
          cb[7:0], cb[15:8], cb[23:16], cb[31:24], 8'd36, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
    download(3, rom.size(), 1);
    download(4, rom_b.size(), 1);
    snapshot();
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); return; end
    for (int i = 0; i < 64; i++) begin
        MSX::block_t q = slot_layout[i];
        if (q.mapper == MAPPER_ASCII8 && i[5:4] == 2'd1) begin
            if (ra < 0) ra = q.ref_sram; else if (q.ref_sram != ra) bad++;
        end else if (q.mapper == MAPPER_ASCII8 && i[5:4] == 2'd2) begin
            if (rb < 0) rb = q.ref_sram; else if (q.ref_sram != rb) bad++;
        end else if (q.mapper != MAPPER_NONE && lookup_SRAM[q.ref_sram].size != 0) begin
            errors++; $display("FAIL %s: block %0d (mapper %0d) sees SRAM entry %0d", what, i, q.mapper, q.ref_sram);
        end
    end
    if (ra < 0 || rb < 0 || bad) begin
        errors++; $display("FAIL %s: ASCII8 blocks slot 1 ref %0d, slot 2 ref %0d, %0d inconsistent", what, ra, rb, bad);
        return;
    end
    if (ra == rb) begin errors++; $display("FAIL %s: slots A and B share SRAM entry %0d", what, ra); end
    if (lookup_SRAM[ra].size != 16'd8 || lookup_SRAM[rb].size != 16'd8) begin
        errors++; $display("FAIL %s: SRAM sizes %0d / %0d kB", what, lookup_SRAM[ra].size, lookup_SRAM[rb].size);
    end
    if (lookup_SRAM[ra].addr == lookup_SRAM[rb].addr) begin
        errors++; $display("FAIL %s: SRAM of A and B at the same address %07h", what, lookup_SRAM[ra].addr);
    end
`ifndef NO_NV_ID
    if (rom_crc[0] !== ca || rom_crc[1] !== cb) begin
        errors++; $display("FAIL %s: rom_crc %08h / %08h, expected %08h / %08h", what, rom_crc[0], rom_crc[1], ca, cb);
    end
`endif
    if (errors == err0) $display("ok   %s (SRAM entries %0d and %0d)", what, ra, rb);
    rom_b = {};
    download(4, 0, 1);
endtask

// C8: ROM B (32 kB plain, pages 1-2 of slot 2) loaded first, then a ROM A of 5.25 MB
// (ASCII16-X in the database): ROM B must stay intact. Then a ROM A of 17 MB is refused.
// MSX-MIDI cartridge (FW configuration 14): device at E8h-EFh, its slot empty; one copy only
task automatic check_msx_midi(input string what);
    int err0 = errors;
    MSX::io_device_t d;
    rom = {}; rom_b = {};
    download(3, 0, 0); download(4, 0, 0);
    cart_conf[0].typ = CART_TYP_MSX_MIDI;
    cart_conf[1].typ = CART_TYP_EMPTY;
    download(1, pack.size(), 1);
    snapshot();
    d = io_device[DEV_MSX_MIDI][0];
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); end
    if (!d.enable || d.port !== 8'hE8 || d.mask !== 8'hF8) begin
        errors++; $display("FAIL %s: device enable %b port %02h mask %02h", what, d.enable, d.port, d.mask);
    end
    for (int p = 0; p < 4; p++)
        if (slot_layout[{2'd1, 2'd0, 2'(p)}].mapper !== MAPPER_NONE) begin
            errors++; $display("FAIL %s: slot 1 page %0d mapper %0d", what, p, slot_layout[{2'd1, 2'd0, 2'(p)}].mapper);
        end
    cart_conf[1].typ = CART_TYP_MSX_MIDI;                 // both slots: a second copy is not built
    download(1, pack.size(), 0);
    wait (upload); wait (!upload || error != ERR_NONE); repeat (10) @(posedge clk);
    if (error !== ERR_DEVICE_MISSING) begin errors++; $display("FAIL %s: in A and B error %0d (expected %0d)", what, error, ERR_DEVICE_MISSING); end
    else check_held({what, ": in A and B"}, ERR_DEVICE_MISSING);
    cart_conf[0].typ = CART_TYP_EMPTY; cart_conf[1].typ = CART_TYP_EMPTY;
    download(1, pack.size(), 1);
    if (io_device[DEV_MSX_MIDI][0].enable) begin errors++; $display("FAIL %s: device left enabled without the cartridge", what); end
    cart_conf[0].typ = CART_TYP_ROM; cart_conf[1].typ = CART_TYP_ROM;
    if (errors == err0) $display("ok   %s", what);
endtask

// MegaFlashROM SCC+ SD in slot A: the flash is the memory of subslot 1 (chip 10000h) and of
// subslot 3 (chip 700000h); a ROM loaded after it in slot A has its own flash or none
task automatic check_mfrsd(input string what);
    int err0 = errors, s1 = -1, s3 = -1;
    rom = {}; rom_b = {};
    download(3, 0, 0); download(4, 0, 0);
    cart_conf[0].typ = CART_TYP_MFRSD;
    cart_conf[1].typ = CART_TYP_EMPTY;
    download(1, pack.size(), 1);
    snapshot();
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); end
    else begin
        for (int i = 0; i < 64; i++) begin
            if (slot_layout[i].mapper == MAPPER_MFRSD1 && s1 < 0) s1 = i;
            if (slot_layout[i].mapper == MAPPER_MFRSD3 && s3 < 0) s3 = i;
        end
        if (s1 < 0 || s3 < 0) begin errors++; $display("FAIL %s: subslot 1 / 3 blocks %0d %0d", what, s1, s3); end
        else check_flash_area(what, 0, lookup_RAM[slot_layout[s1].ref_ram].addr, 32'h10000, lookup_RAM[slot_layout[s1].ref_ram].size,
                              1, lookup_RAM[slot_layout[s3].ref_ram].addr, 32'h700000, 128);
    end
    cart_conf[0].typ = CART_TYP_EMPTY;
    download(1, pack.size(), 1);
    check_flash_area({what, ": cartridge removed"}, -1, 0, 0, 0);
    cart_conf[0].typ = CART_TYP_ROM; cart_conf[1].typ = CART_TYP_ROM;
    if (errors == err0) $display("ok   %s", what);
endtask

task automatic check_rom_areas(input string what);
    localparam int BIG = 5 * 1048576 + 262144;
    logic [31:0] crc;
    int bad = 0, err0 = errors;
    make_rom(32768, 0, 16'h4010);
    rom_b = rom;
    foreach (rom_b[i]) rom_b[i] = rom_b[i] ^ 8'h3C;
    rom_b[0] = 8'h41; rom_b[1] = 8'h42;                 // header kept after the XOR
    rom_b[16384] = 8'h00; rom_b[16385] = 8'h00;
    make_rom(BIG, 0, 16'h4010);
    crc = crc32(rom);
    db = {crc[7:0], crc[15:8], crc[23:16], crc[31:24], 8'd57, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
    download(4, rom_b.size(), 1);
    download(3, rom.size(), 1);
    snapshot();
    if (error !== ERR_NONE) begin errors++; $display("FAIL %s: error %0d", what, error); return; end
    for (int p = 1; p <= 2; p++) begin
        MSX::block_t b = slot_layout[{2'd2, 2'd0, 2'(p)}];
        int unsigned a = lookup_RAM[b.ref_ram].addr + 32'(b.offset_ram) * 16384;
        for (int i = 0; i < 16384; i += 31)
            if (!ram.exists(a + i) || ram[a + i] !== rom_b[(p - 1) * 16384 + i]) bad++;
    end
    if (bad) begin errors++; $display("FAIL %s: ROM B differs in %0d bytes (overwritten by ROM A)", what, bad); end
    // a ROM over 16 MB is refused (the HPS has already written past the area of slot A)
    rom = {}; for (int i = 0; i < 4096; i++) rom.push_back(8'(i));
    download(3, 17 * 1048576, 0);
    wait (upload);
    wait (!upload || error != ERR_NONE);
    repeat (10) @(posedge clk);
    if (error !== ERR_ROM_TOO_BIG) begin errors++; $display("FAIL %s: 17 MB ROM A: error %0d (expected %0d)", what, error, ERR_ROM_TOO_BIG); end
    if (errors == err0) $display("ok   %s", what);
    rom = {}; rom_b = {};
    download(3, 0, 0); download(4, 0, 1);
endtask

initial begin
    string pack_name, fw_name;
    int fd, c;
    if (!$value$plusargs("pack=%s", pack_name) || !$value$plusargs("fw=%s", fw_name) ||
        !$value$plusargs("rom_a=%h", ROM_A_ADDR) || !$value$plusargs("rom_b=%h", ROM_B_ADDR) ||
        !$value$plusargs("db=%h", DB_ADDR) || !$value$plusargs("fwaddr=%h", FW_ADDR)) begin
        $display("usage: +pack=<machine.msx> +fw=<CART_FW_EN.msx> +rom_a= +rom_b= +db= +fwaddr=<hex>"); $finish;
    end
    busy_en = $test$plusargs("busy");
    $display("DDR3 areas: FW %07h, ROM A %07h, ROM B %07h, DB %07h", FW_ADDR, ROM_A_ADDR, ROM_B_ADDR, DB_ADDR);
    fd = $fopen(pack_name, "rb"); while ((c = $fgetc(fd)) != -1) pack.push_back(8'(c)); $fclose(fd);
    fd = $fopen(fw_name, "rb");   while ((c = $fgetc(fd)) != -1) fw.push_back(8'(c));   $fclose(fd);
    cart_conf[0].typ = CART_TYP_ROM;
    cart_conf[1].typ = CART_TYP_ROM;
    repeat (4) @(posedge clk);
    ddr_reset = 0;
    repeat (4) @(posedge clk);
    download(2, fw.size(), 1);
    download(1, pack.size(), 1);
    if (error != ERR_NONE) begin $display("FAILED cart_rom_tb: pack error %0d", error); $finish; end

    // --- optional: a real ROM file with a real database file (+realrom= +realdb=), report only
    begin
        string rr, rd;
        if ($value$plusargs("realrom=%s", rr) && $value$plusargs("realdb=%s", rd)) begin
            fd = $fopen(rd, "rb"); while ((c = $fgetc(fd)) != -1) db.push_back(8'(c));  $fclose(fd);
            download(6, db.size(), 0);
            fd = $fopen(rr, "rb"); while ((c = $fgetc(fd)) != -1) rom.push_back(8'(c)); $fclose(fd);
            $display("real ROM %0d B CRC32 %08h, DB %0d B", rom.size(), crc32(rom), db.size());
            download(3, rom.size(), 0);
            wait (upload);
            wait (!upload || error != ERR_NONE);
            repeat (10) @(posedge clk);
            snapshot();
            for (int p = 0; p < 4; p++)
                $display("REAL page %0d: mapper %0d sram %0d", p, slot_layout[{2'd1, 2'd0, 2'(p)}].mapper,
                         lookup_SRAM[0].size);
            $display("REAL error %0d", error);
            $finish;
        end
    end

    // --- no database loaded
    make_rom(16384, 0, 16'h4010);  check("16 kB, INIT 4010h, no DB", -1, 0, -1, -1);
    make_rom(16384, 0, 16'h8010);  check("16 kB, INIT 8010h, no DB", -1, -1, 0, -1);
    make_rom(32768, -1, 16'h0);    check("32 kB, no header, no DB", -1, 0, 1, -1);
    make_rom(49152, 16384, 16'h4010); check("48 kB, header at 4000h, no DB", 0, 1, 2, -1);
    make_rom(65536, 0, 16'h0010);  check("64 kB, INIT 0010h, no DB", 0, 1, 2, 3);
    make_rom(131072, 0, 16'h4010); check("128 kB, no DB", -1, -1, -1, -1, MAPPER_OFFSET, ERR_NO_CRC_DB);

    // --- database without the ROM (one unrelated entry)
    db = {8'h78, 8'h56, 8'h34, 8'h12, 8'd52, 8'h00, 8'h00, 8'h00};
    download(6, db.size(), 0);
    make_rom(32768, 0, 16'h4010);  check("32 kB, INIT 4010h, not in DB", -1, 0, 1, -1);
    make_rom(131072, 0, 16'h4010); check("128 kB, not in DB", -1, -1, -1, -1, MAPPER_OFFSET, ERR_NO_CRC_FOUND);

    // --- database entry wins: the same 32 kB ROM as KONAMI (cart_device.json 52)
    make_rom(32768, 0, 16'h4010);
    begin
        logic [31:0] crc = crc32(rom);
        db = {crc[7:0], crc[15:8], crc[23:16], crc[31:24], 8'd52, 8'h00, 8'h00, 8'h00};
    end
    download(6, db.size(), 0);
    check("32 kB in DB as KONAMI", 0, 0, 0, 0, MAPPER_KONAMI);

    // --- no SDRAM module: the cartridge must fit into the BRAM after the machine
    begin
        int unsigned base = lookup_RAM[slot_layout[{2'd1, 2'd0, 2'd1}].ref_ram].addr;
        int unsigned room = (1 << MSX::BRAM_WIDTH) - base;
        $display("cartridge memory from %0d kB, %0d kB left in the BRAM", base / 1024, room / 1024);
        make_rom(room, 0, 16'h4010);          db_konami();
        sdram_sz = 16'h8000; check("no SDRAM, ROM fills the BRAM exactly", 0, 0, 0, 0, MAPPER_KONAMI);
        make_rom(room + 16384, 0, 16'h4010);  db_konami();
        sdram_sz = 16'h8000; check("no SDRAM, ROM 16 kB over the BRAM", -1, -1, -1, -1, MAPPER_OFFSET, ERR_NO_MEMORY);
        sdram_sz = 16'h0000; check("SDRAM unknown (no Menu core), same ROM", 0, 0, 0, 0, MAPPER_KONAMI);
        sdram_sz = 16'h8001; check("32 MB SDRAM, same ROM", 0, 0, 0, 0, MAPPER_KONAMI);
        sdram_sz = 16'hC000; check("Menu core debug mode, same ROM", 0, 0, 0, 0, MAPPER_KONAMI);
        sdram_sz = 16'h8000; check("no SDRAM again, same ROM", -1, -1, -1, -1, MAPPER_OFFSET, ERR_NO_MEMORY);
        sdram_sz = '0;
    end

    // --- ASCII16-X: flash of 8 MB with the ROM image at its start
    make_rom(131072, 0, 16'h4010);  check_ascii16x("128 kB in DB as ASCII16-X");
    make_rom(100000, 0, 16'h4010);  check_ascii16x("100000 B in DB as ASCII16-X");

    // --- KUC: flash of 8 MB, SCC and DAC on the same block
    make_rom(262144, 0, 16'h4010);  check_kuc("256 kB in DB as KUC");
    make_rom(262144, 0, 16'h4010);  check_yamanooto("256 kB in DB as Yamanooto");

    // --- C9: SRAM of ROM A and ROM B
    check_sram_ab("ROM A and ROM B with SRAM");

    // --- C8: areas of ROM A and ROM B in the DDR3
    check_rom_areas("ROM A of 5.25 MB beside ROM B, ROM A of 17 MB");

    check_msx_midi("MSX-MIDI cartridge in slot A, not in both");

    check_mfrsd("MegaFlashROM SCC+ SD in slot A: flash of subslots 1 and 3");

    // --- SRAM in the machine definition (+pack2=<pack with an SRAM block>, e.g. FS-A1ST)
    begin
        string p2;
        if ($value$plusargs("pack2=%s", p2)) check_machine_sram("SRAM of the machine (lookup_SRAM 3)", p2);
    end

    if (errors == 0) $display("PASS cart_rom_tb");
    else             $display("FAILED cart_rom_tb: %0d errors", errors);
    $finish;
end

initial begin
    #900_000_000;
    $display("FAILED cart_rom_tb: timeout (upload=%b error=%0d)", upload, error);
    $finish;
end

endmodule
