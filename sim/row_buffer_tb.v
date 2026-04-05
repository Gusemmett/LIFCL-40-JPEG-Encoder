`timescale 1ns / 1ps

module row_buffer_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg       rst = 1;
    reg       in_valid = 0;
    reg [7:0] in_byte = 0;
    wire      in_ready;

    wire      out_valid;
    wire [7:0] out_r, out_g, out_b;
    reg       out_ready = 1;

    row_buffer #(
        .IMG_WIDTH(16),
        .NUM_ROWS(8)
    ) uut (
        .clk(clk),
        .rst(rst),
        .in_valid(in_valid),
        .in_byte(in_byte),
        .in_ready(in_ready),
        .out_valid(out_valid),
        .out_r(out_r),
        .out_g(out_g),
        .out_b(out_b),
        .out_ready(out_ready)
    );

    integer row, col;
    integer block, br, bc;
    integer expected_r, expected_g, expected_b;
    integer errors;
    integer pixel_count;

    // Task: send one byte and wait for it to be accepted
    task send_byte(input [7:0] data);
        begin
            in_valid = 1;
            in_byte = data;
            @(posedge clk);
            #1;  // settle after clock edge
        end
    endtask

    initial begin
        $dumpfile("row_buffer_tb.vcd");
        $dumpvars(0, row_buffer_tb);

        @(posedge clk); #1;
        rst = 0;
        @(posedge clk); #1;

        // --- Phase 1: Fill 8 rows of 16 pixels ---
        $display("Filling buffer with 16x8 image...");
        for (row = 0; row < 8; row = row + 1) begin
            for (col = 0; col < 16; col = col + 1) begin
                send_byte(row * 16 + col);          // R
                send_byte(row * 16 + col + 100);    // G
                send_byte((row * 16 + col + 200) & 8'hFF);  // B
            end
        end
        in_valid = 0;
        out_ready = 0;  // don't consume while waiting
        @(posedge clk); #1;
        $display("Buffer filled. State=%0d", uut.state);

        // Wait for read state to produce first pixel
        while (!out_valid) begin
            @(posedge clk); #1;
        end
        out_ready = 1;

        // --- Phase 2: Read blocks and verify ---
        errors = 0;
        pixel_count = 0;

        for (block = 0; block < 2; block = block + 1) begin
            $display("Block %0d:", block);
            for (br = 0; br < 8; br = br + 1) begin
                for (bc = 0; bc < 8; bc = bc + 1) begin
                    // Wait for out_valid
                    while (!out_valid) begin
                        @(posedge clk); #1;
                    end

                    expected_r = (br * 16 + block * 8 + bc) & 8'hFF;
                    expected_g = (br * 16 + block * 8 + bc + 100) & 8'hFF;
                    expected_b = (br * 16 + block * 8 + bc + 200) & 8'hFF;

                    if (out_r !== expected_r[7:0] ||
                        out_g !== expected_g[7:0] ||
                        out_b !== expected_b[7:0]) begin
                        $display("  FAIL pixel(%0d,%0d): R=%0d(exp %0d) G=%0d(exp %0d) B=%0d(exp %0d)",
                            block*8+bc, br,
                            out_r, expected_r[7:0],
                            out_g, expected_g[7:0],
                            out_b, expected_b[7:0]);
                        errors = errors + 1;
                    end

                    pixel_count = pixel_count + 1;
                    @(posedge clk); #1;
                end
            end
        end

        $display("Read %0d pixels, %0d errors", pixel_count, errors);
        if (errors == 0)
            $display("PASS");
        else
            $display("FAIL");

        #100;
        $finish;
    end

endmodule
