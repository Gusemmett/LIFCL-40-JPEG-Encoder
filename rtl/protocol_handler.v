module protocol_handler (
    input  wire       clk,
    input  wire [7:0] rx_byte,
    input  wire       rx_valid,
    output reg  [7:0] tx_byte,
    output reg        tx_load,

    // Row buffer write interface
    output reg        buf_in_valid,
    output reg  [7:0] buf_in_byte,
    input  wire       buf_in_ready,

    // Compressed data read interface (byte stream from output FIFO)
    input  wire       data_out_valid,
    input  wire [7:0] data_out_byte,
    output reg        data_out_ready,

    // FIFO status
    input  wire       data_available,
    input  wire [8:0] fifo_count,

    // Flush signal to Huffman encoder
    output reg        flush,

    // LED debug
    output reg  [7:0] led_byte
);

    localparam CMD_WRITE  = 8'h01;
    localparam CMD_READ   = 8'h02;
    localparam CMD_STATUS = 8'h03;
    localparam CMD_FLUSH  = 8'h04;
    localparam CMD_COUNT  = 8'h05;

    localparam S_IDLE      = 3'd0;
    localparam S_LEN_HI    = 3'd1;
    localparam S_LEN_LO    = 3'd2;
    localparam S_WRITE     = 3'd3;
    localparam S_READ_PRE  = 3'd4;
    localparam S_READ      = 3'd5;
    localparam S_COUNT_HI  = 3'd6;
    localparam S_COUNT_LO  = 3'd7;

    reg [2:0]  state = S_IDLE;
    reg [7:0]  cmd_reg = 8'd0;
    reg [15:0] remaining = 16'd0;

    // Latched FIFO count (captured when CMD_COUNT received)
    reg [8:0] count_latch = 9'd0;

    always @(posedge clk) begin
        buf_in_valid   <= 1'b0;
        tx_load        <= 1'b0;
        data_out_ready <= 1'b0;
        flush          <= 1'b0;

        if (rx_valid) begin
            case (state)
                S_IDLE: begin
                    cmd_reg <= rx_byte;
                    if (rx_byte == CMD_STATUS) begin
                        tx_byte <= {6'b0, data_available, buf_in_ready};
                        tx_load <= 1'b1;
                    end else if (rx_byte == CMD_FLUSH) begin
                        flush <= 1'b1;
                    end else if (rx_byte == CMD_COUNT) begin
                        // Latch the current FIFO count and prepare to send 2 bytes
                        count_latch <= fifo_count;
                        tx_byte <= {7'b0, fifo_count[8]};  // high byte (just bit 8)
                        tx_load <= 1'b1;
                        state   <= S_COUNT_LO;
                    end else if (rx_byte == CMD_WRITE || rx_byte == CMD_READ) begin
                        state <= S_LEN_HI;
                    end
                end

                S_COUNT_LO: begin
                    // Send low byte of latched count
                    tx_byte <= count_latch[7:0];
                    tx_load <= 1'b1;
                    state   <= S_IDLE;
                end

                S_LEN_HI: begin
                    remaining[15:8] <= rx_byte;
                    state <= S_LEN_LO;
                end

                S_LEN_LO: begin
                    remaining[7:0] <= rx_byte;
                    if (cmd_reg == CMD_WRITE) begin
                        state <= S_WRITE;
                    end else begin
                        state <= S_READ_PRE;
                    end
                end

                S_WRITE: begin
                    buf_in_valid <= 1'b1;
                    buf_in_byte  <= rx_byte;
                    led_byte     <= rx_byte;
                    remaining    <= remaining - 1'd1;
                    if (remaining == 16'd1)
                        state <= S_IDLE;
                end

                S_READ_PRE: begin
                    if (data_out_valid) begin
                        tx_byte        <= data_out_byte;
                        tx_load        <= 1'b1;
                        data_out_ready <= 1'b1;
                        state          <= S_READ;
                    end else begin
                        tx_byte <= 8'h00;
                        tx_load <= 1'b1;
                    end
                end

                S_READ: begin
                    remaining <= remaining - 1'd1;

                    if (remaining != 16'd1) begin
                        if (data_out_valid) begin
                            tx_byte        <= data_out_byte;
                            tx_load        <= 1'b1;
                            data_out_ready <= 1'b1;
                        end else begin
                            tx_byte <= 8'h00;
                            tx_load <= 1'b1;
                        end
                    end

                    if (remaining == 16'd1)
                        state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
