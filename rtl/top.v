module top (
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

    // SPI slave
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

    // Protocol handler ↔ Row buffer wires
    wire       buf_in_valid, buf_in_ready;
    wire [7:0] buf_in_byte;

    // Row buffer → Color converter wires
    wire       rb_out_valid, rb_out_ready;
    wire [7:0] rb_out_r, rb_out_g, rb_out_b;

    // Color converter → Protocol handler wires
    wire       cc_out_valid, cc_out_ready;
    wire [7:0] cc_out_y, cc_out_cb, cc_out_cr;

    wire [7:0] led_byte;

    // Protocol handler
    protocol_handler proto_inst (
        .clk(sys_clk),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid),
        .tx_byte(tx_byte),
        .tx_load(tx_load),
        .buf_in_valid(buf_in_valid),
        .buf_in_byte(buf_in_byte),
        .buf_in_ready(buf_in_ready),
        // Read side connects to color converter output
        .buf_out_valid(cc_out_valid),
        .buf_out_r(cc_out_y),
        .buf_out_g(cc_out_cb),
        .buf_out_b(cc_out_cr),
        .buf_out_ready(cc_out_ready),
        .led_byte(led_byte)
    );

    // Row buffer — 1080p
    row_buffer #(
        .IMG_WIDTH(1920),  // TODO: fix EBR inference for large RAM
        .NUM_ROWS(8)
    ) rowbuf_inst (
        .clk(sys_clk),
        .rst(1'b0),
        .in_valid(buf_in_valid),
        .in_byte(buf_in_byte),
        .in_ready(buf_in_ready),
        .out_valid(rb_out_valid),
        .out_r(rb_out_r),
        .out_g(rb_out_g),
        .out_b(rb_out_b),
        .out_ready(rb_out_ready)
    );

    // Color converter
    color_convert cc_inst (
        .clk(sys_clk),
        .in_valid(rb_out_valid),
        .in_ready(rb_out_ready),
        .in_r(rb_out_r),
        .in_g(rb_out_g),
        .in_b(rb_out_b),
        .out_valid(cc_out_valid),
        .out_ready(cc_out_ready),
        .out_y(cc_out_y),
        .out_cb(cc_out_cb),
        .out_cr(cc_out_cr)
    );

    assign led0 = ~led_byte[0];
    assign led1 = ~led_byte[1];
    assign led2 = ~led_byte[2];
    assign led3 = ~led_byte[3];
    assign led4 = ~led_byte[4];
    assign led5 = ~led_byte[5];
    assign led6 = ~led_byte[6];
    assign led7 = ~led_byte[7];

endmodule
