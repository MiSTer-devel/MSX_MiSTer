// Spectravideo SVI-738 and SVI-757 RS-232C interfaces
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

// 80h/81h: 8251, 82h: line status / interrupt mask, 84h–87h: 8253.
module dev_rs232 (
    cpu_bus_if.device_mp  cpu_bus,
    input MSX::io_device_t io_device,
    input MSX::rs232_in_t serial_in,
    output MSX::rs232_out_t serial_out,
    output [7:0] data,
    output irq
);

    wire reset = cpu_bus.reset || !io_device.enable;
    wire cs = io_device.enable && cpu_bus.iorq && !cpu_bus.m1 &&
              (cpu_bus.addr[7:0] & io_device.mask) == io_device.port;
    wire wr = cs && cpu_bus.wr && cpu_bus.req;
    wire rd = cs && cpu_bus.rd;

    logic rd_q = 1'b0;
    logic [2:0] rd_port;
    always_ff @(posedge cpu_bus.clk) begin
        rd_q <= rd;
        if (rd) rd_port <= cpu_bus.addr[2:0];
    end
    wire rd_end = rd_q && !rd;
    wire [2:0] port = rd_end ? rd_port : cpu_bus.addr[2:0];
    wire uart_sel = port[2:1] == 2'b00;

    // Both interfaces use a 1.8432 MHz timer clock. The SVI-757 uses
    // channel 1 for TX, whereas the SVI-738 uses channel 0.
    wire svi757 = io_device.param[0];
    localparam logic [24:0] PIT_HZ = 25'd1_843_200;
    localparam logic [24:0] CORE_HZ = 25'(MSX::CLK_CORE_HZ);
    logic [24:0] phase = '0;
    logic pit_tick = 1'b0;
    always_ff @(posedge cpu_bus.clk) begin
        if (phase + PIT_HZ >= CORE_HZ) begin
            phase <= phase + PIT_HZ - CORE_HZ;
            pit_tick <= 1'b1;
        end else begin
            phase <= phase + PIT_HZ;
            pit_tick <= 1'b0;
        end
    end

    wire [2:0] pit_out;
    wire [7:0] pit_data;
    i8254 pit (
        .clk(cpu_bus.clk), .reset(reset),
        .addr(port[1:0]), .din(cpu_bus.data),
        .wr(wr && port[2]), .rd_end(rd_end && port[2]), .dout(pit_data),
        .tick({3{pit_tick}}), .out(pit_out)
    );

    logic tx_clock_q;
    wire tx_clock = svi757 ? pit_out[1] : pit_out[0];
    always_ff @(posedge cpu_bus.clk) tx_clock_q <= tx_clock;

    // The HPS modem and PPP use 8N1 with a baud rate selected on the host.
    wire       rx_strobe, rx_framing_err;
    wire [7:0] rx_data;
    uart_rx #(.sysCLK(MSX::CLK_CORE_HZ), .SERIAL_RATES(1)) receiver (
        .clk(cpu_bus.clk), .reset(reset || !serial_in.connected),
        .rx(serial_in.rx), .uart_speed(serial_in.baud),
        .data_rx(rx_strobe), .framing_err(rx_framing_err), .data(rx_data)
    );

    logic [1:0] cts_sync, dsr_sync;
    always_ff @(posedge cpu_bus.clk) begin
        cts_sync <= {cts_sync[0], serial_in.cts};
        dsr_sync <= {dsr_sync[0], serial_in.dsr};
    end

    // The built-in interface pulls up unconnected inputs, the cartridge pulls down.
    wire cts = serial_in.connected ? cts_sync[1] : !svi757;
    wire dsr = serial_in.connected ? dsr_sync[1] : !svi757;
    wire [7:0] uart_data;
    wire rx_ready;
    i8251 usart (
        .clk(cpu_bus.clk), .reset(reset),
        .addr(port[0]), .din(cpu_bus.data),
        .wr(wr && uart_sel), .rd_end(rd_end && uart_sel), .dout(uart_data),
        .txc_tick(tx_clock_q && !tx_clock), .txd(serial_out.tx),
        .rx_strobe(rx_strobe && !rx_framing_err), .rx_data(rx_data),
        .dsr(dsr), .dtr(serial_out.dtr), .rts(serial_out.rts), .rxrdy(rx_ready)
    );

    logic rx_irq_enabled;
    always_ff @(posedge cpu_bus.clk) begin
        if (reset) rx_irq_enabled <= 1'b0;
        else if (wr && port == 3'd2) rx_irq_enabled <= !cpu_bus.data[0];
    end

    // Sense bits are active low. The SVI has no RI input, and the HPS has no DCD output.
    wire [7:0] line_status = {~cts, ~pit_out[2], 5'b11111, ~dsr};
    assign irq = io_device.enable && rx_irq_enabled && rx_ready;
    assign data = !rd ? 8'hFF : port[2] ? pit_data : uart_sel ? uart_data :
                  port == 3'd2 ? line_status : 8'hFF;

endmodule
