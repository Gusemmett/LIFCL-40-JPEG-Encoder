`timescale 1ns / 1ps

module spi_slave_tb;

    // System clock ~19 MHz (53ns period)
    reg clk = 0;
    always #26 clk = ~clk;

    reg  sclk = 0;
    reg  cs_n = 1;
    reg  mosi = 0;
    wire miso;
    wire [7:0] rx_byte;
    wire rx_valid;

    spi_slave uut (
        .clk(clk),
        .spi_sclk(sclk),
        .spi_cs_n(cs_n),
        .spi_mosi(mosi),
        .spi_miso(miso),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid)
    );

    // SPI clock period ~1 MHz (1000ns) - much slower than sys clk
    parameter SPI_HALF = 500;

    // Send one byte MSB first
    task spi_send_byte(input [7:0] data);
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                mosi = data[i];
                #SPI_HALF sclk = 1;
                #SPI_HALF sclk = 0;
            end
        end
    endtask

    // Clock out 8 bits, capture MISO
    reg [7:0] received;
    task spi_recv_byte;
        integer i;
        begin
            received = 8'd0;
            mosi = 0;
            for (i = 7; i >= 0; i = i - 1) begin
                #SPI_HALF sclk = 1;
                received[i] = miso;
                #SPI_HALF sclk = 0;
            end
        end
    endtask

    initial begin
        $dumpfile("spi_slave_tb.vcd");
        $dumpvars(0, spi_slave_tb);

        #1000;

        // Test 1: Send 0xA5
        $display("Test 1: Sending 0xA5");
        cs_n = 0;
        #200;
        spi_send_byte(8'hA5);
        spi_recv_byte;
        #200;
        cs_n = 1;
        #500;
        if (received == 8'hA5)
            $display("  PASS: received 0x%02X", received);
        else
            $display("  FAIL: expected 0xA5, got 0x%02X", received);

        // Test 2: Send 0x3C
        #1000;
        $display("Test 2: Sending 0x3C");
        cs_n = 0;
        #200;
        spi_send_byte(8'h3C);
        spi_recv_byte;
        #200;
        cs_n = 1;
        #500;
        if (received == 8'h3C)
            $display("  PASS: received 0x%02X", received);
        else
            $display("  FAIL: expected 0x3C, got 0x%02X", received);

        // Test 3: Send 0xFF
        #1000;
        $display("Test 3: Sending 0xFF");
        cs_n = 0;
        #200;
        spi_send_byte(8'hFF);
        spi_recv_byte;
        #200;
        cs_n = 1;
        #500;
        if (received == 8'hFF)
            $display("  PASS: received 0x%02X", received);
        else
            $display("  FAIL: expected 0xFF, got 0x%02X", received);

        $display("Done.");
        $finish;
    end

endmodule
