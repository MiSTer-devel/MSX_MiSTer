`timescale 1ns/1ps

module rs232_tb;
    localparam int BIT_CLOCKS = MSX::CLK_CORE_HZ / 9600;

    logic clk = 0, reset = 1;
    always #1 clk = ~clk;
    cpu_bus_if cpu_bus(clk, reset);

    MSX::io_device_t io_device;
    MSX::rs232_in_t serial_in;
    MSX::rs232_out_t serial_out;
    wire [7:0] data;
    wire irq;

    logic [15:0] addr = 0;
    logic [7:0] cpu_data = 0;
    logic rd = 0, wr = 0;
    assign cpu_bus.addr = addr;
    assign cpu_bus.data = cpu_data;
    assign cpu_bus.iorq = rd || wr;
    assign cpu_bus.mreq = 0;
    assign cpu_bus.m1 = 0;
    assign cpu_bus.rd = rd;
    assign cpu_bus.wr = wr;
    assign cpu_bus.req = wr;

    dev_rs232 dut (.*);

    task automatic write_port(input byte unsigned port, value);
        @(negedge clk);
        addr = {8'h00, port};
        cpu_data = value;
        wr = 1;
        @(negedge clk);
        wr = 0;
    endtask

    task automatic read_port(input byte unsigned port, output logic [7:0] value);
        @(negedge clk);
        addr = {8'h00, port};
        rd = 1;
        @(negedge clk);
        value = data;
        rd = 0;
        @(negedge clk);
    endtask

    task automatic send_byte(input logic [7:0] value, input logic stop_bit);
        serial_in.rx = 0;
        repeat (BIT_CLOCKS) @(negedge clk);
        for (int i = 0; i < 8; i++) begin
            serial_in.rx = value[i];
            repeat (BIT_CLOCKS) @(negedge clk);
        end
        serial_in.rx = stop_bit;
        repeat (BIT_CLOCKS) @(negedge clk);
        serial_in.rx = 1;
    endtask

    initial begin
        #1_000_000;
        $fatal(1, "RS-232 test timed out");
    end

    initial begin
        logic [7:0] value, tx_byte;
        io_device = '{default: '0};
        io_device.port = 8'h80;
        io_device.mask = 8'hF8;
        if ($test$plusargs("svi757")) io_device.param = 8'd1;
        serial_in = '{1'b1, 1'b1, 1'b1, 1'b1, 32'd9600};
        repeat (5) @(negedge clk);
        reset = 0;

        read_port(8'h81, value);
        if (value !== 8'hFF || irq) $fatal(1, "Inactive device drove the bus");

        io_device.enable = 1;
        write_port(8'h87, io_device.param[0] ? 8'h76 : 8'h36);  // TX counter, mode 3, low/high
        write_port(io_device.param[0] ? 8'h85 : 8'h84, 8'd12);  // 1.8432 MHz / 12 / 16 = 9600 baud
        write_port(io_device.param[0] ? 8'h85 : 8'h84, 8'd0);
        write_port(8'h81, 8'h4E);  // 8N1 x16
        write_port(8'h81, 8'h27);  // enable Tx/Rx and assert DTR/RTS
        if (!serial_out.rts || !serial_out.dtr) $fatal(1, "DTR/RTS were not asserted");

        read_port(8'h82, value);
        if ((value & 8'h83) !== 8'h02) $fatal(1, "Unexpected line status %02x", value);
        read_port(8'h83, value);
        if (value !== 8'hFF) $fatal(1, "Unused port should read as FF");

        fork
            begin
                @(negedge serial_out.tx);
                repeat (BIT_CLOCKS / 2) @(negedge clk);
                if (serial_out.tx) $fatal(1, "Missing TX start bit");
                for (int i = 0; i < 8; i++) begin
                    repeat (BIT_CLOCKS) @(negedge clk);
                    tx_byte[i] = serial_out.tx;
                end
                repeat (BIT_CLOCKS) @(negedge clk);
                if (tx_byte !== 8'hA5 || !serial_out.tx)
                    $fatal(1, "Wrong TX frame, byte %02x", tx_byte);
            end
            write_port(8'h80, 8'hA5);
        join

        write_port(8'h82, 8'h01);  // mask the interrupt while receiving
        send_byte(8'h4F, 1'b1);
        read_port(8'h81, value);
        if (!value[1] || irq) $fatal(1, "RxRDY or IRQ mask incorrect");
        write_port(8'h82, 8'h00);
        repeat (2) @(negedge clk);
        if (!irq) $fatal(1, "Pending RxRDY did not assert IRQ when unmasked");
        read_port(8'h80, value);
        if (value !== 8'h4F || irq) $fatal(1, "RX data or read-to-clear IRQ incorrect");

        send_byte(8'h4B, 1'b0);
        read_port(8'h81, value);
        if (value[1] || irq) $fatal(1, "Bad stop bit was accepted");
        $display("PASS rs232_tb");
        $finish;
    end
endmodule
