`timescale 1ns / 1ps

module block_reorder_tb;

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
        .clk(clk), .spi_sclk(sclk), .spi_cs_n(cs_n),
        .spi_mosi(mosi), .spi_miso(miso),
        .rx_byte(rx_byte), .rx_valid(rx_valid),
        .tx_byte(tx_byte), .tx_load(tx_load)
    );

    wire       buf_in_valid, buf_in_ready;
    wire [7:0] buf_in_byte;
    wire       buf_out_valid, buf_out_ready;
    wire [7:0] buf_out_r, buf_out_g, buf_out_b;
    wire [7:0] led_byte;

    protocol_handler proto_inst (
        .clk(clk), .rx_byte(rx_byte), .rx_valid(rx_valid),
        .tx_byte(tx_byte), .tx_load(tx_load),
        .buf_in_valid(buf_in_valid), .buf_in_byte(buf_in_byte),
        .buf_in_ready(buf_in_ready),
        .buf_out_valid(buf_out_valid),
        .buf_out_r(buf_out_r), .buf_out_g(buf_out_g), .buf_out_b(buf_out_b),
        .buf_out_ready(buf_out_ready),
        .led_byte(led_byte)
    );

    row_buffer #(.IMG_WIDTH(16), .NUM_ROWS(8)) rowbuf_inst (
        .clk(clk), .rst(1'b0),
        .in_valid(buf_in_valid), .in_byte(buf_in_byte), .in_ready(buf_in_ready),
        .out_valid(buf_out_valid),
        .out_r(buf_out_r), .out_g(buf_out_g), .out_b(buf_out_b),
        .out_ready(buf_out_ready)
    );

    parameter SPI_HALF = 500;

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

    integer row, col, block, br, bc, idx;
    integer expected_r, expected_g, expected_b;
    integer errors;
    reg [7:0] readback [0:383];

    initial begin
        $dumpfile("block_reorder_tb.vcd");
        $dumpvars(0, block_reorder_tb);

        #2000;

        // --- WRITE: send 16x8 image in row order ---
        $display("Writing 16x8 image...");
        cs_n = 0; #200;
        spi_send(8'h01);           // CMD_WRITE
        spi_send(8'h01);           // length high = 0x01
        spi_send(8'h80);           // length low = 0x80 → 384 bytes
        for (row = 0; row < 8; row = row + 1) begin
            for (col = 0; col < 16; col = col + 1) begin
                spi_send((row * 16 + col) & 8'hFF);         // R
                spi_send((row * 16 + col + 100) & 8'hFF);   // G
                spi_send((row * 16 + col + 200) & 8'hFF);   // B
            end
        end
        #200; cs_n = 1;
        $display("Write done.");

        // Wait for row buffer to transition to read mode
        #50000;

        // --- READ: get block-reordered data ---
        $display("Reading back...");
        cs_n = 0; #200;
        spi_send(8'h02);           // CMD_READ
        spi_send(8'h01);           // length high
        spi_send(8'h80);           // length low → 384
        spi_xfer(8'h00);          // turnaround byte (discard)
        for (idx = 0; idx < 384; idx = idx + 1) begin
            spi_xfer(8'h00);
            readback[idx] = received;
        end
        #200; cs_n = 1;
        $display("Read done.");

        // --- Verify ---
        errors = 0;
        idx = 0;
        for (block = 0; block < 2; block = block + 1) begin
            for (br = 0; br < 8; br = br + 1) begin
                for (bc = 0; bc < 8; bc = bc + 1) begin
                    expected_r = (br * 16 + block * 8 + bc) & 255;
                    expected_g = (expected_r + 100) & 255;
                    expected_b = (expected_r + 200) & 255;

                    if (readback[idx] !== expected_r[7:0] ||
                        readback[idx+1] !== expected_g[7:0] ||
                        readback[idx+2] !== expected_b[7:0]) begin
                        if (errors < 10)
                            $display("  FAIL blk%0d(%0d,%0d): R=%0d(exp %0d) G=%0d(exp %0d) B=%0d(exp %0d)",
                                block, bc, br,
                                readback[idx], expected_r[7:0],
                                readback[idx+1], expected_g[7:0],
                                readback[idx+2], expected_b[7:0]);
                        errors = errors + 1;
                    end
                    idx = idx + 3;
                end
            end
        end

        $display("%0d/128 pixels correct, %0d errors", 128 - errors, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");

        #1000;
        $finish;
    end

endmodule
