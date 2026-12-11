// keyboard interface
//
// Copyright (c) 2024 Molekula
//
// This program is free software: you can redistribute it and/or modify it under the terms of
// the GNU General Public License as published by the Free Software Foundation, either version 3
// of the License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
// without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
// See the GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with this program.
// If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

// Two modes. Positional (layout 0, or a machine without a character table): PS/2 code -> matrix
// position, table KBD. Character: the PC layout ROM gives the character of the key (KBPC), the
// table of the machine the key and the modifiers that type it (KBCH); keys that are not
// character keys stay positional. Formats: tools/CreateKeyMap/core/kbd_tables.py.
module keyboard #(
   parameter int T_MOD  = MSX::CLK_CORE_HZ / 500,          // modifiers lead and trail a key by 2 ms
   parameter int T_HOLD = (MSX::CLK_CORE_HZ / 1000) * 80   // shortest key press: an MSX1 BIOS scans every 3rd frame
)
(
   input                  clk,
   input                  reset,
   input           [10:0] ps2_key,
   input            [3:0] layout,         // 0 positional, else PC layout number + 1
   input            [3:0] kb_row,
   output logic     [7:0] kb_data,
   input MSX::kb_memory_t upload_memory,
   output logic           pause = 1'b0,   // toggled by the Pause key, cleared by reset
   input                  kana            // KANA LED of the machine: kana are typed by position
);

// ---- key events ---------------------------------------------------------------------------
logic  [9:0] fifo [16];                   // {pressed, extended, code}
logic  [3:0] wp = 4'd0, rp = 4'd0;
wire   [3:0] wp_next = wp + 4'd1;
logic [10:0] old_key = 11'd0;

