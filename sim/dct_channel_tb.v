`timescale 1ns / 1ps

module dct_channel_tb;

    reg clk = 0;
    always #5 clk = ~clk;  // 100 MHz (sim only)

    reg        rst_n = 0;
    reg        in_valid = 0;
    reg  [7:0] in_data = 0;
    wire       in_ready;

    wire        out_valid;
    wire signed [15:0] out_data;
    reg         out_ready = 1;

    dct_channel uut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_data(in_data),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_data(out_data)
    );

    // ---------------------------------------------------------------
    // Reference values — computed by Python with identical ROM + shift
    // ---------------------------------------------------------------

    // Test 1: Gradient block — pixel[r][c] = r*32 + c*4
    reg signed [15:0] gradient_ref [0:63];
    initial begin
        // Row 0
        gradient_ref[ 0] = -17;  gradient_ref[ 1] = -74;  gradient_ref[ 2] =   0;
        gradient_ref[ 3] =  -9;  gradient_ref[ 4] =   0;  gradient_ref[ 5] =  -3;
        gradient_ref[ 6] =   0;  gradient_ref[ 7] =  -3;
        // Row 1
        gradient_ref[ 8] = -584; gradient_ref[ 9] =   0;  gradient_ref[10] =   0;
        gradient_ref[11] =   0;  gradient_ref[12] =   0;  gradient_ref[13] =   0;
        gradient_ref[14] =   0;  gradient_ref[15] =   0;
        // Row 2
        gradient_ref[16] =   0;  gradient_ref[17] =   0;  gradient_ref[18] =   0;
        gradient_ref[19] =   0;  gradient_ref[20] =   0;  gradient_ref[21] =   0;
        gradient_ref[22] =   0;  gradient_ref[23] =   0;
        // Row 3
        gradient_ref[24] = -62;  gradient_ref[25] =   0;  gradient_ref[26] =   0;
        gradient_ref[27] =   0;  gradient_ref[28] =   0;  gradient_ref[29] =   0;
        gradient_ref[30] =   0;  gradient_ref[31] =   0;
        // Row 4
        gradient_ref[32] =   0;  gradient_ref[33] =   0;  gradient_ref[34] =   0;
        gradient_ref[35] =   0;  gradient_ref[36] =   0;  gradient_ref[37] =   0;
        gradient_ref[38] =   0;  gradient_ref[39] =   0;
        // Row 5
        gradient_ref[40] = -19;  gradient_ref[41] =   0;  gradient_ref[42] =   0;
        gradient_ref[43] =   0;  gradient_ref[44] =   0;  gradient_ref[45] =   0;
        gradient_ref[46] =   0;  gradient_ref[47] =   0;
        // Row 6
        gradient_ref[48] =   0;  gradient_ref[49] =   0;  gradient_ref[50] =   0;
        gradient_ref[51] =   0;  gradient_ref[52] =   0;  gradient_ref[53] =   0;
        gradient_ref[54] =   0;  gradient_ref[55] =   0;
        // Row 7
        gradient_ref[56] =  -6;  gradient_ref[57] =   0;  gradient_ref[58] =   0;
        gradient_ref[59] =   0;  gradient_ref[60] =   0;  gradient_ref[61] =   0;
        gradient_ref[62] =   0;  gradient_ref[63] =   0;
    end

    // Test 2: Flat block (all 180) — DC only
    reg signed [15:0] flat_ref [0:63];
    integer fi;
    initial begin
        flat_ref[0] = 415;
        for (fi = 1; fi < 64; fi = fi + 1)
            flat_ref[fi] = 0;
    end

    // Test 3: Checkerboard — 200/50 alternating
    reg signed [15:0] checker_ref [0:63];
    initial begin
        // Row 0
        checker_ref[ 0] = -26; checker_ref[ 1] =  -2; checker_ref[ 2] =   0;
        checker_ref[ 3] =  -2; checker_ref[ 4] =   0; checker_ref[ 5] =  -2;
        checker_ref[ 6] =   0; checker_ref[ 7] =  -2;
        // Row 1
        checker_ref[ 8] =   0; checker_ref[ 9] =  19; checker_ref[10] =   0;
        checker_ref[11] =  23; checker_ref[12] =   0; checker_ref[13] =  34;
        checker_ref[14] =   0; checker_ref[15] =  97;
        // Row 2
        checker_ref[16] =   0; checker_ref[17] =   0; checker_ref[18] =   0;
        checker_ref[19] =   0; checker_ref[20] =   0; checker_ref[21] =   0;
        checker_ref[22] =   0; checker_ref[23] =   0;
        // Row 3
        checker_ref[24] =   0; checker_ref[25] =  23; checker_ref[26] =   0;
        checker_ref[27] =  27; checker_ref[28] =   0; checker_ref[29] =  40;
        checker_ref[30] =   0; checker_ref[31] = 115;
        // Row 4
        checker_ref[32] =   0; checker_ref[33] =   0; checker_ref[34] =   0;
        checker_ref[35] =   0; checker_ref[36] =   0; checker_ref[37] =   0;
        checker_ref[38] =   0; checker_ref[39] =   0;
        // Row 5
        checker_ref[40] =   0; checker_ref[41] =  34; checker_ref[42] =   0;
        checker_ref[43] =  40; checker_ref[44] =   0; checker_ref[45] =  60;
        checker_ref[46] =   0; checker_ref[47] = 172;
        // Row 6
        checker_ref[48] =   0; checker_ref[49] =   0; checker_ref[50] =   0;
        checker_ref[51] =   0; checker_ref[52] =   0; checker_ref[53] =   0;
        checker_ref[54] =   0; checker_ref[55] =   0;
        // Row 7
        checker_ref[56] =   0; checker_ref[57] =  98; checker_ref[58] =   0;
        checker_ref[59] = 116; checker_ref[60] =   0; checker_ref[61] = 172;
        checker_ref[62] =   0; checker_ref[63] = 493;
    end

    // ---------------------------------------------------------------
    // Test infrastructure
    // ---------------------------------------------------------------
    integer errors;
    integer i;
    integer out_idx;
    reg [7:0] pixel_block [0:63];

    task load_block;
        begin
            for (i = 0; i < 64; i = i + 1) begin
                @(posedge clk); #1;
                in_valid = 1;
                in_data  = pixel_block[i];
                // Wait for ready (should always be ready in S_LOAD)
                while (!in_ready) begin @(posedge clk); #1; end
            end
            @(posedge clk); #1;
            in_valid = 0;
        end
    endtask

    task check_output(
        input [79:0] name  // 10-char label
    );
        reg signed [15:0] ref_val;
        begin
            out_idx = 0;
            while (out_idx < 64) begin
                @(posedge clk); #1;
                if (out_valid && out_ready) begin
                    // Select reference based on which test
                    case (name)
                        "Gradient  ": ref_val = gradient_ref[out_idx];
                        "Flat 180  ": ref_val = flat_ref[out_idx];
                        "Checker   ": ref_val = checker_ref[out_idx];
                        default:      ref_val = 0;
                    endcase

                    if (out_data !== ref_val) begin
                        $display("  FAIL %0s [%0d]: got %0d, expected %0d",
                                 name, out_idx, out_data, ref_val);
                        errors = errors + 1;
                    end
                    out_idx = out_idx + 1;
                end
            end
        end
    endtask

    // ---------------------------------------------------------------
    // Main test sequence
    // ---------------------------------------------------------------
    initial begin
        $dumpfile("dct_channel_tb.vcd");
        $dumpvars(0, dct_channel_tb);

        errors = 0;

        // Reset
        #20;
        rst_n = 1;
        #20;

        $display("DCT Channel Unit Test");
        $display("=====================");

        // ----- Test 1: Gradient block -----
        $display("Test 1: Gradient (pixel = row*32 + col*4)");
        for (i = 0; i < 64; i = i + 1)
            pixel_block[i] = (i / 8) * 32 + (i % 8) * 4;

        load_block;
        check_output("Gradient  ");

        // ----- Test 2: Flat block (all 180) -----
        $display("Test 2: Flat (all 180)");
        for (i = 0; i < 64; i = i + 1)
            pixel_block[i] = 180;

        load_block;
        check_output("Flat 180  ");

        // ----- Test 3: Checkerboard -----
        $display("Test 3: Checkerboard (200/50)");
        for (i = 0; i < 64; i = i + 1)
            pixel_block[i] = ((i / 8 + i % 8) % 2 == 0) ? 200 : 50;

        load_block;
        check_output("Checker   ");

        // ----- Summary -----
        $display("=====================");
        if (errors == 0)
            $display("ALL TESTS PASSED");
        else
            $display("FAILED: %0d errors", errors);

        $finish;
    end

    // Timeout watchdog
    initial begin
        #500000;
        $display("TIMEOUT — simulation stuck");
        $finish;
    end

endmodule
