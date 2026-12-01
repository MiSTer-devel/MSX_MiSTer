// video_idle: a live VDP passes through; without it a black picture with the line of both VDPs
// (1368 clk) and the frame of the last VDP frame (262 NTSC, 313 PAL lines; NTSC before any).
// Run: wsl.exe -- bash rtl/msx/devices/tb/run_video_idle.sh
module video_idle_tb;

logic clk = 0;
always #5 clk = ~clk;

logic [1:0] div = '0;
always @(posedge clk) div <= div + 1'd1;
wire ce = div == 2'd3;

logic        live = 0;
MSX::video_t vdp, video;
video_idle dut (.clk(clk), .ce(ce), .vdp_live(live), .vdp(vdp), .video(video));

// VDP model: 1368 clk lines, HS 100 clk, VS on line 0, R = FFh as a marker
int vdp_lines = 313, vh = 0, vv = 0;
always @(posedge clk) begin
    if (vh == 1367) begin vh <= 0; vv <= vv >= vdp_lines - 1 ? 0 : vv + 1; end
    else vh <= vh + 1;
end
always_comb begin
    vdp = '0;
    vdp.R = 8'hFF;
    vdp.HS = vh < 100;
    vdp.VS = vv < 3;
    vdp.ce_pix = ce;
end

int errors = 0;
task automatic chk(input string what, input int got, input int exp);
    if (got != exp) begin errors++; $display("FAIL %s: %0d (expected %0d)", what, got, exp); end
endtask

// clk between two HS and lines (HS) between two VS of the output
task automatic measure(output int line_clk, output int frame_lines);
    int  c = 0, l = 0;
    bit  hs_q = 1, vs_q = 1;
    forever begin @(posedge clk); if (video.HS && !hs_q) break; hs_q = video.HS; end
    hs_q = 1;
    forever begin @(posedge clk); c++; if (video.HS && !hs_q) break; hs_q = video.HS; end
    line_clk = c;
    forever begin @(posedge clk); if (video.VS && !vs_q) break; vs_q = video.VS; end
    vs_q = 1; hs_q = video.HS;
    forever begin
        @(posedge clk);
        if (video.HS && !hs_q) l++;
        if (video.VS && !vs_q) break;
        hs_q = video.HS; vs_q = video.VS;
    end
    frame_lines = l;
endtask

int lc, fl;
initial begin
    repeat (10) @(posedge clk);
    measure(lc, fl);
    chk("idle line", lc, 1368);
    chk("idle frame before any VDP (NTSC)", fl, 262);
    chk("idle R", video.R, 0);

    live = 1;
    repeat (3 * 313 * 1368) @(posedge clk);
    chk("live passes the VDP", video.R, 8'hFF);
    live = 0;
    measure(lc, fl);
    chk("idle line after PAL", lc, 1368);
    chk("idle frame after PAL", fl, 313);

    // a frame cut short by a reset keeps the standard
    live = 1;
    repeat (150 * 1368) @(posedge clk);
    live = 0;
    measure(lc, fl);
    chk("idle frame after a short PAL burst", fl, 313);

    vdp_lines = 262;
    live = 1;
    repeat (3 * 313 * 1368) @(posedge clk);
    live = 0;
    measure(lc, fl);
    chk("idle frame after NTSC", fl, 262);

    if (errors == 0) $display("PASS video_idle_tb");
    else             $display("FAILED video_idle_tb: %0d errors", errors);
    $finish;
end

endmodule