always_ff @(posedge clk) begin
   old_key <= ps2_key;
   if (old_key != ps2_key && wp_next != rp) begin
      fifo[wp] <= ps2_key[9:0];
      wp       <= wp_next;
   end
   // hps_io turns the whole Pause sequence into one event 377h, sent on release and on every
   // autorepeat (Main_MiSTer user_io.cpp); table entry 177h is FFh, no matrix key
   if (reset)
      pause <= 1'b0;
   else if (old_key != ps2_key && ps2_key[9:0] == 10'h377)
      pause <= ~pause;
end

// ---- memories -----------------------------------------------------------------------------
logic  [8:0] ev_code;
logic        ev_down;
logic [11:0] rom_a;
logic  [9:0] ram_a;
wire   [7:0] map_key;
wire  [15:0] rom_q, ram_q;
wire         up_pos = upload_memory.rq && !upload_memory.chars;
wire         up_chr = upload_memory.rq &&  upload_memory.chars;
logic  [7:0] up_lo;

always_ff @(posedge clk)
   if (upload_memory.we && !upload_memory.addr[0]) up_lo <= upload_memory.data;

spram #(.addr_width(9), .mem_name("KBD"), .mem_init_file("kbd.mif")) kbd_ram
(
   .clock(clk),
   .address(up_pos ? upload_memory.addr[8:0] : ev_code),
   .data(upload_memory.data),
   .q(map_key),
   .wren(upload_memory.we && !upload_memory.chars)
);

spram #(.addr_width(12), .data_width(16), .mem_name("KBPC"), .mem_init_file("kbd_pc.mif")) pc_rom
(
   .clock(clk),
   .address(rom_a),
   .data(16'd0),
   .q(rom_q),
   .wren(1'b0)
);

// table of the machine, uploaded byte by byte (low byte first)
spram #(.addr_width(10), .data_width(16), .mem_name("KBCH")) chr_ram
(
   .clock(clk),
   .address(up_chr ? upload_memory.addr[10:1] : ram_a),
   .data({upload_memory.data, up_lo}),
   .q(ram_q),
   .wren(upload_memory.we && upload_memory.chars && upload_memory.addr[0])
);

// ---- state --------------------------------------------------------------------------------
typedef enum logic [4:0] {
   S_IDLE, S_DIR, S_DIR2, S_EVENT, S_POS, S_SLOT, S_KEY, S_FIND, S_FIND2, S_BS, S_BS2, S_BSHIT,
   S_DEAD, S_TYPE, S_FLUSH, S_SEQ, S_DEAD1, S_DEAD2, S_MODS, S_PRESS, S_UP, S_UP2, S_UP3,
   S_WAIT, S_DELAY
} state_t;
state_t state = S_IDLE, ret = S_IDLE;

logic  [7:0] row_pos [16] = '{default:8'hFF};   // positional keys
logic  [3:0] slot_v = 4'd0;                     // character keys held, all with the modifiers ovr_mods
logic  [8:0] slot_code [4];
logic  [7:0] slot_pos  [4];
logic        ovr_on = 1'b0;                     // SHIFT, GRAPH, CODE come from ovr_mods
logic  [2:0] ovr_mods;                          // {CODE, GRAPH, SHIFT}
logic        tkey_v = 1'b0;                     // dead key of the machine being typed
logic  [7:0] tkey;

logic  [4:0] layout_q = 5'h1F;
logic [11:0] blk = 12'd0;                       // layout block in the ROM, 0 = none
logic        lay_altgr;
logic        lay_jis;                           // JIS PC keyboard
logic  [9:0] ncomp;
logic        shift_l = 1'b0, shift_r = 1'b0, altgr = 1'b0;
logic        last_v = 1'b0;                     // last key pressed, to drop its autorepeat
logic  [8:0] last_code;
logic        pc_dead_v = 1'b0;
logic  [3:0] pc_dead;
logic [15:0] chr, bs_key;
logic        bs_rom;
logic [10:0] lo, hi, mid;
logic  [7:0] k_pos, d_pos;
logic  [2:0] k_mods, d_mods, k_dead;
logic [21:0] tmr, held = 22'd0;

wire         char_mode = layout != 4'd0 && blk != 12'd0 && upload_memory.chars_valid;
wire         char_key  = ev_code[8:7] == 2'b00 || ev_code == 9'h14A;
// C12 of a JIS keyboard (5Dh, ] mu) is the MSX key ] (21h); the table maps 5Dh to 14h for ANSI / ISO
wire   [7:0] pos_key   = layout != 4'd0 && blk != 12'd0 && lay_jis && ev_code == 9'h05D ? 8'h21 : map_key;
wire   [6:0] code7     = ev_code[8] ? 7'h7F : ev_code[6:0];            // keypad slash E0 4A
wire   [3:0] hit       = {slot_v[3] && slot_code[3] == ev_code, slot_v[2] && slot_code[2] == ev_code,
                          slot_v[1] && slot_code[1] == ev_code, slot_v[0] && slot_code[0] == ev_code};
wire   [1:0] free      = !slot_v[0] ? 2'd0 : !slot_v[1] ? 2'd1 : !slot_v[2] ? 2'd2 : 2'd3;
wire  [11:0] sum       = {1'b0, lo} + {1'b0, hi};
wire  [15:0] bs_q      = bs_rom ? rom_q : ram_q;
localparam logic [21:0] T_MOD_C  = T_MOD;
localparam logic [21:0] T_HOLD_C = T_HOLD;

always_ff @(posedge clk) begin
   if (held != T_HOLD_C) held <= held + 22'd1;

   case (state)
      S_IDLE:
         if (upload_memory.rq || layout_q != {1'b0, layout}) begin
            slot_v    <= 4'd0;
            ovr_on    <= 1'b0;
            tkey_v    <= 1'b0;
            pc_dead_v <= 1'b0;
            if (layout_q != {1'b0, layout}) begin
               layout_q <= {1'b0, layout};
               blk      <= 12'd0;
               if (layout != 4'd0) begin
                  rom_a <= {7'd0, layout - 4'd1, 1'b0};
                  ret   <= S_DIR;
                  state <= S_WAIT;
               end
            end
         end else if (wp != rp) begin
            {ev_down, ev_code} <= fifo[rp];
            rp                 <= rp + 4'd1;
            state              <= S_EVENT;
         end

      S_DIR: begin
         blk   <= rom_q[11:0];
         rom_a <= rom_a + 12'd1;
         ret   <= S_DIR2;
         state <= S_WAIT;
      end
      S_DIR2: begin
         lay_altgr <= rom_q[15];
         lay_jis   <= rom_q[14];
         ncomp     <= rom_q[9:0];
         state     <= S_IDLE;
      end

      S_EVENT: begin
         if (ev_code == 9'h012) shift_l <= ev_down;
         if (ev_code == 9'h059) shift_r <= ev_down;
         if (ev_code == 9'h111) altgr   <= ev_down;
         if (ev_down) begin
            last_v    <= 1'b1;
            last_code <= ev_code;
         end else if (ev_code == last_code)
            last_v    <= 1'b0;

         if (ev_down && last_v && ev_code == last_code)
            state <= S_IDLE;
         else if (!char_mode)
            state <= S_POS;
         else if (ev_code == 9'h111 && lay_altgr)
            state <= S_IDLE;                                // AltGr is a level of the PC layout
         else if (!char_key)
            state <= S_POS;
         else if (!ev_down)
            state <= hit != 4'd0 ? S_UP : S_POS;
         else if (!row_pos[6][2] || !row_pos[6][4] || kana)
            state <= S_POS;                                 // GRAPH or CODE held, or kana: the user picks the key
         else begin
            rom_a <= 12'd32 + {5'd0, code7};
            ret   <= S_SLOT;
            state <= S_WAIT;
         end
      end

      S_POS: begin
         row_pos[pos_key[7:4]] <= ev_down ? row_pos[pos_key[7:4]] & ~(8'd1 << pos_key[3:0])
                                          : row_pos[pos_key[7:4]] |  (8'd1 << pos_key[3:0]);
         state <= S_IDLE;
      end

      // PC layout: code -> slot -> character
      S_SLOT:
         if (rom_q[15])
            state <= S_POS;
         else begin
            rom_a <= blk + (rom_q[6] ? {4'd1, 4'd0, rom_q[3:0]}
                                     : {4'd0, altgr && lay_altgr, shift_l || shift_r, rom_q[5:0]});
            ret   <= S_KEY;
            state <= S_WAIT;
         end
      S_KEY:
         if (rom_q == 16'd0)
            state <= S_IDLE;
         else if (rom_q[15:4] == 12'hFFF) begin
            pc_dead_v <= 1'b1;
            pc_dead   <= rom_q[3:0];
            state     <= S_IDLE;
         end else begin
            chr       <= rom_q;
            pc_dead_v <= 1'b0;
            if (pc_dead_v && rom_q[15:12] == 4'd0) begin
               bs_rom <= 1'b1;
               bs_key <= {pc_dead, rom_q[11:0]};
               lo     <= 11'd0;
               hi     <= {1'b0, ncomp};
               state  <= S_BS;
            end else
               state  <= S_FIND;
         end

      // table of the machine: character -> key
      S_FIND: begin
         ram_a <= 10'd1;
         ret   <= S_FIND2;
         state <= S_WAIT;
      end
      S_FIND2: begin
         bs_rom <= 1'b0;
         bs_key <= chr;
         lo     <= 11'd0;
         hi     <= ram_q[10:0];
         state  <= S_BS;
      end

      // binary search of sorted two-word records
      S_BS:
         if (lo >= hi)
            state <= bs_rom ? S_FIND : S_IDLE;
         else begin
            mid   <= sum[11:1];
            rom_a <= blk + 12'd272 + {sum[11:1], 1'b0};
            ram_a <= 10'd16 + {sum[9:1], 1'b0};
            ret   <= S_BS2;
            state <= S_WAIT;
         end
      S_BS2:
         if (bs_q == bs_key) begin
            rom_a <= rom_a + 12'd1;
            ram_a <= ram_a + 10'd1;
            ret   <= S_BSHIT;
            state <= S_WAIT;
         end else begin
            if (bs_q < bs_key) lo <= mid + 11'd1;
            else               hi <= mid;
            state <= S_BS;
         end
      S_BSHIT:
         if (bs_rom) begin
            chr   <= rom_q;
            state <= S_FIND;
         end else begin
            k_pos  <= ram_q[7:0];
            k_mods <= ram_q[10:8];
            k_dead <= ram_q[13:11];
            if (ram_q[13:11] != 3'd0) begin
               ram_a <= 10'd8 + {7'd0, ram_q[13:11]};
               ret   <= S_DEAD;
               state <= S_WAIT;
            end else
               state <= S_TYPE;
         end
      S_DEAD: begin
         d_pos  <= ram_q[7:0];
         d_mods <= ram_q[10:8];
         state  <= S_TYPE;
      end

      // typing: keys with the same modifiers are held together, another key takes over
      S_TYPE:
         if (k_dead == 3'd0 && slot_v != 4'd0 && ovr_mods == k_mods) begin
            if (slot_v != 4'hF) begin
               slot_v[free]    <= 1'b1;
               slot_code[free] <= ev_code;
               slot_pos[free]  <= k_pos;
               held            <= 22'd0;
            end
            state <= S_IDLE;
         end else
            state <= slot_v != 4'd0 ? S_FLUSH : S_SEQ;
      S_FLUSH:
         if (held == T_HOLD_C) begin
            slot_v <= 4'd0;
            tmr    <= T_MOD_C;
            ret    <= S_SEQ;
            state  <= S_DELAY;
         end
      S_SEQ:
         if (k_dead != 3'd0) begin
            ovr_on   <= 1'b1;
            ovr_mods <= d_mods;
            tmr      <= T_MOD_C;
            ret      <= S_DEAD1;
            state    <= S_DELAY;
         end else
            state    <= S_MODS;
      S_DEAD1: begin
         tkey_v <= 1'b1;
         tkey   <= d_pos;
         tmr    <= T_HOLD_C;
         ret    <= S_DEAD2;
         state  <= S_DELAY;
      end
      S_DEAD2: begin
         tkey_v <= 1'b0;
         tmr    <= T_MOD_C;
         ret    <= S_MODS;
         state  <= S_DELAY;
      end
      S_MODS: begin
         ovr_on   <= 1'b1;
         ovr_mods <= k_mods;
         tmr      <= T_MOD_C;
         ret      <= S_PRESS;
         state    <= S_DELAY;
      end
      S_PRESS: begin
         slot_v       <= 4'b0001;
         slot_code[0] <= ev_code;
         slot_pos[0]  <= k_pos;
         held         <= 22'd0;
         state        <= S_IDLE;
      end

      // release: the key first, the modifiers of the PC keyboard come back after it
      S_UP:
         if (held == T_HOLD_C) begin
            slot_v <= slot_v & ~hit;
            state  <= S_UP2;
         end
      S_UP2:
         if (slot_v == 4'd0) begin
            tmr   <= T_MOD_C;
            ret   <= S_UP3;
            state <= S_DELAY;
         end else
            state <= S_IDLE;
      S_UP3: begin
         ovr_on <= 1'b0;
         state  <= S_IDLE;
      end

      S_WAIT:
         state <= ret;
      S_DELAY:
         if (tmr == 22'd0) state <= ret;
         else              tmr   <= tmr - 22'd1;
      default:
         state <= S_IDLE;
   endcase
end

// ---- matrix -------------------------------------------------------------------------------
always_comb begin
   kb_data = row_pos[kb_row];
   if (ovr_on && kb_row == 4'd6) begin
      kb_data[0] = ~ovr_mods[0];
      kb_data[2] = ~ovr_mods[1];
      kb_data[4] = ~ovr_mods[2];
   end
   for (int i = 0; i < 4; i++)
      if (slot_v[i] && slot_pos[i][7:4] == kb_row) kb_data[slot_pos[i][2:0]] = 1'b0;
   if (tkey_v && tkey[7:4] == kb_row) kb_data[tkey[2:0]] = 1'b0;
end

endmodule
