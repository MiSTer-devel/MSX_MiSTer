// SPDX-License-Identifier: GPL-3.0-or-later

// Shared with Main_MiSTer support/msx/msx_smx.cpp. Only the low 32 bits of
// each aligned word are used, so an ARM32 load/store publishes a whole value.
module smxwifi_mailbox (
    input clk,
    input enabled,
    smxwifi_stream_if.mailbox stream,
    output logic request,
    output logic write,
    output logic [28:0] address,
    output logic [31:0] write_data,
    input [31:0] read_data,
    input done
);
    localparam logic [28:0] BASE      = 29'h03FE0000; // ARM physical 0x1FF00000
    localparam logic [28:0] STATE     = BASE + 29'd0;
    localparam logic [28:0] CORE_PTRS = BASE + 29'd1;
    localparam logic [28:0] HOST_ACK  = BASE + 29'd2;
    localparam logic [28:0] HOST_PTRS = BASE + 29'd3;
    localparam logic [28:0] TX_RING   = BASE + 29'h200;
    localparam logic [28:0] RX_RING   = BASE + 29'hA00;
    localparam logic [15:0] RING_SIZE = 16'd2048;

    typedef enum logic [3:0] {
        OFF, INVALIDATE, INIT_PTRS, ANNOUNCE, WAIT_POLL, READ_ACK,
        READ_PTRS, SELECT_BYTE, SEND_BYTE, RECEIVE_BYTE, UPDATE_PTRS
    } phase_t;

    phase_t phase = OFF;
    logic [15:0] generation = 0;
    wire [31:0] session = {16'h534D, generation};
    wire active = enabled && !stream.reset;
    logic restart = 0, acknowledged = 0;
    logic prefer_rx, discard_rx;
    logic [7:0] delay_count;
    logic [15:0] tx_write, rx_read, tx_read, rx_write;

    wire tx_ready = stream.tx_valid && (tx_write - tx_read) < RING_SIZE;
    wire rx_ready = stream.rx_ready && rx_read != rx_write;

    assign stream.tx_pop = phase == SEND_BYTE && done && active && !restart;
    assign stream.rx_push = phase == RECEIVE_BYTE && done && active && !restart &&
                            !discard_rx && !stream.clear_rx;
    assign stream.rx_data = read_data[7:0];

    always_comb begin
        request = 1;
        write = 1;
        address = STATE;
        write_data = 0;
        case (phase)
            INVALIDATE: ;
            INIT_PTRS: address = CORE_PTRS;
            ANNOUNCE: write_data = session;
            READ_ACK: begin
                write = 0;
                address = HOST_ACK;
            end
            READ_PTRS: begin
                write = 0;
                address = HOST_PTRS;
            end
            SEND_BYTE: begin
                address = TX_RING + {18'b0, tx_write[10:0]};
                write_data = {24'b0, stream.tx_data};
            end
            RECEIVE_BYTE: begin
                write = 0;
                address = RX_RING + {18'b0, rx_read[10:0]};
            end
            UPDATE_PTRS: begin
                address = CORE_PTRS;
                write_data = {rx_read, tx_write};
            end
            default: request = 0;
        endcase
    end

    always_ff @(posedge clk) begin
        // Finish an accepted DDR transaction before changing its address or
        // command. Invalidate the old session before resetting its pointers.
        if (!active && phase != OFF && phase != INVALIDATE) restart <= 1;
        if (phase == RECEIVE_BYTE && stream.clear_rx) discard_rx <= 1;
        if (phase != OFF && phase != INVALIDATE && (!active || restart) &&
            (!request || done)) begin
            phase <= INVALIDATE;
        end else case (phase)
            OFF: if (active) begin
                generation <= generation + 1'b1;
                phase <= INVALIDATE;
            end
            INVALIDATE: if (done) begin
                restart <= 0;
                acknowledged <= 0;
                tx_write <= 0;
                rx_read <= 0;
                prefer_rx <= 0;
                phase <= active ? INIT_PTRS : OFF;
                if (restart && active) generation <= generation + 1'b1;
            end
            INIT_PTRS: if (done) phase <= ANNOUNCE;
            ANNOUNCE: if (done) phase <= READ_ACK;
            WAIT_POLL: begin
                delay_count <= delay_count - 1'b1;
                if (delay_count == 0) phase <= READ_ACK;
            end
            READ_ACK: if (done) begin
                if (read_data == session) begin
                    acknowledged <= 1;
                    phase <= READ_PTRS;
                end else if (acknowledged) begin
                    generation <= generation + 1'b1;
                    phase <= INVALIDATE;
                end else begin
                    delay_count <= '1;
                    phase <= WAIT_POLL;
                end
            end
            READ_PTRS: if (done) begin
                tx_read <= read_data[15:0];
                rx_write <= read_data[31:16];
                phase <= SELECT_BYTE;
            end
            SELECT_BYTE: begin
                if (rx_ready && (prefer_rx || !tx_ready)) begin
                    discard_rx <= stream.clear_rx;
                    phase <= RECEIVE_BYTE;
                end else if (tx_ready) begin
                    phase <= SEND_BYTE;
                end else begin
                    delay_count <= '1;
                    phase <= WAIT_POLL;
                end
            end
            SEND_BYTE: if (done) begin
                tx_write <= tx_write + 1'b1;
                prefer_rx <= 1;
                phase <= UPDATE_PTRS;
            end
            RECEIVE_BYTE: if (done) begin
                rx_read <= rx_read + 1'b1;
                prefer_rx <= 0;
                phase <= UPDATE_PTRS;
            end
            UPDATE_PTRS: if (done) phase <= READ_ACK;
            default: phase <= OFF;
        endcase
    end
endmodule
