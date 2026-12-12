// PSG device
//
// Copyright (c) 2024-2025 Molekula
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


module dev_psg (
    cpu_bus_if.device_mp   cpu_bus,
    clock_bus_if.base_mp   clock_bus,
    input MSX::io_device_t io_device[3],
    output MSX::sound_t    sound,
    input          [5:0]   joy[2],
    input                  joy_swap,        // OSD Joysticks Swap: MiSTer joystick 1 to port 2, 2 to port 1
    input            [1:0] kana_layout,     // OSD Kana layout: 0 (3) machine, 1 JIS, 2 50on
    input         [24:0]   ps2_mouse,
    input            [1:0] mouse_mode,      // OSD Mouse: 0 none, 1 port 2, 2 port 1
    input                  tape_in,
    input                  rensha,          // Ren-Sha Turbo: trigger A reads as released
    input                  psg_echo,        // Yamanooto ECHO: a cartridge PSG also on A0h-A1h
    output                 kana_led,        // port B bit 7 = 0 (Japanese machines)
    output           [7:0] data
);

    wire [7:0] ioA, ioB;
    wire [5:0] joy_a, joy_b, joyA, joyB;
    wire [7:0] psg_data[3], data_tmp[3];
    wire [9:0] audio_PSG[3];
    wire [7:0] psg_ioB[3];
    wire       io_en;

    // PS/2 mouse in the port chosen in the OSD: it holds that port (also without a mouse moving
    // and over a joystick there), as a mouse plugged in; the other port is the joystick. Fixed,
    // so the device a game detects at its start stays (no switching on mouse / joystick use).
    // Pin 8 is the mouse strobe.
    wire       mouse_on   = mouse_mode == 2'd1 || mouse_mode == 2'd2;
    wire       mouse_port = mouse_mode == 2'd1;        // 1 = port 2
    wire [5:0] mouse_data;
    ps2mouse mouse (
        .clk(cpu_bus.clk),
        .reset(cpu_bus.reset),
        .strobe(mouse_port ? ioB[5] : ioB[4]),
        .data(mouse_data),
        .ps2_mouse(ps2_mouse)
    );
    // the swap moves only the joysticks; the mouse keeps the port chosen in the OSD
    wire [5:0] joy1 = joy_swap ? joy[1] : joy[0];
    wire [5:0] joy2 = joy_swap ? joy[0] : joy[1];
    assign joy_a = mouse_on && ~mouse_port ? mouse_data :
                   ioB[4] ? 6'b111111 : {~joy1[5], ~joy1[4], ~joy1[0], ~joy1[1], ~joy1[2], ~joy1[3]};
    assign joy_b = mouse_on &&  mouse_port ? mouse_data :
                   ioB[5] ? 6'b111111 : {~joy2[5], ~joy2[4], ~joy2[0], ~joy2[1], ~joy2[2], ~joy2[3]};
    // pin 7 (bit 5) / pin 6 (bit 4) as outputs: R15 bits 1 / 0 (port 1), 3 / 2 (port 2)
    assign joyA  = joy_a & {ioB[1], ioB[0], 4'b1111};
    assign joyB  = joy_b & {ioB[3], ioB[2], 4'b1111};
    
    always_comb begin
        sound = '0;
        for (int i = 0; i < 3; i++)
            if (io_device[i].enable) sound += $signed({4'b0000, audio_PSG[i], 4'b0000});
    end

    assign data  = psg_data[0] & psg_data[1] & psg_data[2];
    
    assign ioB   = (io_device[0].param[0] ? psg_ioB[0]  : '1) &
                   (io_device[1].param[0] ? psg_ioB[1]  : '1) &
                   (io_device[2].param[0] ? psg_ioB[2]  : '1); 

    // kana layout jumper (openMSX keyboardlayout): machine PSG param bit 2 = JIS, read as bit 6
    wire kana_jis = (io_device[0].enable && io_device[0].param[0] && io_device[0].param[2]) ||
                    (io_device[1].enable && io_device[1].param[0] && io_device[1].param[2]) ||
                    (io_device[2].enable && io_device[2].param[0] && io_device[2].param[2]);

    wire kana_bit = kana_layout == 2'd1 ? 1'b1 : kana_layout == 2'd2 ? 1'b0 : kana_jis;

    assign ioA   = {tape_in, kana_bit, (ioB[6] ? joyB : joyA) | {1'b0, rensha, 4'd0}};
    assign kana_led = ~ioB[7];

    assign io_en = cpu_bus.iorq && ~cpu_bus.m1;
    
    genvar i;

    generate
        for (i = 0; i < 3; i++) begin : PSG_INSTANCES
            if (i < MSX::N_PSG) begin : inst
                // a cartridge PSG (param bit 0 = 0, Yamanooto) is write only
                wire cart         = ~io_device[i].param[0];
                wire cs_io_active = (cpu_bus.addr[7:0] & io_device[i].mask) == io_device[i].port ||
                                    (cart && psg_echo && cpu_bus.addr[7:1] == 7'h50);
                wire cs_enable = io_device[i].enable && cs_io_active && io_en && (~cart || cpu_bus.wr);
                // as openMSX MSXPSG: write 0 latch, 1 data; read only 2, the rest FFh
                wire rd_reg    = cs_enable && cpu_bus.rd && cpu_bus.addr[1:0] == 2'b10;

                assign psg_data[i] = rd_reg && io_device[i].param[0] ? data_tmp[i] : '1;

                // As openMSX ignorePortDirections (default, param bit 1 = 0; MSX-Engine machines):
                // register 7 keeps port A input and port B output whatever is written.
                // ignorePortDirections="false" (bit 1 = 1, discrete AY-3-8910): register 7 decides.
                logic [3:0] reg_sel = '0;
                always_ff @(posedge cpu_bus.clk)
                    if (cpu_bus.reset) reg_sel <= '0;
                    else if (cs_enable && cpu_bus.wr && cpu_bus.addr[1:0] == 2'b00) reg_sel <= cpu_bus.data[3:0];
                wire       fix_dir = io_device[i].param[0] && ~io_device[i].param[1];
                wire [7:0] din     = fix_dir && reg_sel == 4'd7 && cpu_bus.addr[1:0] == 2'b01 ?
                                     {2'b10, cpu_bus.data[5:0]} : cpu_bus.data;

                jt49_bus psg_i (
                        .rst_n(~cpu_bus.reset),
                        .clk(cpu_bus.clk),
                        .clk_en(clock_bus.ce_3m58_p),
                        .bdir(cs_enable && cpu_bus.wr && ~cpu_bus.addr[1]),
                        .bc1((cs_enable && cpu_bus.wr && ~cpu_bus.addr[1] && ~cpu_bus.addr[0]) || rd_reg),
                        .din(din),
                        .sel(0),
                        .dout(data_tmp[i]),
                        .sound(audio_PSG[i]),
                        .A(),
                        .B(),
                        .C(),
                        .IOA_in(io_device[i].param[0] ? ioA : '1),
                        .IOA_out(),
                        .IOB_in('1),
                        .IOB_out(psg_ioB[i])
                );
            end else begin : none
                assign psg_data[i]  = 8'hFF;
                assign data_tmp[i]  = 8'hFF;
                assign audio_PSG[i] = '0;
                assign psg_ioB[i]   = 8'hFF;
            end
        end
    endgenerate

endmodule
