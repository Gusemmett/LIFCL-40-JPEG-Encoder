`timescale 1ns / 1ps

module color_convert_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg       in_valid = 0;
    reg [7:0] in_r = 0, in_g = 0, in_b = 0;
    wire      in_ready;

    wire       out_valid;
    wire [7:0] out_y, out_cb, out_cr;
    reg        out_ready = 1;

    color_convert uut (
        .clk(clk),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_r(in_r), .in_g(in_g), .in_b(in_b),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_y(out_y), .out_cb(out_cb), .out_cr(out_cr)
    );

    // Reference: compute expected values in Python-style integer math
    // Y  = ( 77*R + 150*G +  29*B + 128) >> 8
    // Cb = (-43*R -  85*G + 128*B + 32896) >> 8  (32896 = 128*256 + 128)
    // Cr = (128*R - 107*G -  21*B + 32896) >> 8

    task test_pixel(
        input [7:0] r, g, b,
        input [7:0] exp_y, exp_cb, exp_cr,
        input [79:0] name  // 10-char label
    );
        begin
            @(posedge clk); #1;
            in_valid = 1;
            in_r = r; in_g = g; in_b = b;
            @(posedge clk); #1;
            in_valid = 0;

            // Wait for output
            while (!out_valid) begin @(posedge clk); #1; end

            if (out_y == exp_y && out_cb == exp_cb && out_cr == exp_cr)
                $display("  PASS %0s: Y=%0d Cb=%0d Cr=%0d", name, out_y, out_cb, out_cr);
            else
                $display("  FAIL %0s: Y=%0d(exp %0d) Cb=%0d(exp %0d) Cr=%0d(exp %0d)",
                    name, out_y, exp_y, out_cb, exp_cb, out_cr, exp_cr);

            @(posedge clk); #1;
        end
    endtask

    initial begin
        $dumpfile("color_convert_tb.vcd");
        $dumpvars(0, color_convert_tb);

        #50;
        $display("Color Convert Test");
        $display("==================");

        // Reference: (coeff*val + ... + 128) >> 8
        test_pixel(255, 0, 0,     77, 85, 255,    "Red       ");
        test_pixel(0, 255, 0,     149, 43, 21,    "Green     ");
        test_pixel(0, 0, 255,     29, 255, 107,   "Blue      ");
        test_pixel(255, 255, 255, 255, 128, 128,  "White     ");
        test_pixel(0, 0, 0,       0, 128, 128,    "Black     ");
        test_pixel(128, 128, 128, 128, 128, 128,  "Gray      ");
        test_pixel(255, 255, 0,   226, 1, 149,    "Yellow    ");
        test_pixel(0, 255, 255,   178, 171, 1,    "Cyan      ");

        $display("==================");
        $display("Done.");
        $finish;
    end

endmodule
