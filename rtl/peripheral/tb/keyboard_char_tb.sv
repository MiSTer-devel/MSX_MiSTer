// keyboard, character mode: one PC layout on one machine table.
// Vectors (tools/CreateKeyMap/core/kbd_tables.py --tb): every character key on every level and
// every dead key combination of the layout, with the matrix key the tables give. Checked on the
// whole matrix, sampled every clock:
//   - the key (and the dead key of the machine before it) is pressed with its own modifiers,
//     whatever Shift / AltGr are held on the PC,
//   - modifiers change T_MOD before a key appears and T_MOD after it disappears, never with it,
//   - a dead key of the machine is held for T_HOLD,
//   - after the release the matrix is back at the keys held on the PC.
// Then: two keys held together, a key taking over, autorepeat, Ctrl, GRAPH held (positional),
// a short tap, events queued during a sequence, positional mode, no table, layout change.
// Run: wsl.exe -- bash rtl/peripheral/tb/run_keyboard_char.sh
module keyboard_char_tb;

localparam int T_MOD = 40, T_HOLD = 300;
localparam logic [8:0] jis_code[3] = '{9'h051, 9'h06A, 9'h013};
localparam logic [7:0] jis_pos[3]  = '{8'h25, 8'h14, 8'h64};

logic clk = 0;
always #50 clk = ~clk;

logic [10:0]      ps2_key = '0;
logic  [3:0]      layout = '0;
logic  [3:0]      kb_row = '0;
logic             kana = 0;
wire   [7:0]      kb_data;
wire              pause;
MSX::kb_memory_t  upload = '{default: '0};

