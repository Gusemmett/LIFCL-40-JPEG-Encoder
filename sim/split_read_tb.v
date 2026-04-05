`timescale 1ns / 1ps

module split_read_tb;

    reg clk = 0;
    always #26 clk = ~clk;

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

    wire buf_in_valid, buf_in_ready;
    wire [7:0] buf_in_byte;
    wire buf_out_valid, buf_out_ready;
    wire [7:0] buf_out_r, buf_out_g, buf_out_b;
    wire [7:0] led_byte;

    wire cc_out_valid, cc_out_ready;
    wire [7:0] cc_out_y, cc_out_cb, cc_out_cr;

    protocol_handler proto_inst (
        .clk(clk), .rx_byte(rx_byte), .rx_valid(rx_valid),
        .tx_byte(tx_byte), .tx_load(tx_load),
        .buf_in_valid(buf_in_valid), .buf_in_byte(buf_in_byte),
        .buf_in_ready(buf_in_ready),
        .buf_out_valid(cc_out_valid),
        .buf_out_r(cc_out_y), .buf_out_g(cc_out_cb), .buf_out_b(cc_out_cr),
        .buf_out_ready(cc_out_ready),
        .led_byte(led_byte)
    );

    row_buffer #(.IMG_WIDTH(16), .NUM_ROWS(8)) rowbuf_inst (
        .clk(clk), .rst(1'b0),
        .in_valid(buf_in_valid), .in_byte(buf_in_byte), .in_ready(buf_in_ready),
        .out_valid(buf_out_valid),
        .out_r(buf_out_r), .out_g(buf_out_g), .out_b(buf_out_b),
        .out_ready(buf_out_ready)
    );

    color_convert cc_inst (
        .clk(clk),
        .in_valid(buf_out_valid), .in_ready(buf_out_ready),
        .in_r(buf_out_r), .in_g(buf_out_g), .in_b(buf_out_b),
        .out_valid(cc_out_valid), .out_ready(cc_out_ready),
        .out_y(cc_out_y), .out_cb(cc_out_cb), .out_cr(cc_out_cr)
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
            received = 0;
            for (i = 7; i >= 0; i = i - 1) begin
                mosi = data[i];
                #SPI_HALF sclk = 1;
                received[i] = miso;
                #SPI_HALF sclk = 0;
            end
        end
    endtask

    integer row, col, idx;
    integer errors;
    // 16x8 = 128 pixels = 384 bytes
    // Split into 2 READs of 192 bytes each (64 pixels)
    localparam READ_PIECE = 192;  // 64 pixels * 3
    reg [7:0] readback [0:383];

    initial begin
        $dumpfile("split_read_tb.vcd");
        $dumpvars(0, split_read_tb);

        #2000;

        // WRITE 384 bytes as single command
        $display("Writing 16x8 image...");
        cs_n = 0; #200;
        spi_send(8'h01);
        spi_send(8'h01);  // len=384 → 0x0180
        spi_send(8'h80);
        for (row = 0; row < 8; row = row + 1)
            for (col = 0; col < 16; col = col + 1) begin
                spi_send((row * 16 + col) & 8'hFF);
                spi_send((row * 16 + col + 100) & 8'hFF);
                spi_send((row * 16 + col + 200) & 8'hFF);
            end
        #200; cs_n = 1;
        #50000;
        $display("Write done.");

        // READ in 2 pieces of 192 bytes each
        // Piece 1
        $display("READ piece 1 (192 bytes)...");
        cs_n = 0; #200;
        spi_send(8'h02);
        spi_send(8'h00);  // len=192 → 0x00C0
        spi_send(8'hC0);
        spi_xfer(8'h00);  // turnaround
        for (idx = 0; idx < READ_PIECE; idx = idx + 1) begin
            spi_xfer(8'h00);
            readback[idx] = received;
        end
        #200; cs_n = 1;
        #5000;

        // Piece 2
        $display("READ piece 2 (192 bytes)...");
        cs_n = 0; #200;
        spi_send(8'h02);
        spi_send(8'h00);
        spi_send(8'hC0);
        spi_xfer(8'h00);  // turnaround
        for (idx = READ_PIECE; idx < 384; idx = idx + 1) begin
            spi_xfer(8'h00);
            readback[idx] = received;
        end
        #200; cs_n = 1;
        #5000;

        // Verify
        errors = 0;
        for (idx = 0; idx < 384; idx = idx + 3) begin
            // Same verification as block_reorder_tb
            // pixel idx/3 in block order
        end

        // Just print first 20 values
        $display("First 20 bytes:");
        for (idx = 0; idx < 20; idx = idx + 1)
            $display("  [%0d] = %0d", idx, readback[idx]);

        $display("Boundary bytes (around piece 1/2 split):");
        for (idx = 189; idx < 198; idx = idx + 1)
            $display("  [%0d] = %0d", idx, readback[idx]);

        $display("Done.");
        $finish;
    end

endmodule
