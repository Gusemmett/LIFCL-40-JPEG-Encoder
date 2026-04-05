module spi_slave (
    input  wire       clk,
    input  wire       spi_sclk,
    input  wire       spi_cs_n,
    input  wire       spi_mosi,
    output wire       spi_miso,
    output reg  [7:0] rx_byte,
    output reg        rx_valid,

    // TX interface: protocol handler loads response bytes
    input  wire [7:0] tx_byte,
    input  wire       tx_load
);

    // --- Synchronize external SPI signals ---
    reg [2:0] sclk_r;
    reg [1:0] cs_r;
    reg [1:0] mosi_r;

    always @(posedge clk) begin
        sclk_r <= {sclk_r[1:0], spi_sclk};
        cs_r   <= {cs_r[0], spi_cs_n};
        mosi_r <= {mosi_r[0], spi_mosi};
    end

    wire sclk_rise = (sclk_r[2:1] == 2'b01);
    wire sclk_fall = (sclk_r[2:1] == 2'b10);
    wire cs_active = ~cs_r[1];
    wire mosi_bit  = mosi_r[1];

    // --- SPI shift registers ---
    reg [7:0] shift_in  = 8'd0;
    reg [7:0] shift_out = 8'd0;
    reg [2:0] bit_count = 3'd0;
    reg       miso_out  = 1'b0;

    always @(posedge clk) begin
        rx_valid <= 1'b0;

        // Load TX byte from protocol handler
        if (tx_load)
            shift_out <= tx_byte;

        if (!cs_active) begin
            bit_count <= 3'd0;
            shift_in  <= 8'd0;
            miso_out  <= 1'b0;
        end else begin
            if (sclk_rise) begin
                shift_in  <= {shift_in[6:0], mosi_bit};
                bit_count <= bit_count + 1'd1;

                if (bit_count == 3'd7) begin
                    rx_byte  <= {shift_in[6:0], mosi_bit};
                    rx_valid <= 1'b1;
                end
            end

            if (sclk_fall) begin
                miso_out  <= shift_out[7];
                shift_out <= {shift_out[6:0], 1'b0};
            end
        end
    end

    assign spi_miso = cs_active ? miso_out : 1'b0;

endmodule
