// SRAM save (nvram) with the real CPU: msx_cpu + system_memory + sdram.sv with a chip model run the
// image of z80_timing_prog.py (every instruction, interrupts) from SDRAM while saves hold the CPU
// at random moments and read the SRAM over ch3. sram_save_wait_tb has only a model of the Z80 bus;
// the R800 on the single phase bus gives no bus phase while it waits.
// Checked: every save ends, the CPU goes on after it and stands during it, ch3 data is right, the
// bus transactions (fetch, read, write, I/O, interrupt acknowledge) are the same as of a second
// msx_cpu that is never held, every ch1 request begins in an announced clk.
// Parameters: R800 (1 = R800), FAST (r800_fast), CLKSEL (Z80 speed). Run: rtl/tb/run_sram_save_cpu.sh
`timescale 1ns/1ps
module sram_save_cpu_tb #(parameter R800 = 1, parameter FAST = 2, parameter CLKSEL = 0);

logic clk_sdram = 0, clk = 0;
always #5.82  clk_sdram = ~clk_sdram;
always #23.28 clk       = ~clk;
logic core_tgl = 0;
always @(posedge clk) core_tgl <= ~core_tgl;

clock_bus_if clock_bus(clk, clk_sdram);
clock #(.sysCLK(21477270)) u_clock (.clock_bus(clock_bus));

`include "z80_timing_cases.svh"

logic reset = 1, upload = 1, init = 1, cpu_held = 0;
int   errors = 0;

typedef struct packed { logic [2:0] kind; logic [15:0] a; logic [7:0] d; } tr_t;
localparam logic [2:0] K_F = 3'd0, K_R = 3'd1, K_W = 3'd2, K_I = 3'd3, K_O = 3'd4, K_A = 3'd5;

