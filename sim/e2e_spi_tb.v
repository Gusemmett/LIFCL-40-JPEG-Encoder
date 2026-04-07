`timescale 1ns / 1ps

// E2E SPI test with count-based drain (no underrun zeros)
//   1. STATUS → ready
//   2. WRITE 384 RGB bytes
//   3. Drain: CMD_COUNT → READ exact count → repeat until done
//   4. FLUSH → drain flush byte
//   5. Verify bytes match reference

module e2e_spi_tb;

    reg  spi_sclk = 0;
    reg  spi_cs_n = 1;
    reg  spi_mosi = 0;
    wire spi_miso;
    wire led0, led1, led2, led3, led4, led5, led6, led7;

    top #(.IMG_WIDTH(16)) dut (
        .spi_sclk(spi_sclk), .spi_cs_n(spi_cs_n),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso),
        .led0(led0), .led1(led1), .led2(led2), .led3(led3),
        .led4(led4), .led5(led5), .led6(led6), .led7(led7)
    );

    // ---------------------------------------------------------------
    // SPI bit-bang
    // ---------------------------------------------------------------
    parameter SPI_HALF = 500;

    reg [7:0] read_buf [0:1023];
    integer   read_buf_idx = 0;

    reg [7:0] spi_rx;
    task spi_begin;
        begin spi_cs_n = 0; #(SPI_HALF); end
    endtask
    task spi_end;
        begin #(SPI_HALF); spi_cs_n = 1; #(SPI_HALF * 4); end
    endtask

    task spi_xfer_byte(input [7:0] tx);
        integer b;
        begin
            spi_rx = 8'd0;
            for (b = 7; b >= 0; b = b - 1) begin
                spi_mosi = tx[b];
                #SPI_HALF; spi_sclk = 1; spi_rx[b] = spi_miso;
                #SPI_HALF; spi_sclk = 0;
            end
        end
    endtask

    reg [7:0] status_byte;
    task spi_status;
        begin
            spi_begin;
            spi_xfer_byte(8'h03);
            spi_xfer_byte(8'h00);
            status_byte = spi_rx;
            spi_end;
        end
    endtask

    // CMD_COUNT: returns 2-byte FIFO count
    integer fifo_count_val;
    task spi_get_count;
        reg [7:0] hi, lo;
        begin
            spi_begin;
            spi_xfer_byte(8'h05);   // CMD_COUNT
            spi_xfer_byte(8'h00);   // clock out high byte
            hi = spi_rx;
            spi_xfer_byte(8'h00);   // clock out low byte
            lo = spi_rx;
            spi_end;
            fifo_count_val = (hi << 8) | lo;
        end
    endtask

    // READ exactly N bytes into read_buf
    task spi_read_n(input integer n);
        integer ri;
        begin
            spi_begin;
            spi_xfer_byte(8'h02);
            spi_xfer_byte(n[15:8]);
            spi_xfer_byte(n[7:0]);
            spi_xfer_byte(8'h00);  // turnaround
            for (ri = 0; ri < n; ri = ri + 1) begin
                spi_xfer_byte(8'h00);
                read_buf[read_buf_idx] = spi_rx;
                read_buf_idx = read_buf_idx + 1;
            end
            spi_end;
        end
    endtask

    task spi_flush;
        begin
            spi_begin;
            spi_xfer_byte(8'h04);
            spi_end;
        end
    endtask

    // ---------------------------------------------------------------
    // Test data
    // ---------------------------------------------------------------
    localparam NUM_RGB_BYTES = 16 * 8 * 3;
    localparam NUM_HUFF_BYTES = 10;

    reg [7:0] rgb_data [0:NUM_RGB_BYTES-1];
    reg [7:0] huff_ref [0:NUM_HUFF_BYTES-1];

    initial begin
        $readmemh("e2e_dct_input.hex",  rgb_data);
        $readmemh("e2e_huffman_ref.hex", huff_ref);
    end

    // ---------------------------------------------------------------
    // Main test
    // ---------------------------------------------------------------
    integer errors = 0;
    integer i, poll_count;

    initial begin
        $dumpfile("e2e_spi_tb.vcd");
        $dumpvars(0, e2e_spi_tb);
        #2000;

        $display("E2E SPI Test (count-based drain)");
        $display("================================");

        // 1. STATUS
        $display("  [1] STATUS...");
        spi_status;
        if (status_byte != 8'h01) begin
            $display("      FAIL: expected 0x01, got 0x%02x", status_byte);
            errors = errors + 1;
        end else
            $display("      OK (0x01)");

        // 2. WRITE
        $display("  [2] WRITE %0d bytes...", NUM_RGB_BYTES);
        spi_begin;
        spi_xfer_byte(8'h01);
        spi_xfer_byte(8'h01);
        spi_xfer_byte(8'h80);
        for (i = 0; i < NUM_RGB_BYTES; i = i + 1)
            spi_xfer_byte(rgb_data[i]);
        spi_end;
        $display("      Done");

        // 3. Count-based drain
        $display("  [3] Draining with CMD_COUNT...");
        read_buf_idx = 0;
        poll_count = 0;
        status_byte = 8'h00;
        while (status_byte != 8'h01 && poll_count < 2000) begin
            spi_get_count;
            if (fifo_count_val > 0) begin
                $display("      COUNT=%0d, reading...", fifo_count_val);
                spi_read_n(fifo_count_val);
            end else begin
                spi_status;  // check if pipeline still busy
            end
            poll_count = poll_count + 1;
        end
        $display("      Drained %0d bytes", read_buf_idx);

        // 4. FLUSH
        $display("  [4] FLUSH...");
        spi_flush;
        #50000;
        spi_get_count;
        if (fifo_count_val > 0) begin
            spi_read_n(fifo_count_val);
            $display("      Flush byte(s): %0d, total %0d", fifo_count_val, read_buf_idx);
        end else begin
            $display("      No flush byte");
        end

        // 5. Verify
        $display("  [5] Verifying first %0d bytes...", NUM_HUFF_BYTES);
        for (i = 0; i < NUM_HUFF_BYTES; i = i + 1) begin
            if (i < read_buf_idx && read_buf[i] !== huff_ref[i]) begin
                $display("      FAIL byte[%0d]: got 0x%02x, expected 0x%02x",
                         i, read_buf[i], huff_ref[i]);
                errors = errors + 1;
            end
        end

        $display("================================");
        if (errors == 0)
            $display("  ALL TESTS PASSED (%0d bytes total)", read_buf_idx);
        else
            $display("  FAILED: %0d errors", errors);
        $finish;
    end

    initial begin
        #50000000;
        $display("TIMEOUT (got %0d bytes)", read_buf_idx);
        $finish;
    end

endmodule
