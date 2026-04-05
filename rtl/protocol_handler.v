module protocol_handler (
    input  wire       clk,
    input  wire [7:0] rx_byte,
    input  wire       rx_valid,
    output reg  [7:0] tx_byte,
    output reg        tx_load,     // pulse to load tx_byte into SPI shift-out

    // LED debug output
    output reg  [7:0] led_byte
);

    // Commands
    localparam CMD_WRITE  = 8'h01;
    localparam CMD_READ   = 8'h02;
    localparam CMD_STATUS = 8'h03;

    // States
    localparam S_IDLE   = 3'd0;
    localparam S_LENGTH = 3'd1;
    localparam S_WRITE  = 3'd2;
    localparam S_READ   = 3'd3;
    localparam S_STATUS = 3'd4;

    reg [2:0] state = S_IDLE;
    reg [7:0] cmd_reg = 8'd0;
    reg [7:0] remaining = 8'd0;

    // Small buffer: 256 bytes
    reg [7:0] buffer [0:255];
    reg [7:0] wr_ptr = 8'd0;
    reg [7:0] rd_ptr = 8'd0;
    reg [7:0] byte_count = 8'd0;  // how many bytes stored

    always @(posedge clk) begin
        tx_load <= 1'b0;

        if (rx_valid) begin
            case (state)
                S_IDLE: begin
                    cmd_reg <= rx_byte;
                    if (rx_byte == CMD_STATUS) begin
                        // Status: respond with byte_count on next SPI byte
                        tx_byte <= byte_count;
                        tx_load <= 1'b1;
                        state   <= S_IDLE;
                    end else if (rx_byte == CMD_WRITE || rx_byte == CMD_READ) begin
                        state <= S_LENGTH;
                    end
                    // Unknown commands: stay in IDLE
                end

                S_LENGTH: begin
                    remaining <= rx_byte;
                    if (cmd_reg == CMD_WRITE) begin
                        state <= S_WRITE;
                    end else begin
                        // READ: preload first byte for response
                        if (byte_count > 0) begin
                            tx_byte <= buffer[rd_ptr];
                            tx_load <= 1'b1;
                        end else begin
                            tx_byte <= 8'h00;
                            tx_load <= 1'b1;
                        end
                        state <= S_READ;
                    end
                end

                S_WRITE: begin
                    buffer[wr_ptr] <= rx_byte;
                    wr_ptr         <= wr_ptr + 1'd1;
                    byte_count     <= byte_count + 1'd1;
                    led_byte       <= rx_byte;
                    remaining      <= remaining - 1'd1;
                    if (remaining == 8'd1)
                        state <= S_IDLE;
                end

                S_READ: begin
                    // Current byte is being shifted out.
                    // Advance read pointer and preload next byte.
                    if (byte_count > 0) begin
                        rd_ptr     <= rd_ptr + 1'd1;
                        byte_count <= byte_count - 1'd1;
                    end
                    remaining <= remaining - 1'd1;

                    if (remaining == 8'd1) begin
                        state <= S_IDLE;
                    end else begin
                        // Preload next byte
                        if (byte_count > 1) begin
                            tx_byte <= buffer[rd_ptr + 1'd1];
                        end else begin
                            tx_byte <= 8'h00;
                        end
                        tx_load <= 1'b1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
