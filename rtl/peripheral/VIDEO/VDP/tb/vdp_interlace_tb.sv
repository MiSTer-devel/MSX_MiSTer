// V9938 / V9958 (ESE VDP): interlace (R#9 IL) and even / odd pages (R#9 EO) for the MiSTer
// scaler. The scaler weaves two fields into one picture only when VGA_F1 toggles per field.
// sys/ascal.vhd latches F1 at the start of every line (i_flm) and at the first line of a field
// reads the value latched before, i.e. F1 of the last line of the previous field: 1 writes
// the field to the upper lines, 0 to the lower ones. The tb models exactly this.
//
// Per field the tb checks F1 holds from VS to the end of the picture, measures the start of
// the picture after VS and which page is shown (page 0 black, page 1 white; Graphic 4, R#2 =
// page 1). Expected, as openMSX VDP::getEvenOdd(): the field shown half a line lower shows
// the R#2 page and goes to the lower lines, the other one page 0 and the upper lines.
//
//   wsl.exe -- bash rtl/peripheral/VIDEO/VDP/tb/run_vdp_interlace.sh
//   +old : F1 = 0 as before (the checks must fail); ALT=<dir> VDP sources from <dir>

`timescale 1ns/1ps

module vdp_interlace_tb;
    import VDP_PACKAGE::*;

    logic clk = 0;
    always #23 clk = ~clk;                      // 21.477 MHz

    logic        reset = 1;
    logic        req = 0, wrt = 0;
    logic [15:0] adr = 0;
    logic  [7:0] dbo = 0;
    wire   [7:0] dbi;
    wire         int_n, we_n, dl_clk, dh_clk, de, hblank, vblank, hs_n, vs_n, il_out, f1_vdp;
    wire  [16:0] vaddr;
    wire   [7:0] vdata;
    logic  [7:0] q_lo, q_hi;
    wire   [5:0] r, g, b;

    VDP VDP_i (
        .CLK21M(clk), .RESET(reset), .REQ(req), .ACK(), .WRT(wrt), .ADR(adr), .DBI(dbi), .DBO(dbo),
        .INT_N(int_n), .PRAMOE_N(), .PRAMWE_N(we_n), .PRAMADR(vaddr), .PRAMDBI({q_hi, q_lo}),
        .PRAMDBO(vdata), .VDPSPEEDMODE(1'b0), .CENTERYJK_R25_N(1'b0),
        .PVIDEOR(r), .PVIDEOG(g), .PVIDEOB(b), .PVIDEODE(de), .HBLANK(hblank), .VBLANK(vblank),
        .PVIDEOIL(il_out), .PVIDEOF1(f1_vdp),
        .PVIDEOHS_N(hs_n), .PVIDEOVS_N(vs_n), .PVIDEOCS_N(), .PVIDEODHCLK(dh_clk), .PVIDEODLCLK(dl_clk),
        .NTSC_PAL_TYPE(1'b1), .FORCED_V_MODE(1'b0), .BORDER(1'b0), .VDP_ID(5'b00010), .OFFSET_Y(7'd0)
    );

    bit old = 0;
    initial old = $test$plusargs("old");
    wire f1 = old ? 1'b0 : f1_vdp;

    logic [7:0] mem_lo [65536], mem_hi [65536];
    initial foreach (mem_lo[i]) begin mem_lo[i] = 0; mem_hi[i] = 0; end
    always_ff @(posedge clk) begin
        if (~we_n & dl_clk & ~vaddr[16]) mem_lo[vaddr[15:0]] <= vdata;
        if (~we_n & dl_clk &  vaddr[16]) mem_hi[vaddr[15:0]] <= vdata;
        q_lo <= mem_lo[vaddr[15:0]];
        q_hi <= mem_hi[vaddr[15:0]];
    end

    task automatic port_wr(input logic [1:0] p, input logic [7:0] d);
        @(posedge clk); adr <= {14'h0026, p}; dbo <= d; wrt <= 1; req <= 1;
        @(posedge clk); req <= 0;
        repeat (40) @(posedge clk);
    endtask

    task automatic set_reg(input int n, input logic [7:0] v);
        port_wr(2'd1, v); port_wr(2'd1, 8'h80 | 8'(n));
    endtask

    // ------------------------------------------------------------- per field
    localparam int NF = 64;
    int  t = 0, field = 0, t_vs = 0, row = 0;
    int  f_start [NF];          // clk from VS to the first line of the picture
    bit  f_f1 [NF], f_f1_changed [NF], f_white [NF], f_il [NF];
    bit  f_up [NF];             // ascal writes the field to the upper lines
    bit  vs_prev = 1, vb_prev = 1, hb_prev = 1, f1_prev = 0, seen_white = 0, in_pic = 0;
    bit  flm = 0, sof = 0;      // ascal i_flm, i_sof
    wire white = r > 6'd30 && g > 6'd30;
    always @(posedge clk) begin
        t++;
        if (!vs_n && vs_prev) begin                 // VS: the next field
            if (field < NF) f_white[field] = seen_white;
            field++;
            t_vs = t;
            seen_white = 0;
            if (field < NF) begin f_f1_changed[field] = 0; f_start[field] = -1; f_il[field] = il_out; end
            in_pic = 1;
            sof = 1;
        end
        if (!hblank && !vblank && (hb_prev || vb_prev)) begin      // line start (ascal: DE rises)
            if (sof && field < NF) f_up[field] = flm;            // value of the line before
            sof = 0;
            flm = f1;
        end
        // VS .. end of the picture: F1 must hold (it changes at the start of the field, before VS)
        if (vblank && !vb_prev) in_pic = 0;
        if (field < NF && in_pic && f1 != f1_prev && field > 0) f_f1_changed[field] = 1;
        if (!vblank && vb_prev && field < NF) begin   // first line of the picture
            f_start[field] = t - t_vs;
            f_f1[field] = f1;
            row = 0;
        end
        if (!hblank && hb_prev && !vblank) row++;
        if (!vblank && !hblank && row >= 3 && row <= 20 && white) seen_white = 1;
        vs_prev = vs_n; vb_prev = vblank; hb_prev = hblank; f1_prev = f1;
    end

    task automatic wait_fields(input int k);
        int f = field + k;
        while (field < f) @(posedge clk);
    endtask

    int errors = 0;
    task automatic fail(input string s);
        errors++; $display("  FAIL %s", s);
    endtask

    // fields a .. a + n - 1 of the last run; eo: page 0 on the upper field
    task automatic check_fields(input string what, input int a, input int n, input bit il, input bit eo);
        int up_start = -1, lo_start = -1;
        $display("%s", what);
        for (int i = a; i < a + n; i++) begin
            $display("  field %2d: F1 %0d%s, ascal %s lines, picture %5d clk after VS, page %0d, IL out %0d", i, f_f1[i],
                     f_f1_changed[i] ? " (changed between VS and the end of the picture)" : "",
                     f_up[i] ? "upper" : "lower", f_start[i], f_white[i], f_il[i]);
            if (f_f1_changed[i]) fail($sformatf("field %0d: F1 changed between VS and the end of the picture", i));
            if (f_il[i] != il) fail($sformatf("field %0d: PVIDEOIL %0d, expected %0d", i, f_il[i], il));
            if (!il) begin
                if (f_f1[i]) fail($sformatf("field %0d: F1 = 1 without interlace", i));
                continue;
            end
            if (i > a && f_f1[i] == f_f1[i - 1]) fail($sformatf("field %0d: F1 did not toggle", i));
            if (f_up[i]) up_start = f_start[i]; else lo_start = f_start[i];
            // field in the upper lines: page 0 with EO; lower lines: the R#2 page
            if (f_white[i] != (eo ? !f_up[i] : 1'b1))
                fail($sformatf("field %0d: page %0d in the %s lines", i, f_white[i], f_up[i] ? "upper" : "lower"));
        end
        if (il) begin
            if (up_start < 0 || lo_start < 0) fail("no field in the upper lines and one in the lower lines");
            else if (lo_start - up_start != CLOCKS_PER_LINE / 2)
                fail($sformatf("field in the lower lines starts %0d clk later than the upper one, expected %0d",
                               lo_start - up_start, CLOCKS_PER_LINE / 2));
        end
    endtask

    initial begin
        repeat (20) @(posedge clk);
        reset = 0;
        repeat (20) @(posedge clk);
        set_reg(0, 8'h06);                      // Graphic 4 (SCREEN 5)
        set_reg(1, 8'h40);
        set_reg(2, 8'h3F);                      // name table 08000h (page 1)
        set_reg(5, 8'hEF); set_reg(11, 8'h00); set_reg(6, 8'h0F);
        set_reg(7, 8'h04);
        set_reg(8, 8'h22);                      // TP, sprites off
        set_reg(9, 8'h80);                      // 212 lines, NTSC, no interlace
        set_reg(18, 8'h00); set_reg(23, 8'h00); set_reg(25, 8'h00); set_reg(26, 8'h00); set_reg(27, 8'h00);
        set_reg(16, 8'h00); port_wr(2'd2, 8'h00); port_wr(2'd2, 8'h00);   // 0: black
        set_reg(16, 8'h04); port_wr(2'd2, 8'h07); port_wr(2'd2, 8'h00);   // 4: blue
        set_reg(16, 8'h0F); port_wr(2'd2, 8'h77); port_wr(2'd2, 8'h07);   // 15: white
        set_reg(14, 8'h02);                     // VRAM 08000h: page 1, lines 0 .. 31 white
        port_wr(2'd1, 8'h00); port_wr(2'd1, 8'h40);
        repeat (32 * 128) port_wr(2'd0, 8'hFF);

        wait_fields(3);
        check_fields("No interlace (R#9 = 80)", field - 2, 2, 0, 0);

        set_reg(9, 8'h8C);                      // IL, EO
        wait_fields(6);
        check_fields("Interlace with even / odd pages (R#9 = 8C, HB-F1XV word processor)", field - 4, 4, 1, 1);

        set_reg(9, 8'h88);                      // IL only: R#2 page in both fields
        wait_fields(6);
        check_fields("Interlace, one page (R#9 = 88)", field - 4, 4, 1, 0);

        set_reg(9, 8'h80);
        wait_fields(5);
        check_fields("Interlace off again (R#9 = 80)", field - 2, 2, 0, 0);

        $display("%s vdp_interlace_tb%s (%0d errors)", errors ? "FAIL" : "PASS", old ? " +old" : "", errors);
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("FAIL vdp_interlace_tb: timeout");
        $finish;
    end
endmodule
