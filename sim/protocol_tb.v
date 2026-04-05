`timescale 1ns / 1ps

module protocol_tb;

    reg clk = 0;
    always #26 clk = ~clk;  // ~19 MHz

    reg  sclk = 0;
    reg  cs_n = 1;
    reg  mosi = 0;
    wire miso;

    wire [7:0] rx_byte;
    wire       rx_valid;
    wire [7:0] tx_byte;
    wire       tx_load;

    spi_slave spi_inst (
        .clk(clk),
        .spi_sclk(sclk),
        .spi_cs_n(cs_n),
        .spi_mosi(mosi),
        .spi_miso(miso),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid),
        .tx_byte(tx_byte),
        .tx_load(tx_load)
    );

    wire [7:0] led_byte;

    protocol_handler proto_inst (
        .clk(clk),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid),
        .tx_byte(tx_byte),
        .tx_load(tx_load),
        .led_byte(led_byte)
    );

    parameter SPI_HALF = 500;

    // Send byte on MOSI
    task spi_send(input [7:0] data);
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                mosi = data[i];
                #SPI_HALF sclk = 1;
                #SPI_HALF sclk = 0;
            end
        end
    endtask

    // Send byte, capture MISO response
    reg [7:0] received;
    task spi_xfer(input [7:0] data);
        integer i;
        begin
            received = 8'd0;
            for (i = 7; i >= 0; i = i - 1) begin
                mosi = data[i];
                #SPI_HALF sclk = 1;
                received[i] = miso;
                #SPI_HALF sclk = 0;
            end
        end
    endtask

    initial begin
        $dumpfile("protocol_tb.vcd");
        $dumpvars(0, protocol_tb);

        #2000;

        // --- Test 1: WRITE 3 bytes ---
        $display("Test 1: WRITE 3 bytes [0xAA, 0xBB, 0xCC]");
        cs_n = 0; #200;
        spi_send(8'h01);      // CMD_WRITE
        spi_send(8'h03);      // length = 3
        spi_send(8'hAA);      // data
        spi_send(8'hBB);
        spi_send(8'hCC);
        #200; cs_n = 1; #1000;

        // --- Test 2: STATUS ---
        $display("Test 2: STATUS (expect 3 bytes stored)");
        cs_n = 0; #200;
        spi_send(8'h03);      // CMD_STATUS
        spi_xfer(8'h00);      // dummy - read response
        #200; cs_n = 1; #1000;
        $display("  Status byte: %d (expected 3)", received);

        // --- Test 3: READ 3 bytes back ---
        $display("Test 3: READ 3 bytes");
        cs_n = 0; #200;
        spi_send(8'h02);      // CMD_READ
        spi_send(8'h03);      // length = 3
        spi_xfer(8'h00);      // read byte 0
        $display("  Byte 0: 0x%02X (expected 0xAA)", received);
        spi_xfer(8'h00);      // read byte 1
        $display("  Byte 1: 0x%02X (expected 0xBB)", received);
        spi_xfer(8'h00);      // read byte 2
        $display("  Byte 2: 0x%02X (expected 0xCC)", received);
        #200; cs_n = 1; #1000;

        // --- Test 4: STATUS after read ---
        $display("Test 4: STATUS (expect 0 bytes stored)");
        cs_n = 0; #200;
        spi_send(8'h03);
        spi_xfer(8'h00);
        #200; cs_n = 1; #1000;
        $display("  Status byte: %d (expected 0)", received);

        $display("Done.");
        $finish;
    end

endmodule
