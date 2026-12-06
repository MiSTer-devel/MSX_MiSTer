// mapper_fsa1fm against a model of openMSX src/memory/RomFSA1FM.cc (RomFSA1FM1 in slot 3-1,
// RomFSA1FM2 in slot 3-3, one shared SRAM): directed cases, then random accesses.
// Run: wsl.exe -- bash rtl/msx/msx_slots/tb/run_fsa1fm.sh
module fsa1fm_tb;

logic clk = 0, rst = 1;
always #5 clk = ~clk;

cpu_bus_if        cpu_bus(clk, rst);
MSX::block_info_t block_info;
MSX::mapper_out_t out;
logic             firmware_sw = 0;

mapper_fsa1fm dut (.cpu_bus(cpu_bus), .block_info(block_info), .firmware_sw(firmware_sw), .out(out));

logic [15:0] addr = '0;
logic  [7:0] wdata = '0;
logic        mreq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = wdata;
assign cpu_bus.mreq = mreq;  assign cpu_bus.rd = rd;  assign cpu_bus.wr = wr;
assign cpu_bus.req  = req;   assign cpu_bus.iorq = 1'b0;  assign cpu_bus.m1 = 1'b0;

int errors = 0;

// ---------------------------------------------------------------- model (openMSX)
localparam int K_ROM = 0, K_SRAM = 1, K_DATA = 2;
logic [7:0] m_bank[8];
logic [7:0] m_control;
logic [7:0] m_1fc4 = 8'hFF;             // SRAM byte 1FC4h; the loader fills the SRAM with FFh
bit         m_sram = 1;                 // the machine has the SRAM

function automatic bit m_is_ram(int r);   return m_bank[r] >= 8'h80 && m_bank[r] < 8'h90 &&  m_bank[r][2]; endfunction
function automatic bit m_is_empty(int r); return m_bank[r] >= 8'h80 && m_bank[r] < 8'h90 && !m_bank[r][2]; endfunction

task automatic m_reset();
    m_control = 8'h00;
    for (int i = 0; i < 8; i++) m_bank[i] = i < 6 ? 8'hA8 : 8'h00;
endtask

