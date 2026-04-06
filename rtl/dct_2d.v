// dct_2d.v — 3-channel parallel 2D DCT wrapper
//
// Instantiates three dct_channel modules (Y, Cb, Cr) running in lockstep.
// All three receive input simultaneously and have identical deterministic
// timing, so they stay in sync without additional control logic.

module dct_2d (
    input  wire        clk,
    input  wire        rst_n,

    // Input: unsigned 8-bit Y/Cb/Cr (one pixel per cycle, 64 per block)
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [7:0]  in_y,
    input  wire [7:0]  in_cb,
    input  wire [7:0]  in_cr,

    // Output: signed 16-bit DCT coefficients (one per cycle, 64 per block)
    output wire        out_valid,
    input  wire        out_ready,
    output wire signed [15:0] out_y,
    output wire signed [15:0] out_cb,
    output wire signed [15:0] out_cr
);

    wire ch_y_ready,  ch_cb_ready,  ch_cr_ready;
    wire ch_y_valid,  ch_cb_valid,  ch_cr_valid;

    // All channels must be ready to accept input
    assign in_ready = ch_y_ready & ch_cb_ready & ch_cr_ready;

    // All channels must have output available
    assign out_valid = ch_y_valid & ch_cb_valid & ch_cr_valid;

    // Gate input valid: only assert when all channels are ready
    wire gated_in_valid = in_valid & in_ready;

    dct_channel ch_y (
        .clk(clk), .rst_n(rst_n),
        .in_valid(gated_in_valid), .in_ready(ch_y_ready), .in_data(in_y),
        .out_valid(ch_y_valid), .out_ready(out_ready), .out_data(out_y)
    );

    dct_channel ch_cb (
        .clk(clk), .rst_n(rst_n),
        .in_valid(gated_in_valid), .in_ready(ch_cb_ready), .in_data(in_cb),
        .out_valid(ch_cb_valid), .out_ready(out_ready), .out_data(out_cb)
    );

    dct_channel ch_cr (
        .clk(clk), .rst_n(rst_n),
        .in_valid(gated_in_valid), .in_ready(ch_cr_ready), .in_data(in_cr),
        .out_valid(ch_cr_valid), .out_ready(out_ready), .out_data(out_cr)
    );

endmodule
