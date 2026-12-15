// SRAM save (nvram) while the CPU waits: the save holds the CPU by /WAIT, mostly inside a read
// of SDRAM, and reads the SRAM through the backup channel (SDRAM ch3). sdram.sv starts a ch3
// read only while ch1 is free, so the save must not wait for the CPU it holds (black screen
// after "SRAM Autosave" on machines with SRAM). Real sdram.sv with a chip model, real
// system_memory; the CPU is a Z80 bus at 3.58 / 7.16 / 10.7 MHz (T state of 6 / 3 / 2 clk_core)
// that samples /WAIT in the middle of T2 / Tw and the read data half a T state later.
// Checked: every backup read is served, its data and the data of every CPU read are right, the
// CPU stands still while held, CPU writes held over the save land once with the right value,
// every ch1 request begins in a clk announced by cpu_phase_next of the CPU or of system_memory
// (sdram.sv starts other work only outside them).
// ALT dir without the cpu_held port: /WAIT = the save pause (wiring before the fix).
// Without the cpu_phase port (NO_PHASE): first version of the fix, request given back at once.
// With it as an input (PHASE_IN): second version, given back in a bus phase of the CPU.
// The real CPU is in sram_save_cpu_tb.
// Run: wsl.exe -- bash rtl/tb/run_sram_save_wait.sh
`timescale 1ns/1ps
module sram_save_wait_tb;

logic clk_sdram = 0, clk_core = 0;
always #5.82  clk_sdram = ~clk_sdram;
always #23.28 clk_core  = ~clk_core;
logic core_tgl = 0;
always @(posedge clk_core) core_tgl <= ~core_tgl;

memory_bus_if bus_msx(), bus_upload(), bus_flash(), bus_backup();
memory_bus_if sd_ch1(), sd_ch2(), sd_ch3();
wave_bus_if   wave(), sd_ch4();
logic upload = 1, init = 1, cpu_held = 0;
wire  cpu_wait, mem_next;

`ifdef OLD
system_memory #(.BRAM_WIDTH(18)) smem (.clk(clk_core), .memory_bus_msx(bus_msx), .memory_bus_upload(bus_upload),
    .memory_bus_flash(bus_flash), .memory_bus_backup(bus_backup),
    .memory_bus_sdram_ch1(sd_ch1), .memory_bus_sdram_ch2(sd_ch2), .memory_bus_sdram_ch3(sd_ch3),
    .wave_bus(wave), .wave_bus_sdram_ch4(sd_ch4), .upload);
assign cpu_wait = cpu_held;
`else
system_memory #(.BRAM_WIDTH(18)) smem (.clk(clk_core), .memory_bus_msx(bus_msx), .memory_bus_upload(bus_upload),
    .memory_bus_flash(bus_flash), .memory_bus_backup(bus_backup),
    .memory_bus_sdram_ch1(sd_ch1), .memory_bus_sdram_ch2(sd_ch2), .memory_bus_sdram_ch3(sd_ch3),
`ifdef NO_PHASE
    .wave_bus(wave), .wave_bus_sdram_ch4(sd_ch4), .upload, .cpu_held, .cpu_wait);
`elsif PHASE_IN
    .wave_bus(wave), .wave_bus_sdram_ch4(sd_ch4), .upload, .cpu_held, .cpu_phase, .cpu_wait);
`else
    .wave_bus(wave), .wave_bus_sdram_ch4(sd_ch4), .upload, .cpu_held, .cpu_wait, .cpu_phase_next(mem_next));
