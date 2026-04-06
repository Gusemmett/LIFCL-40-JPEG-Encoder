// dct_channel.v — Single-channel 8x8 2D DCT using row-column decomposition
//
// Architecture: ROM + MAC (one multiplier, accumulate over 8 cycles per output)
// Buffers: register-based (combinational read, no pipeline latency)
// Throughput: 64 + 512 + 512 + 64 = 1152 cycles per 8x8 block
//
// The 1D DCT formula (applied to rows, then columns):
//   X[k] = (C(k)/2) * sum_{n=0}^{7} x[n] * cos(pi*(2n+1)*k/16)
//   where C(0) = 1/sqrt(2), C(k) = 1 for k > 0
//
// ROM stores: round( (C(k)/2) * cos(pi*(2n+1)*k/16) * 1024 )
// Both passes use the same ROM (DCT is separable).

module dct_channel (
    input  wire        clk,
    input  wire        rst_n,

    // Input: unsigned 8-bit pixel (one per cycle, 64 per block)
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [7:0]  in_data,

    // Output: signed 16-bit DCT coefficient (one per cycle, 64 per block)
    output wire        out_valid,
    input  wire        out_ready,
    output wire signed [15:0] out_data
);

    // ---------------------------------------------------------------
    // States
    // ---------------------------------------------------------------
    localparam S_LOAD = 2'd0;   // Accept 64 pixels
    localparam S_ROW  = 2'd1;   // 1D DCT on each row  (buf_a → buf_b)
    localparam S_COL  = 2'd2;   // 1D DCT on each column (buf_b → buf_a)
    localparam S_OUT  = 2'd3;   // Emit 64 coefficients

    reg [1:0] state = S_LOAD;

    // ---------------------------------------------------------------
    // Counters
    // ---------------------------------------------------------------
    reg [5:0] cnt = 0;          // 0-63 for S_LOAD / S_OUT

    reg [2:0] rc  = 0;          // row (S_ROW) or column (S_COL) index
    reg [2:0] k   = 0;          // output coefficient index
    reg [2:0] j   = 0;          // input / MAC index

    // ---------------------------------------------------------------
    // Buffers (register-based for combinational read)
    // ---------------------------------------------------------------
    reg signed [15:0] buf_a [0:63];  // input pixels / final coefficients
    reg signed [15:0] buf_b [0:63];  // intermediate (row DCT results)

    // ---------------------------------------------------------------
    // Accumulator — wide enough for column pass:
    //   16-bit intermediate * 12-bit coeff = 28-bit product
    //   sum of 8 → 31 bits max
    // ---------------------------------------------------------------
    reg signed [31:0] acc;

    // ---------------------------------------------------------------
    // Coefficient ROM — 64 entries, 12-bit signed
    // ROM[k*8+n] = round( (C(k)/2) * cos(pi*(2n+1)*k/16) * 1024 )
    // ---------------------------------------------------------------
    reg signed [11:0] rom [0:63];

    initial begin
        // k=0: C(0) = 1/sqrt(2), all cosines = 1
        rom[ 0] =  362; rom[ 1] =  362; rom[ 2] =  362; rom[ 3] =  362;
        rom[ 4] =  362; rom[ 5] =  362; rom[ 6] =  362; rom[ 7] =  362;
        // k=1
        rom[ 8] =  502; rom[ 9] =  426; rom[10] =  284; rom[11] =  100;
        rom[12] = -100; rom[13] = -284; rom[14] = -426; rom[15] = -502;
        // k=2
        rom[16] =  473; rom[17] =  196; rom[18] = -196; rom[19] = -473;
        rom[20] = -473; rom[21] = -196; rom[22] =  196; rom[23] =  473;
        // k=3
        rom[24] =  426; rom[25] = -100; rom[26] = -502; rom[27] = -284;
        rom[28] =  284; rom[29] =  502; rom[30] =  100; rom[31] = -426;
        // k=4
        rom[32] =  362; rom[33] = -362; rom[34] = -362; rom[35] =  362;
        rom[36] =  362; rom[37] = -362; rom[38] = -362; rom[39] =  362;
        // k=5
        rom[40] =  284; rom[41] = -502; rom[42] =  100; rom[43] =  426;
        rom[44] = -426; rom[45] = -100; rom[46] =  502; rom[47] = -284;
        // k=6
        rom[48] =  196; rom[49] = -473; rom[50] =  473; rom[51] = -196;
        rom[52] = -196; rom[53] =  473; rom[54] = -473; rom[55] =  196;
        // k=7
        rom[56] =  100; rom[57] = -284; rom[58] =  426; rom[59] = -502;
        rom[60] =  502; rom[61] = -426; rom[62] =  284; rom[63] = -100;
    end

    // ---------------------------------------------------------------
    // Handshake
    // ---------------------------------------------------------------
    assign in_ready  = (state == S_LOAD);
    assign out_valid = (state == S_OUT);
    assign out_data  = buf_a[cnt];

    // ---------------------------------------------------------------
    // Combinational read paths
    // ---------------------------------------------------------------
    wire [5:0] row_rd_addr = {rc, j};     // rc*8 + j   (read across row)
    wire [5:0] col_rd_addr = {j, rc};     // j*8 + rc   (read down column)
    wire [5:0] rom_addr    = {k, j};      // k*8 + j

    wire [5:0] row_wr_addr = {rc, k};     // rc*8 + k
    wire [5:0] col_wr_addr = {k, rc};     // k*8 + rc

    wire signed [15:0] rd_val = (state == S_ROW) ? buf_a[row_rd_addr]
                                                  : buf_b[col_rd_addr];
    wire signed [11:0] rom_val = rom[rom_addr];

    // MAC product and running sum
    wire signed [31:0] product = rd_val * rom_val;
    wire signed [31:0] next_acc = acc + product;

    // ---------------------------------------------------------------
    // State machine
    // ---------------------------------------------------------------
    always @(posedge clk) begin
        if (!rst_n) begin
            state <= S_LOAD;
            cnt   <= 0;
            rc    <= 0;
            k     <= 0;
            j     <= 0;
            acc   <= 0;
        end else begin
            case (state)

                // ----- Accept 64 pixels, level-shift by -128 -----
                S_LOAD: begin
                    if (in_valid) begin
                        buf_a[cnt] <= $signed({1'b0, in_data}) - 16'sd128;
                        if (cnt == 6'd63) begin
                            cnt   <= 0;
                            rc    <= 0;
                            k     <= 0;
                            j     <= 0;
                            acc   <= 0;
                            state <= S_ROW;
                        end else begin
                            cnt <= cnt + 1;
                        end
                    end
                end

                // ----- 1D DCT on each row: buf_a → buf_b -----
                S_ROW: begin
                    if (j == 3'd7) begin
                        buf_b[row_wr_addr] <= (next_acc >>> 10);
                        acc <= 0;
                        j   <= 0;
                        if (k == 3'd7) begin
                            k <= 0;
                            if (rc == 3'd7) begin
                                rc    <= 0;
                                state <= S_COL;
                            end else begin
                                rc <= rc + 1;
                            end
                        end else begin
                            k <= k + 1;
                        end
                    end else begin
                        acc <= next_acc;
                        j   <= j + 1;
                    end
                end

                // ----- 1D DCT on each column: buf_b → buf_a -----
                S_COL: begin
                    if (j == 3'd7) begin
                        buf_a[col_wr_addr] <= (next_acc >>> 10);
                        acc <= 0;
                        j   <= 0;
                        if (k == 3'd7) begin
                            k <= 0;
                            if (rc == 3'd7) begin
                                cnt   <= 0;
                                state <= S_OUT;
                            end else begin
                                rc <= rc + 1;
                            end
                        end else begin
                            k <= k + 1;
                        end
                    end else begin
                        acc <= next_acc;
                        j   <= j + 1;
                    end
                end

                // ----- Emit 64 coefficients -----
                S_OUT: begin
                    if (out_ready) begin
                        if (cnt == 6'd63) begin
                            cnt   <= 0;
                            state <= S_LOAD;
                        end else begin
                            cnt <= cnt + 1;
                        end
                    end
                end

            endcase
        end
    end

endmodule
