// output_fifo.v — Simple synchronous FIFO for compressed output bytes
//
// Sits between the Huffman encoder and the protocol handler.
// Register-based storage (no block RAM) for simplicity.
// Parameterized depth, default 256 bytes — enough for several
// compressed blocks at typical JPEG compression ratios.

module output_fifo #(
    parameter DEPTH = 256,
    parameter ADDR_W = 8    // log2(DEPTH)
)(
    input  wire       clk,
    input  wire       rst_n,

    // Write side (from Huffman encoder)
    input  wire       wr_valid,
    output wire       wr_ready,
    input  wire [7:0] wr_data,

    // Read side (to protocol handler)
    output wire       rd_valid,
    input  wire       rd_ready,
    output wire [7:0] rd_data,

    // Status
    output wire [ADDR_W:0] count   // number of bytes in FIFO (0 to DEPTH)
);

    reg [7:0] mem [0:DEPTH-1];
    reg [ADDR_W-1:0] wr_ptr = 0;
    reg [ADDR_W-1:0] rd_ptr = 0;
    reg [ADDR_W:0]   cnt    = 0;  // extra bit for full/empty distinction

    assign wr_ready = (cnt < DEPTH);
    assign rd_valid = (cnt > 0);
    assign rd_data  = mem[rd_ptr];
    assign count    = cnt;

    wire do_write = wr_valid && wr_ready;
    wire do_read  = rd_ready && rd_valid;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
            cnt    <= 0;
        end else begin
            if (do_write) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr <= (wr_ptr == DEPTH - 1) ? {ADDR_W{1'b0}} : wr_ptr + 1;
            end
            if (do_read) begin
                rd_ptr <= (rd_ptr == DEPTH - 1) ? {ADDR_W{1'b0}} : rd_ptr + 1;
            end

            case ({do_write, do_read})
                2'b10: cnt <= cnt + 1;
                2'b01: cnt <= cnt - 1;
                default: ;  // 2'b00 or 2'b11: count unchanged
            endcase
        end
    end

endmodule
