// dev_WD2793 connection styles (register maps as openMSX PhilipsFDC, NationalFDC, CanonFDC,
// SanyoFDC, ToshibaFDC, VictorFDC): WD2793 registers at the style's addresses, drive select,
// side and motor on the drive interface, IRQ / DRQ bits, disk change, control readback.
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_wd2793_style.sh
module wd2793_style_tb;

localparam int SYS = 21477270;

logic clk = 0, reset = 1;
always #1 clk = ~clk;

int errors = 0;
task automatic check(input string what, input logic ok);
    if (!ok) begin errors++; $display("FAIL %s", what); end
endtask

cpu_bus_if cpu_bus(clk, reset);
logic [15:0] addr = '0;
logic  [7:0] dbo  = '0;
logic        mreq = 0, rd = 0, wr = 0, req = 0;
assign cpu_bus.addr = addr;  assign cpu_bus.data = dbo;
assign cpu_bus.mreq = mreq;  assign cpu_bus.iorq = 1'b0;  assign cpu_bus.m1 = 1'b0;
assign cpu_bus.rd   = rd;    assign cpu_bus.wr   = wr;    assign cpu_bus.req = req;

logic [2:0] model = '0;
logic [1:0] dskchg_n = 2'b11;

FDD_if     FDD_bus();
assign FDD_bus.READYn     = 1'b0;
assign FDD_bus.INDEXn     = 1'b1;
assign FDD_bus.TRACK0n    = 1'b1;
assign FDD_bus.WPROTn     = 1'b1;
assign FDD_bus.READ_DATAn = 1'b1;
assign FDD_bus.DSKCHGn    = dskchg_n;

wire [7:0] data;
wire       oe;
dev_WD2793 #(.sysCLK(SYS)) dut (
    .cpu_bus(cpu_bus), .model(model), .floppy_drive_en(2'b11), .density(1'b0),
    .FDD_bus(FDD_bus), .cs(1'b1), .data(data), .data_oe_rq(oe)
);

task automatic mem_wr(input logic [15:0] a, input logic [7:0] d);
    @(negedge clk); addr = a; dbo = d; mreq = 1; wr = 1; req = 1;
    @(negedge clk); req = 0;
    repeat (3) @(negedge clk); mreq = 0; wr = 0;
    repeat (2) @(negedge clk);
endtask

// value and data_oe_rq while the read is active
task automatic mem_rd(input logic [15:0] a, output logic [7:0] d, output logic o);
    @(negedge clk); addr = a; mreq = 1; rd = 1; req = 1;
    @(negedge clk); req = 0;
    repeat (2) @(negedge clk);
    d = data; o = oe;
    mreq = 0; rd = 0;
    repeat (2) @(negedge clk);
endtask

task automatic do_reset(input logic [2:0] m);
    model = m;
    reset = 1; repeat (4) @(negedge clk); reset = 0; repeat (4) @(negedge clk);
endtask

