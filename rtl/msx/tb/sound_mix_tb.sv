// sound_mix: per-source volume (OSD and 1chipMSX registers), full-width sum, single clipping
// (gain x2, saturation to 16 bit).
// Run: wsl.exe -- bash rtl/msx/tb/run_sound_mix.sh [alt_sound_mix.sv]
module sound_mix_tb;

localparam int LAT = 3;                 // clk from a volume change to the output

logic clk = 0;
MSX::sound_t opll, scc, psg, dac, opm_L, opm_R;
MSX::sound_t pcm = '0;                  // turbo R PCM, set before apply
MSX::sound_t opl4_L = '0, opl4_R = '0;  // MoonSound, set before apply
logic mute = 0;                         // turbo R PCM: all sound muted
logic keybeep, tape;
MSX::volume_t     volume     = '0;                       // all 0 dB
MSX::ocm_volume_t ocm_volume = '{psg: 7, scc: 7, opll: 7, mstr: 0};  // 1chipMSX default
logic signed [15:0] sound_L, sound_R;

sound_mix dut (.*);

int errors = 0, checked = 0;

// OSD code -> gain x128, from the dB value of the menu item
function automatic int osd_ref(input logic [2:0] code);
    real db[8] = '{0.0, -3.0, -6.0, -9.0, -12.0, 0.0, 6.0, 3.0};
    int g;
    if (code == 5) return 0;
    g = int'(128.0 * (10.0 ** (db[code] / 20.0)));   // int'() rounds
    return g > 255 ? 255 : g;
endfunction

// 1chipMSX level -> gain x128, relative to the default (level 7, master 0); after the
// emsx_top.vhd mixer: three ranges of (level - master), each a multiplier and a shift
function automatic int ocm_ref_scc(input logic [2:0] vol, mstr);       // SCC and OPLL
    int l = int'(vol) - int'(mstr), m;
    if (vol == 0 || mstr == 7) return 0;
    if (l >= 5)      m = 4 * (l - 1);           // >> 4
    else if (l >= 2) m = 2 * (l + 2);           // >> 5
    else             m = l + 6;                 // >> 6
    return (m * 128 + 12) / 24;
endfunction

function automatic int ocm_ref_psg(input logic [2:0] vol, mstr);
    int l = int'(vol) - int'(mstr), m;
    if (vol == 0 || mstr == 7) return 0;
    if (l >= 5)      m = 4 * l;
    else if (l >= 1) m = 2 * (l + 3);
    else             m = l + 7;
    return (m * 128 + 14) / 28;
endfunction

function automatic int ocm_ref_pcm(input logic [2:0] mstr);
    return mstr <= 1 ? 128 : mstr <= 4 ? 64 : mstr <= 6 ? 32 : 0;
endfunction

function automatic int coef(input int osd, ocm);
    return (osd * ocm + 64) / 128;
endfunction

function automatic logic signed [15:0] ref_clip(input longint v);
    if (v > 16383)  return 16'sh7FFF;
    if (v < -16384) return 16'sh8000;
    return 16'(2 * v);
endfunction

