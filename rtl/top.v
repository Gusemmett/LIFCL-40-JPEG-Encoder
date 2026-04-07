module top #(
    parameter IMG_WIDTH = 1920
)(
    input  wire spi_sclk,
    input  wire spi_cs_n,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire led0,
    output wire led1,
    output wire led2,
    output wire led3,
    output wire led4,
    output wire led5,
    output wire led6,
    output wire led7
);

    wire sys_clk;
    OSCA #(
        .HF_CLK_DIV("24"),
        .HF_OSC_EN("ENABLED"),
        .LF_OUTPUT_EN("DISABLED")
    ) osc_inst (
        .HFOUTEN(1'b1),
        .HFSDSCEN(1'b0),
        .HFCLKOUT(sys_clk),
        .LFCLKOUT(),
        .HFCLKCFG(),
        .HFSDCOUT()
    );

    // ---------------------------------------------------------------
    // SPI slave
    // ---------------------------------------------------------------
    wire [7:0] rx_byte;
    wire       rx_valid;
    wire [7:0] tx_byte;
    wire       tx_load;

    spi_slave spi_inst (
        .clk(sys_clk),
        .spi_sclk(spi_sclk),
        .spi_cs_n(spi_cs_n),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid),
        .tx_byte(tx_byte),
        .tx_load(tx_load)
    );

    // ---------------------------------------------------------------
    // Protocol handler ↔ pipeline wires
    // ---------------------------------------------------------------
    wire       buf_in_valid, buf_in_ready;
    wire [7:0] buf_in_byte;
    wire       fifo_rd_valid, fifo_rd_ready;
    wire [7:0] fifo_rd_data;
    wire [8:0] fifo_count;
    wire       huff_flush;
    wire [7:0] led_byte;

    protocol_handler proto_inst (
        .clk(sys_clk),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid),
        .tx_byte(tx_byte),
        .tx_load(tx_load),
        .buf_in_valid(buf_in_valid),
        .buf_in_byte(buf_in_byte),
        .buf_in_ready(buf_in_ready),
        .data_out_valid(fifo_rd_valid),
        .data_out_byte(fifo_rd_data),
        .data_out_ready(fifo_rd_ready),
        .data_available(fifo_count > 0),
        .fifo_count(fifo_count),
        .flush(huff_flush),
        .led_byte(led_byte)
    );

    // ---------------------------------------------------------------
    // Row buffer
    // ---------------------------------------------------------------
    wire       rb_out_valid, rb_out_ready;
    wire [7:0] rb_out_r, rb_out_g, rb_out_b;

    row_buffer #(
        .IMG_WIDTH(IMG_WIDTH),
        .NUM_ROWS(8)
    ) rowbuf_inst (
        .clk(sys_clk),
        .rst(1'b0),
        .in_valid(buf_in_valid),
        .in_byte(buf_in_byte),
        .in_ready(buf_in_ready),
        .out_valid(rb_out_valid),
        .out_r(rb_out_r), .out_g(rb_out_g), .out_b(rb_out_b),
        .out_ready(rb_out_ready)
    );

    // ---------------------------------------------------------------
    // Color converter
    // ---------------------------------------------------------------
    wire       cc_out_valid, cc_out_ready;
    wire [7:0] cc_out_y, cc_out_cb, cc_out_cr;

    color_convert cc_inst (
        .clk(sys_clk),
        .in_valid(rb_out_valid),
        .in_ready(rb_out_ready),
        .in_r(rb_out_r), .in_g(rb_out_g), .in_b(rb_out_b),
        .out_valid(cc_out_valid),
        .out_ready(cc_out_ready),
        .out_y(cc_out_y), .out_cb(cc_out_cb), .out_cr(cc_out_cr)
    );

    // ---------------------------------------------------------------
    // 2D DCT (3 channels in parallel)
    // ---------------------------------------------------------------
    wire        dct_out_valid, dct_out_ready;
    wire signed [15:0] dct_out_y, dct_out_cb, dct_out_cr;

    dct_2d dct_inst (
        .clk(sys_clk), .rst_n(1'b1),
        .in_valid(cc_out_valid), .in_ready(cc_out_ready),
        .in_y(cc_out_y), .in_cb(cc_out_cb), .in_cr(cc_out_cr),
        .out_valid(dct_out_valid), .out_ready(dct_out_ready),
        .out_y(dct_out_y), .out_cb(dct_out_cb), .out_cr(dct_out_cr)
    );

    // ---------------------------------------------------------------
    // Quantizer
    // ---------------------------------------------------------------
    wire        q_out_valid, q_out_ready;
    wire signed [11:0] q_out_y, q_out_cb, q_out_cr;

    quantizer quant_inst (
        .clk(sys_clk), .rst_n(1'b1),
        .in_valid(dct_out_valid), .in_ready(dct_out_ready),
        .in_y(dct_out_y), .in_cb(dct_out_cb), .in_cr(dct_out_cr),
        .out_valid(q_out_valid), .out_ready(q_out_ready),
        .out_y(q_out_y), .out_cb(q_out_cb), .out_cr(q_out_cr)
    );

    // ---------------------------------------------------------------
    // Zigzag reorder
    // ---------------------------------------------------------------
    wire        zz_out_valid, zz_out_ready;
    wire signed [11:0] zz_out_y, zz_out_cb, zz_out_cr;

    zigzag zigzag_inst (
        .clk(sys_clk), .rst_n(1'b1),
        .in_valid(q_out_valid), .in_ready(q_out_ready),
        .in_y(q_out_y), .in_cb(q_out_cb), .in_cr(q_out_cr),
        .out_valid(zz_out_valid), .out_ready(zz_out_ready),
        .out_y(zz_out_y), .out_cb(zz_out_cb), .out_cr(zz_out_cr)
    );

    // ---------------------------------------------------------------
    // DC delta encoder
    // ---------------------------------------------------------------
    wire        dc_out_valid, dc_out_ready;
    wire signed [11:0] dc_out_y, dc_out_cb, dc_out_cr;

    dc_delta dc_delta_inst (
        .clk(sys_clk), .rst_n(1'b1),
        .in_valid(zz_out_valid), .in_ready(zz_out_ready),
        .in_y(zz_out_y), .in_cb(zz_out_cb), .in_cr(zz_out_cr),
        .out_valid(dc_out_valid), .out_ready(dc_out_ready),
        .out_y(dc_out_y), .out_cb(dc_out_cb), .out_cr(dc_out_cr)
    );

    // ---------------------------------------------------------------
    // Huffman encoder
    // ---------------------------------------------------------------
    wire       huff_out_valid, huff_out_ready;
    wire [7:0] huff_out_byte;

    huffman_encoder huff_inst (
        .clk(sys_clk), .rst_n(1'b1),
        .in_valid(dc_out_valid), .in_ready(dc_out_ready),
        .in_y(dc_out_y), .in_cb(dc_out_cb), .in_cr(dc_out_cr),
        .flush(huff_flush),
        .out_valid(huff_out_valid), .out_ready(huff_out_ready),
        .out_byte(huff_out_byte)
    );

    // ---------------------------------------------------------------
    // Output FIFO (Huffman → Protocol handler)
    // ---------------------------------------------------------------
    output_fifo #(
        .DEPTH(256),
        .ADDR_W(8)
    ) ofifo_inst (
        .clk(sys_clk), .rst_n(1'b1),
        .wr_valid(huff_out_valid), .wr_ready(huff_out_ready),
        .wr_data(huff_out_byte),
        .rd_valid(fifo_rd_valid), .rd_ready(fifo_rd_ready),
        .rd_data(fifo_rd_data),
        .count(fifo_count)
    );

    // ---------------------------------------------------------------
    // LEDs (active LOW)
    // ---------------------------------------------------------------
    assign led0 = ~led_byte[0];
    assign led1 = ~led_byte[1];
    assign led2 = ~led_byte[2];
    assign led3 = ~led_byte[3];
    assign led4 = ~led_byte[4];
    assign led5 = ~led_byte[5];
    assign led6 = ~led_byte[6];
    assign led7 = ~led_byte[7];

endmodule