// typ 1: slot 3-1 (mapped at 4000-7FFF), typ 2: slot 3-3 (0000-FFFF, the block covers 0000-BFFF)
task automatic m_read(input int typ, input logic [15:0] a, output int kind, output int v);
    kind = K_DATA; v = 'hFF;
    if (typ == 1) begin
        if (a < 16'h4000 || a >= 16'h8000) ;
        else if (a < 16'h6000) begin kind = K_ROM; v = 'h2000 * (m_1fc4 & 'h0F) + (a & 'h1FFF); end
        else if (a >= 16'h7FC0 && a < 16'h7FD0)
            case (a & 'h0F)
                4:       begin kind = K_SRAM; v = a & 'h1FFF; end
                6:       v = firmware_sw ? 'hFB : 'hFF;
                default: ;
            endcase
        else begin kind = K_SRAM; v = a & 'h1FFF; end
    end else if (typ == 2) begin
        if (a >= 16'hC000) ;
        else if (m_control[2] && a >= 16'h7FF0 && a < 16'h7FF8) v = m_bank[a & 7];
        else if (m_is_ram(a >> 13)) begin kind = K_SRAM; v = a & 'h1FFF; end
        else if (m_is_empty(a >> 13)) ;
        else begin kind = K_ROM; v = 'h2000 * (m_bank[a >> 13] & 'h7F) + (a & 'h1FFF); end
    end
    if (kind == K_SRAM && !m_sram) begin kind = K_DATA; v = 'hFF; end
endtask

// sram: offset of the SRAM byte written, -1 none
task automatic m_write(input int typ, input logic [15:0] a, input logic [7:0] d, output int sram);
    sram = -1;
    if (typ == 1) begin
        if (a >= 16'h6000 && a < 16'h8000) sram = a & 'h1FFF;
    end else if (typ == 2) begin
        if (a >= 16'h6000 && a < 16'h7FF0)
            case (a & 'h1C00)
                'h0000: m_bank[2] = d;
                'h0400: m_bank[0] = d;
                'h0800: m_bank[3] = d;
                'h0C00: m_bank[1] = d;
                'h1000: m_bank[4] = d;
                'h1800: m_bank[5] = d;
                default: ;
            endcase
        else if (a == 16'h7FF9) m_control = d;
        else if (a < 16'hC000 && m_is_ram(a >> 13)) sram = a & 'h1FFF;
    end
    if (sram == 'h1FC4) m_1fc4 = d;
    if (!m_sram) sram = -1;
endtask

// ---------------------------------------------------------------- bus cycles
int n_rom[3], n_sram_rd[3], n_data[3], n_sram_wr[3], n_rb, n_fw, n_b1;

task automatic set_typ(input int typ);
    block_info.typ = typ == 1 ? MAPPER_FSA1FM1 : typ == 2 ? MAPPER_FSA1FM2 : MAPPER_OFFSET;
endtask

task automatic do_read(input string what, input int typ, input logic [15:0] a);
    int kind, v; bit ok;
    m_read(typ, a, kind, v);
    set_typ(typ);
    @(negedge clk); addr = a; mreq = 1; rd = 1; req = 1;
    @(negedge clk); req = 0; #1;
    case (kind)
        K_ROM:   ok = out.ram_cs === 1'b1 && out.sram_cs === 1'b0 && out.addr === 27'(v) && out.rnw === 1'b1 && out.data === 8'hFF;
        K_SRAM:  ok = out.ram_cs === 1'b0 && out.sram_cs === 1'b1 && out.addr === 27'(v) && out.rnw === 1'b1 && out.data === 8'hFF;
        default: ok = out.ram_cs === 1'b0 && out.sram_cs === 1'b0 && out.addr === '1 && out.data === 8'(v);
    endcase
    if (!ok) begin
        errors++;
        if (errors <= 20)
            $display("FAIL %s: typ %0d read %04h -> ram_cs %b sram_cs %b addr %07h rnw %b data %02h, expected %s %0h", what, typ, a,
                     out.ram_cs, out.sram_cs, out.addr, out.rnw, out.data, kind == K_ROM ? "ROM" : kind == K_SRAM ? "SRAM" : "data", v);
    end
    if (kind == K_ROM) n_rom[typ]++; else if (kind == K_SRAM) n_sram_rd[typ]++; else n_data[typ]++;
    if (typ == 2 && kind == K_DATA && m_control[2] && a >= 16'h7FF0 && a < 16'h7FF8) n_rb++;
    if (typ == 1 && a[15:4] == 12'h7FC && a[3:0] == 4'd6 && firmware_sw) n_fw++;
    @(negedge clk); mreq = 0; rd = 0;
    @(negedge clk);
endtask

task automatic do_write(input string what, input int typ, input logic [15:0] a, input logic [7:0] d);
    int sram; logic [7:0] b1;
    b1 = m_1fc4;
    m_write(typ, a, d, sram);
    set_typ(typ);
    @(negedge clk); addr = a; wdata = d; mreq = 1; wr = 1; req = 1;
    @(negedge clk); req = 0; #1;
    if (out.ram_cs === 1'b1 || out.data !== 8'hFF
        || (sram < 0 ? (out.sram_cs !== 1'b0 || out.rnw !== 1'b1)
                     : (out.sram_cs !== 1'b1 || out.rnw !== 1'b0 || out.addr !== 27'(sram)))) begin
        errors++;
        if (errors <= 20)
            $display("FAIL %s: typ %0d write %04h = %02h -> ram_cs %b sram_cs %b addr %07h rnw %b, expected SRAM offset %0d",
                     what, typ, a, d, out.ram_cs, out.sram_cs, out.addr, out.rnw, sram);
    end
    if (sram >= 0) n_sram_wr[typ]++;
    if (m_1fc4[3:0] != b1[3:0]) n_b1++;
    @(negedge clk); mreq = 0; wr = 0;
    @(negedge clk);
endtask

task automatic do_reset();
    @(negedge clk); rst = 1; repeat (2) @(negedge clk); rst = 0;
    m_reset();
endtask

// random address: mostly around the registers
function automatic logic [15:0] rnd_addr();
    case ($urandom_range(0, 9))
        0, 1:    return 16'h6000 + 16'($urandom_range(0, 'h1FFF));
        2:       return 16'h7FC0 + 16'($urandom_range(0, 15));
        3:       return {3'($urandom_range(0, 7)), 13'h1FC4};
        4:       return {3'($urandom_range(0, 7)), 13'h1FF0 + 13'($urandom_range(0, 15))};
        5:       return 16'h7FF0 + 16'($urandom_range(0, 15));
        default: return 16'($urandom);
    endcase
endfunction

function automatic logic [7:0] rnd_bank();
    case ($urandom_range(0, 3))
        0:       return 8'h80 + 8'($urandom_range(0, 15));
        default: return 8'($urandom);
    endcase
endfunction

logic [15:0] ra;
initial begin
    block_info = '0;
    block_info.sram_size = 16'd8;
    m_reset();
    repeat (3) @(negedge clk); rst = 0;

    // ---------------------------------------------------------------- directed
    do_read ("3-1 ROM bank F",          1, 16'h4000);
    do_read ("3-1 ROM bank F end",      1, 16'h5FFF);
    do_read ("3-1 SRAM 6000",           1, 16'h6000);
    do_read ("3-1 SRAM 7FBF",           1, 16'h7FBF);
    do_read ("3-1 UART data",           1, 16'h7FC0);
    do_read ("3-1 bank byte",           1, 16'h7FC4);
    do_read ("3-1 switch off",          1, 16'h7FC6);
    firmware_sw = 1;
    do_read ("3-1 switch on",           1, 16'h7FC6);
    do_read ("3-1 7FC7",                1, 16'h7FC7);
    do_read ("3-1 7FD0",                1, 16'h7FD0);
    do_read ("3-1 page 0",              1, 16'h3FFF);
    do_read ("3-1 page 2",              1, 16'h8000);
    do_write("3-1 bank 5",              1, 16'h7FC4, 8'hA5);
    do_read ("3-1 ROM bank 5",          1, 16'h4123);
    do_write("3-1 I/O write to SRAM",   1, 16'h7FC6, 8'h00);
    do_write("3-1 ROM write",           1, 16'h5FC4, 8'h03);
    do_read ("3-1 ROM still bank 5",    1, 16'h5FC4);
    do_read ("3-3 bank A8 region 0",    2, 16'h0000);
    do_read ("3-3 bank A8 region 5",    2, 16'hBFFF);
    do_read ("3-3 page 3",              2, 16'hC000);
    do_read ("3-3 7FF0 without control", 2, 16'h7FF0);
    do_write("3-3 control",             2, 16'h7FF9, 8'h04);
    for (int i = 0; i < 16; i++) do_read("3-3 read back", 2, 16'h7FF0 + 16'(i));
    do_write("3-3 region 2",            2, 16'h6000, 8'h10);
    do_write("3-3 region 0",            2, 16'h6400, 8'h11);
    do_write("3-3 region 3",            2, 16'h6800, 8'hFF);
    do_write("3-3 region 1",            2, 16'h6C00, 8'h13);
    do_write("3-3 region 4",            2, 16'h7000, 8'h14);
    do_write("3-3 nothing",             2, 16'h7400, 8'h55);
    do_write("3-3 region 5",            2, 16'h7800, 8'h15);
    do_write("3-3 nothing",             2, 16'h7C00, 8'h66);
    for (int i = 0; i < 8; i++) do_read("3-3 read back", 2, 16'h7FF0 + 16'(i));
    for (int i = 0; i < 6; i++) do_read("3-3 regions",   2, 16'(i * 'h2000 + 'h123));
    do_write("3-3 region 2 = SRAM",     2, 16'h63FF, 8'h84);
    do_read ("3-3 SRAM in region 2",    2, 16'h4567);
    do_write("3-3 SRAM write",          2, 16'h4567, 8'h12);
    do_write("3-3 bank of 3-1 = 2",     2, 16'h5FC4, 8'hF2);
    do_read ("3-1 ROM bank 2",          1, 16'h4000);
    do_write("3-3 region 2 = empty",    2, 16'h6000, 8'h8B);
    do_read ("3-3 empty region",        2, 16'h4567);
    do_write("3-3 empty: no write",     2, 16'h5FC4, 8'hF7);
    do_read ("3-1 ROM still bank 2",    1, 16'h4000);
    do_write("3-3 region 3 = SRAM",     2, 16'h6800, 8'h8F);
    do_write("3-3 7FC4 is a switch",    2, 16'h7FC4, 8'h09);
    do_read ("3-1 ROM still bank 2",    1, 16'h4000);
    do_write("3-3 7FF0 SRAM write",     2, 16'h7FF0, 8'h77);
    do_write("3-3 7FFA SRAM write",     2, 16'h7FFA, 8'h77);
    do_read ("3-3 7FF0 read back wins", 2, 16'h7FF0);
    do_read ("3-3 7FF8 SRAM",           2, 16'h7FF8);
    do_write("3-3 control off",         2, 16'h7FF9, 8'hFB);
    do_read ("3-3 7FF0 SRAM",           2, 16'h7FF0);
    do_write("other mapper: no write",  0, 16'h7FC4, 8'h01);
    do_write("other mapper: no write",  0, 16'h6000, 8'h01);
    do_read ("other mapper: nothing",   0, 16'h4000);
    do_read ("3-1 ROM still bank 2",    1, 16'h4000);
    do_read ("3-3 region 2 kept",       2, 16'h4000);
    do_reset();
    do_read ("reset: 3-1 bank kept",    1, 16'h4000);
    for (int i = 0; i < 6; i++) do_read("reset: 3-3 bank A8", 2, 16'(i * 'h2000));
    do_read ("reset: no read back",     2, 16'h7FF0);

    // no SRAM in the machine: no SRAM access at all
    m_sram = 0; block_info.sram_size = 16'd0;
    do_read ("no SRAM: 3-1 read",       1, 16'h6000);
    do_write("no SRAM: 3-1 write",      1, 16'h6000, 8'h00);
    do_write("no SRAM: 3-3 region 0",   2, 16'h6400, 8'h84);
    do_read ("no SRAM: 3-3 read",       2, 16'h0000);
    do_write("no SRAM: 3-3 write",      2, 16'h0000, 8'h00);
    m_sram = 1; block_info.sram_size = 16'd8;
    do_reset();

    // ---------------------------------------------------------------- random
    for (int n = 0; n < 200000; n++) begin
        int typ;
        typ = $urandom_range(0, 19) == 0 ? 0 : $urandom_range(1, 2);
        if ($urandom_range(0, 99) == 0)  firmware_sw = !firmware_sw;
        if ($urandom_range(0, 4999) == 0) do_reset();
        ra = rnd_addr();
        if ($urandom_range(0, 2) == 0) do_write("random", typ, ra, rnd_bank());
        else                           do_read ("random", typ, ra);
    end

    $display("reads ROM %0d/%0d, SRAM %0d/%0d, data %0d/%0d (read back %0d, switch on %0d); SRAM writes %0d/%0d, 3-1 bank changes %0d",
             n_rom[1], n_rom[2], n_sram_rd[1], n_sram_rd[2], n_data[1], n_data[2], n_rb, n_fw, n_sram_wr[1], n_sram_wr[2], n_b1);
    if (n_rom[1] < 1000 || n_rom[2] < 1000 || n_sram_rd[1] < 1000 || n_sram_rd[2] < 1000 || n_rb < 100 || n_fw < 100
        || n_sram_wr[1] < 1000 || n_sram_wr[2] < 1000 || n_b1 < 100) begin
        errors++;
        $display("FAIL: the random part did not reach every case");
    end
    if (errors == 0) $display("PASS fsa1fm_tb");
    else             $display("FAIL fsa1fm_tb: %0d errors", errors);
    $finish;
end

endmodule