// WD2793 track / sector registers at base+1 / base+2, status at base
task automatic wd_regs(input string s, input logic [15:0] base);
    logic [7:0] d; logic o;
    mem_wr(base, 8'hD0);                // stop the Restore of the master reset (no track 0 here)
    repeat (20) @(negedge clk);
    mem_wr(base + 16'd1, 8'h35);
    mem_wr(base + 16'd2, 8'h07);
    mem_rd(base + 16'd1, d, o); check($sformatf("%s: track register at %04h", s, base + 16'd1), o && d == 8'h35);
    mem_rd(base + 16'd2, d, o); check($sformatf("%s: sector register at %04h", s, base + 16'd2), o && d == 8'h07);
endtask

// Force Interrupt D8: INTRQ at once; a status read clears it, D0 then keeps it low
task automatic irq_on(input logic [15:0] base);
    mem_wr(base, 8'hD8);
    repeat (20) @(negedge clk);
endtask
task automatic irq_off(input logic [15:0] base);
    logic [7:0] d; logic o;
    mem_wr(base, 8'hD0);
    repeat (20) @(negedge clk);
    mem_rd(base, d, o);
endtask

function automatic logic drv_a();   return !FDD_bus.MOTORn && !FDD_bus.USEL; endfunction
function automatic logic drv_b();   return !FDD_bus.MOTORn &&  FDD_bus.USEL; endfunction

logic [7:0] d;
logic       o;

initial begin
    // ------------------------------------------------------------ Philips (regression)
    do_reset(3'd0);
    wd_regs("Philips", 16'h7FF8);
    wd_regs("Philips mirror in page 2", 16'hBFF8);
    mem_wr(16'h7FFC, 8'h01); check("Philips: side 1", !FDD_bus.SIDEn);
    mem_wr(16'h7FFD, 8'h81); check("Philips: drive B, motor", drv_b());
    irq_on(16'h7FF8);
    mem_rd(16'h7FFF, d, o); check("Philips: IRQ bit 6 low", o && d[6] == 1'b0);
    irq_off(16'h7FF8);

    // ------------------------------------------------------------ National (regression)
    do_reset(3'd1);
    wd_regs("National", 16'h7FB8);
    mem_wr(16'h7FBC, 8'b1101); check("National: drive A, side 1, motor", drv_a() && !FDD_bus.SIDEn);
    irq_on(16'h7FB8);
    mem_rd(16'h7FBC, d, o); check("National: IRQ bit 7", o && d[7]);
    irq_off(16'h7FB8);
    // openMSX NationalFDC: address & 3FC7h, registers x780-x787 mirrored up to x7BF, x7C0-x7FF is ROM
    wd_regs("National mirror 7F80", 16'h7F80);
    wd_regs("National mirror in page 2", 16'hBFA8);
    mem_rd(16'h7FC1, d, o); check("National: 7FC1 is not a register", !o);
    mem_rd(16'h7FF9, d, o); check("National: 7FF9 is not a register", !o);
    mem_rd(16'h7FFC, d, o); check("National: 7FFC is not a register", !o);
    mem_rd(16'h7F79, d, o); check("National: 7F79 is not a register", !o);
    mem_wr(16'h7FFC, 8'b1110); check("National: write 7FFC ignored", drv_a() && !FDD_bus.SIDEn);
    mem_wr(16'h7FF9, 8'h12);
    mem_rd(16'h7FB9, d, o); check("National: write 7FF9 ignored", o && d == 8'h35);

    // ------------------------------------------------------------ Canon (V-30F)
    do_reset(3'd3);
    wd_regs("Canon", 16'h7FF8);
    wd_regs("Canon mirror in page 0", 16'h3FF8);
    wd_regs("Canon mirror in page 2", 16'hBFF8);
    mem_rd(16'h7FFC, d, o); check($sformatf("Canon: control after reset reads 30h (%02h)", d), o && d == 8'h30);
    check("Canon: drive A, motor off after reset", FDD_bus.MOTORn && !FDD_bus.USEL);
    mem_wr(16'h7FFC, 8'b1101); check("Canon: drive B, side 1, motor", drv_b() && !FDD_bus.SIDEn);
    mem_rd(16'h7FFC, d, o); check($sformatf("Canon: control readback 3Dh (%02h)", d), o && d == 8'h3D);
    mem_wr(16'h7FFC, 8'b1000); check("Canon: drive A, side 0, motor", drv_a() && FDD_bus.SIDEn);
    mem_wr(16'h7FFC, 8'b1010); check("Canon: 2 = no drive", FDD_bus.MOTORn);
    mem_wr(16'h7FFC, 8'b1000);
    irq_on(16'h7FF8);
    mem_rd(16'h7FFC, d, o); check("Canon: IRQ bit 6", o && d[6] && !d[7]);
    irq_off(16'h7FF8);
    mem_rd(16'h7FFC, d, o); check("Canon: IRQ bit 6 clear", o && !d[6]);
    dskchg_n = 2'b10;
    mem_rd(16'h7FFC, d, o); check("Canon: disk change clears bit 4", o && !d[4]);
    dskchg_n = 2'b11;
    mem_rd(16'h7FFD, d, o); check("Canon: 7FFD is not a register", !o);

    // ------------------------------------------------------------ Sanyo (PHC-77)
    do_reset(3'd4);
    wd_regs("Sanyo", 16'h7FF8);
    mem_wr(16'h7FFC, 8'b1101); check("Sanyo: drive A, side 1, motor", drv_a() && !FDD_bus.SIDEn);
    mem_wr(16'h7FFF, 8'b1010); check("Sanyo: 7FFF drive B, motor", drv_b() && FDD_bus.SIDEn);
    mem_wr(16'h7FFE, 8'b1011); check("Sanyo: 3 = no drive", FDD_bus.MOTORn);
    mem_rd(16'h7FFD, d, o); check($sformatf("Sanyo: flags idle 3Fh (%02h)", d), o && d == 8'h3F);
    irq_on(16'h7FF8);
    mem_rd(16'h7FFC, d, o); check("Sanyo: IRQ bit 7", o && d[7] && !d[6]);
    irq_off(16'h7FF8);

    // ------------------------------------------------------------ Toshiba (HX-34)
    do_reset(3'd5);
    wd_regs("Toshiba", 16'h7FF0);
    mem_rd(16'h7FF8, d, o); check("Toshiba: 7FF8 is not a register", !o);
    mem_wr(16'h7FF4, 8'b11); check("Toshiba: side 1, motor (drive A)", drv_a() && !FDD_bus.SIDEn);
    mem_rd(16'h7FF4, d, o); check($sformatf("Toshiba: 7FF4 readback FFh (%02h)", d), o && d == 8'hFF);
    mem_wr(16'h7FF5, 8'h01); check("Toshiba: drive B", drv_b());
    mem_rd(16'h7FF5, d, o); check($sformatf("Toshiba: 7FF5 readback FFh (%02h)", d), o && d == 8'hFF);
    mem_wr(16'h7FF5, 8'h00); check("Toshiba: drive A", drv_a());
    mem_wr(16'h7FF4, 8'b10); check("Toshiba: side 0", FDD_bus.SIDEn);
    mem_rd(16'h7FF4, d, o); check($sformatf("Toshiba: 7FF4 readback FEh (%02h)", d), o && d == 8'hFE);
    mem_rd(16'h7FF6, d, o); check("Toshiba: no disk change, bit 0 = 1", o && d == 8'hFF);
    dskchg_n = 2'b10;
    mem_rd(16'h7FF6, d, o); check("Toshiba: disk change, bit 0 = 0", o && d == 8'hFE);
    dskchg_n = 2'b11;
    mem_rd(16'h7FF7, d, o); check($sformatf("Toshiba: flags idle FFh (%02h)", d), o && d == 8'hFF);
    irq_on(16'h7FF0);
    mem_rd(16'h7FF7, d, o); check("Toshiba: IRQ clears bit 6", o && !d[6] && d[7]);
    irq_off(16'h7FF0);

    // ------------------------------------------------------------ Victor (HC-95A)
    do_reset(3'd6);
    check("Victor: no drive after reset", FDD_bus.MOTORn);
    mem_rd(16'h7FFC, d, o); check($sformatf("Victor: control after reset 18h (%02h)", d), o && d == 8'h18);
    wd_regs("Victor", 16'h7FF8);
    mem_wr(16'h7FFC, 8'b00001); check("Victor: drive A, motor A, side 0", drv_a() && FDD_bus.SIDEn);
    mem_wr(16'h7FFC, 8'b01001); check("Victor: side 1", drv_a() && !FDD_bus.SIDEn);
    mem_rd(16'h7FFC, d, o); check($sformatf("Victor: control readback 01h, side bit inverted (%02h)", d), o && d == 8'h01);
    mem_wr(16'h7FFC, 8'b00101); check("Victor: drive B without motor B", FDD_bus.MOTORn && FDD_bus.USEL);
    mem_wr(16'h7FFC, 8'b00110); check("Victor: drive B, motor B", drv_b());
    mem_wr(16'h7FFC, 8'b10011); check("Victor: drives disabled", FDD_bus.MOTORn);
    mem_wr(16'h7FFC, 8'b00001);
    irq_on(16'h7FF8);
    mem_rd(16'h7FFC, d, o); check("Victor: IRQ bit 7", o && d[7] && !d[6]);
    irq_off(16'h7FF8);
    // system control 7FFDh (openMSX VictorHC9xSystemControl, mirrored into the FDC slot)
    mem_rd(16'h7FFD, d, o); check($sformatf("Victor: 7FFD after reset 80h (%02h)", d), o && d == 8'h80);
    mem_wr(16'h7FFD, 8'hFF); mem_rd(16'h7FFD, d, o); check($sformatf("Victor: 7FFD write FFh reads BFh (%02h)", d), o && d == 8'hBF);
    mem_wr(16'h7FFD, 8'h15); mem_rd(16'h7FFD, d, o); check($sformatf("Victor: 7FFD write 15h reads 95h (%02h)", d), o && d == 8'h95);
    mem_rd(16'h7FFC, d, o); check($sformatf("Victor: 7FFD write leaves the control alone (%02h)", d), o && d == 8'h09);
    mem_rd(16'h7FFE, d, o); check("Victor: 7FFE is not a register", !o);
    do_reset(3'd6);
    mem_rd(16'h7FFD, d, o); check($sformatf("Victor: 7FFD back to 80h after reset (%02h)", d), o && d == 8'h80);

    if (errors == 0) $display("PASS wd2793_style_tb");
    else             $display("FAIL wd2793_style_tb: %0d errors", errors);
    $finish;
end

endmodule