keyboard #(.T_MOD(T_MOD), .T_HOLD(T_HOLD)) dut
    (.clk(clk), .reset(1'b0), .ps2_key(ps2_key), .layout(layout), .kb_row(kb_row), .kb_data(kb_data),
     .upload_memory(upload), .pause(pause), .kana(kana));

// ---- the matrix, every clock -----------------------------------------------------------------
logic [127:0] snap, cur = '1;
longint       cyc = 0;
logic [127:0] hist[$];
longint       ht[$];
always @(negedge clk) begin
    for (int r = 0; r < 16; r++) begin kb_row = 4'(r); #1; snap[r * 8 +: 8] = kb_data; end
    cyc++;
    if (snap !== cur) begin hist.push_back(snap); ht.push_back(cyc); cur = snap; end
end

function automatic logic [2:0] mods_of(input logic [127:0] s);      // {CODE, GRAPH, SHIFT}
    return ~{s[52], s[50], s[48]};
endfunction
function automatic logic [127:0] keys_of(input logic [127:0] s);    // pressed keys but SHIFT, GRAPH, CODE
    logic [127:0] k = ~s;
    k[48] = 0; k[50] = 0; k[52] = 0;
    return k;
endfunction
function automatic logic [127:0] key_bit(input logic [7:0] pos);
    return 128'd1 << (int'(pos[7:4]) * 8 + int'(pos[2:0]));
endfunction

int errors = 0;
string label;
task automatic fail(input string what);
    errors++;
    if (errors <= 30) $display("FAIL %s: %s", label, what);
endtask

task automatic ev(input logic [8:0] code, input logic down);
    @(negedge clk); #30; ps2_key = {~ps2_key[10], down, code};
    @(negedge clk); #30;
endtask
task automatic idle(input int n);
    repeat (n) @(negedge clk);
    #30;
endtask
localparam int SETTLE = 12;                                 // an event that types nothing
localparam int PRESS = T_MOD + 100;                         // a key: the search in the tables, then T_MOD
localparam int RELEASE = T_HOLD + T_MOD + 30;

// ---- memories ---------------------------------------------------------------------------------
logic  [7:0] postab [512];
logic [15:0] chartab [1024];
task automatic send(input bit chars, input int n);
    @(negedge clk); #30; upload.rq = 1; upload.chars = chars;
    for (int a = 0; a < n; a++) begin
        upload.addr = 11'(a);
        upload.data = chars ? (a[0] ? chartab[a >> 1][15:8] : chartab[a >> 1][7:0]) : postab[a];
        upload.we = 1; @(negedge clk); #30;
        upload.we = 0; @(negedge clk); #30;
    end
    upload.rq = 0;
endtask

// ---- one vector -------------------------------------------------------------------------------
// States from hist[a]: no key, k1 with m1 or k2 with m2; t0 = time of the key event.
task automatic check_states(input int a, input longint t0, input logic [127:0] k1, input logic [2:0] m1,
                            input logic [127:0] k2, input logic [2:0] m2);
    for (int i = a; i < hist.size(); i++) begin
        logic [127:0] prev = i > 0 ? hist[i - 1] : '1;
        logic [127:0] k = keys_of(hist[i]), kp = keys_of(prev);
        logic [2:0]   m = mods_of(hist[i]);
        longint       tp = i > a ? ht[i - 1] : t0;
        if (k != 0 && !((k == k1 && m == m1) || (k == k2 && m == m2)))
            fail($sformatf("keys %h with modifiers %b", k, m));
        if (k != kp && m != mods_of(prev))
            fail("key and modifiers change together");
        if (k != 0 && kp == 0 && ht[i] - tp < T_MOD)
            fail($sformatf("key appears %0d clocks after the last change", ht[i] - tp));
        if (k == 0 && kp != 0 && i + 1 < hist.size() && ht[i + 1] - ht[i] < T_MOD)
            fail($sformatf("change %0d clocks after the key went", ht[i + 1] - ht[i]));
    end
endtask

task automatic run_vec(input logic [8:0] dcode, input logic dsh, dag, input logic [8:0] code, input logic sh, ag,
                       input int kind, input logic [7:0] pos, input logic [2:0] mods,
                       input logic [7:0] dpos, input logic [2:0] dmods);
    logic [127:0] phys, want;
    int           a;
    longint       t0;
    label = $sformatf("layout %0d dead %03h/%b%b key %03h/%b%b", layout, dcode, dsh, dag, code, sh, ag);
    a = hist.size();
    if (dcode != 0) begin                           // dead key of the PC layout: types nothing
        if (dsh) ev(9'h012, 1);
        if (dag) ev(9'h111, 1);
        ev(dcode, 1); ev(dcode, 0);
        if (dag) ev(9'h111, 0);
        if (dsh) ev(9'h012, 0);
        idle(SETTLE);
        for (int i = a; i < hist.size(); i++)
            if (keys_of(hist[i]) != 0) fail("the dead key presses a matrix key");
        if (cur !== '1) fail("matrix not free after the dead key");
    end
    if (sh) ev(9'h012, 1);
    if (ag) ev(9'h111, 1);
    idle(SETTLE);
    phys = '1;
    phys[48] = ~sh;                                 // AltGr is not a key of the matrix
    if (cur !== phys) fail($sformatf("PC modifiers give %h", ~cur));

    a  = hist.size();
    t0 = cyc;
    ev(code, 1);
    idle(kind == 2 ? T_HOLD + 2 * T_MOD + PRESS : PRESS);
    case (kind)
        0: if (hist.size() != a) fail("a key that types nothing changes the matrix");
        1: begin
            check_states(a, t0, key_bit(pos), mods, key_bit(pos), mods);
            if (keys_of(cur) != key_bit(pos) || mods_of(cur) != mods)
                fail($sformatf("holds %h with %b, expected %h with %b", keys_of(cur), mods_of(cur), key_bit(pos), mods));
        end
        2: begin
            int d = -1;
            check_states(a, t0, key_bit(dpos), dmods, key_bit(pos), mods);
            for (int i = a; i < hist.size(); i++)
                if (d < 0 && keys_of(hist[i]) == key_bit(dpos)) d = i;
            if (d < 0 || d + 1 >= hist.size()) fail("no dead key of the machine");
            else if (ht[d + 1] - ht[d] < T_HOLD) fail($sformatf("dead key held %0d clocks", ht[d + 1] - ht[d]));
            if (keys_of(cur) != key_bit(pos) || mods_of(cur) != mods)
                fail($sformatf("holds %h with %b, expected %h with %b", keys_of(cur), mods_of(cur), key_bit(pos), mods));
        end
    endcase

    a  = hist.size();
    t0 = cyc;
    ev(code, 0);
    idle(RELEASE);
    if (kind != 0) check_states(a, t0, key_bit(pos), mods, key_bit(pos), mods);
    if (cur !== phys) fail($sformatf("after the release %h, expected %h", ~cur, ~phys));
    if (ag) ev(9'h111, 0);
    if (sh) ev(9'h012, 0);
    idle(SETTLE);
    if (cur !== '1) fail($sformatf("matrix not free: %h", ~cur));
endtask

// ---- directed tests ---------------------------------------------------------------------------
logic [8:0] a_code, b_code, c_code, d_code;        // two keys without modifiers, one with, one with a dead key
logic [7:0] a_pos, b_pos, c_pos, d_pos;
logic [2:0] c_mods, d_mods;
logic       c_sh, d_sh, d_ag;
bit         have_a = 0, have_b = 0, have_c = 0, have_d = 0;

task automatic expect_matrix(input string what, input logic [127:0] keys, input logic [2:0] mods);
    if (keys_of(cur) != keys || mods_of(cur) != mods)
        fail($sformatf("%s: %h with %b, expected %h with %b", what, keys_of(cur), mods_of(cur), keys, mods));
endtask

task automatic directed();
    logic [8:0]   graph = 9'h1FF;
    logic [127:0] ctrl = key_bit(8'h61);
    int           a;
    label = $sformatf("layout %0d", layout);
    for (int c = 511; c >= 0; c--) if (postab[c] == 8'h62 && c != 'h111) graph = 9'(c);
    if (!have_a || !have_b || !have_c || graph == 9'h1FF) begin fail("no keys for the directed tests"); return; end

    // two keys with the same modifiers are held together
    ev(a_code, 1); idle(PRESS);
    ev(b_code, 1); idle(100);
    expect_matrix("two keys", key_bit(a_pos) | key_bit(b_pos), 3'd0);
    ev(a_code, 0); idle(RELEASE);
    expect_matrix("second key left", key_bit(b_pos), 3'd0);
    ev(b_code, 0); idle(RELEASE);
    if (cur !== '1) fail("two keys: matrix not free");

    // a key with other modifiers takes over
    ev(a_code, 1); idle(PRESS);
    if (c_sh) ev(9'h012, 1);
    a = hist.size();
    ev(c_code, 1); idle(T_HOLD + T_MOD + PRESS);
    check_states(a, cyc - (T_HOLD + T_MOD + PRESS), key_bit(a_pos), 3'd0, key_bit(c_pos), c_mods);
    expect_matrix("key taking over", key_bit(c_pos), c_mods);
    ev(a_code, 0); idle(SETTLE);
    expect_matrix("release of the first key", key_bit(c_pos), c_mods);
    ev(c_code, 0); idle(RELEASE);
    if (c_sh) ev(9'h012, 0);
    idle(SETTLE);
    if (cur !== '1) fail("key taking over: matrix not free");

    // autorepeat of the PC keyboard does not take the places of other keys
    ev(a_code, 1); idle(PRESS);
    repeat (6) ev(a_code, 1);
    ev(b_code, 1); idle(100);
    expect_matrix("autorepeat", key_bit(a_pos) | key_bit(b_pos), 3'd0);
    ev(a_code, 0); ev(b_code, 0); idle(RELEASE);
    if (cur !== '1) fail("autorepeat: matrix not free");

    // Ctrl stays pressed
    ev(9'h014, 1); ev(a_code, 1); idle(PRESS);
    expect_matrix("Ctrl and a key", key_bit(a_pos) | ctrl, 3'd0);
    ev(a_code, 0); ev(9'h014, 0); idle(RELEASE);
    if (cur !== '1) fail("Ctrl: matrix not free");

    // GRAPH held: the key goes by position
    ev(graph, 1); ev(a_code, 1); idle(SETTLE);
    expect_matrix("GRAPH and a key", key_bit(postab[a_code]), 3'b010);
    ev(a_code, 0); ev(graph, 0); idle(SETTLE);
    if (cur !== '1) fail("GRAPH: matrix not free");

    // a short tap is held for T_HOLD
    a = hist.size();
    ev(a_code, 1); ev(a_code, 0); idle(RELEASE + T_MOD);
    if (hist.size() < a + 2 || keys_of(hist[a]) != key_bit(a_pos)) fail("short tap not typed");
    else if (ht[a + 1] - ht[a] < T_HOLD) fail($sformatf("short tap held %0d clocks", ht[a + 1] - ht[a]));
    if (cur !== '1) fail("short tap: matrix not free");

    // events during a dead key sequence wait for their turn
    if (have_d) begin
        bit seen_a = 0, seen_d = 0;
        if (d_sh) ev(9'h012, 1);
        if (d_ag) ev(9'h111, 1);
        a = hist.size();
        ev(d_code, 1); ev(d_code, 0);
        if (d_ag) ev(9'h111, 0);
        if (d_sh) ev(9'h012, 0);
        ev(a_code, 1); ev(a_code, 0); ev(b_code, 1);
        idle(4 * T_HOLD + 8 * T_MOD);
        for (int i = a; i < hist.size(); i++) begin
            if (keys_of(hist[i]) == key_bit(d_pos) && mods_of(hist[i]) == d_mods) seen_d = 1;
            if (keys_of(hist[i]) == key_bit(a_pos) && mods_of(hist[i]) == 3'd0)   seen_a = 1;
        end
        if (!seen_d || !seen_a) fail($sformatf("queued events: dead key sequence %b, next key %b", seen_d, seen_a));
        expect_matrix("queued events", key_bit(b_pos), 3'd0);
        ev(b_code, 0); idle(RELEASE);
        if (cur !== '1) fail("queued events: matrix not free");
    end

    // layout change drops the held key; positional mode
    begin
        logic [3:0] lay = layout;
        ev(a_code, 1); idle(PRESS);
        @(negedge clk); #30; layout = 4'd0; idle(SETTLE);
        if (cur !== '1) fail("layout change: key still held");
        ev(a_code, 0); idle(SETTLE);
        ev(9'h012, 1); ev(a_code, 1); idle(SETTLE);
        if (cur !== ~(key_bit(postab[a_code]) | key_bit(8'h60))) fail($sformatf("positional mode: %h", ~cur));
        ev(a_code, 0); ev(9'h012, 0); idle(SETTLE);
        if (cur !== '1) fail("positional mode: matrix not free");
        // JIS keys of a Japanese PC keyboard: ro -> _ (ro), yen -> yen, katakana/hiragana -> CODE (kana)
        foreach (jis_code[i]) begin
            ev(jis_code[i], 1); idle(SETTLE);
            if (cur !== ~key_bit(jis_pos[i])) fail($sformatf("JIS key %h: %h", jis_code[i], ~cur));
            ev(jis_code[i], 0); idle(SETTLE);
            if (cur !== '1) fail($sformatf("JIS key %h: matrix not free", jis_code[i]));
        end
        @(negedge clk); #30; layout = lay; idle(SETTLE);
    end

    // kana on (KANA LED): every key positional; a JIS PC layout (directory bit 14) puts C12 (5Dh)
    // on the MSX key ] (21h), the others keep the positional table
    begin
        logic jis = dut.pc_rom.mem[{7'd0, layout - 4'd1, 1'b1}][14];
        @(negedge clk); #30; kana = 1;
        ev(9'h012, 1); ev(9'h01E, 1); idle(SETTLE);
        if (cur !== ~(key_bit(postab[9'h01E]) | key_bit(8'h60))) fail($sformatf("kana: Shift+2 %h", ~cur));
        ev(9'h01E, 0); ev(9'h012, 0); idle(SETTLE);
        ev(9'h05D, 1); idle(SETTLE);
        if (cur !== ~key_bit(jis ? 8'h21 : postab[9'h05D])) fail($sformatf("kana: key 5Dh %h (JIS %b)", ~cur, jis));
        ev(9'h05D, 0); idle(SETTLE);
        if (cur !== '1) fail("kana: matrix not free");
        @(negedge clk); #30; kana = 0; idle(SETTLE);
    end

    // a machine without a character table is positional
    @(negedge clk); #30; upload.chars_valid = 0;
    ev(a_code, 1); idle(SETTLE);
    if (cur !== ~key_bit(postab[a_code])) fail($sformatf("no table: %h", ~cur));
    ev(a_code, 0); idle(SETTLE);
    if (cur !== '1) fail("no table: matrix not free");
    @(negedge clk); #30; upload.chars_valid = 1;
endtask

// ---- run --------------------------------------------------------------------------------------
initial begin
    string rom, pos, tab, vec;
    int    fd, lay, n = 0, kinds[3] = '{0, 0, 0};
    int    dc, dsh, dag, c, sh, ag, kind, p, m, dp, dm;
    if (!$value$plusargs("rom=%s", rom) || !$value$plusargs("pos=%s", pos) || !$value$plusargs("tab=%s", tab) ||
        !$value$plusargs("vec=%s", vec) || !$value$plusargs("layout=%d", lay)) begin
        $display("FAILED keyboard_char_tb: +rom +pos +tab +vec +layout"); $finish;
    end
    $readmemh(rom, dut.pc_rom.mem);
    $readmemh(pos, postab);
    $readmemh(tab, chartab);
    send(0, 512);
    send(1, 2 * (16 + 2 * int'(chartab[1])));
    upload.chars_valid = 1;
    layout = 4'(lay);
    idle(SETTLE);

    fd = $fopen(vec, "r");
    while ($fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h", dc, dsh, dag, c, sh, ag, kind, p, m, dp, dm) == 11) begin
        run_vec(9'(dc), dsh[0], dag[0], 9'(c), sh[0], ag[0], kind, 8'(p), 3'(m), 8'(dp), 3'(dm));
        n++;
        kinds[kind]++;
        if (dc == 0 && kind == 1 && !sh && !ag && m == 0 && c < 'h69) begin
            if (!have_a) begin have_a = 1; a_code = 9'(c); a_pos = 8'(p); end
            else if (!have_b && 8'(p) != a_pos) begin have_b = 1; b_code = 9'(c); b_pos = 8'(p); end
        end
        if (dc == 0 && kind == 1 && !ag && m != 0 && !have_c) begin
            have_c = 1; c_code = 9'(c); c_pos = 8'(p); c_mods = 3'(m); c_sh = sh[0];
        end
        if (dc == 0 && kind == 2 && !have_d) begin
            have_d = 1; d_code = 9'(c); d_pos = 8'(dp); d_mods = 3'(dm); d_sh = sh[0]; d_ag = ag[0];
        end
    end
    $fclose(fd);
    directed();

    if (errors == 0)
        $display("PASS keyboard_char_tb layout %0d: %0d vectors (%0d nothing, %0d key, %0d dead key and key)%s",
                 lay, n, kinds[0], kinds[1], kinds[2], have_d ? "" : ", queue test skipped");
    else
        $display("FAILED keyboard_char_tb layout %0d: %0d errors", lay, errors);
    $finish;
end

endmodule