`define MEM_NEXT
`endif
`endif
`ifndef MEM_NEXT
assign mem_next = 1'b0;
`endif

assign bus_flash.ram_cs = 1'b0;  assign bus_flash.rnw = 1'b1;  assign bus_flash.addr = '0;
assign bus_flash.data = '0;      assign bus_flash.sram_cs = 1'b0;
assign wave.req = 1'b0;          assign wave.we = 1'b0;         assign wave.addr = '0;  assign wave.wdata = '0;

// CPU (Z80 bus): T states of tlen clk_core, cpu_phase_next one clk before each T state
int tlen = 6, tcnt = 0;
wire cpu_phase_next = tcnt == tlen - 1;
logic cpu_phase = 0, mem_phase = 0;
always @(posedge clk_core) begin
    tcnt      <= tcnt >= tlen - 1 ? 0 : tcnt + 1;
    cpu_phase <= cpu_phase_next;
    mem_phase <= mem_next;
end

// sdram.sv: a ch1 access begins only in a cpu_phase clk (nothing else runs then)
logic ch1_q = 0;
int   off_phase = 0;
always @(posedge clk_core) begin
    ch1_q <= sd_ch1.ram_cs;
    if (!upload && sd_ch1.ram_cs && !ch1_q && !cpu_phase && !mem_phase) begin
        off_phase++;
        if (off_phase < 4) $display("FAIL ch1 request outside cpu_phase at %0t (T = %0d clk)", $time, tlen);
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
    .cpu_phase_next(cpu_phase_next | mem_next), .ch1_new(1'b0), .ch1_free(1'b0)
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

localparam int RAM  = 27'h14C000;   // CPU RAM in SDRAM
localparam int ROM  = 27'h010000;   // CPU ROM in BRAM
localparam int SRAM = 27'h148000;   // SRAM in SDRAM, read by the save
localparam int N    = 256;

logic [7:0] ref_mem [int];
int errors = 0;
task automatic core(input int n); repeat (n) @(posedge clk_core); #1; endtask
function automatic logic [7:0] pat(input int a); return 8'(a * 37 + (a >> 8) * 11 + 5); endfunction

// upload channel
logic        u_cs = 0;
logic [26:0] u_addr = '0;
logic  [7:0] u_din = '0;
assign bus_upload.ram_cs = u_cs;  assign bus_upload.rnw = 1'b0;  assign bus_upload.addr = u_addr;
assign bus_upload.data = u_din;   assign bus_upload.sram_cs = 1'b0;
task automatic fill(input int base);
    int i = 0;
    logic rdy;
    while (i < N) begin
        @(posedge clk_core); rdy = bus_upload.sdram_ready; #1;
        if (u_cs) u_cs = 0;
        else if (rdy) begin u_addr = 27'(base + i); u_din = pat(base + i); u_cs = 1; ref_mem[base + i] = u_din; i++; end
    end
    @(posedge clk_core); #1; u_cs = 0;
    core(3);
endtask

// CPU bus
logic        c_cs = 0, c_rnw = 1;
logic [26:0] c_addr = '0;
logic  [7:0] c_din = '0;
assign bus_msx.ram_cs = c_cs;  assign bus_msx.rnw = c_rnw;  assign bus_msx.addr = c_addr;
assign bus_msx.data = c_din;   assign bus_msx.sram_cs = 1'b0;

bit cpu_run = 0;
int cpu_acc = 0, cpu_waits = 0;
task automatic t_start; @(posedge clk_core); while (!cpu_phase_next) @(posedge clk_core); #1; endtask
task automatic t2_wait;                         // T2, then Tw while /WAIT: sampled in the middle
    bit w;
    t_start();                                  // T2
    forever begin
        repeat (tlen / 2) @(posedge clk_core);
        w = cpu_wait; #1;
        if (!w) break;
        cpu_waits++;
        t_start();                              // Tw
    end
endtask
task automatic cpu_access(input int a, input bit wr, input logic [7:0] v);
    t_start();                                  // T1
    c_addr = 27'(a); c_rnw = !wr; c_din = v; c_cs = 1;
    if (wr) ref_mem[a] = v;
    t2_wait();
    t_start();                                  // T3: read data taken at its start
    if (!wr && bus_msx.q !== ref_mem[a]) begin
        errors++;
        if (errors < 10) $display("FAIL CPU read %06h at T = %0d clk: %02h, expected %02h", a, tlen, bus_msx.q, ref_mem[a]);
    end
    c_cs = 0; c_rnw = 1;
    cpu_acc++;
endtask
initial forever begin
    if (!cpu_run) core(1);
    else begin
        int a;
        a = ($urandom % 5 == 0) ? ROM + $urandom % N : RAM + $urandom % N;
        cpu_access(a, a >= RAM && $urandom % 6 == 0, 8'($urandom));
    end
end

// backup channel (nvram: 1 clk request, ready from the clk after the next)
logic        b_req = 0;
logic [26:0] b_addr = '0;
assign bus_backup.ram_cs = b_req;  assign bus_backup.rnw = 1'b1;  assign bus_backup.addr = b_addr;
assign bus_backup.data = '0;       assign bus_backup.sram_cs = 1'b0;
int b_max = 0;
task automatic backup_read(input int a, output bit ok);
    int t = 0;
    b_addr = 27'(a); b_req = 1; core(1); b_req = 0; core(1);
    while (!bus_backup.sdram_ready && t < 20000) begin core(1); t++; end
    ok = bus_backup.sdram_ready;
    if (t > b_max) b_max = t;
    if (ok && bus_backup.q !== ref_mem[a]) begin
        errors++;
        if (errors < 10) $display("FAIL backup read %06h: %02h, expected %02h", a, bus_backup.q, ref_mem[a]);
    end
endtask

initial begin
    int saves = 0, stuck = 0;
    core(5); init = 0;
    wait (sd_ch1.sdram_ready === 1'b1);
    core(4);
    fill(RAM); fill(ROM); fill(SRAM);
    upload = 0; core(4);
    cpu_run = 1;
    for (int sp = 0; sp < 3; sp++) begin
        tlen = sp == 0 ? 6 : sp == 1 ? 3 : 2;
        for (int k = 0; k < 40; k++) begin
            int acc0, acc1;
            bit ok;
            core(20 + $urandom % 400);
            cpu_held = 1;                               // save starts: pause
            core(1 + ($urandom % 2 ? $urandom % 8 : $urandom % 3000));   // cartridge image at once, else header first
            acc0 = cpu_acc;
            ok = 1;
            for (int i = 0; i < 64 && ok; i++) backup_read(SRAM + (k * 64 + i) % N, ok);
            if (!ok) begin
                stuck++;
                if (stuck < 4) $display("FAIL T = %0d clk: backup read not served while the CPU waits (save %0d)", tlen, k);
            end
            acc1 = cpu_acc;
            if (acc1 - acc0 > 1) begin
                errors++;
                if (errors < 10) $display("FAIL CPU ran during the save: %0d accesses", acc1 - acc0);
            end
            core($urandom % 50);
            cpu_held = 0;
            saves++;
        end
    end
    cpu_run = 0; core(100);
    for (int i = 0; i < N; i++) cpu_access(RAM + i, 0, 8'h00);     // CPU writes held over saves
    errors += stuck + off_phase;
    $display("%0d saves, %0d CPU accesses (%0d wait states), backup read at most %0d clk", saves, cpu_acc, cpu_waits, b_max);
    if (errors == 0) $display("PASS sram_save_wait_tb");
    else             $display("FAILED sram_save_wait_tb: %0d errors (%0d saves stuck)", errors, stuck);
    $finish;
end

endmodule
