`timescale 1ns / 1ps

module dct_2d_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg        rst_n = 0;
    reg        in_valid = 0;
    reg  [7:0] in_y = 0, in_cb = 0, in_cr = 0;
    wire       in_ready;

    wire        out_valid;
    wire signed [15:0] out_y, out_cb, out_cr;
    reg         out_ready = 1;

    dct_2d uut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_y(in_y), .in_cb(in_cb), .in_cr(in_cr),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_y(out_y), .out_cb(out_cb), .out_cr(out_cr)
    );

    // ---------------------------------------------------------------
    // Reference: each channel gets a different pattern
    //   Y  = gradient (row*32 + col*4)
    //   Cb = flat 128
    //   Cr = checkerboard 200/50
    // ---------------------------------------------------------------

    // Y reference (gradient)
    reg signed [15:0] y_ref [0:63];
    initial begin
        y_ref[ 0] = -17;  y_ref[ 1] = -74;  y_ref[ 2] =   0;  y_ref[ 3] =  -9;
        y_ref[ 4] =   0;  y_ref[ 5] =  -3;  y_ref[ 6] =   0;  y_ref[ 7] =  -3;
        y_ref[ 8] = -584; y_ref[ 9] =   0;  y_ref[10] =   0;  y_ref[11] =   0;
        y_ref[12] =   0;  y_ref[13] =   0;  y_ref[14] =   0;  y_ref[15] =   0;
        y_ref[16] =   0;  y_ref[17] =   0;  y_ref[18] =   0;  y_ref[19] =   0;
        y_ref[20] =   0;  y_ref[21] =   0;  y_ref[22] =   0;  y_ref[23] =   0;
        y_ref[24] = -62;  y_ref[25] =   0;  y_ref[26] =   0;  y_ref[27] =   0;
        y_ref[28] =   0;  y_ref[29] =   0;  y_ref[30] =   0;  y_ref[31] =   0;
        y_ref[32] =   0;  y_ref[33] =   0;  y_ref[34] =   0;  y_ref[35] =   0;
        y_ref[36] =   0;  y_ref[37] =   0;  y_ref[38] =   0;  y_ref[39] =   0;
        y_ref[40] = -19;  y_ref[41] =   0;  y_ref[42] =   0;  y_ref[43] =   0;
        y_ref[44] =   0;  y_ref[45] =   0;  y_ref[46] =   0;  y_ref[47] =   0;
        y_ref[48] =   0;  y_ref[49] =   0;  y_ref[50] =   0;  y_ref[51] =   0;
        y_ref[52] =   0;  y_ref[53] =   0;  y_ref[54] =   0;  y_ref[55] =   0;
        y_ref[56] =  -6;  y_ref[57] =   0;  y_ref[58] =   0;  y_ref[59] =   0;
        y_ref[60] =   0;  y_ref[61] =   0;  y_ref[62] =   0;  y_ref[63] =   0;
    end

    // Cb reference (flat 128 → level shift = 0 → DC = 0, all AC = 0)
    reg signed [15:0] cb_ref [0:63];
    integer ci;
    initial begin
        for (ci = 0; ci < 64; ci = ci + 1)
            cb_ref[ci] = 0;
    end

    // Cr reference (checkerboard 200/50)
    reg signed [15:0] cr_ref [0:63];
    initial begin
        cr_ref[ 0] = -26; cr_ref[ 1] =  -2; cr_ref[ 2] =   0; cr_ref[ 3] =  -2;
        cr_ref[ 4] =   0; cr_ref[ 5] =  -2; cr_ref[ 6] =   0; cr_ref[ 7] =  -2;
        cr_ref[ 8] =   0; cr_ref[ 9] =  19; cr_ref[10] =   0; cr_ref[11] =  23;
        cr_ref[12] =   0; cr_ref[13] =  34; cr_ref[14] =   0; cr_ref[15] =  97;
        cr_ref[16] =   0; cr_ref[17] =   0; cr_ref[18] =   0; cr_ref[19] =   0;
        cr_ref[20] =   0; cr_ref[21] =   0; cr_ref[22] =   0; cr_ref[23] =   0;
        cr_ref[24] =   0; cr_ref[25] =  23; cr_ref[26] =   0; cr_ref[27] =  27;
        cr_ref[28] =   0; cr_ref[29] =  40; cr_ref[30] =   0; cr_ref[31] = 115;
        cr_ref[32] =   0; cr_ref[33] =   0; cr_ref[34] =   0; cr_ref[35] =   0;
        cr_ref[36] =   0; cr_ref[37] =   0; cr_ref[38] =   0; cr_ref[39] =   0;
        cr_ref[40] =   0; cr_ref[41] =  34; cr_ref[42] =   0; cr_ref[43] =  40;
        cr_ref[44] =   0; cr_ref[45] =  60; cr_ref[46] =   0; cr_ref[47] = 172;
        cr_ref[48] =   0; cr_ref[49] =   0; cr_ref[50] =   0; cr_ref[51] =   0;
        cr_ref[52] =   0; cr_ref[53] =   0; cr_ref[54] =   0; cr_ref[55] =   0;
        cr_ref[56] =   0; cr_ref[57] =  98; cr_ref[58] =   0; cr_ref[59] = 116;
        cr_ref[60] =   0; cr_ref[61] = 172; cr_ref[62] =   0; cr_ref[63] = 493;
    end

    // ---------------------------------------------------------------
    // Test
    // ---------------------------------------------------------------
    integer errors = 0;
    integer i, out_idx;

    initial begin
        $dumpfile("dct_2d_tb.vcd");
        $dumpvars(0, dct_2d_tb);

        #20;
        rst_n = 1;
        #20;

        $display("DCT 2D (3-channel) Test");
        $display("=======================");

        // Load 64 pixels — Y=gradient, Cb=flat 128, Cr=checkerboard
        for (i = 0; i < 64; i = i + 1) begin
            @(posedge clk); #1;
            in_valid = 1;
            in_y  = (i / 8) * 32 + (i % 8) * 4;       // gradient
            in_cb = 128;                                 // flat
            in_cr = ((i / 8 + i % 8) % 2 == 0) ? 200 : 50;  // checkerboard
            while (!in_ready) begin @(posedge clk); #1; end
        end
        @(posedge clk); #1;
        in_valid = 0;

        // Verify output
        out_idx = 0;
        while (out_idx < 64) begin
            @(posedge clk); #1;
            if (out_valid && out_ready) begin
                if (out_y !== y_ref[out_idx]) begin
                    $display("  FAIL Y[%0d]: got %0d, expected %0d",
                             out_idx, out_y, y_ref[out_idx]);
                    errors = errors + 1;
                end
                if (out_cb !== cb_ref[out_idx]) begin
                    $display("  FAIL Cb[%0d]: got %0d, expected %0d",
                             out_idx, out_cb, cb_ref[out_idx]);
                    errors = errors + 1;
                end
                if (out_cr !== cr_ref[out_idx]) begin
                    $display("  FAIL Cr[%0d]: got %0d, expected %0d",
                             out_idx, out_cr, cr_ref[out_idx]);
                    errors = errors + 1;
                end
                out_idx = out_idx + 1;
            end
        end

        $display("=======================");
        if (errors == 0)
            $display("ALL TESTS PASSED (3 channels, 64 coefficients each)");
        else
            $display("FAILED: %0d errors", errors);

        $finish;
    end

    initial begin
        #500000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
