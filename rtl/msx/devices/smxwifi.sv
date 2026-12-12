// SPDX-License-Identifier: GPL-3.0-or-later

// SM-X I/O ports. The ROM polls RX-ready (quick receive is not advertised).
module dev_smxwifi (
    cpu_bus_if.device_mp cpu_bus,
    input MSX::io_device_t io_device,
    smxwifi_stream_if.device stream,
    output logic [7:0] data
);
    wire reset = cpu_bus.reset || !io_device.enable;
    wire selected = io_device.enable && cpu_bus.iorq && !cpu_bus.m1 &&
                    (cpu_bus.addr[7:0] & io_device.mask) == io_device.port;
    wire read_selected = selected && cpu_bus.rd;
    wire write_selected = selected && cpu_bus.wr && cpu_bus.req;
    wire status_port = cpu_bus.addr[0];
    wire clear_rx = write_selected && !status_port && cpu_bus.data == 8'd20;

    assign stream.reset = reset;
    assign stream.clear_rx = clear_rx;

    logic reading_data, reading_status;
    always_ff @(posedge cpu_bus.clk) begin
        reading_data   <= !reset && read_selected && !status_port;
        reading_status <= !reset && read_selected && status_port;
    end
    wire read_data_end = reading_data && !read_selected;
    wire read_status_end = reading_status && !read_selected;

    wire [7:0] rx_head;
    wire rx_empty, rx_full, tx_empty, tx_full;
    assign stream.rx_ready = !reset && !rx_full;
    assign stream.tx_valid = !reset && !tx_empty;

    smxwifi_fifo #(.ADDR_BITS(12)) rx_fifo (
        .clk(cpu_bus.clk), .reset(reset || clear_rx),
        .push(stream.rx_push && stream.rx_ready), .in_data(stream.rx_data),
        .pop(read_data_end && !rx_empty), .head(rx_head),
        .empty(rx_empty), .full(rx_full)
    );
    smxwifi_fifo #(.ADDR_BITS(13)) tx_fifo (
        .clk(cpu_bus.clk), .reset(reset),
        .push(write_selected && status_port && !tx_full), .in_data(cpu_bus.data),
        .pop(stream.tx_pop && stream.tx_valid), .head(stream.tx_data),
        .empty(tx_empty), .full(tx_full)
    );

    logic underrun;
    always_ff @(posedge cpu_bus.clk) begin
        if (reset || clear_rx || read_status_end) underrun <= 1'b0;
        else if (read_data_end && rx_empty) underrun <= 1'b1;
    end

    always_comb begin
        data = 8'hFF;
        if (read_selected) begin
            if (status_port) data = {3'b0, underrun, 3'b0, !rx_empty};
            else if (!rx_empty) data = rx_head;
        end
    end
endmodule

// A registered read address allows Quartus to infer block RAM. Empty is
// delayed until the first write has been prefetched, so a newly arrived
// byte is never exposed before the data output is valid.
module smxwifi_fifo #(
    parameter int ADDR_BITS = 12
) (
    input clk,
    input reset,
    input push,
    input [7:0] in_data,
    input pop,
    output logic [7:0] head,
    output empty,
    output full
);
    logic [7:0] memory [0:(1 << ADDR_BITS)-1];
    logic [ADDR_BITS-1:0] read_ptr, write_ptr;
    logic [ADDR_BITS:0] used;
    logic have_head;
    wire [ADDR_BITS-1:0] read_next = read_ptr + ADDR_BITS'(pop);

    always_ff @(posedge clk) begin
        if (push) memory[write_ptr] <= in_data;
        head <= memory[read_next];
        if (reset) begin
            read_ptr <= '0;
            write_ptr <= '0;
            used <= '0;
            have_head <= 1'b0;
        end else begin
            if (push) write_ptr <= write_ptr + 1'b1;
            if (pop) read_ptr <= read_next;
            case ({push, pop})
                2'b10: used <= used + 1'b1;
                2'b01: used <= used - 1'b1;
                default: ;
            endcase
            have_head <= used > (ADDR_BITS + 1)'(pop);
        end
    end
    assign empty = !have_head;
    assign full = used[ADDR_BITS];
endmodule
