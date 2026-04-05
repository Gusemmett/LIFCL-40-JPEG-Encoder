module row_buffer #(
    parameter IMG_WIDTH = 1920,
    parameter NUM_ROWS  = 8
)(
    input  wire       clk,
    input  wire       rst,

    input  wire       in_valid,
    input  wire [7:0] in_byte,
    output wire       in_ready,

    output reg        out_valid,
    output reg  [7:0] out_r,
    output reg  [7:0] out_g,
    output reg  [7:0] out_b,
    input  wire       out_ready
);

    localparam TOTAL_PIXELS = IMG_WIDTH * NUM_ROWS;
    localparam NUM_BLOCKS   = IMG_WIDTH / 8;

    localparam S_FILL  = 3'd0;
    localparam S_ADDR  = 3'd1;
    localparam S_LATCH = 3'd2;
    localparam S_READ  = 3'd3;

    reg [2:0] state = S_FILL;

    // --- Write side ---
    reg [1:0]  wr_comp  = 2'd0;
    reg [7:0]  wr_r     = 8'd0;
    reg [7:0]  wr_g     = 8'd0;
    reg [13:0] wr_pixel = 14'd0;

    assign in_ready = (state == S_FILL);
    wire wr_en = in_valid && in_ready;
    wire pixel_wr_en = wr_en && (wr_comp == 2'd2);

    // --- 24-bit pixel RAM ---
    reg [23:0] pixel_ram [0:TOTAL_PIXELS-1] /* synthesis syn_ramstyle="no_rw_check" */;

    always @(posedge clk)
        if (pixel_wr_en)
            pixel_ram[wr_pixel] <= {wr_r, wr_g, in_byte};

    reg [13:0] rd_addr;
    reg [23:0] rd_pixel;

    always @(posedge clk)
        rd_pixel <= pixel_ram[rd_addr];

    // --- Read side ---
    reg [7:0] block_col = 8'd0;
    reg [2:0] pixel_row = 3'd0;
    reg [2:0] pixel_col = 3'd0;

    wire [13:0] block_pixel_addr = pixel_row * IMG_WIDTH + block_col * 8 + pixel_col;

    always @(posedge clk) begin
        if (rst) begin
            state     <= S_FILL;
            wr_comp   <= 2'd0;
            wr_r      <= 8'd0;
            wr_g      <= 8'd0;
            wr_pixel  <= 14'd0;
            block_col <= 8'd0;
            pixel_row <= 3'd0;
            pixel_col <= 3'd0;
            out_valid <= 1'b0;
            rd_addr   <= 14'd0;
        end else begin
            case (state)
                S_FILL: begin
                    out_valid <= 1'b0;
                    if (wr_en) begin
                        case (wr_comp)
                            2'd0: begin wr_r <= in_byte; wr_comp <= 2'd1; end
                            2'd1: begin wr_g <= in_byte; wr_comp <= 2'd2; end
                            2'd2: begin
                                wr_comp  <= 2'd0;
                                wr_pixel <= wr_pixel + 1'd1;
                                if (wr_pixel == TOTAL_PIXELS - 1) begin
                                    state     <= S_ADDR;
                                    block_col <= 8'd0;
                                    pixel_row <= 3'd0;
                                    pixel_col <= 3'd0;
                                end
                            end
                        endcase
                    end
                end

                S_ADDR: begin
                    rd_addr   <= block_pixel_addr;
                    out_valid <= 1'b0;
                    state     <= S_LATCH;
                end

                S_LATCH: begin
                    // RAM data settles into rd_pixel
                    state <= S_READ;
                end

                S_READ: begin
                    if (!out_valid) begin
                        // First cycle: latch pixel and assert valid
                        out_r     <= rd_pixel[23:16];
                        out_g     <= rd_pixel[15:8];
                        out_b     <= rd_pixel[7:0];
                        out_valid <= 1'b1;
                    end

                    if (out_valid && out_ready) begin
                        out_valid <= 1'b0;
                        // Advance counters and go fetch next
                        if (pixel_col == 3'd7) begin
                            pixel_col <= 3'd0;
                            if (pixel_row == 3'd7) begin
                                pixel_row <= 3'd0;
                                if (block_col == NUM_BLOCKS - 1) begin
                                    state    <= S_FILL;
                                    wr_pixel <= 14'd0;
                                    wr_comp  <= 2'd0;
                                end else begin
                                    block_col <= block_col + 1'd1;
                                    state     <= S_ADDR;
                                end
                            end else begin
                                pixel_row <= pixel_row + 1'd1;
                                state     <= S_ADDR;
                            end
                        end else begin
                            pixel_col <= pixel_col + 1'd1;
                            state     <= S_ADDR;
                        end
                    end
                end
            endcase
        end
    end

endmodule
