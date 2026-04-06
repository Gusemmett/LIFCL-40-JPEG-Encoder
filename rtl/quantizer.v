// quantizer.v — JPEG quantization using multiply-by-reciprocal
//
// 1-cycle pipeline: each DCT coefficient is divided by the corresponding
// quantization table entry using precomputed reciprocals.
//
//   quantized = sign(coeff) * round(|coeff| / Q[pos])
//
// Implemented as: (|coeff| * round(65536/Q) + 32768) >> 16
// Two tables: luminance (Y) and chrominance (Cb, Cr).

module quantizer (
    input  wire        clk,
    input  wire        rst_n,

    // Input: signed 16-bit DCT coefficients
    input  wire        in_valid,
    output wire        in_ready,
    input  wire signed [15:0] in_y,
    input  wire signed [15:0] in_cb,
    input  wire signed [15:0] in_cr,

    // Output: signed 12-bit quantized coefficients
    output reg         out_valid = 1'b0,
    input  wire        out_ready,
    output reg  signed [11:0] out_y,
    output reg  signed [11:0] out_cb,
    output reg  signed [11:0] out_cr
);

    // ---------------------------------------------------------------
    // Handshake — 1-deep elastic buffer (same pattern as color_convert)
    // ---------------------------------------------------------------
    assign in_ready = out_ready || !out_valid;

    // ---------------------------------------------------------------
    // Position counter — tracks coefficient index 0-63 within block
    // ---------------------------------------------------------------
    reg [5:0] pos = 0;

    // ---------------------------------------------------------------
    // Reciprocal ROMs — round(65536 / Q[i])
    // ---------------------------------------------------------------
    reg [15:0] luma_recip   [0:63];
    reg [15:0] chroma_recip [0:63];

    initial begin
        // Standard JPEG luminance table reciprocals
        luma_recip[ 0] = 16'd4096;  luma_recip[ 1] = 16'd5958;
        luma_recip[ 2] = 16'd6554;  luma_recip[ 3] = 16'd4096;
        luma_recip[ 4] = 16'd2731;  luma_recip[ 5] = 16'd1638;
        luma_recip[ 6] = 16'd1285;  luma_recip[ 7] = 16'd1074;
        luma_recip[ 8] = 16'd5461;  luma_recip[ 9] = 16'd5461;
        luma_recip[10] = 16'd4681;  luma_recip[11] = 16'd3449;
        luma_recip[12] = 16'd2521;  luma_recip[13] = 16'd1130;
        luma_recip[14] = 16'd1092;  luma_recip[15] = 16'd1192;
        luma_recip[16] = 16'd4681;  luma_recip[17] = 16'd5041;
        luma_recip[18] = 16'd4096;  luma_recip[19] = 16'd2731;
        luma_recip[20] = 16'd1638;  luma_recip[21] = 16'd1150;
        luma_recip[22] = 16'd950;   luma_recip[23] = 16'd1170;
        luma_recip[24] = 16'd4681;  luma_recip[25] = 16'd3855;
        luma_recip[26] = 16'd2979;  luma_recip[27] = 16'd2260;
        luma_recip[28] = 16'd1285;  luma_recip[29] = 16'd753;
        luma_recip[30] = 16'd819;   luma_recip[31] = 16'd1057;
        luma_recip[32] = 16'd3641;  luma_recip[33] = 16'd2979;
        luma_recip[34] = 16'd1771;  luma_recip[35] = 16'd1170;
        luma_recip[36] = 16'd964;   luma_recip[37] = 16'd601;
        luma_recip[38] = 16'd636;   luma_recip[39] = 16'd851;
        luma_recip[40] = 16'd2731;  luma_recip[41] = 16'd1872;
        luma_recip[42] = 16'd1192;  luma_recip[43] = 16'd1024;
        luma_recip[44] = 16'd809;   luma_recip[45] = 16'd630;
        luma_recip[46] = 16'd580;   luma_recip[47] = 16'd712;
        luma_recip[48] = 16'd1337;  luma_recip[49] = 16'd1024;
        luma_recip[50] = 16'd840;   luma_recip[51] = 16'd753;
        luma_recip[52] = 16'd636;   luma_recip[53] = 16'd542;
        luma_recip[54] = 16'd546;   luma_recip[55] = 16'd649;
        luma_recip[56] = 16'd910;   luma_recip[57] = 16'd712;
        luma_recip[58] = 16'd690;   luma_recip[59] = 16'd669;
        luma_recip[60] = 16'd585;   luma_recip[61] = 16'd655;
        luma_recip[62] = 16'd636;   luma_recip[63] = 16'd662;

        // Standard JPEG chrominance table reciprocals
        chroma_recip[ 0] = 16'd3855;  chroma_recip[ 1] = 16'd3641;
        chroma_recip[ 2] = 16'd2731;  chroma_recip[ 3] = 16'd1394;
        chroma_recip[ 4] = 16'd662;   chroma_recip[ 5] = 16'd662;
        chroma_recip[ 6] = 16'd662;   chroma_recip[ 7] = 16'd662;
        chroma_recip[ 8] = 16'd3641;  chroma_recip[ 9] = 16'd3121;
        chroma_recip[10] = 16'd2521;  chroma_recip[11] = 16'd993;
        chroma_recip[12] = 16'd662;   chroma_recip[13] = 16'd662;
        chroma_recip[14] = 16'd662;   chroma_recip[15] = 16'd662;
        chroma_recip[16] = 16'd2731;  chroma_recip[17] = 16'd2521;
        chroma_recip[18] = 16'd1170;  chroma_recip[19] = 16'd662;
        chroma_recip[20] = 16'd662;   chroma_recip[21] = 16'd662;
        chroma_recip[22] = 16'd662;   chroma_recip[23] = 16'd662;
        chroma_recip[24] = 16'd1394;  chroma_recip[25] = 16'd993;
        chroma_recip[26] = 16'd662;   chroma_recip[27] = 16'd662;
        chroma_recip[28] = 16'd662;   chroma_recip[29] = 16'd662;
        chroma_recip[30] = 16'd662;   chroma_recip[31] = 16'd662;
        chroma_recip[32] = 16'd662;   chroma_recip[33] = 16'd662;
        chroma_recip[34] = 16'd662;   chroma_recip[35] = 16'd662;
        chroma_recip[36] = 16'd662;   chroma_recip[37] = 16'd662;
        chroma_recip[38] = 16'd662;   chroma_recip[39] = 16'd662;
        chroma_recip[40] = 16'd662;   chroma_recip[41] = 16'd662;
        chroma_recip[42] = 16'd662;   chroma_recip[43] = 16'd662;
        chroma_recip[44] = 16'd662;   chroma_recip[45] = 16'd662;
        chroma_recip[46] = 16'd662;   chroma_recip[47] = 16'd662;
        chroma_recip[48] = 16'd662;   chroma_recip[49] = 16'd662;
        chroma_recip[50] = 16'd662;   chroma_recip[51] = 16'd662;
        chroma_recip[52] = 16'd662;   chroma_recip[53] = 16'd662;
        chroma_recip[54] = 16'd662;   chroma_recip[55] = 16'd662;
        chroma_recip[56] = 16'd662;   chroma_recip[57] = 16'd662;
        chroma_recip[58] = 16'd662;   chroma_recip[59] = 16'd662;
        chroma_recip[60] = 16'd662;   chroma_recip[61] = 16'd662;
        chroma_recip[62] = 16'd662;   chroma_recip[63] = 16'd662;
    end

    // ---------------------------------------------------------------
    // Combinational quantization
    // ---------------------------------------------------------------

    // Absolute values
    wire [15:0] abs_y  = in_y[15]  ? (-in_y)  : in_y;
    wire [15:0] abs_cb = in_cb[15] ? (-in_cb) : in_cb;
    wire [15:0] abs_cr = in_cr[15] ? (-in_cr) : in_cr;

    // Multiply by reciprocal and round
    wire [31:0] prod_y  = abs_y  * luma_recip[pos];
    wire [31:0] prod_cb = abs_cb * chroma_recip[pos];
    wire [31:0] prod_cr = abs_cr * chroma_recip[pos];

    wire [15:0] qabs_y  = (prod_y  + 32'd32768) >> 16;
    wire [15:0] qabs_cb = (prod_cb + 32'd32768) >> 16;
    wire [15:0] qabs_cr = (prod_cr + 32'd32768) >> 16;

    // Restore sign, truncate to 12-bit signed
    wire signed [15:0] signed_y  = in_y[15]  ? -qabs_y  : qabs_y;
    wire signed [15:0] signed_cb = in_cb[15] ? -qabs_cb : qabs_cb;
    wire signed [15:0] signed_cr = in_cr[15] ? -qabs_cr : qabs_cr;

    // ---------------------------------------------------------------
    // Registered output
    // ---------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            out_valid <= 1'b0;
            pos       <= 0;
        end else if (in_valid && in_ready) begin
            out_y     <= signed_y[11:0];
            out_cb    <= signed_cb[11:0];
            out_cr    <= signed_cr[11:0];
            out_valid <= 1'b1;
            pos       <= (pos == 6'd63) ? 6'd0 : pos + 6'd1;
        end else if (out_valid && out_ready) begin
            out_valid <= 1'b0;
        end
    end

endmodule
