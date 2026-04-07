`timescale 1ns / 1ps

// Test 7 consecutive stripes through the full pipeline (no SPI)
// Catches multi-stripe bugs like state carry-over or counter overflow

module e2e_7stripe_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg rst = 1;

    // Pipeline: row_buffer → color_convert → dct_2d → quantizer → zigzag → dc_delta → huffman
    reg        rb_in_valid = 0;
    reg  [7:0] rb_in_byte = 0;
    wire       rb_in_ready;

    wire       rb_out_valid, rb_out_ready;
    wire [7:0] rb_out_r, rb_out_g, rb_out_b;
    wire       cc_out_valid, cc_out_ready;
    wire [7:0] cc_out_y, cc_out_cb, cc_out_cr;
    wire        dct_out_valid, dct_out_ready;
    wire signed [15:0] dct_out_y, dct_out_cb, dct_out_cr;
    wire        q_out_valid, q_out_ready;
    wire signed [11:0] q_out_y, q_out_cb, q_out_cr;
    wire        zz_out_valid, zz_out_ready;
    wire signed [11:0] zz_out_y, zz_out_cb, zz_out_cr;
    wire        dc_out_valid, dc_out_ready;
    wire signed [11:0] dc_out_y, dc_out_cb, dc_out_cr;
    wire        huff_out_valid;
    reg         huff_out_ready = 1;
    wire [7:0]  huff_out_byte;

    row_buffer #(.IMG_WIDTH(16), .NUM_ROWS(8)) rowbuf_inst (
        .clk(clk), .rst(rst),
        .in_valid(rb_in_valid), .in_byte(rb_in_byte), .in_ready(rb_in_ready),
        .out_valid(rb_out_valid), .out_r(rb_out_r), .out_g(rb_out_g), .out_b(rb_out_b),
        .out_ready(rb_out_ready)
    );
    color_convert cc_inst (.clk(clk),
        .in_valid(rb_out_valid), .in_ready(rb_out_ready),
        .in_r(rb_out_r), .in_g(rb_out_g), .in_b(rb_out_b),
        .out_valid(cc_out_valid), .out_ready(cc_out_ready),
        .out_y(cc_out_y), .out_cb(cc_out_cb), .out_cr(cc_out_cr)
    );
    dct_2d dct_inst (.clk(clk), .rst_n(~rst),
        .in_valid(cc_out_valid), .in_ready(cc_out_ready),
        .in_y(cc_out_y), .in_cb(cc_out_cb), .in_cr(cc_out_cr),
        .out_valid(dct_out_valid), .out_ready(dct_out_ready),
        .out_y(dct_out_y), .out_cb(dct_out_cb), .out_cr(dct_out_cr)
    );
    quantizer quant_inst (.clk(clk), .rst_n(~rst),
        .in_valid(dct_out_valid), .in_ready(dct_out_ready),
        .in_y(dct_out_y), .in_cb(dct_out_cb), .in_cr(dct_out_cr),
        .out_valid(q_out_valid), .out_ready(q_out_ready),
        .out_y(q_out_y), .out_cb(q_out_cb), .out_cr(q_out_cr)
    );
    zigzag zigzag_inst (.clk(clk), .rst_n(~rst),
        .in_valid(q_out_valid), .in_ready(q_out_ready),
        .in_y(q_out_y), .in_cb(q_out_cb), .in_cr(q_out_cr),
        .out_valid(zz_out_valid), .out_ready(zz_out_ready),
        .out_y(zz_out_y), .out_cb(zz_out_cb), .out_cr(zz_out_cr)
    );
    dc_delta dc_delta_inst (.clk(clk), .rst_n(~rst),
        .in_valid(zz_out_valid), .in_ready(zz_out_ready),
        .in_y(zz_out_y), .in_cb(zz_out_cb), .in_cr(zz_out_cr),
        .out_valid(dc_out_valid), .out_ready(dc_out_ready),
        .out_y(dc_out_y), .out_cb(dc_out_cb), .out_cr(dc_out_cr)
    );
    huffman_encoder huff_inst (.clk(clk), .rst_n(~rst),
        .in_valid(dc_out_valid), .in_ready(dc_out_ready),
        .in_y(dc_out_y), .in_cb(dc_out_cb), .in_cr(dc_out_cr),
        .flush(1'b0),
        .out_valid(huff_out_valid), .out_ready(huff_out_ready),
        .out_byte(huff_out_byte)
    );

    // Test data
    localparam NUM_STRIPES = 7;
    localparam BYTES_PER_STRIPE = 16 * 8 * 3;  // 384
    localparam TOTAL_BYTES = NUM_STRIPES * BYTES_PER_STRIPE;  // 2688
    localparam NUM_REF_BYTES = 72;

    reg [7:0] rgb_data [0:TOTAL_BYTES-1];
    reg [7:0] huff_ref [0:NUM_REF_BYTES-1];

    initial begin
        $readmemh("e2e_7stripe_input.hex", rgb_data);
        $readmemh("e2e_7stripe_ref.hex", huff_ref);
    end

    // Feed all 7 stripes
    integer byte_idx;
    initial begin
        $dumpfile("e2e_7stripe_tb.vcd");
        $dumpvars(0, e2e_7stripe_tb);

        rst = 1; #40; rst = 0; #20;

        $display("7-Stripe E2E Test (16px wide, 7 stripes)");
        $display("=========================================");

        for (byte_idx = 0; byte_idx < TOTAL_BYTES; byte_idx = byte_idx + 1) begin
            @(posedge clk); #1;
            rb_in_valid = 1;
            rb_in_byte  = rgb_data[byte_idx];
            while (!rb_in_ready) begin @(posedge clk); #1; end
        end
        @(posedge clk); #1;
        rb_in_valid = 0;
        $display("  All %0d bytes loaded (%0d stripes)", TOTAL_BYTES, NUM_STRIPES);
    end

    // Collect and verify output
    integer out_idx = 0;
    integer errors = 0;

    always @(posedge clk) begin
        if (huff_out_valid && huff_out_ready && !rst) begin
            if (out_idx < NUM_REF_BYTES) begin
                if (huff_out_byte !== huff_ref[out_idx]) begin
                    $display("  FAIL byte[%0d]: got 0x%02x, expected 0x%02x",
                             out_idx, huff_out_byte, huff_ref[out_idx]);
                    errors = errors + 1;
                end
            end
            out_idx = out_idx + 1;

            if (out_idx == NUM_REF_BYTES) begin
                $display("=========================================");
                $display("  Verified %0d bytes across %0d stripes", NUM_REF_BYTES, NUM_STRIPES);
                if (errors == 0)
                    $display("  ALL TESTS PASSED");
                else
                    $display("  FAILED: %0d errors", errors);
                $finish;
            end
        end
    end

    initial begin
        #50000000;
        $display("TIMEOUT at byte %0d/%0d", out_idx, NUM_REF_BYTES);
        $finish;
    end

endmodule
