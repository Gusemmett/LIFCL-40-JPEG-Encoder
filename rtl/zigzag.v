// zigzag.v — Reorder quantized coefficients from row-major to JPEG zigzag scan
//
// Buffers one full 8x8 block (3 channels), then emits in zigzag order.
// Two states: S_LOAD (accept 64 coefficients) → S_OUT (emit 64 in zigzag).
// Adds 128 cycles of latency per block.

module zigzag (
    input  wire        clk,
    input  wire        rst_n,

    // Input: row-major order (from quantizer)
    input  wire        in_valid,
    output wire        in_ready,
    input  wire signed [11:0] in_y,
    input  wire signed [11:0] in_cb,
    input  wire signed [11:0] in_cr,

    // Output: zigzag scan order
    output wire        out_valid,
    input  wire        out_ready,
    output wire signed [11:0] out_y,
    output wire signed [11:0] out_cb,
    output wire signed [11:0] out_cr
);

    localparam S_LOAD = 1'b0;
    localparam S_OUT  = 1'b1;

    reg state = S_LOAD;
    reg [5:0] cnt = 0;

    // ---------------------------------------------------------------
    // Buffers — register-based, 3 channels × 64 × 12-bit
    // ---------------------------------------------------------------
    reg signed [11:0] buf_y  [0:63];
    reg signed [11:0] buf_cb [0:63];
    reg signed [11:0] buf_cr [0:63];

    // ---------------------------------------------------------------
    // Zigzag scan order ROM
    // Maps output position (0-63) to row-major buffer address
    // ---------------------------------------------------------------
    reg [5:0] zz_map [0:63];

    initial begin
        zz_map[ 0] =  0; zz_map[ 1] =  1; zz_map[ 2] =  8; zz_map[ 3] = 16;
        zz_map[ 4] =  9; zz_map[ 5] =  2; zz_map[ 6] =  3; zz_map[ 7] = 10;
        zz_map[ 8] = 17; zz_map[ 9] = 24; zz_map[10] = 32; zz_map[11] = 25;
        zz_map[12] = 18; zz_map[13] = 11; zz_map[14] =  4; zz_map[15] =  5;
        zz_map[16] = 12; zz_map[17] = 19; zz_map[18] = 26; zz_map[19] = 33;
        zz_map[20] = 40; zz_map[21] = 48; zz_map[22] = 41; zz_map[23] = 34;
        zz_map[24] = 27; zz_map[25] = 20; zz_map[26] = 13; zz_map[27] =  6;
        zz_map[28] =  7; zz_map[29] = 14; zz_map[30] = 21; zz_map[31] = 28;
        zz_map[32] = 35; zz_map[33] = 42; zz_map[34] = 49; zz_map[35] = 56;
        zz_map[36] = 57; zz_map[37] = 50; zz_map[38] = 43; zz_map[39] = 36;
        zz_map[40] = 29; zz_map[41] = 22; zz_map[42] = 15; zz_map[43] = 23;
        zz_map[44] = 30; zz_map[45] = 37; zz_map[46] = 44; zz_map[47] = 51;
        zz_map[48] = 58; zz_map[49] = 59; zz_map[50] = 52; zz_map[51] = 45;
        zz_map[52] = 38; zz_map[53] = 31; zz_map[54] = 39; zz_map[55] = 46;
        zz_map[56] = 53; zz_map[57] = 60; zz_map[58] = 61; zz_map[59] = 54;
        zz_map[60] = 47; zz_map[61] = 55; zz_map[62] = 62; zz_map[63] = 63;
    end

    // ---------------------------------------------------------------
    // Handshake & output
    // ---------------------------------------------------------------
    assign in_ready  = (state == S_LOAD);
    assign out_valid = (state == S_OUT);

    wire [5:0] rd_addr = zz_map[cnt];
    assign out_y  = buf_y[rd_addr];
    assign out_cb = buf_cb[rd_addr];
    assign out_cr = buf_cr[rd_addr];

    // ---------------------------------------------------------------
    // State machine
    // ---------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            state <= S_LOAD;
            cnt   <= 0;
        end else begin
            case (state)
                S_LOAD: begin
                    if (in_valid) begin
                        buf_y[cnt]  <= in_y;
                        buf_cb[cnt] <= in_cb;
                        buf_cr[cnt] <= in_cr;
                        if (cnt == 6'd63) begin
                            cnt   <= 0;
                            state <= S_OUT;
                        end else begin
                            cnt <= cnt + 1;
                        end
                    end
                end

                S_OUT: begin
                    if (out_ready) begin
                        if (cnt == 6'd63) begin
                            cnt   <= 0;
                            state <= S_LOAD;
                        end else begin
                            cnt <= cnt + 1;
                        end
                    end
                end
            endcase
        end
    end

endmodule
