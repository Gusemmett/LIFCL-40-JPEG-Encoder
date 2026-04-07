`timescale 1ns / 1ps

module huffman_encoder_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg        rst_n = 0;
    reg        in_valid = 0;
    reg  signed [11:0] in_y = 0, in_cb = 0, in_cr = 0;
    wire       in_ready;

    wire       out_valid;
    wire [7:0] out_byte;
    reg        out_ready = 1;

    huffman_encoder uut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_y(in_y), .in_cb(in_cb), .in_cr(in_cr),
        .flush(1'b0),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_byte(out_byte)
    );

    // ---------------------------------------------------------------
    // Test infrastructure
    // ---------------------------------------------------------------
    integer errors = 0;
    integer byte_idx = 0;
    integer i;

    // Collected output bytes
    reg [7:0] got_bytes [0:255];
    integer got_count = 0;

    // Concurrent byte collector
    always @(posedge clk) begin
        if (out_valid && out_ready && rst_n) begin
            got_bytes[got_count] = out_byte;
            got_count = got_count + 1;
        end
    end

    // ---------------------------------------------------------------
    // Test data
    // ---------------------------------------------------------------

    // Test 1: Y=mixed ACs, Cb=all zero, Cr=all zero
    // Y DC delta=2, ACs: -1,1,0,0,0,-1,0,-1,0,0,0,-1, rest zero
    reg signed [11:0] t1_y [0:63];
    reg signed [11:0] t1_cb [0:63];
    reg signed [11:0] t1_cr [0:63];

    // Reference bytes (from Python): 70 3d 31 d2 80 3f
    // (last byte includes 1-bit padding from flush — but our module doesn't
    //  flush, so we get 5 full bytes and remaining bits stay in buffer)
    // Let me recalculate: total bits for this block =
    // Y: (3+2)+(2+1)+(2+1)+(6+1)+(4+1)+(6+1)+4 = 34 bits
    // Cb: DC cat0 = 2 bits, EOB = 2 bits = 4 bits
    // Cr: DC cat0 = 2 bits, EOB = 2 bits = 4 bits
    // Total = 34 + 4 + 4 = 42 bits = 5 bytes + 2 bits remaining
    reg [7:0] t1_ref [0:4];
    initial begin
        t1_ref[0] = 8'h70;
        t1_ref[1] = 8'h3d;
        t1_ref[2] = 8'h31;
        t1_ref[3] = 8'hd2;
        t1_ref[4] = 8'h80;
    end

    // Test 2: All zeros for all channels
    // Y: DC cat0(2b) + EOB(4b) = 6 bits
    // Cb: DC cat0(2b) + EOB(2b) = 4 bits
    // Cr: DC cat0(2b) + EOB(2b) = 4 bits
    // Plus 2 remaining bits from test 1 = 16 bits = 2 bytes
    reg [7:0] t2_ref [0:1];
    initial begin
        t2_ref[0] = 8'h0a;
        t2_ref[1] = 8'h00;
    end

    integer ti;
    initial begin
        for (ti = 0; ti < 64; ti = ti + 1) begin
            t1_y[ti]  = 0;
            t1_cb[ti] = 0;
            t1_cr[ti] = 0;
        end
        t1_y[0]  = 2;    // DC delta
        t1_y[1]  = -1;
        t1_y[2]  = 1;
        t1_y[6]  = -1;
        t1_y[8]  = -1;
        t1_y[12] = -1;
    end

    // ---------------------------------------------------------------
    // Test sequence
    // ---------------------------------------------------------------
    initial begin
        $dumpfile("huffman_encoder_tb.vcd");
        $dumpvars(0, huffman_encoder_tb);

        #20;
        rst_n = 1;
        #20;

        $display("Huffman Encoder Unit Test");
        $display("========================");

        // ----- Test 1: Mixed Y, zero Cb/Cr -----
        $display("Test 1: Y=mixed ACs, Cb=zero, Cr=zero");
        got_count = 0;
        for (i = 0; i < 64; i = i + 1) begin
            @(posedge clk); #1;
            in_valid = 1;
            in_y  = t1_y[i];
            in_cb = t1_cb[i];
            in_cr = t1_cr[i];
            while (!in_ready) begin @(posedge clk); #1; end
        end
        @(posedge clk); #1;
        in_valid = 0;

        // Wait for encoding to complete (back to S_LOAD)
        wait (in_ready);
        // Give a few more cycles for last bytes to emit
        repeat(20) @(posedge clk);

        $display("  Got %0d bytes:", got_count);
        for (i = 0; i < got_count && i < 20; i = i + 1)
            $display("    byte[%0d] = 0x%02x", i, got_bytes[i]);

        // Verify first 5 bytes
        for (i = 0; i < 5; i = i + 1) begin
            if (got_bytes[i] !== t1_ref[i]) begin
                $display("  FAIL byte[%0d]: got 0x%02x, expected 0x%02x",
                         i, got_bytes[i], t1_ref[i]);
                errors = errors + 1;
            end
        end

        // ----- Test 2: All zeros (with bit buffer carry from test 1) -----
        $display("Test 2: All zeros (bit buffer carries from test 1)");
        // Record current byte count
        byte_idx = got_count;
        for (i = 0; i < 64; i = i + 1) begin
            @(posedge clk); #1;
            in_valid = 1;
            in_y  = 0;
            in_cb = 0;
            in_cr = 0;
            while (!in_ready) begin @(posedge clk); #1; end
        end
        @(posedge clk); #1;
        in_valid = 0;

        wait (in_ready);
        repeat(20) @(posedge clk);

        $display("  Got %0d new bytes (total %0d):", got_count - byte_idx, got_count);
        for (i = byte_idx; i < got_count && i < byte_idx + 20; i = i + 1)
            $display("    byte[%0d] = 0x%02x", i - byte_idx, got_bytes[i]);

        // Verify test 2 bytes
        for (i = 0; i < 2; i = i + 1) begin
            if (got_bytes[byte_idx + i] !== t2_ref[i]) begin
                $display("  FAIL byte[%0d]: got 0x%02x, expected 0x%02x",
                         i, got_bytes[byte_idx + i], t2_ref[i]);
                errors = errors + 1;
            end
        end

        // ----- Summary -----
        $display("========================");
        if (errors == 0)
            $display("ALL TESTS PASSED");
        else
            $display("FAILED: %0d errors", errors);

        $finish;
    end

    initial begin
        #2000000;
        $display("TIMEOUT at byte %0d", got_count);
        $finish;
    end

endmodule
