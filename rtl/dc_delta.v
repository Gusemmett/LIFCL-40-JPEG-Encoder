// dc_delta.v — DC delta encoding for JPEG
//
// Replaces the DC coefficient (position 0 of each 8x8 block) with the
// difference from the previous block's DC. AC coefficients pass through
// unchanged. No state machine — just a counter and 3 prev_dc registers.
//
// 1-cycle pipeline (same pattern as quantizer / color_convert).
// prev_dc registers reset to 0 on rst_n (JPEG spec: first delta is
// relative to zero).

module dc_delta (
    input  wire        clk,
    input  wire        rst_n,

    // Input: zigzag-ordered coefficients (position 0 = DC)
    input  wire        in_valid,
    output wire        in_ready,
    input  wire signed [11:0] in_y,
    input  wire signed [11:0] in_cb,
    input  wire signed [11:0] in_cr,

    // Output: DC replaced with delta, AC unchanged
    output reg         out_valid = 1'b0,
    input  wire        out_ready,
    output reg  signed [11:0] out_y,
    output reg  signed [11:0] out_cb,
    output reg  signed [11:0] out_cr
);

    // Handshake — 1-deep elastic buffer
    assign in_ready = out_ready || !out_valid;

    // Position counter: 0-63 within block
    reg [5:0] pos = 0;

    // Previous DC values (one per channel)
    reg signed [11:0] prev_dc_y  = 0;
    reg signed [11:0] prev_dc_cb = 0;
    reg signed [11:0] prev_dc_cr = 0;

    // DC delta (used only when pos == 0)
    wire signed [11:0] delta_y  = in_y  - prev_dc_y;
    wire signed [11:0] delta_cb = in_cb - prev_dc_cb;
    wire signed [11:0] delta_cr = in_cr - prev_dc_cr;

    always @(posedge clk) begin
        if (!rst_n) begin
            out_valid  <= 1'b0;
            pos        <= 0;
            prev_dc_y  <= 0;
            prev_dc_cb <= 0;
            prev_dc_cr <= 0;
        end else if (in_valid && in_ready) begin
            if (pos == 6'd0) begin
                // DC: output delta, store raw value for next block
                out_y  <= delta_y;
                out_cb <= delta_cb;
                out_cr <= delta_cr;
                prev_dc_y  <= in_y;
                prev_dc_cb <= in_cb;
                prev_dc_cr <= in_cr;
            end else begin
                // AC: pass through
                out_y  <= in_y;
                out_cb <= in_cb;
                out_cr <= in_cr;
            end
            out_valid <= 1'b1;
            pos <= (pos == 6'd63) ? 6'd0 : pos + 6'd1;
        end else if (out_valid && out_ready) begin
            out_valid <= 1'b0;
        end
    end

endmodule
