// dev_v99: VRAM fitted to the V9938 (param[6:5]: 0 = 128 kB, 1 = 64 kB, 2 = 16 kB), as openMSX
// VDPVRAM does it. A missing chip reads FF and ignores writes.
//   128 kB: every address has its own byte
//    64 kB: the upper 64 kB is missing
//    16 kB: VR = 1 (R#8 bit 3): mirrored four times in the lower 64 kB, the upper 64 kB is
//           missing; VR = 0: addresses with bit 14 are missing, bits 15 and 16 mirror
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_v99_vram.sh   (ALT=<v99.sv> another wrapper)
module v99_vram_tb;

logic clk = 0, rst = 1;
always #1 clk = ~clk;

clock_bus_if clock_bus(clk, clk);
cpu_bus_if   cpu_bus(clk, rst);
MSX::video_t video_bus;
vram_bus_if  vram_bus();
MSX::io_device_t io_device[3];

logic [15:0] addr = 0;
logic  [7:0] dout = 0;
logic        iorq = 0, wr = 0, rd = 0, iack = 0;
assign cpu_bus.addr = addr;
assign cpu_bus.data = dout;
assign cpu_bus.iorq = iorq;
assign cpu_bus.mreq = 0;
assign cpu_bus.m1   = 0;
assign cpu_bus.rd   = rd;
assign cpu_bus.wr   = wr;
assign cpu_bus.req  = iorq && (wr || rd) && !iack;      // as msx.sv
always @(posedge clk) iack <= iorq ? (iack | cpu_bus.req) : 1'b0;

logic [7:0] mem_lo [65536], mem_hi [65536];
always_ff @(posedge clk) begin
    if (vram_bus.we_lo) mem_lo[vram_bus.addr] <= vram_bus.data;
    if (vram_bus.we_hi) mem_hi[vram_bus.addr] <= vram_bus.data;
    vram_bus.q_lo <= mem_lo[vram_bus.addr];
    vram_bus.q_hi <= mem_hi[vram_bus.addr];
end

wire [7:0] data;
wire       interrupt;
dev_v99 dut (.cpu_bus(cpu_bus), .clock_bus(clock_bus), .video_bus(video_bus), .vram_bus(vram_bus),
             .io_device(io_device), .data(data), .interrupt(interrupt), .border(1'b0));

task automatic cyc(input int n); repeat (n) @(posedge clk); #0.1; endtask

task automatic out(input logic [7:0] port, input logic [7:0] value);
    addr = {8'h00, port}; dout = value; iorq = 1; wr = 1;
    cyc(9);
    iorq = 0; wr = 0;
    cyc(40);
endtask

logic [7:0] din;
task automatic inp(input logic [7:0] port);
    addr = {8'h00, port}; iorq = 1; rd = 1;
    cyc(9);
    din = data;
    iorq = 0; rd = 0;
    cyc(40);
endtask

task automatic set_reg(input int n, input logic [7:0] v);
    out(8'h99, v); out(8'h99, 8'h80 | 8'(n));
endtask

task automatic vwr(input int unsigned a, input logic [7:0] v);
    set_reg(14, 8'(a >> 14));
    out(8'h99, 8'(a)); out(8'h99, 8'h40 | 8'((a >> 8) & 6'h3F));
    out(8'h98, v);
    cyc(3000);                                   // access slot
endtask

task automatic vrd(input int unsigned a);
    set_reg(14, 8'(a >> 14));
    out(8'h99, 8'(a)); out(8'h99, 8'((a >> 8) & 6'h3F));
    cyc(3000);                                   // read ahead
    inp(8'h98);
endtask

// Model of openMSX VDPVRAM: physical byte of a CPU address, -1 = no chip
function automatic int phys(input int size, input bit vr, input int unsigned a);
    int unsigned m;
    case (size)
        128:     m = a & 17'h1FFFF;
        64:      m = a & 17'h1FFFF;
        default: m = vr ? (a & 17'h13FFF) : (a & 17'h07FFF);
    endcase
    if (m >= size * 1024) return -1;
    return m;
endfunction

int errors = 0;
int unsigned A[8] = '{'h00100, 'h04100, 'h08100, 'h0C100, 'h10100, 'h14100, 'h18100, 'h1C100};

task automatic run(input int size, input bit vr);
    byte unsigned model[int];
    int bad = 0;
    set_reg(8, vr ? 8'h08 : 8'h00);
    foreach (A[i]) begin
        int p = phys(size, vr, A[i]);
        vwr(A[i], 8'h11 * 8'(i + 1));
        if (p >= 0) model[p] = 8'h11 * 8'(i + 1);
        foreach (A[k]) begin
            int q = phys(size, vr, A[k]);
            logic [7:0] want = q < 0 ? 8'hFF : model.exists(q) ? model[q] : 8'h00;
            vrd(A[k]);
            if (din !== want) begin
                bad++;
                if (bad <= 4) $display("  %0d kB VR=%0d: after the write to %05h, %05h reads %02h, expected %02h",
                                       size, vr, A[i], A[k], din, want);
            end
        end
    end
    if (bad != 0) begin errors++; $display("FAIL %0d kB VR=%0d: %0d wrong reads", size, vr, bad); end
    else $display("ok   %0d kB VR=%0d", size, vr);
endtask

task automatic start(input int size);
    foreach (mem_lo[i]) begin mem_lo[i] = 0; mem_hi[i] = 0; end
    io_device[0] = '{mask: 8'hFC, port: 8'h98, param: 8'(size == 128 ? 0 : size == 64 ? 1 : 2) << 5,
                     mem_ref: '0, device_ref: '0, enable: 1'b1};
    rst = 1; cyc(20); rst = 0; cyc(200);
    set_reg(0, 8'h06); set_reg(1, 8'h00);        // Graphic 4, display off
endtask

initial begin
    io_device[1] = '{default: '0};
    io_device[2] = '{default: '0};
    start(128); run(128, 1);
    start(64);  run(64, 1);
    start(16);  run(16, 1);
    start(16);  run(16, 0);
    if (errors == 0) $display("PASS v99_vram_tb");
    else             $display("FAILED v99_vram_tb: %0d errors", errors);
    $finish;
end

endmodule
