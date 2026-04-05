module color_convert (
    input  wire       clk,

    // Input: RGB pixel
    input  wire       in_valid,
    output wire       in_ready,
    input  wire [7:0] in_r,
    input  wire [7:0] in_g,
    input  wire [7:0] in_b,

    // Output: YCbCr pixel
    output reg        out_valid = 1'b0,
    input  wire       out_ready,
    output reg  [7:0] out_y,
    output reg  [7:0] out_cb,
    output reg  [7:0] out_cr
);

    // Pass through ready/valid with 1-cycle latency
    assign in_ready = out_ready || !out_valid;

    // Fixed-point coefficients (multiplied by 256)
    // Y  =  0.299*R + 0.587*G + 0.114*B
    // Cb = -0.169*R - 0.331*G + 0.500*B + 128
    // Cr =  0.500*R - 0.419*G - 0.081*B + 128

    // Signed intermediates (18-bit to handle range)
    wire signed [17:0] r_s = {1'b0, in_r, 9'b0};  // placeholder, we use below
    wire signed [17:0] y_full  =  77 * $signed({1'b0, in_r}) + 150 * $signed({1'b0, in_g}) +  29 * $signed({1'b0, in_b}) + 128;
    wire signed [17:0] cb_full = -43 * $signed({1'b0, in_r}) -  85 * $signed({1'b0, in_g}) + 128 * $signed({1'b0, in_b}) + 18'sd32896; // 128*256 + 128
    wire signed [17:0] cr_full = 128 * $signed({1'b0, in_r}) - 107 * $signed({1'b0, in_g}) -  21 * $signed({1'b0, in_b}) + 18'sd32896;

    // Shift right by 8 and clamp to 0-255
    wire [7:0] y_out  = y_full[17]  ? 8'd0 : (y_full[16:8]  > 255 ? 8'd255 : y_full[15:8]);
    wire [7:0] cb_out = cb_full[17] ? 8'd0 : (cb_full[16:8] > 255 ? 8'd255 : cb_full[15:8]);
    wire [7:0] cr_out = cr_full[17] ? 8'd0 : (cr_full[16:8] > 255 ? 8'd255 : cr_full[15:8]);

    always @(posedge clk) begin
        if (in_valid && in_ready) begin
            out_y     <= y_out;
            out_cb    <= cb_out;
            out_cr    <= cr_out;
            out_valid <= 1'b1;
        end else if (out_valid && out_ready) begin
            out_valid <= 1'b0;
        end
    end

endmodule
