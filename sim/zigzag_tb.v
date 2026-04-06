`timescale 1ns / 1ps

module zigzag_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg        rst_n = 0;
    reg        in_valid = 0;
    reg  signed [11:0] in_y = 0, in_cb = 0, in_cr = 0;
    wire       in_ready;

    wire        out_valid;
    wire signed [11:0] out_y, out_cb, out_cr;
    reg         out_ready = 1;

    zigzag uut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_y(in_y), .in_cb(in_cb), .in_cr(in_cr),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_y(out_y), .out_cb(out_cb), .out_cr(out_cr)
    );

    // ---------------------------------------------------------------
    // Zigzag order table — same as in the module
    // zigzag_map[output_pos] = row_major_pos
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
    // Test: feed row-major index as value, verify zigzag reorder
    // Y = row-major index (0-63)
    // Cb = -(index) (test negative values)
    // Cr = index * 3 (test scaling)
    // ---------------------------------------------------------------
    integer errors = 0;
    integer i;
    integer out_idx = 0;
    reg signed [11:0] expected_y, expected_cb, expected_cr;

    initial begin
        $dumpfile("zigzag_tb.vcd");
        $dumpvars(0, zigzag_tb);

        #20;
        rst_n = 1;
        #20;

        $display("Zigzag Reorder Unit Test");
        $display("========================");

        // Load 64 coefficients — use index as value for easy verification
        for (i = 0; i < 64; i = i + 1) begin
            @(posedge clk); #1;
            in_valid = 1;
            in_y  = i;
            in_cb = -i;
            in_cr = i * 3;
        end
        @(posedge clk); #1;
        in_valid = 0;

        // Wait for output to complete
        wait (out_idx == 64);
        #20;

        $display("========================");
        if (errors == 0)
            $display("ALL TESTS PASSED (64 triplets in zigzag order)");
        else
            $display("FAILED: %0d errors", errors);

        $finish;
    end

    // Concurrent output monitor
    always @(posedge clk) begin
        if (out_valid && out_ready && rst_n) begin
            if (out_idx < 64) begin
                // Output position out_idx should contain the value
                // that was at row-major position zz_map[out_idx]
                expected_y  = zz_map[out_idx];
                expected_cb = -zz_map[out_idx];
                expected_cr = zz_map[out_idx] * 3;

                if (out_y !== expected_y) begin
                    $display("  FAIL Y[%0d]: got %0d, expected %0d (row-major %0d)",
                             out_idx, out_y, expected_y, zz_map[out_idx]);
                    errors = errors + 1;
                end
                if (out_cb !== expected_cb) begin
                    $display("  FAIL Cb[%0d]: got %0d, expected %0d",
                             out_idx, out_cb, expected_cb);
                    errors = errors + 1;
                end
                if (out_cr !== expected_cr) begin
                    $display("  FAIL Cr[%0d]: got %0d, expected %0d",
                             out_idx, out_cr, expected_cr);
                    errors = errors + 1;
                end

                out_idx = out_idx + 1;
            end
        end
    end

    // Also test a second block to verify the module cycles back to S_LOAD
    reg second_block_done = 0;
    integer out_idx2 = 0;
    integer errors2 = 0;

    initial begin
        // Wait for first block to finish
        wait (out_idx == 64);
        #10;

        $display("  Block 1 done, testing block 2 (all-100s)...");

        // Feed a second block: all values = 100
        for (i = 0; i < 64; i = i + 1) begin
            @(posedge clk); #1;
            in_valid = 1;
            in_y  = 100;
            in_cb = -50;
            in_cr = 25;
        end
        @(posedge clk); #1;
        in_valid = 0;

        wait (out_idx2 == 64);
        if (errors2 > 0)
            $display("  Block 2 FAILED: %0d errors", errors2);
    end

    always @(posedge clk) begin
        if (out_valid && out_ready && rst_n && out_idx == 64) begin
            if (out_idx2 < 64) begin
                if (out_y !== 12'sd100 || out_cb !== -12'sd50 || out_cr !== 12'sd25) begin
                    $display("  FAIL Block2[%0d]: Y=%0d Cb=%0d Cr=%0d",
                             out_idx2, out_y, out_cb, out_cr);
                    errors2 = errors2 + 1;
                end
                out_idx2 = out_idx2 + 1;
            end
        end
    end

    initial begin
        #200000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
