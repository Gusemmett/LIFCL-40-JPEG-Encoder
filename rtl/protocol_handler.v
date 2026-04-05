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

    // Row buffer read interface
    input  wire       buf_out_valid,
    input  wire [7:0] buf_out_r,
    input  wire [7:0] buf_out_g,
    input  wire [7:0] buf_out_b,
    output reg        buf_out_ready,

    // LED debug
    output reg  [7:0] led_byte
);

    localparam CMD_WRITE  = 8'h01;
    localparam CMD_READ   = 8'h02;
    localparam CMD_STATUS = 8'h03;

    localparam S_IDLE     = 3'd0;
    localparam S_LEN_HI   = 3'd1;
    localparam S_LEN_LO   = 3'd2;
    localparam S_WRITE    = 3'd3;
    localparam S_READ_PRE = 3'd4;  // turnaround: preload first byte
    localparam S_READ     = 3'd5;  // shifting out data

    reg [2:0]  state = S_IDLE;
    reg [7:0]  cmd_reg = 8'd0;
    reg [15:0] remaining = 16'd0;

    // Pixel serialization
    reg [1:0]  rd_comp   = 2'd0;   // 0=R next, 1=G next, 2=B next
    reg [7:0]  rd_g_hold = 8'd0;
    reg [7:0]  rd_b_hold = 8'd0;

    always @(posedge clk) begin
        buf_in_valid  <= 1'b0;
        tx_load       <= 1'b0;
        buf_out_ready <= 1'b0;

        if (rx_valid) begin
            case (state)
                S_IDLE: begin
                    cmd_reg <= rx_byte;
                    if (rx_byte == CMD_STATUS) begin
                        tx_byte <= buf_in_ready ? 8'h01 : 8'h02;
                        tx_load <= 1'b1;
                    end else if (rx_byte == CMD_WRITE || rx_byte == CMD_READ) begin
                        state <= S_LEN_HI;
                    end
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
                        rd_comp <= 2'd0;
                        state   <= S_READ_PRE;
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
                    // Turnaround byte: master gets junk, we preload first R
                    if (buf_out_valid) begin
                        tx_byte       <= buf_out_r;
                        tx_load       <= 1'b1;
                        rd_g_hold     <= buf_out_g;
                        rd_b_hold     <= buf_out_b;
                        buf_out_ready <= 1'b1;
                        rd_comp       <= 2'd1;
                        state         <= S_READ;
                    end else begin
                        // Buffer not ready, send 0 and stay in PRE
                        tx_byte <= 8'h00;
                        tx_load <= 1'b1;
                    end
                end

                S_READ: begin
                    remaining <= remaining - 1'd1;

                    // On the last byte, don't load the next pixel —
                    // just let the master receive the previously loaded byte
                    if (remaining != 16'd1) begin
                        case (rd_comp)
                            2'd0: begin
                                if (buf_out_valid) begin
                                    tx_byte       <= buf_out_r;
                                    tx_load       <= 1'b1;
                                    rd_g_hold     <= buf_out_g;
                                    rd_b_hold     <= buf_out_b;
                                    buf_out_ready <= 1'b1;
                                    rd_comp       <= 2'd1;
                                end
                            end
                            2'd1: begin
                                tx_byte <= rd_g_hold;
                                tx_load <= 1'b1;
                                rd_comp <= 2'd2;
                            end
                            2'd2: begin
                                tx_byte <= rd_b_hold;
                                tx_load <= 1'b1;
                                rd_comp <= 2'd0;
                            end
                        endcase
                    end

                    if (remaining == 16'd1)
                        state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
