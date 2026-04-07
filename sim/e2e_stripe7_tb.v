`timescale 1ns / 1ps

module e2e_stripe7_tb;

    reg clk = 0;
    always #5 clk = ~clk;
    reg rst = 1;

    reg        rb_in_valid = 0;
    reg  [7:0] rb_in_byte = 0;
    wire       rb_in_ready;
    wire rb_out_valid, rb_out_ready;
    wire [7:0] rb_out_r, rb_out_g, rb_out_b;
    wire cc_out_valid, cc_out_ready;
    wire [7:0] cc_out_y, cc_out_cb, cc_out_cr;
    wire dct_out_valid, dct_out_ready;
    wire signed [15:0] dct_out_y, dct_out_cb, dct_out_cr;
    wire q_out_valid, q_out_ready;
    wire signed [11:0] q_out_y, q_out_cb, q_out_cr;
    wire zz_out_valid, zz_out_ready;
    wire signed [11:0] zz_out_y, zz_out_cb, zz_out_cr;
    wire dc_out_valid, dc_out_ready;
    wire signed [11:0] dc_out_y, dc_out_cb, dc_out_cr;
    wire huff_out_valid;
    reg  huff_out_ready = 1;
    wire [7:0] huff_out_byte;

    row_buffer #(.IMG_WIDTH(1920), .NUM_ROWS(8)) rowbuf_inst (
        .clk(clk), .rst(rst),
        .in_valid(rb_in_valid), .in_byte(rb_in_byte), .in_ready(rb_in_ready),
        .out_valid(rb_out_valid), .out_r(rb_out_r), .out_g(rb_out_g), .out_b(rb_out_b),
        .out_ready(rb_out_ready));
    color_convert cc_inst (.clk(clk),
        .in_valid(rb_out_valid), .in_ready(rb_out_ready),
        .in_r(rb_out_r), .in_g(rb_out_g), .in_b(rb_out_b),
        .out_valid(cc_out_valid), .out_ready(cc_out_ready),
        .out_y(cc_out_y), .out_cb(cc_out_cb), .out_cr(cc_out_cr));
    dct_2d dct_inst (.clk(clk), .rst_n(~rst),
        .in_valid(cc_out_valid), .in_ready(cc_out_ready),
        .in_y(cc_out_y), .in_cb(cc_out_cb), .in_cr(cc_out_cr),
        .out_valid(dct_out_valid), .out_ready(dct_out_ready),
        .out_y(dct_out_y), .out_cb(dct_out_cb), .out_cr(dct_out_cr));
    quantizer quant_inst (.clk(clk), .rst_n(~rst),
        .in_valid(dct_out_valid), .in_ready(dct_out_ready),
        .in_y(dct_out_y), .in_cb(dct_out_cb), .in_cr(dct_out_cr),
        .out_valid(q_out_valid), .out_ready(q_out_ready),
        .out_y(q_out_y), .out_cb(q_out_cb), .out_cr(q_out_cr));
    zigzag zigzag_inst (.clk(clk), .rst_n(~rst),
        .in_valid(q_out_valid), .in_ready(q_out_ready),
        .in_y(q_out_y), .in_cb(q_out_cb), .in_cr(q_out_cr),
        .out_valid(zz_out_valid), .out_ready(zz_out_ready),
        .out_y(zz_out_y), .out_cb(zz_out_cb), .out_cr(zz_out_cr));
    dc_delta dc_delta_inst (.clk(clk), .rst_n(~rst),
        .in_valid(zz_out_valid), .in_ready(zz_out_ready),
        .in_y(zz_out_y), .in_cb(zz_out_cb), .in_cr(zz_out_cr),
        .out_valid(dc_out_valid), .out_ready(dc_out_ready),
        .out_y(dc_out_y), .out_cb(dc_out_cb), .out_cr(dc_out_cr));
    huffman_encoder huff_inst (.clk(clk), .rst_n(~rst),
        .in_valid(dc_out_valid), .in_ready(dc_out_ready),
        .in_y(dc_out_y), .in_cb(dc_out_cb), .in_cr(dc_out_cr),
        .flush(1'b0),
        .out_valid(huff_out_valid), .out_ready(huff_out_ready),
        .out_byte(huff_out_byte));

    localparam NUM_BYTES = 46080;
    reg [7:0] rgb_data [0:NUM_BYTES-1];
    initial $readmemh("e2e_stripe7_input.hex", rgb_data);

    integer byte_idx;
    initial begin
        rst = 1; #40; rst = 0; #20;
        for (byte_idx = 0; byte_idx < NUM_BYTES; byte_idx = byte_idx + 1) begin
            @(posedge clk); #1;
            rb_in_valid = 1;
            rb_in_byte = rgb_data[byte_idx];
            while (!rb_in_ready) begin @(posedge clk); #1; end
        end
        @(posedge clk); #1;
        rb_in_valid = 0;
    end

    integer out_count = 0;
    integer block_count = 0;
    reg [2:0] prev_state = 0;
    reg tracing = 0;
    integer trace_lines = 0;

    always @(posedge clk) begin
        if (huff_out_valid && huff_out_ready && !rst)
            out_count = out_count + 1;

        // Count blocks (transitions to S_LOAD)
        if (prev_state != 3'd0 && huff_inst.state == 3'd0)
            block_count = block_count + 1;
        prev_state = huff_inst.state;

        // Start tracing when block 50 completes (block 51 starts)
        if (block_count == 50 && !tracing) begin
            tracing = 1;
            $display("=== Block 51 trace (last_nz_y=%0d) ===", huff_inst.last_nz_y);
        end

        // Trace positions 35-63 of block 51 Y channel (focus on the loop)
        if (tracing && huff_inst.state == 3'd2 && huff_inst.channel == 0 &&
            huff_inst.ac_pos >= 35 && trace_lines < 300) begin
            $display("  ac=%0d run=%0d sub=%0d coeff=%0d bcnt=%0d can=%b",
                     huff_inst.ac_pos, huff_inst.zero_run,
                     huff_inst.sub_state, $signed(huff_inst.cur_coeff),
                     huff_inst.bit_cnt, (huff_inst.bit_cnt < 8));
            trace_lines = trace_lines + 1;
        end

        if (out_count > 5000) begin
            $display("STOP: %0d bytes, %0d blocks", out_count, block_count);
            $finish;
        end
    end

    initial begin
        #50000000;
        $display("TIMEOUT: %0d bytes, %0d blocks", out_count, block_count);
        $finish;
    end

endmodule