task automatic apply(input int a, b, c, d, eL, eR, input logic kb, tp);
    longint common, sL, sR;
    int c_psg, c_scc, c_opll, c_pcm, c_kc;
    logic signed [15:0] expL, expR;
    opll = 18'(a); scc = 18'(b); psg = 18'(c); dac = 18'(d); opm_L = 18'(eL); opm_R = 18'(eR);
    keybeep = kb; tape = tp;
    c_psg  = coef(osd_ref(volume.psg),      ocm_ref_psg(ocm_volume.psg,  ocm_volume.mstr));
    c_kc   = coef(osd_ref(volume.keyclick), ocm_ref_psg(ocm_volume.psg,  ocm_volume.mstr));
    c_scc  = coef(osd_ref(volume.scc),      ocm_ref_scc(ocm_volume.scc,  ocm_volume.mstr));
    c_opll = coef(osd_ref(volume.opll),     ocm_ref_scc(ocm_volume.opll, ocm_volume.mstr));
    c_pcm  = coef(osd_ref(volume.pcm),      ocm_ref_pcm(ocm_volume.mstr));
    common = longint'(a) * c_opll + longint'(b) * c_scc + longint'(c) * c_psg
           + longint'(d) * osd_ref(volume.dac) + longint'(int'(pcm)) * c_pcm
           + (kb ? 512 * c_kc : 0) + (tp ? 2048 * osd_ref(volume.tape) : 0);
    sL = common + longint'(eL) * osd_ref(volume.opm) + longint'(int'(opl4_L)) * osd_ref(volume.opl4);
    sR = common + longint'(eR) * osd_ref(volume.opm) + longint'(int'(opl4_R)) * osd_ref(volume.opl4);
    expL = mute ? 16'sd0 : ref_clip(sL >>> 7);
    expR = mute ? 16'sd0 : ref_clip(sR >>> 7);
    repeat (LAT) begin #1 clk = 1; #1 clk = 0; end
    checked++;
    if (sound_L !== expL || sound_R !== expR) begin
        errors++;
        if (errors <= 10)
            $display("FAIL opll=%0d scc=%0d psg=%0d dac=%0d opm=%0d/%0d kb=%b tape=%b vol=%h ocm=%h: L=%0d exp %0d, R=%0d exp %0d",
                     a, b, c, d, eL, eR, kb, tp, volume, ocm_volume, sound_L, expL, sound_R, expR);
    end
endtask

// Uniform value in the range of one device type (3 x 16 bit signed)
function automatic int rnd_dev();
    return $signed($urandom_range(196607)) - 98304;
endfunction

// One source alone at 1000 (x2 at the output), checked against a fixed value
task automatic one(input string what, input int exp_out);
    repeat (LAT) begin #1 clk = 1; #1 clk = 0; end
    checked++;
    if (sound_L !== 16'(exp_out) || sound_R !== 16'(exp_out)) begin
        errors++;
        $display("FAIL %s: L=%0d R=%0d, expected %0d", what, sound_L, sound_R, exp_out);
    end
endtask

initial begin
    // Default volumes: the mix of the core before the volumes, exact gain x2
    apply(0, 0, 0, 0, 0, 0, 0, 0);
    apply(100, -50, 16, -128, 7, -7, 1, 0);
    apply(0, 0, 0, 0, 0, 0, 1, 1);
    // Clipping limits
    apply(16383, 0, 0, 0, 0, 0, 0, 0);
    apply(16384, 0, 0, 0, 0, 0, 0, 0);
    apply(-16384, 0, 0, 0, 0, 0, 0, 0);
    apply(-16385, 0, 0, 0, 0, 0, 0, 0);
    // Sum of sources above 16 bit must clip, not wrap
    apply(30000, 30000, 0, 0, 0, 0, 0, 0);
    apply(0, 0, 49104, 0, 0, 0, 0, 0);              // 3x PSG at maximum
    apply(-32768, 0, 0, -16384, -32768, -32768, 0, 0);
    apply(32767, 32767, 32767, 32767, 32767, -32768, 1, 1);
    apply(98301, 0, 0, 0, -98304, 98301, 0, 0);
    // turbo R PCM: one more source; mute silences everything
    pcm = 18'sd16256; apply(0, 0, 0, 0, 0, 0, 0, 0);
    pcm = -18'sd16384; apply(1000, 0, 0, 0, 0, 0, 1, 0);
    mute = 1; apply(30000, 0, 0, 0, 5, 5, 1, 1);
    mute = 0; pcm = '0;

    // Fixed values: PSG at 1000 through each OSD step and a few 1chipMSX levels
    {opll, scc, dac, opm_L, opm_R, keybeep, tape} = '0; psg = 18'sd1000;
    volume.psg = 0; one("PSG 0 dB", 2000);
    volume.psg = 1; one("PSG -3 dB", 1420);         // 1000 * 91 / 128
    volume.psg = 2; one("PSG -6 dB", 1000);
    volume.psg = 3; one("PSG -9 dB", 702);          // 1000 * 45 / 128 = 351.5
    volume.psg = 4; one("PSG -12 dB", 500);
    volume.psg = 5; one("PSG off", 0);
    volume.psg = 6; one("PSG +6 dB", 3984);         // 1000 * 255 / 128 = 1992.2
    volume.psg = 7; one("PSG +3 dB", 2828);         // 1000 * 181 / 128 = 1414.1
    volume.psg = 0;
    ocm_volume.psg = 4; one("1chipMSX PSG 4", 1000);        // 14 / 28
    ocm_volume.psg = 0; one("1chipMSX PSG 0", 0);
    ocm_volume.psg = 7; ocm_volume.mstr = 7; one("1chipMSX master 7", 0);
    ocm_volume.mstr = 0; psg = '0;
    // OPM and MoonSound are stereo, each side with the same gain
    volume.opm = 2; opm_L = 18'sd1000; opm_R = 18'sd1000; one("OPM -6 dB", 1000);
    volume.opm = 0; {opm_L, opm_R} = '0;
    volume.opl4 = 4; opl4_L = 18'sd1000; opl4_R = 18'sd1000; one("MoonSound -12 dB", 500);
    volume.opl4 = 0; {opl4_L, opl4_R} = '0;
    volume.keyclick = 5; keybeep = 1; one("key click off", 0);
    volume.keyclick = 0; keybeep = 0;
    volume.tape = 2; tape = 1; one("tape -6 dB", 2048);
    volume.tape = 0; tape = 0;

    // Random samples and volumes
    for (int i = 0; i < 200000; i++) begin
        pcm  = 18'($signed($urandom_range(32767)) - 16384);
        opl4_L = 18'(rnd_dev()); opl4_R = 18'(rnd_dev());
        mute = $urandom_range(15) == 0;
        volume = $urandom;
        ocm_volume = $urandom_range(3) == 0 ? MSX::ocm_volume_t'($urandom) : '{psg: 7, scc: 7, opll: 7, mstr: 0};
        apply(rnd_dev(), rnd_dev(), rnd_dev(), rnd_dev(), rnd_dev(), rnd_dev(),
              1'($urandom), 1'($urandom));
    end
    mute = 0;
    // Mostly unclipped region
    for (int i = 0; i < 200000; i++) begin
        pcm = 18'($signed($urandom_range(32767)) - 16384) / 32;
        opl4_L = 18'(rnd_dev() / 32); opl4_R = 18'(rnd_dev() / 32);
        volume = $urandom;
        ocm_volume = MSX::ocm_volume_t'($urandom);
        apply(rnd_dev() / 32, rnd_dev() / 32, rnd_dev() / 32, rnd_dev() / 32,
              rnd_dev() / 32, rnd_dev() / 32, 1'($urandom), 1'($urandom));
    end

    if (errors == 0) $display("PASS sound_mix_tb (%0d vectors)", checked);
    else             $display("FAILED sound_mix_tb: %0d errors of %0d", errors, checked);
    $finish;
end

endmodule
