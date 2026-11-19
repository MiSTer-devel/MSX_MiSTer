// V9938 / V9958 (ESE VDP): commands that read a point (POINT, LMMM, LMMV with a logical
// operation, LMMM with TIMP) in Graphic 4 (SCREEN 5) and Graphic 5 (SCREEN 6), every
// position of the point in the byte. Graphic 5 at x mod 4 = 3 read a stale point (MSX-View
// on the FS-A1GT: mouse cursor in vertical stripes).
//
// Lines 0 .. 15 get a pseudo random pattern through port 98h; the tb keeps the same data in
// a model and checks the VRAM (lines 0 .. 15, < 64 kB: the low bank, linear) and S#7.
//
//   wsl.exe -- bash rtl/peripheral/VIDEO/VDP/tb/run_vdp_point.sh       (ALT=<dir> other sources)

`timescale 1ns/1ps

module vdp_point_tb;

    logic clk = 0;
    always #23 clk = ~clk;                      // 21.477 MHz

    logic        reset = 1;
    logic        req = 0, wrt = 0;
    logic [15:0] adr = 0;
    logic  [7:0] dbo = 0;
    wire   [7:0] dbi;
    wire         we_n, dl_clk, dh_clk;
    wire  [16:0] vaddr;
    wire   [7:0] vdata;
    logic  [7:0] q_lo, q_hi;

    VDP VDP_i (
        .CLK21M(clk), .RESET(reset), .REQ(req), .ACK(), .WRT(wrt), .ADR(adr), .DBI(dbi), .DBO(dbo),
        .INT_N(), .PRAMOE_N(), .PRAMWE_N(we_n), .PRAMADR(vaddr), .PRAMDBI({q_hi, q_lo}),
        .PRAMDBO(vdata), .VDPSPEEDMODE(1'b0), .CENTERYJK_R25_N(1'b0),
        .PVIDEOR(), .PVIDEOG(), .PVIDEOB(), .PVIDEODE(), .HBLANK(), .VBLANK(),
        .PVIDEOHS_N(), .PVIDEOVS_N(), .PVIDEOCS_N(), .PVIDEODHCLK(dh_clk), .PVIDEODLCLK(dl_clk),
        .NTSC_PAL_TYPE(1'b1), .FORCED_V_MODE(1'b0), .BORDER(1'b0), .VDP_ID(5'b00010), .OFFSET_Y(7'd0)
    );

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

    logic [7:0] st;
    task automatic status(input int s);
        set_reg(15, 8'(s));
        @(posedge clk); adr <= 16'h0099; wrt <= 0; req <= 1;
        @(posedge clk); req <= 0;
        @(posedge clk); st = dbi;
        repeat (10) @(posedge clk);
    endtask

    int errors = 0;
    task automatic fail(input string s);
        errors++;
        if (errors <= 40) $display("  FAIL %s", s);
    endtask

    // ------------------------------------------------------------- model
    localparam int LINES = 16;
    logic [7:0] ref_mem [LINES * 128];
    int bpp, ppb, width;                        // bits per point, points per byte, points per line

    function automatic int pt(input int x, input int y);
        int sh = 8 - bpp * (x % ppb + 1);
        return (ref_mem[y * 128 + x / ppb] >> sh) & ((1 << bpp) - 1);
    endfunction

    task automatic pset_ref(input int x, input int y, input int c);
        int sh = 8 - bpp * (x % ppb + 1);
        int m  = ((1 << bpp) - 1) << sh;
        ref_mem[y * 128 + x / ppb] = 8'((ref_mem[y * 128 + x / ppb] & ~m) | ((c << sh) & m));
    endtask

    task automatic check_vram(input string what);
        int bad = 0;
        for (int a = 0; a < LINES * 128; a++)
            if (mem_lo[a] !== ref_mem[a]) begin
                bad++;
                if (bad <= 6) fail($sformatf("%s: VRAM %04Xh (line %0d, points %0d..%0d) = %02X, expected %02X",
                                             what, a, a / 128, (a % 128) * ppb, (a % 128) * ppb + ppb - 1,
                                             mem_lo[a], ref_mem[a]));
            end
        $display("  %-34s %s", what, bad ? $sformatf("%0d bytes wrong", bad) : "ok");
    endtask

    task automatic run_cmd(input int sx, sy, dx, dy, nx, ny, clr, arg, cmd);
        set_reg(32, 8'(sx)); set_reg(33, 8'(sx >> 8));
        set_reg(34, 8'(sy)); set_reg(35, 8'(sy >> 8));
        set_reg(36, 8'(dx)); set_reg(37, 8'(dx >> 8));
        set_reg(38, 8'(dy)); set_reg(39, 8'(dy >> 8));
        set_reg(40, 8'(nx)); set_reg(41, 8'(nx >> 8));
        set_reg(42, 8'(ny)); set_reg(43, 8'(ny >> 8));
        set_reg(44, 8'(clr)); set_reg(45, 8'(arg));
        set_reg(46, 8'(cmd));
        for (int i = 0; i < 2000; i++) begin
            status(2);
            if (!st[0]) return;
        end
        fail($sformatf("command %02X does not end", cmd));
    endtask

    task automatic fill();
        int s = 12345;
        set_reg(14, 8'h00); port_wr(2'd1, 8'h00); port_wr(2'd1, 8'h40);
        for (int a = 0; a < LINES * 128; a++) begin
            s = s * 1103515245 + 12345;
            ref_mem[a] = 8'(s >> 16);
            port_wr(2'd0, ref_mem[a]);
        end
    endtask

    // ------------------------------------------------------------- tests per mode
    task automatic test_mode(input string name, input logic [7:0] r0, input int b);
        int mask, c, s;
        bpp = b; ppb = 8 / b; width = 128 * ppb; mask = (1 << bpp) - 1;
        $display("%s", name);
        set_reg(0, r0);
        fill();
        check_vram("fill through port 98h");

        // POINT: each position in the byte
        begin
            int bad = 0;
            for (int x = 0; x < 2 * ppb; x++) begin
                run_cmd(x, 1, 0, 0, 0, 0, 0, 0, 8'h40);
                status(7);
                if (int'(st) != pt(x, 1)) begin
                    bad++;
                    fail($sformatf("POINT (%0d, 1) = %0d, expected %0d", x, st, pt(x, 1)));
                end
            end
            $display("  %-34s %s", "POINT", bad ? $sformatf("%0d points wrong", bad) : "ok");
        end

        // LMMM IMP: source and destination at a different position in the byte
        for (int y = 0; y < 3; y++) for (int x = 0; x < 13; x++) pset_ref(ppb + 3 + x, 8 + y, pt(1 + x, 2 + y));
        run_cmd(1, 2, ppb + 3, 8, 13, 3, 0, 0, 8'h90);
        check_vram("LMMM IMP");

        // LMMM TIMP: points of colour 0 leave the destination
        for (int y = 0; y < 2; y++) for (int x = 0; x < 14; x++) begin
            c = pt(3 + x, 4 + y);
            if (c != 0) pset_ref(2 * ppb + 2 + x, 11 + y, c);
        end
        run_cmd(3, 4, 2 * ppb + 2, 11, 14, 2, 0, 0, 8'h98);
        check_vram("LMMM TIMP");

        // LMMV XOR: reads every destination point
        for (int y = 0; y < 2; y++) for (int x = 0; x < 11; x++) pset_ref(5 + x, 13 + y, pt(5 + x, 13 + y) ^ (2 & mask));
        run_cmd(0, 0, 5, 13, 11, 2, 2, 0, 8'h83);
        check_vram("LMMV XOR");
    endtask

    initial begin
        repeat (20) @(posedge clk);
        reset = 0;
        repeat (20) @(posedge clk);
        set_reg(1, 8'h40);                      // display on, sprites off, 212 lines
        set_reg(8, 8'h0A);
        set_reg(9, 8'h80);
        set_reg(2, 8'h1F);

        test_mode("Graphic 4 (SCREEN 5)", 8'h06, 4);
        test_mode("Graphic 5 (SCREEN 6)", 8'h08, 2);

        $display("%s vdp_point_tb (%0d errors)", errors ? "FAIL" : "PASS", errors);
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("FAIL vdp_point_tb: timeout");
        $finish;
    end
endmodule
