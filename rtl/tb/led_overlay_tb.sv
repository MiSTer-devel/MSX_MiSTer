// led_overlay: status LED bar in the picture. A synthetic picture (R = x, G = y) of 212
// lines, V99x8 timing (ce_pix a square wave, 512 per line) or +tms (ce_pix every 4 clk, 256
// per line). Every pixel of a frame is checked against a model built from the label ROM
// (led_overlay_gen.py --mem): position, darkened background, colours; only the labels of lit
// LEDs are drawn, Off passes the picture through, Auto shows them AUTO_FRAMES fields after a change.
//
//   wsl.exe -- bash rtl/tb/run_led_overlay.sh      (+ppm=<prefix>: frames of the On test)

`timescale 1ns/1ps

module led_overlay_tb;

    localparam int AUTO = 3;
    logic clk = 0;
    always #23 clk = ~clk;

    bit tms = 0;
    int DIV, HTOT, HBL;
    localparam int VTOT = 262, VBL = 30, VACT = 212;
    initial begin
        tms  = $test$plusargs("tms");
        DIV  = tms ? 4 : 2;
        HTOT = tms ? 320 : 640;
        HBL  = tms ? 64 : 128;
    end

    logic        reset = 1;
    logic  [1:0] mode = 0;
    MSX::leds_t  leds = '0;
    MSX::video_t vin, vout;

    led_overlay #(.AUTO_FRAMES(AUTO)) dut (
        .clk(clk), .reset(reset), .mode(mode), .leds(leds), .video_in(vin), .video_out(vout)
    );

    // ------------------------------------------------------------ picture
    int ph = 0, hc = 0, vc = 0, frame = 0;
    always @(posedge clk) begin
        ph <= ph == DIV - 1 ? 0 : ph + 1;
        if (ph == DIV - 1) begin
            hc <= hc == HTOT - 1 ? 0 : hc + 1;
            if (hc == HTOT - 1) begin
                vc <= vc == VTOT - 1 ? 0 : vc + 1;
                if (vc == VTOT - 1) frame <= frame + 1;
            end
        end
    end
    always_comb begin
        vin = '0;
        vin.ce_pix = ph == 0;
        vin.hblank = hc < HBL;
        vin.vblank = vc < VBL || vc >= VBL + VACT;
        vin.HS     = hc >= 8 && hc < 40;
        vin.VS     = vc >= 3 && vc < 6;
        vin.DE     = ~(vin.hblank | vin.vblank);
        vin.R = 8'(hc - HBL); vin.G = 8'(vc - VBL); vin.B = 8'h55;
    end

    // ------------------------------------------------------------ model
    logic [11:0] rom [256];               // {in the bar, LED, rows}
    initial begin
        string f;
        foreach (rom[i]) rom[i] = 12'h700;
        if (!$value$plusargs("rom=%s", f)) begin $display("FAIL +rom=<file> missing"); $finish; end
        $readmemh(f, rom);
    end
    int bar_x0 = -1, bar_w = 0;             // from the ROM: first box column, columns in boxes
    initial begin
        #1;
        for (int i = 0; i < 256; i++) if (rom[i][11]) begin if (bar_x0 < 0) bar_x0 = i; bar_w++; end
    end

    function automatic logic [23:0] led_rgb(input int i);
        case (i)
            0: return 24'h40FF40;               // FDD green
            3: return 24'hFF4040;               // PAUSE red
            5: return 24'h40FFFF;               // R800 cyan
            default: return 24'hFFFF40;         // CAPS, KANA, TURBO yellow
        endcase
    endfunction

    // expected colour of pixel (x, y) of the active picture
    function automatic logic [23:0] expect_px(input int x, input int y, input bit shown);
        logic [23:0] pic = {8'(x), 8'(y), 8'h55};
        int ox = tms ? x : x / 2, row = y - (VACT - 13);
        logic [5:0] on = {leds.r800, leds.turbo, leds.pause, leds.kana, leds.caps, leds.fdd};
        int led = rom[ox][10:8];
        if (!shown || !rom[ox][11] || led > 5 || !on[led] || row < 0 || row >= 9) return pic;
        if (row < 8 && rom[ox][row]) return led_rgb(led);
        return {2'b00, pic[23:18], 2'b00, pic[15:10], 2'b00, pic[7:2]};
    endfunction

    // ------------------------------------------------------------ capture of the output
    MSX::video_t vin_q;
    int  ox = 0, oy = -1, errors = 0, sync_err = 0;
    logic [23:0] img [VACT][512];
    bit  oce_q = 0, ohb_q = 1, ovb_q = 1;
    always @(posedge clk) begin
        vin_q <= vin;
        if (!reset && (vout.HS !== vin_q.HS || vout.VS !== vin_q.VS || vout.DE !== vin_q.DE ||
                       vout.hblank !== vin_q.hblank || vout.vblank !== vin_q.vblank || vout.ce_pix !== vin_q.ce_pix))
            sync_err++;
        if (vout.vblank) oy = -1;
        else if (!vout.hblank && ohb_q) begin oy++; ox = 0; end
        if (vout.ce_pix && !oce_q && !vout.hblank && !vout.vblank && oy >= 0 && oy < VACT && ox < 512) begin
            img[oy][ox] = {vout.R, vout.G, vout.B};
            ox++;
        end
        oce_q = vout.ce_pix; ohb_q = vout.hblank; ovb_q = vout.vblank;
    end

    task automatic wait_frames(input int n);
        int f = frame + n;
        while (frame < f) @(posedge clk);
    endtask

    // the frame captured last (call right after the start of a frame)
    task automatic check_frame(input string what, input bit shown);
        int bad = 0, w = tms ? 256 : 512;
        for (int y = 0; y < VACT; y++)
            for (int x = 0; x < w; x++)
                if (img[y][x] !== expect_px(x, y, shown)) begin
                    bad++;
                    if (bad <= 5) $display("  FAIL %s: pixel (%0d, %0d) = %06X, expected %06X", what, x, y, img[y][x], expect_px(x, y, shown));
                end
        if (bad) errors++;
        $display("  %-40s %s", what, bad ? $sformatf("%0d pixels wrong", bad) : "ok");
    endtask

    task automatic write_ppm(input string name);
        int fd, w = tms ? 256 : 512;
        fd = $fopen(name, "w");
        $fwrite(fd, "P3\n%0d %0d\n255\n", w, VACT);
        for (int y = 0; y < VACT; y++)
            for (int x = 0; x < w; x++) $fwrite(fd, "%0d %0d %0d\n", img[y][x][23:16], img[y][x][15:8], img[y][x][7:0]);
        $fclose(fd);
    endtask

    initial begin
        string ppm = "";
        void'($value$plusargs("ppm=%s", ppm));
        repeat (10) @(posedge clk);
        $display("led_overlay_tb, %s timing, bar columns %0d .. %0d", tms ? "TMS9918 (256 px)" : "V99x8 (512 px)",
                 bar_x0, bar_x0 + bar_w - 1);
        if (bar_x0 != 4 || bar_w < 100) begin errors++; $display("  FAIL bar in the ROM at column %0d, %0d wide", bar_x0, bar_w); end
        reset = 0;

        mode = 0; leds = '1;
        wait_frames(3); check_frame("Off: picture unchanged", 0);

        mode = 1; leds = '0;
        wait_frames(2); check_frame("On: nothing lit, picture unchanged", 1);

        leds.fdd = 1; leds.kana = 1; leds.r800 = 1;
        wait_frames(2); check_frame("On: FDD KANA R800 lit", 1);
        if (ppm != "") write_ppm({ppm, "_on1.ppm"});

        leds = '0; leds.caps = 1; leds.pause = 1; leds.turbo = 1;
        wait_frames(2); check_frame("On: CAPS PAUSE TURBO lit", 1);
        if (ppm != "") write_ppm({ppm, "_on2.ppm"});

        mode = 2;
        wait_frames(AUTO + 2); check_frame("Auto: no change, hidden", 0);
        leds.fdd = 1;
        wait_frames(1); check_frame("Auto: shown after FDD lit", 1);
        wait_frames(AUTO + 1); check_frame("Auto: hidden again", 0);

        if (sync_err) begin errors++; $display("  FAIL sync / blanking / ce_pix not passed through (%0d clk)", sync_err); end
        $display("%s led_overlay_tb%s (%0d errors)", errors ? "FAIL" : "PASS", tms ? " +tms" : "", errors);
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("FAIL led_overlay_tb: timeout");
        $finish;
    end
endmodule
