`timescale 1ns / 1ps

module dc_delta_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg        rst_n = 0;
    reg        in_valid = 0;
    reg  signed [11:0] in_y = 0, in_cb = 0, in_cr = 0;
    wire       in_ready;

    wire        out_valid;
    wire signed [11:0] out_y, out_cb, out_cr;
    reg         out_ready = 1;

    dc_delta uut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_y(in_y), .in_cb(in_cb), .in_cr(in_cr),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_y(out_y), .out_cb(out_cb), .out_cr(out_cr)
    );

    // ---------------------------------------------------------------
    // Test data: 3 blocks
    //
    // Block 0: DC = (-52, 10, -1),   AC = {1,2,3,...,63} for Y
    // Block 1: DC = (-50, 8, -3),    AC = same
    // Block 2: DC = (-30, 8, 5),     AC = same
    //
    // Expected DC output:
    //   Block 0: (-52-0, 10-0, -1-0)   = (-52, 10, -1)   [first, prev=0]
    //   Block 1: (-50-(-52), 8-10, -3-(-1)) = (2, -2, -2)
    //   Block 2: (-30-(-50), 8-8, 5-(-3))   = (20, 0, 8)
    //
    // AC values should pass through unchanged.
    // ---------------------------------------------------------------

    reg signed [11:0] dc_y  [0:2];
    reg signed [11:0] dc_cb [0:2];
    reg signed [11:0] dc_cr [0:2];

    reg signed [11:0] exp_dc_y  [0:2];
    reg signed [11:0] exp_dc_cb [0:2];
    reg signed [11:0] exp_dc_cr [0:2];

    initial begin
        dc_y[0] = -52; dc_y[1] = -50; dc_y[2] = -30;
        dc_cb[0] = 10; dc_cb[1] = 8;  dc_cb[2] = 8;
        dc_cr[0] = -1; dc_cr[1] = -3; dc_cr[2] = 5;

        exp_dc_y[0] = -52; exp_dc_y[1] = 2;   exp_dc_y[2] = 20;
        exp_dc_cb[0] = 10; exp_dc_cb[1] = -2;  exp_dc_cb[2] = 0;
        exp_dc_cr[0] = -1; exp_dc_cr[1] = -2;  exp_dc_cr[2] = 8;
    end

    integer errors = 0;
    integer blk, i;
    integer out_idx = 0;
    integer cur_blk;

    initial begin
        $dumpfile("dc_delta_tb.vcd");
        $dumpvars(0, dc_delta_tb);

        #20;
        rst_n = 1;
        #20;

        $display("DC Delta Encoder Unit Test");
        $display("==========================");

        // Feed 3 blocks of 64 coefficients each
        for (blk = 0; blk < 3; blk = blk + 1) begin
            for (i = 0; i < 64; i = i + 1) begin
                @(posedge clk); #1;
                in_valid = 1;
                if (i == 0) begin
                    // DC
                    in_y  = dc_y[blk];
                    in_cb = dc_cb[blk];
                    in_cr = dc_cr[blk];
                end else begin
                    // AC: use index as value for easy verification
                    in_y  = i;
                    in_cb = -i;
                    in_cr = i * 2;
                end
            end
        end
        @(posedge clk); #1;
        in_valid = 0;

        wait (out_idx == 192);
        #20;

        $display("==========================");
        if (errors == 0)
            $display("ALL TESTS PASSED (3 blocks, DC deltas + AC passthrough)");
        else
            $display("FAILED: %0d errors", errors);

        $finish;
    end

    // Concurrent output monitor
    always @(posedge clk) begin
        if (out_valid && out_ready && rst_n) begin
            cur_blk = out_idx / 64;

            if (out_idx % 64 == 0) begin
                // DC — verify delta
                if (out_y !== exp_dc_y[cur_blk]) begin
                    $display("  FAIL Block %0d DC Y: got %0d, expected %0d",
                             cur_blk, out_y, exp_dc_y[cur_blk]);
                    errors = errors + 1;
                end
                if (out_cb !== exp_dc_cb[cur_blk]) begin
                    $display("  FAIL Block %0d DC Cb: got %0d, expected %0d",
                             cur_blk, out_cb, exp_dc_cb[cur_blk]);
                    errors = errors + 1;
                end
                if (out_cr !== exp_dc_cr[cur_blk]) begin
                    $display("  FAIL Block %0d DC Cr: got %0d, expected %0d",
                             cur_blk, out_cr, exp_dc_cr[cur_blk]);
                    errors = errors + 1;
                end
            end else begin
                // AC — verify passthrough (value = position within block)
                if (out_y !== (out_idx % 64)) begin
                    $display("  FAIL AC Y[%0d]: got %0d, expected %0d",
                             out_idx, out_y, out_idx % 64);
                    errors = errors + 1;
                end
                if (out_cb !== -(out_idx % 64)) begin
                    $display("  FAIL AC Cb[%0d]: got %0d, expected %0d",
                             out_idx, out_cb, -(out_idx % 64));
                    errors = errors + 1;
                end
                if (out_cr !== (out_idx % 64) * 2) begin
                    $display("  FAIL AC Cr[%0d]: got %0d, expected %0d",
                             out_idx, out_cr, (out_idx % 64) * 2);
                    errors = errors + 1;
                end
            end

            out_idx = out_idx + 1;
        end
    end

    initial begin
        #500000;
        $display("TIMEOUT at idx %0d/192", out_idx);
        $finish;
    end

endmodule
