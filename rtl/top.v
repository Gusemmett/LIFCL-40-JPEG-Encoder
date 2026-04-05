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

    // Internal oscillator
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

    // Protocol handler
    wire [7:0] led_byte;

    protocol_handler proto_inst (
        .clk(sys_clk),
        .rx_byte(rx_byte),
        .rx_valid(rx_valid),
        .tx_byte(tx_byte),
        .tx_load(tx_load),
        .led_byte(led_byte)
    );

    // LEDs active low
    assign led0 = ~led_byte[0];
    assign led1 = ~led_byte[1];
    assign led2 = ~led_byte[2];
    assign led3 = ~led_byte[3];
    assign led4 = ~led_byte[4];
    assign led5 = ~led_byte[5];
    assign led6 = ~led_byte[6];
    assign led7 = ~led_byte[7];

endmodule
