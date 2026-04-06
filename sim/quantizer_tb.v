`timescale 1ns / 1ps

module quantizer_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg        rst_n = 0;
    reg        in_valid = 0;
    reg  signed [15:0] in_y = 0, in_cb = 0, in_cr = 0;
    wire       in_ready;

    wire        out_valid;
    wire signed [11:0] out_y, out_cb, out_cr;
    reg         out_ready = 1;

    quantizer uut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_y(in_y), .in_cb(in_cb), .in_cr(in_cr),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_y(out_y), .out_cb(out_cb), .out_cr(out_cr)
    );

    // ---------------------------------------------------------------
    // DCT input blocks (from dct_channel_tb — known correct values)
    // ---------------------------------------------------------------

    // Y channel: gradient DCT
    reg signed [15:0] y_dct [0:63];
    initial begin
        y_dct[ 0] = -17;  y_dct[ 1] = -74;  y_dct[ 2] =   0;  y_dct[ 3] =  -9;
        y_dct[ 4] =   0;  y_dct[ 5] =  -3;  y_dct[ 6] =   0;  y_dct[ 7] =  -3;
        y_dct[ 8] = -584; y_dct[ 9] =   0;  y_dct[10] =   0;  y_dct[11] =   0;
        y_dct[12] =   0;  y_dct[13] =   0;  y_dct[14] =   0;  y_dct[15] =   0;
        y_dct[16] =   0;  y_dct[17] =   0;  y_dct[18] =   0;  y_dct[19] =   0;
        y_dct[20] =   0;  y_dct[21] =   0;  y_dct[22] =   0;  y_dct[23] =   0;
        y_dct[24] = -62;  y_dct[25] =   0;  y_dct[26] =   0;  y_dct[27] =   0;
        y_dct[28] =   0;  y_dct[29] =   0;  y_dct[30] =   0;  y_dct[31] =   0;
        y_dct[32] =   0;  y_dct[33] =   0;  y_dct[34] =   0;  y_dct[35] =   0;
        y_dct[36] =   0;  y_dct[37] =   0;  y_dct[38] =   0;  y_dct[39] =   0;
        y_dct[40] = -19;  y_dct[41] =   0;  y_dct[42] =   0;  y_dct[43] =   0;
        y_dct[44] =   0;  y_dct[45] =   0;  y_dct[46] =   0;  y_dct[47] =   0;
        y_dct[48] =   0;  y_dct[49] =   0;  y_dct[50] =   0;  y_dct[51] =   0;
        y_dct[52] =   0;  y_dct[53] =   0;  y_dct[54] =   0;  y_dct[55] =   0;
        y_dct[56] =  -6;  y_dct[57] =   0;  y_dct[58] =   0;  y_dct[59] =   0;
        y_dct[60] =   0;  y_dct[61] =   0;  y_dct[62] =   0;  y_dct[63] =   0;
    end

    // Cb channel: flat 180 DCT
    reg signed [15:0] cb_dct [0:63];
    integer ci;
    initial begin
        cb_dct[0] = 415;
        for (ci = 1; ci < 64; ci = ci + 1)
            cb_dct[ci] = 0;
    end

    // Cr channel: checkerboard DCT
    reg signed [15:0] cr_dct [0:63];
    initial begin
        cr_dct[ 0] = -26; cr_dct[ 1] =  -2; cr_dct[ 2] =   0; cr_dct[ 3] =  -2;
        cr_dct[ 4] =   0; cr_dct[ 5] =  -2; cr_dct[ 6] =   0; cr_dct[ 7] =  -2;
        cr_dct[ 8] =   0; cr_dct[ 9] =  19; cr_dct[10] =   0; cr_dct[11] =  23;
        cr_dct[12] =   0; cr_dct[13] =  34; cr_dct[14] =   0; cr_dct[15] =  97;
        cr_dct[16] =   0; cr_dct[17] =   0; cr_dct[18] =   0; cr_dct[19] =   0;
        cr_dct[20] =   0; cr_dct[21] =   0; cr_dct[22] =   0; cr_dct[23] =   0;
        cr_dct[24] =   0; cr_dct[25] =  23; cr_dct[26] =   0; cr_dct[27] =  27;
        cr_dct[28] =   0; cr_dct[29] =  40; cr_dct[30] =   0; cr_dct[31] = 115;
        cr_dct[32] =   0; cr_dct[33] =   0; cr_dct[34] =   0; cr_dct[35] =   0;
        cr_dct[36] =   0; cr_dct[37] =   0; cr_dct[38] =   0; cr_dct[39] =   0;
        cr_dct[40] =   0; cr_dct[41] =  34; cr_dct[42] =   0; cr_dct[43] =  40;
        cr_dct[44] =   0; cr_dct[45] =  60; cr_dct[46] =   0; cr_dct[47] = 172;
        cr_dct[48] =   0; cr_dct[49] =   0; cr_dct[50] =   0; cr_dct[51] =   0;
        cr_dct[52] =   0; cr_dct[53] =   0; cr_dct[54] =   0; cr_dct[55] =   0;
        cr_dct[56] =   0; cr_dct[57] =  98; cr_dct[58] =   0; cr_dct[59] = 116;
        cr_dct[60] =   0; cr_dct[61] = 172; cr_dct[62] =   0; cr_dct[63] = 493;
    end

    // ---------------------------------------------------------------
    // Expected quantized output (hardware-accurate Python reference)
    // Y uses luma table, Cb/Cr use chroma table
    // ---------------------------------------------------------------

    // Y: gradient quantized with luma
    reg signed [11:0] y_ref [0:63];
    integer yi;
    initial begin
        y_ref[ 0] =  -1; y_ref[ 1] =  -7; y_ref[ 2] =   0; y_ref[ 3] =  -1;
        y_ref[ 4] =   0; y_ref[ 5] =   0; y_ref[ 6] =   0; y_ref[ 7] =   0;
        y_ref[ 8] = -49; y_ref[ 9] =   0; y_ref[10] =   0; y_ref[11] =   0;
        y_ref[12] =   0; y_ref[13] =   0; y_ref[14] =   0; y_ref[15] =   0;
        for (yi = 16; yi < 24; yi = yi + 1) y_ref[yi] = 0;
        y_ref[24] =  -4;
        for (yi = 25; yi < 40; yi = yi + 1) y_ref[yi] = 0;
        y_ref[40] =  -1;
        for (yi = 41; yi < 64; yi = yi + 1) y_ref[yi] = 0;
    end

    // Cb: flat 180 quantized with chroma (DC=24, rest 0)
    reg signed [11:0] cb_ref [0:63];
    integer cbi;
    initial begin
        cb_ref[0] = 24;
        for (cbi = 1; cbi < 64; cbi = cbi + 1)
            cb_ref[cbi] = 0;
    end

    // Cr: checkerboard quantized with chroma
    reg signed [11:0] cr_ref [0:63];
    integer cri;
    initial begin
        cr_ref[ 0] =  -2;
        for (cri = 1; cri < 8; cri = cri + 1) cr_ref[cri] = 0;
        cr_ref[ 8] =   0; cr_ref[ 9] =   1;
        for (cri = 10; cri < 15; cri = cri + 1) cr_ref[cri] = 0;
        cr_ref[15] =   1;
        for (cri = 16; cri < 24; cri = cri + 1) cr_ref[cri] = 0;
        for (cri = 24; cri < 31; cri = cri + 1) cr_ref[cri] = 0;
        cr_ref[31] =   1;
        for (cri = 32; cri < 45; cri = cri + 1) cr_ref[cri] = 0;
        cr_ref[45] =   1; cr_ref[46] =   0; cr_ref[47] =   2;
        for (cri = 48; cri < 57; cri = cri + 1) cr_ref[cri] = 0;
        cr_ref[57] =   1; cr_ref[58] =   0; cr_ref[59] =   1;
        cr_ref[60] =   0; cr_ref[61] =   2; cr_ref[62] =   0; cr_ref[63] =   5;
    end

    // ---------------------------------------------------------------
    // Test
    // ---------------------------------------------------------------
    integer errors = 0;
    integer i;
    integer out_idx = 0;

    initial begin
        $dumpfile("quantizer_tb.vcd");
        $dumpvars(0, quantizer_tb);

        #20;
        rst_n = 1;
        #20;

        $display("Quantizer Unit Test");
        $display("===================");
        $display("  Y=gradient(luma), Cb=flat180(chroma), Cr=checker(chroma)");

        // Feed 64 coefficient triplets
        for (i = 0; i < 64; i = i + 1) begin
            @(posedge clk); #1;
            in_valid = 1;
            in_y  = y_dct[i];
            in_cb = cb_dct[i];
            in_cr = cr_dct[i];
            while (!in_ready) begin @(posedge clk); #1; end
        end
        @(posedge clk); #1;
        in_valid = 0;

        // Wait for all outputs to be collected by the concurrent monitor
        wait (out_idx == 64);
        #20;

        $display("===================");
        if (errors == 0)
            $display("ALL TESTS PASSED (64 triplets, 3 channels)");
        else
            $display("FAILED: %0d errors", errors);

        $finish;
    end

    // Concurrent output monitor — quantizer has 1-cycle latency,
    // output appears while we're still feeding input
    always @(posedge clk) begin
        if (out_valid && out_ready && rst_n) begin
            if (out_idx < 64) begin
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
    end

    initial begin
        #100000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