// one CPU with its interrupt source and transaction log (as r800_bus_tb)
`define CPU(NAME, WAITRQ, MEMQ)                                                                             \
    logic NAME``_m1_n, NAME``_mreq_n, NAME``_iorq_n, NAME``_rd_n, NAME``_wr_n, NAME``_rfsh_n, NAME``_acc;  \
    logic NAME``_active, NAME``_int = 0, NAME``_next, NAME``_free;                                          \
    logic [15:0] NAME``_a; logic [7:0] NAME``_do, NAME``_di;                                               \
    msx_cpu NAME (.r800_fast(2'(FAST)), .clock_bus(clock_bus.base_mp), .reset(reset), .clock_sel(2'(CLKSEL)), \
        .m1_wait(3'd1), .mem_wait(4'd0), .io_wait(4'd0), .ext_wait(WAITRQ), .r800(1'b0), .r800_sel(1'(R800)), \
        .r800_memdelay({1'b0, NAME``_a[12]}), .cmos_z80(1'b0), .vdp_io_wait(1'b0), .vdp_wr_hold(1'b0), .vdp_wr_wait(1'b0), \
        .io_hold(), .r800_active(NAME``_active), .bus_phase(), .bus_phase_next(NAME``_next), .acc_start(NAME``_acc),  \
        .mem_free(NAME``_free), .int_rq(NAME``_int), .di(NAME``_di), .m1_n(NAME``_m1_n), .mreq_n(NAME``_mreq_n), \
        .iorq_n(NAME``_iorq_n), .rd_n(NAME``_rd_n), .wr_n(NAME``_wr_n), .rfsh_n(NAME``_rfsh_n),            \
        .addr(NAME``_a), .dout(NAME``_do));                                                                 \
    tr_t  NAME``_q [$];                                                                                     \
    logic NAME``_act_q = 0; int NAME``_idx = 0; bit NAME``_arm = 0;                                        \
    wire  NAME``_inta = ~NAME``_iorq_n & ~NAME``_m1_n;                                                     \
    wire  NAME``_mem  = ~NAME``_mreq_n & NAME``_rfsh_n & (~NAME``_rd_n | ~NAME``_wr_n);                    \
    wire  NAME``_act  = NAME``_mem | (~NAME``_iorq_n & (~NAME``_rd_n | ~NAME``_wr_n)) | NAME``_inta;       \
    wire  NAME``_new  = NAME``_act && (!NAME``_act_q || NAME``_acc);                                        \
    assign NAME``_di  = ~NAME``_mreq_n ? MEMQ : NAME``_inta ? 8'hFF : NAME``_a[7:0] ^ 8'h5A;              \
    always @(posedge clk) begin                                                                             \
        NAME``_act_q <= NAME``_act;                                                                         \
        if (!reset && NAME``_active == 1'(R800) && NAME``_new) begin                                        \
            automatic tr_t t;                                                                               \
            t.a = NAME``_a; t.d = (~NAME``_wr_n) ? NAME``_do : 8'h00;                                       \
            t.kind = NAME``_inta ? K_A : ~NAME``_iorq_n ? (~NAME``_wr_n ? K_O : K_I) :                     \
                     ~NAME``_wr_n ? K_W : ~NAME``_m1_n ? K_F : K_R;                                         \
            NAME``_q.push_back(t);                                                                          \
            if (t.kind == K_A) NAME``_int <= 0;                                                             \
            if ((t.kind == K_F || t.kind == K_A) && NAME``_idx < N_CASES) begin                             \
                automatic bit again = 1;                                                                    \
                if (case_trig[NAME``_idx] != 0 && !NAME``_arm && int'(NAME``_a) == case_trig[NAME``_idx])  \
                    NAME``_int <= 1;                                                                        \
                while (again && NAME``_idx < N_CASES) begin                                                 \
                    again = 0;                                                                              \
                    if (!NAME``_arm) begin                                                                  \
                        if (int'(NAME``_a) == case_x[NAME``_idx]) NAME``_arm = 1;                           \
                    end else if (int'(NAME``_a) == case_y[NAME``_idx]) begin                                \
                        NAME``_idx++; NAME``_arm = 0; again = 1;                                            \
                    end                                                                                     \
                end                                                                                         \
            end                                                                                             \
        end                                                                                                 \
    end

wire cpu_wait;
logic [7:0] ref_mem [0:65535];
`CPU(free, 1'b0, ref_mem[free_a])
always @(posedge clk) if (free_mem && ~free_wr_n) ref_mem[free_a] <= free_do;

memory_bus_if bus_msx(), bus_upload(), bus_flash(), bus_backup();
memory_bus_if sd_ch1(), sd_ch2(), sd_ch3();
wave_bus_if   wave(), sd_ch4();
`CPU(held, cpu_wait, bus_msx.q)

localparam int RAM  = 27'h150000;   // 64 kB of the program, SDRAM
localparam int SRAM = 27'h148000;   // read by the save, SDRAM
localparam int NS   = 256;

assign bus_msx.ram_cs = held_mem;  assign bus_msx.rnw = held_wr_n;  assign bus_msx.addr = 27'(RAM) + {11'd0, held_a};
assign bus_msx.data   = held_do;   assign bus_msx.sram_cs = 1'b0;

// cpu_phase_next of the CPU, and of system_memory when it gives the request back
`ifdef PHASE_IN
logic cpu_phase = 0;
always @(posedge clk) cpu_phase <= held_next;
wire  sd_next = held_next;
`else
wire  mem_next;
wire  sd_next = held_next | mem_next;
`endif
system_memory #(.BRAM_WIDTH(18)) smem (.clk(clk), .memory_bus_msx(bus_msx), .memory_bus_upload(bus_upload),
    .memory_bus_flash(bus_flash), .memory_bus_backup(bus_backup),
    .memory_bus_sdram_ch1(sd_ch1), .memory_bus_sdram_ch2(sd_ch2), .memory_bus_sdram_ch3(sd_ch3),
    .wave_bus(wave), .wave_bus_sdram_ch4(sd_ch4), .upload, .cpu_held, .cpu_wait,
`ifdef PHASE_IN
    .cpu_phase);
`else
    .cpu_phase_next(mem_next));
