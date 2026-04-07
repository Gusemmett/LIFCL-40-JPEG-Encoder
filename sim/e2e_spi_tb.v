`timescale 1ns / 1ps

// End-to-end SPI test: bit-bang SPI → full JPEG pipeline → compressed bytes back over SPI
// Uses the same 16x8 image data as e2e_dct_tb, but exercises the real SPI slave,
// protocol handler, and output FIFO.
//
// Test flow:
//   1. STATUS command → expect 0x01 (ready)
//   2. WRITE command  → send 384 RGB bytes
//   3. Wait for pipeline to finish
//   4. READ command   → clock out compressed bytes, verify against reference

module e2e_spi_tb;

    // System clock ~19 MHz
    reg clk = 0;
    always #26 clk = ~clk;

    // SPI signals
    reg  spi_sclk = 0;
    reg  spi_cs_n = 1;
    reg  spi_mosi = 0;
    wire spi_miso;

    // LED outputs (active low, directly from top)
    wire led0, led1, led2, led3, led4, led5, led6, led7;

    // Instantiate full top module with 16-pixel width for test
    top #(.IMG_WIDTH(16)) dut (
        .spi_sclk(spi_sclk),
        .spi_cs_n(spi_cs_n),
        .spi_mosi(spi_mosi),
        .spi_miso(spi_miso),
        .led0(led0), .led1(led1), .led2(led2), .led3(led3),
        .led4(led4), .led5(led5), .led6(led6), .led7(led7)
    );

    // ---------------------------------------------------------------
    // SPI bit-bang tasks
    // ---------------------------------------------------------------
    parameter SPI_HALF = 500;  // 1 MHz SPI clock (500ns half-period)

    task spi_begin;
        begin
            spi_cs_n = 0;
            #(SPI_HALF);
        end
    endtask

    task spi_end;
        begin
            #(SPI_HALF);
            spi_cs_n = 1;
            #(SPI_HALF * 4);  // inter-command gap
        end
    endtask

    // Send one byte MSB first, simultaneously capture MISO
    reg [7:0] spi_rx;
    task spi_xfer_byte(input [7:0] tx);
        integer b;
        begin
            spi_rx = 8'd0;
            for (b = 7; b >= 0; b = b - 1) begin
                spi_mosi = tx[b];
                #SPI_HALF;
                spi_sclk = 1;
                spi_rx[b] = spi_miso;
                #SPI_HALF;
                spi_sclk = 0;
            end
        end
    endtask

    // ---------------------------------------------------------------
    // Test data
    // ---------------------------------------------------------------
    localparam NUM_RGB_BYTES = 16 * 8 * 3;  // 384
    localparam NUM_HUFF_BYTES = 10;

    reg [7:0] rgb_data [0:NUM_RGB_BYTES-1];
    reg [7:0] huff_ref [0:NUM_HUFF_BYTES-1];

    initial begin
        $readmemh("e2e_dct_input.hex",  rgb_data);
        $readmemh("e2e_huffman_ref.hex", huff_ref);
    end

    // ---------------------------------------------------------------
    // Main test sequence
    // ---------------------------------------------------------------
    integer errors = 0;
    integer i;
    reg [7:0] read_bytes [0:NUM_HUFF_BYTES-1];

    initial begin
        $dumpfile("e2e_spi_tb.vcd");
        $dumpvars(0, e2e_spi_tb);

        #2000;  // let clock stabilize

        $display("E2E SPI Pipeline Test (16x8 real image)");
        $display("SPI → protocol → row_buffer → ... → huffman → FIFO → SPI");
        $display("==========================================================");

        // ----- 1. STATUS command -----
        $display("  [1] STATUS command...");
        spi_begin;
        spi_xfer_byte(8'h03);       // CMD_STATUS
        spi_xfer_byte(8'h00);       // dummy → response byte
        spi_end;

        if (spi_rx == 8'h01)
            $display("      Ready (0x%02x) OK", spi_rx);
        else begin
            $display("      FAIL: expected 0x01, got 0x%02x", spi_rx);
            errors = errors + 1;
        end

        // ----- 2. WRITE command: send 384 RGB bytes -----
        $display("  [2] WRITE %0d bytes...", NUM_RGB_BYTES);
        spi_begin;
        spi_xfer_byte(8'h01);       // CMD_WRITE
        spi_xfer_byte(8'h01);       // LEN_HI = 0x01
        spi_xfer_byte(8'h80);       // LEN_LO = 0x80 → 384
        for (i = 0; i < NUM_RGB_BYTES; i = i + 1) begin
            spi_xfer_byte(rgb_data[i]);
        end
        spi_end;
        $display("      Done");

        // ----- 3. Wait for pipeline to process -----
        $display("  [3] Waiting for pipeline...");
        // The pipeline needs time: row buffer fill (already done via SPI WRITE),
        // then block processing (DCT ~1152 cycles × 2 blocks × 3 channels,
        // plus quantizer/zigzag/huffman). At 19 MHz sys_clk, ~500us max.
        // We'll wait generously, then poll STATUS.
        #5000000;  // 5ms — very generous

        // ----- 4. READ command: get compressed bytes -----
        $display("  [4] READ %0d bytes...", NUM_HUFF_BYTES);
        spi_begin;
        spi_xfer_byte(8'h02);       // CMD_READ
        spi_xfer_byte(8'h00);       // LEN_HI = 0
        spi_xfer_byte(NUM_HUFF_BYTES[7:0]);  // LEN_LO
        spi_xfer_byte(8'h00);       // turnaround byte (junk)
        for (i = 0; i < NUM_HUFF_BYTES; i = i + 1) begin
            spi_xfer_byte(8'h00);   // clock out data
            read_bytes[i] = spi_rx;
        end
        spi_end;

        // ----- 5. Verify -----
        $display("  [5] Verifying %0d bytes...", NUM_HUFF_BYTES);
        for (i = 0; i < NUM_HUFF_BYTES; i = i + 1) begin
            if (read_bytes[i] !== huff_ref[i]) begin
                $display("      FAIL byte[%0d]: got 0x%02x, expected 0x%02x",
                         i, read_bytes[i], huff_ref[i]);
                errors = errors + 1;
            end
        end

        $display("==========================================================");
        if (errors == 0)
            $display("  ALL TESTS PASSED");
        else
            $display("  FAILED: %0d errors", errors);

        $finish;
    end

    initial begin
        #50000000;  // 50ms timeout
        $display("TIMEOUT");
        $finish;
    end

endmodule