`endif

assign bus_flash.ram_cs = 1'b0;  assign bus_flash.rnw = 1'b1;  assign bus_flash.addr = '0;
assign bus_flash.data = '0;      assign bus_flash.sram_cs = 1'b0;
assign wave.req = 1'b0;          assign wave.we = 1'b0;         assign wave.addr = '0;  assign wave.wdata = '0;

// sdram.sv: a ch1 access begins only in a clk announced one clk before (nothing else runs then)
logic ch1_q = 0, ann = 0;
int   off_phase = 0;
always @(posedge clk) begin
    ch1_q <= sd_ch1.ram_cs;
    ann   <= sd_next;
    if (!reset && sd_ch1.ram_cs && (!ch1_q || held_acc) && !ann) begin
        off_phase++;
        if (off_phase < 4) $display("FAIL ch1 request not announced at %0t", $time);
    end
end

wire  [15:0] dq, ctl_dq;
wire  [12:0] sa;
wire   [1:0] ba;
wire         dqml, dqmh, ncs, nwe, nras, ncas, cke, sclk;
sdram dut (
    .init(init), .clk(clk_sdram), .core_phase(core_tgl), .doRefresh(1'b0),
    .SDRAM_DQ(dq), .SDRAM_DQ_drv(ctl_dq), .SDRAM_A(sa), .SDRAM_DQML(dqml), .SDRAM_DQMH(dqmh), .SDRAM_BA(ba),
    .SDRAM_nCS(ncs), .SDRAM_nWE(nwe), .SDRAM_nRAS(nras), .SDRAM_nCAS(ncas), .SDRAM_CKE(cke), .SDRAM_CLK(sclk),
    .memory_bus_ch1(sd_ch1),
    .ch2_addr(sd_ch2.addr), .ch2_dout(sd_ch2.q), .ch2_din(sd_ch2.data), .ch2_req(sd_ch2.ram_cs), .ch2_rnw(sd_ch2.rnw),
    .ch2_ready(sd_ch2.sdram_ready), .ch2_done(sd_ch2.sdram_done),
    .ch3_addr(sd_ch3.addr), .ch3_dout(sd_ch3.q), .ch3_din(sd_ch3.data), .ch3_req(sd_ch3.ram_cs), .ch3_rnw(sd_ch3.rnw),
    .ch3_ready(sd_ch3.sdram_ready), .ch3_done(sd_ch3.sdram_done),
    .ch4_addr(sd_ch4.addr), .ch4_dout(sd_ch4.rdata), .ch4_din(sd_ch4.wdata), .ch4_req(sd_ch4.req), .ch4_rnw(~sd_ch4.we),
    .ch4_done(sd_ch4.ack),
    .cpu_phase_next(sd_next), .ch1_new(held_acc), .ch1_free(held_free)
);

// SDRAM chip (commands on posedge SDRAM_CLK = negedge clk), CL 2, as sdram_tb
logic [15:0] chip_mem [int];
logic [12:0] row_open [8];
logic [15:0] dq_drv = '0;
logic  [2:0] rd_pipe_v = 0;
int          rd_pipe_a [3];
assign dq = dq_drv;
always @(negedge clk_sdram) begin
    int a;
    dq_drv <= rd_pipe_v[1] ? (chip_mem.exists(rd_pipe_a[1]) ? chip_mem[rd_pipe_a[1]] : 16'h0000) : 16'h0000;
    rd_pipe_v    <= {rd_pipe_v[1:0], 1'b0};
    rd_pipe_a[1] <= rd_pipe_a[0];
    case ({nras, ncas, nwe})
        3'b011: row_open[{ncs, ba}] <= sa;
        3'b101: begin rd_pipe_v[0] <= 1'b1; rd_pipe_a[0] <= {ncs, ba, row_open[{ncs, ba}], sa[8:0]}; end
        3'b100: begin
            a = {ncs, ba, row_open[{ncs, ba}], sa[8:0]};
            if (!chip_mem.exists(a)) chip_mem[a] = 16'h0000;
            if (!dqml) chip_mem[a][7:0]  = ctl_dq[7:0];
            if (!dqmh) chip_mem[a][15:8] = ctl_dq[15:8];
        end
        default: ;
    endcase
end

task automatic core(input int n); repeat (n) @(posedge clk); #1; endtask
function automatic logic [7:0] pat(input int a); return 8'(a * 37 + (a >> 8) * 11 + 5); endfunction

logic        u_cs = 0;
logic [26:0] u_addr = '0;
logic  [7:0] u_din = '0;
assign bus_upload.ram_cs = u_cs;  assign bus_upload.rnw = 1'b0;  assign bus_upload.addr = u_addr;
assign bus_upload.data = u_din;   assign bus_upload.sram_cs = 1'b0;
task automatic fill(input int base, input int n, input bit prog);
    int i = 0;
    logic rdy;
    while (i < n) begin
        @(posedge clk); rdy = bus_upload.sdram_ready; #1;
        if (u_cs) u_cs = 0;
        else if (rdy) begin u_addr = 27'(base + i); u_din = prog ? ref_mem[i] : pat(base + i); u_cs = 1; i++; end
    end
    @(posedge clk); #1; u_cs = 0;
    core(3);
endtask

// backup channel (nvram: 1 clk request, ready from the clk after the next)
logic        b_req = 0;
logic [26:0] b_addr = '0;
assign bus_backup.ram_cs = b_req;  assign bus_backup.rnw = 1'b1;  assign bus_backup.addr = b_addr;
assign bus_backup.data = '0;       assign bus_backup.sram_cs = 1'b0;
task automatic backup_read(input int a, output bit ok);
    int t = 0;
    b_addr = 27'(a); b_req = 1; core(1); b_req = 0; core(1);
    while (!bus_backup.sdram_ready && t < 20000) begin core(1); t++; end
    ok = bus_backup.sdram_ready;
    if (ok && bus_backup.q !== pat(a)) begin
        errors++;
        if (errors < 10) $display("FAIL backup read %06h: %02h, expected %02h", a, bus_backup.q, pat(a));
    end
endtask

// transactions of both CPUs
int n = 0, held_n = 0;
always @(negedge clk) begin
    if (held_new && !reset && held_active == 1'(R800)) held_n++;
    while (free_q.size() != 0 && held_q.size() != 0) begin
        automatic tr_t s = free_q.pop_front();
        automatic tr_t f = held_q.pop_front();
        if (s !== f) begin
            errors++;
            if (errors <= 10)
                $display("FAIL transaction %0d (case %0d): free CPU kind %0d %04x %02x, held CPU kind %0d %04x %02x",
                         n, free_idx, s.kind, s.a, s.d, f.kind, f.a, f.d);
        end
        n++;
    end
end

int saves = 0, in_stall = 0;
bit dead = 0;
initial begin
    string hex;
    if (!$value$plusargs("hex=%s", hex)) hex = "z80_timing.hex";
    $readmemh(hex, ref_mem);
    core(5); init = 0;
    wait (sd_ch1.sdram_ready === 1'b1);
    core(4);
    fill(RAM, 65536, 1); fill(SRAM, NS, 0);
    upload = 0; core(4);
    reset = 0;
    while (held_idx < N_CASES - 2 && errors < 10 && !dead) begin
        int n0, t;
        bit ok;
        core(20 + $urandom % 600);
        cpu_held = 1;
        core(1 + ($urandom % 2 ? $urandom % 8 : $urandom % 300));   // cartridge image at once, else header first
        if (held.pace_stall) in_stall++;
        n0 = held_n;
        ok = 1;
        for (int i = 0; i < 24 && ok; i++) backup_read(SRAM + (saves * 24 + i) % NS, ok);
        if (!ok) begin errors++; dead = 1; $display("FAIL save %0d stuck: backup read not served (case %0d)", saves, held_idx); end
        if (held_n - n0 > 1) begin errors++; $display("FAIL CPU ran during save %0d: %0d accesses", saves, held_n - n0); end
        core($urandom % 50);
        cpu_held = 0;
        n0 = held_n;
        for (t = 0; t < 5000 && held_n == n0; t++) core(1);
        if (held_n == n0) begin errors++; dead = 1; $display("FAIL CPU does not go on after save %0d (case %0d)", saves, held_idx); end
        saves++;
    end
    errors += off_phase;
    $display("%s sram_save_cpu_tb %s fast=%0d clock_sel=%0d: %0d errors, %0d saves (%0d in a held T1), %0d transactions, case %0d of %0d",
             errors == 0 ? "PASS" : "FAILED", R800 != 0 ? "R800" : "Z80", FAST, CLKSEL, errors, saves, in_stall, n, held_idx, N_CASES - 2);
    $finish;
end

endmodule
