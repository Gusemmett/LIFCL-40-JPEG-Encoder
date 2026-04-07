// huffman_encoder.v — JPEG Huffman entropy encoder
//
// Accepts 64 coefficient triplets (Y, Cb, Cr) per 8x8 block from the
// dc_delta module, then encodes all three channels (DC + AC) using the
// standard JPEG Huffman tables. Outputs a byte-aligned compressed
// bitstream one byte at a time via valid/ready handshake.
//
// Pipeline: S_LOAD (buffer 64 triplets) -> S_DC -> S_AC -> next channel
//           -> S_LOAD after all 3 channels done.
//
// Bit buffer is 40 bits wide; when >= 8 bits are accumulated, encoding
// stalls and a byte is emitted. The bit buffer persists across channels
// and blocks (JPEG bitstream is continuous).

module huffman_encoder (
    input  wire        clk,
    input  wire        rst_n,

    // Input: 64 coefficient triplets per block (from dc_delta)
    input  wire        in_valid,
    output wire        in_ready,
    input  wire signed [11:0] in_y,
    input  wire signed [11:0] in_cb,
    input  wire signed [11:0] in_cr,

    // Flush: pad remaining bits with 1s and emit final byte
    input  wire        flush,

    // Output: compressed bytes
    output reg         out_valid,
    input  wire        out_ready,
    output reg  [7:0]  out_byte
);

    // ---------------------------------------------------------------
    // State machine
    // ---------------------------------------------------------------
    localparam S_LOAD  = 3'd0;
    localparam S_DC    = 3'd1;
    localparam S_AC    = 3'd2;
    localparam S_FLUSH = 3'd3;

    reg [2:0] state = S_LOAD;

    // ---------------------------------------------------------------
    // Coefficient buffers — 3 channels x 64 x 12-bit
    // ---------------------------------------------------------------
    reg signed [11:0] buf_y  [0:63];
    reg signed [11:0] buf_cb [0:63];
    reg signed [11:0] buf_cr [0:63];

    // Load counter
    reg [5:0] load_cnt = 0;

    // Last non-zero AC position per channel (0 = all ACs are zero)
    reg [5:0] last_nz_y  = 0;
    reg [5:0] last_nz_cb = 0;
    reg [5:0] last_nz_cr = 0;

    // Channel counter: 0 = Y, 1 = Cb, 2 = Cr
    reg [1:0] channel = 0;

    // AC walk position (1-64, needs 7 bits so 64 > 63 comparison works)
    reg [6:0] ac_pos   = 1;
    reg [3:0] zero_run = 0;

    // ---------------------------------------------------------------
    // Bit buffer — 40-bit shift register, 6-bit count
    // ---------------------------------------------------------------
    reg [39:0] bit_buf = 0;
    reg [5:0]  bit_cnt = 0;

    // ---------------------------------------------------------------
    // Handshake
    // ---------------------------------------------------------------
    assign in_ready = (state == S_LOAD);

    // ===============================================================
    // Huffman Table ROMs (declared before combinational lookup logic)
    // ===============================================================
    // 4 tables: DC luma, DC chroma, AC luma, AC chroma.
    // DC tables: 12 entries indexed by category (0-11).
    // AC tables: 256 entries indexed by symbol byte (run<<4 | cat).

    reg [4:0]  dc_l_len  [0:11];
    reg [15:0] dc_l_code [0:11];
    reg [4:0]  dc_c_len  [0:11];
    reg [15:0] dc_c_code [0:11];
    reg [4:0]  ac_l_len  [0:255];
    reg [15:0] ac_l_code [0:255];
    reg [4:0]  ac_c_len  [0:255];
    reg [15:0] ac_c_code [0:255];

    // ---------------------------------------------------------------
    // Current coefficient selection (combinational muxes)
    // ---------------------------------------------------------------
    reg signed [11:0] cur_coeff;
    reg [6:0] cur_last_nz;

    always @(*) begin
        case (channel)
            2'd0: begin
                cur_coeff   = (state == S_DC) ? buf_y[0]      : buf_y[ac_pos];
                cur_last_nz = last_nz_y;
            end
            2'd1: begin
                cur_coeff   = (state == S_DC) ? buf_cb[0]     : buf_cb[ac_pos];
                cur_last_nz = last_nz_cb;
            end
            default: begin
                cur_coeff   = (state == S_DC) ? buf_cr[0]     : buf_cr[ac_pos];
                cur_last_nz = last_nz_cr;
            end
        endcase
    end

    // ---------------------------------------------------------------
    // Category calculator (combinational)
    //
    // For a 12-bit signed value:
    //   abs_val  = |value|
    //   category = bit width of abs_val (0 for value==0)
    //   raw_bits = (value >= 0) ? value : (value - 1), lower `cat` bits
    // ---------------------------------------------------------------
    wire [10:0] abs_val = cur_coeff[11] ? (~cur_coeff[10:0] + 11'd1) : cur_coeff[10:0];

    reg [3:0] category;
    always @(*) begin
        casez (abs_val)
            11'b1??_????_????: category = 4'd11;
            11'b01?_????_????: category = 4'd10;
            11'b001_????_????: category = 4'd9;
            11'b000_1???_????: category = 4'd8;
            11'b000_01??_????: category = 4'd7;
            11'b000_001?_????: category = 4'd6;
            11'b000_0001_????: category = 4'd5;
            11'b000_0000_1???: category = 4'd4;
            11'b000_0000_01??: category = 4'd3;
            11'b000_0000_001?: category = 4'd2;
            11'b000_0000_0001: category = 4'd1;
            default:           category = 4'd0;
        endcase
    end

    // Raw bits: for negative values, encode (value - 1) in one's complement form
    wire signed [11:0] raw_signed = cur_coeff[11] ? (cur_coeff - 12'sd1) : cur_coeff;
    wire [10:0] raw_bits = raw_signed[10:0];

    // ---------------------------------------------------------------
    // Huffman table lookup (combinational)
    // ---------------------------------------------------------------
    reg [4:0]  huff_len;
    reg [15:0] huff_code;

    // DC table select: luma for channel 0, chroma for 1,2
    // AC table select: same rule
    // DC indexed by category (0-11)
    // AC indexed by symbol byte (run<<4 | cat)
    wire [7:0] ac_sym = {zero_run, category};

    always @(*) begin
        if (state == S_DC) begin
            if (channel == 2'd0) begin
                huff_len  = dc_l_len[category];
                huff_code = dc_l_code[category];
            end else begin
                huff_len  = dc_c_len[category];
                huff_code = dc_c_code[category];
            end
        end else begin
            if (channel == 2'd0) begin
                huff_len  = ac_l_len[ac_sym];
                huff_code = ac_l_code[ac_sym];
            end else begin
                huff_len  = ac_c_len[ac_sym];
                huff_code = ac_c_code[ac_sym];
            end
        end
    end

    // ---------------------------------------------------------------
    // Push value construction
    //
    // total_len  = huff_len + category (raw_len = category for DC/AC coeff)
    // push_bits  = (huff_code << category) | (raw_bits & ((1<<category)-1))
    //
    // For EOB and ZRL: category = 0 so raw_len = 0, no raw bits appended.
    // ---------------------------------------------------------------
    wire [4:0] raw_len = (state == S_DC) ? category : category;
    wire [10:0] raw_bits_masked = raw_bits & ((11'd1 << category) - 11'd1);
    wire [26:0] push_bits = ({11'd0, huff_code} << category) | {16'd0, raw_bits_masked};
    wire [5:0]  total_len = {1'b0, huff_len} + {2'b0, raw_len};

    // ---------------------------------------------------------------
    // EOB / ZRL symbol lookup (for special AC codes)
    // ---------------------------------------------------------------
    reg [4:0]  eob_len;
    reg [15:0] eob_code;
    reg [4:0]  zrl_len;
    reg [15:0] zrl_code;

    always @(*) begin
        if (channel == 2'd0) begin
            eob_len  = ac_l_len[8'h00];
            eob_code = ac_l_code[8'h00];
            zrl_len  = ac_l_len[8'hF0];
            zrl_code = ac_l_code[8'hF0];
        end else begin
            eob_len  = ac_c_len[8'h00];
            eob_code = ac_c_code[8'h00];
            zrl_len  = ac_c_len[8'hF0];
            zrl_code = ac_c_code[8'hF0];
        end
    end

    // ---------------------------------------------------------------
    // Byte emission — barrel shifter extracts top 8 valid bits
    // ---------------------------------------------------------------
    wire byte_ready = (bit_cnt >= 6'd8);
    wire [5:0] shift_amt = bit_cnt - 6'd8;
    wire [7:0] emit_byte = bit_buf[shift_amt +: 8];

    always @(*) begin
        out_valid = byte_ready;
        out_byte  = emit_byte;
    end

    // ---------------------------------------------------------------
    // Main state machine
    // ---------------------------------------------------------------
    // Encoding proceeds only when bit_cnt < 8 (no byte pending).
    // When bit_cnt >= 8, we stall and wait for out_ready to drain a byte.
    wire can_encode = !byte_ready;

    // Track whether we need to push an EOB
    reg need_eob;
    // Track whether we need to push a ZRL
    reg need_zrl;

    // Sub-state for multi-cycle pushes within S_AC
    localparam SUB_IDLE = 2'd0;
    localparam SUB_ZRL  = 2'd1;
    localparam SUB_EOB  = 2'd2;

    reg [1:0] sub_state = SUB_IDLE;

    always @(posedge clk) begin
        if (!rst_n) begin
            state     <= S_LOAD;
            load_cnt  <= 0;
            channel   <= 0;
            ac_pos    <= 1;
            zero_run  <= 0;
            bit_buf   <= 40'd0;
            bit_cnt   <= 6'd0;
            sub_state <= SUB_IDLE;
            last_nz_y  <= 0;
            last_nz_cb <= 0;
            last_nz_cr <= 0;
        end else begin

            // Drain byte from bit buffer when downstream is ready
            if (byte_ready && out_ready) begin
                bit_cnt <= bit_cnt - 6'd8;
            end

            case (state)

                // ---------------------------------------------------
                // S_LOAD: Accept 64 coefficient triplets
                // ---------------------------------------------------
                S_LOAD: begin
                    if (flush && bit_cnt > 0) begin
                        // Pad remaining bits with 1s and transition to flush
                        state <= S_FLUSH;
                    end else if (in_valid) begin
                        buf_y[load_cnt]  <= in_y;
                        buf_cb[load_cnt] <= in_cb;
                        buf_cr[load_cnt] <= in_cr;

                        // Track last non-zero AC position (positions 1-63)
                        if (load_cnt > 0) begin
                            if (in_y  != 12'sd0) last_nz_y  <= load_cnt;
                            if (in_cb != 12'sd0) last_nz_cb <= load_cnt;
                            if (in_cr != 12'sd0) last_nz_cr <= load_cnt;
                        end

                        if (load_cnt == 6'd63) begin
                            load_cnt  <= 0;
                            channel   <= 0;
                            state     <= S_DC;
                        end else begin
                            // Reset last_nz at start of load
                            if (load_cnt == 6'd0) begin
                                last_nz_y  <= 0;
                                last_nz_cb <= 0;
                                last_nz_cr <= 0;
                            end
                            load_cnt <= load_cnt + 6'd1;
                        end
                    end
                end

                // ---------------------------------------------------
                // S_DC: Encode DC coefficient for current channel
                // ---------------------------------------------------
                S_DC: begin
                    if (can_encode) begin
                        // Push huff_code + raw_bits into bit buffer
                        bit_buf <= (bit_buf << total_len) | {13'd0, push_bits};
                        bit_cnt <= bit_cnt + total_len;
                        // Move to AC encoding
                        ac_pos    <= 1;
                        zero_run  <= 0;
                        sub_state <= SUB_IDLE;
                        state     <= S_AC;
                    end
                end

                // ---------------------------------------------------
                // S_AC: Walk AC positions 1 to last_nz[channel]
                // ---------------------------------------------------
                S_AC: begin
                    if (can_encode) begin
                        case (sub_state)

                            SUB_IDLE: begin
                                if (ac_pos > cur_last_nz) begin
                                    // Past last non-zero: emit EOB if needed
                                    if (cur_last_nz < 7'd63) begin
                                        sub_state <= SUB_EOB;
                                    end else begin
                                        // last_nz == 63, no EOB needed
                                        // Advance channel
                                        if (channel == 2'd2) begin
                                            state <= S_LOAD;
                                        end else begin
                                            channel <= channel + 2'd1;
                                            state   <= S_DC;
                                        end
                                    end
                                end else if (cur_coeff == 12'sd0) begin
                                    // Zero coefficient: increment run
                                    if (zero_run == 4'd15) begin
                                        // Need to emit ZRL (0xF0)
                                        sub_state <= SUB_ZRL;
                                    end else begin
                                        zero_run <= zero_run + 4'd1;
                                        ac_pos   <= ac_pos + 6'd1;
                                    end
                                end else begin
                                    // Non-zero coefficient: push (run,cat) huffman + raw bits
                                    bit_buf  <= (bit_buf << total_len) | {13'd0, push_bits};
                                    bit_cnt  <= bit_cnt + total_len;
                                    zero_run <= 0;
                                    ac_pos   <= ac_pos + 6'd1;
                                end
                            end

                            SUB_ZRL: begin
                                // Push ZRL code (no raw bits)
                                bit_buf   <= (bit_buf << zrl_len) | {24'd0, zrl_code};
                                bit_cnt   <= bit_cnt + {1'b0, zrl_len};
                                zero_run  <= 0;
                                ac_pos    <= ac_pos + 6'd1;
                                sub_state <= SUB_IDLE;
                            end

                            SUB_EOB: begin
                                // Push EOB code (no raw bits)
                                bit_buf   <= (bit_buf << eob_len) | {24'd0, eob_code};
                                bit_cnt   <= bit_cnt + {1'b0, eob_len};
                                sub_state <= SUB_IDLE;
                                // Advance channel
                                if (channel == 2'd2) begin
                                    state <= S_LOAD;
                                end else begin
                                    channel <= channel + 2'd1;
                                    state   <= S_DC;
                                end
                            end

                            default: sub_state <= SUB_IDLE;
                        endcase
                    end
                end

                // ---------------------------------------------------
                // S_FLUSH: Pad bit buffer with 1s, emit final byte
                // ---------------------------------------------------
                S_FLUSH: begin
                    if (can_encode) begin
                        // Pad remaining bits with 1s to fill a byte
                        bit_buf <= (bit_buf << (6'd8 - bit_cnt)) | ((40'd1 << (6'd8 - bit_cnt)) - 40'd1);
                        bit_cnt <= 6'd8;  // exactly 8 bits → will emit next cycle
                        state   <= S_LOAD;
                    end
                end

                default: state <= S_LOAD;
            endcase
        end
    end

    // ---------------------------------------------------------------
    // Huffman Table ROM initialization
    // ---------------------------------------------------------------
    integer i;

    initial begin
        // -----------------------------------------------------------
        // DC Luminance table (JPEG standard, Table K.3)
        // -----------------------------------------------------------
        dc_l_len[ 0] = 5'd2;  dc_l_code[ 0] = 16'd0;
        dc_l_len[ 1] = 5'd3;  dc_l_code[ 1] = 16'd2;
        dc_l_len[ 2] = 5'd3;  dc_l_code[ 2] = 16'd3;
        dc_l_len[ 3] = 5'd3;  dc_l_code[ 3] = 16'd4;
        dc_l_len[ 4] = 5'd3;  dc_l_code[ 4] = 16'd5;
        dc_l_len[ 5] = 5'd3;  dc_l_code[ 5] = 16'd6;
        dc_l_len[ 6] = 5'd4;  dc_l_code[ 6] = 16'd14;
        dc_l_len[ 7] = 5'd5;  dc_l_code[ 7] = 16'd30;
        dc_l_len[ 8] = 5'd6;  dc_l_code[ 8] = 16'd62;
        dc_l_len[ 9] = 5'd7;  dc_l_code[ 9] = 16'd126;
        dc_l_len[10] = 5'd8;  dc_l_code[10] = 16'd254;
        dc_l_len[11] = 5'd9;  dc_l_code[11] = 16'd510;

        // -----------------------------------------------------------
        // DC Chrominance table (JPEG standard, Table K.4)
        // -----------------------------------------------------------
        dc_c_len[ 0] = 5'd2;  dc_c_code[ 0] = 16'd0;
        dc_c_len[ 1] = 5'd2;  dc_c_code[ 1] = 16'd1;
        dc_c_len[ 2] = 5'd2;  dc_c_code[ 2] = 16'd2;
        dc_c_len[ 3] = 5'd3;  dc_c_code[ 3] = 16'd6;
        dc_c_len[ 4] = 5'd4;  dc_c_code[ 4] = 16'd14;
        dc_c_len[ 5] = 5'd5;  dc_c_code[ 5] = 16'd30;
        dc_c_len[ 6] = 5'd6;  dc_c_code[ 6] = 16'd62;
        dc_c_len[ 7] = 5'd7;  dc_c_code[ 7] = 16'd126;
        dc_c_len[ 8] = 5'd8;  dc_c_code[ 8] = 16'd254;
        dc_c_len[ 9] = 5'd9;  dc_c_code[ 9] = 16'd510;
        dc_c_len[10] = 5'd10; dc_c_code[10] = 16'd1022;
        dc_c_len[11] = 5'd11; dc_c_code[11] = 16'd2046;

        // -----------------------------------------------------------
        // AC Luminance table (JPEG standard, Table K.5)
        // -----------------------------------------------------------
        for (i = 0; i < 256; i = i + 1) begin
            ac_l_len[i]  = 5'd0;
            ac_l_code[i] = 16'd0;
        end

        ac_l_len[8'h00] = 5'd 4; ac_l_code[8'h00] = 16'd   10;  // EOB
        ac_l_len[8'h01] = 5'd 2; ac_l_code[8'h01] = 16'd    0;  // (0,1)
        ac_l_len[8'h02] = 5'd 2; ac_l_code[8'h02] = 16'd    1;  // (0,2)
        ac_l_len[8'h03] = 5'd 3; ac_l_code[8'h03] = 16'd    4;  // (0,3)
        ac_l_len[8'h04] = 5'd 4; ac_l_code[8'h04] = 16'd   11;
        ac_l_len[8'h05] = 5'd 5; ac_l_code[8'h05] = 16'd   26;
        ac_l_len[8'h06] = 5'd 7; ac_l_code[8'h06] = 16'd  120;
        ac_l_len[8'h07] = 5'd 8; ac_l_code[8'h07] = 16'd  248;
        ac_l_len[8'h08] = 5'd10; ac_l_code[8'h08] = 16'd 1014;
        ac_l_len[8'h09] = 5'd16; ac_l_code[8'h09] = 16'd65410;
        ac_l_len[8'h0a] = 5'd16; ac_l_code[8'h0a] = 16'd65411;

        ac_l_len[8'h11] = 5'd 4; ac_l_code[8'h11] = 16'd   12;  // (1,1)
        ac_l_len[8'h12] = 5'd 5; ac_l_code[8'h12] = 16'd   27;
        ac_l_len[8'h13] = 5'd 7; ac_l_code[8'h13] = 16'd  121;
        ac_l_len[8'h14] = 5'd 9; ac_l_code[8'h14] = 16'd  502;
        ac_l_len[8'h15] = 5'd11; ac_l_code[8'h15] = 16'd 2038;
        ac_l_len[8'h16] = 5'd16; ac_l_code[8'h16] = 16'd65412;
        ac_l_len[8'h17] = 5'd16; ac_l_code[8'h17] = 16'd65413;
        ac_l_len[8'h18] = 5'd16; ac_l_code[8'h18] = 16'd65414;
        ac_l_len[8'h19] = 5'd16; ac_l_code[8'h19] = 16'd65415;
        ac_l_len[8'h1a] = 5'd16; ac_l_code[8'h1a] = 16'd65416;

        ac_l_len[8'h21] = 5'd 5; ac_l_code[8'h21] = 16'd   28;  // (2,1)
        ac_l_len[8'h22] = 5'd 8; ac_l_code[8'h22] = 16'd  249;
        ac_l_len[8'h23] = 5'd10; ac_l_code[8'h23] = 16'd 1015;
        ac_l_len[8'h24] = 5'd12; ac_l_code[8'h24] = 16'd 4084;
        ac_l_len[8'h25] = 5'd16; ac_l_code[8'h25] = 16'd65417;
        ac_l_len[8'h26] = 5'd16; ac_l_code[8'h26] = 16'd65418;
        ac_l_len[8'h27] = 5'd16; ac_l_code[8'h27] = 16'd65419;
        ac_l_len[8'h28] = 5'd16; ac_l_code[8'h28] = 16'd65420;
        ac_l_len[8'h29] = 5'd16; ac_l_code[8'h29] = 16'd65421;
        ac_l_len[8'h2a] = 5'd16; ac_l_code[8'h2a] = 16'd65422;

        ac_l_len[8'h31] = 5'd 6; ac_l_code[8'h31] = 16'd   58;  // (3,1)
        ac_l_len[8'h32] = 5'd 9; ac_l_code[8'h32] = 16'd  503;
        ac_l_len[8'h33] = 5'd12; ac_l_code[8'h33] = 16'd 4085;
        ac_l_len[8'h34] = 5'd16; ac_l_code[8'h34] = 16'd65423;
        ac_l_len[8'h35] = 5'd16; ac_l_code[8'h35] = 16'd65424;
        ac_l_len[8'h36] = 5'd16; ac_l_code[8'h36] = 16'd65425;
        ac_l_len[8'h37] = 5'd16; ac_l_code[8'h37] = 16'd65426;
        ac_l_len[8'h38] = 5'd16; ac_l_code[8'h38] = 16'd65427;
        ac_l_len[8'h39] = 5'd16; ac_l_code[8'h39] = 16'd65428;
        ac_l_len[8'h3a] = 5'd16; ac_l_code[8'h3a] = 16'd65429;

        ac_l_len[8'h41] = 5'd 6; ac_l_code[8'h41] = 16'd   59;  // (4,1)
        ac_l_len[8'h42] = 5'd10; ac_l_code[8'h42] = 16'd 1016;
        ac_l_len[8'h43] = 5'd16; ac_l_code[8'h43] = 16'd65430;
        ac_l_len[8'h44] = 5'd16; ac_l_code[8'h44] = 16'd65431;
        ac_l_len[8'h45] = 5'd16; ac_l_code[8'h45] = 16'd65432;
        ac_l_len[8'h46] = 5'd16; ac_l_code[8'h46] = 16'd65433;
        ac_l_len[8'h47] = 5'd16; ac_l_code[8'h47] = 16'd65434;
        ac_l_len[8'h48] = 5'd16; ac_l_code[8'h48] = 16'd65435;
        ac_l_len[8'h49] = 5'd16; ac_l_code[8'h49] = 16'd65436;
        ac_l_len[8'h4a] = 5'd16; ac_l_code[8'h4a] = 16'd65437;

        ac_l_len[8'h51] = 5'd 7; ac_l_code[8'h51] = 16'd  122;  // (5,1)
        ac_l_len[8'h52] = 5'd11; ac_l_code[8'h52] = 16'd 2039;
        ac_l_len[8'h53] = 5'd16; ac_l_code[8'h53] = 16'd65438;
        ac_l_len[8'h54] = 5'd16; ac_l_code[8'h54] = 16'd65439;
        ac_l_len[8'h55] = 5'd16; ac_l_code[8'h55] = 16'd65440;
        ac_l_len[8'h56] = 5'd16; ac_l_code[8'h56] = 16'd65441;
        ac_l_len[8'h57] = 5'd16; ac_l_code[8'h57] = 16'd65442;
        ac_l_len[8'h58] = 5'd16; ac_l_code[8'h58] = 16'd65443;
        ac_l_len[8'h59] = 5'd16; ac_l_code[8'h59] = 16'd65444;
        ac_l_len[8'h5a] = 5'd16; ac_l_code[8'h5a] = 16'd65445;

        ac_l_len[8'h61] = 5'd 7; ac_l_code[8'h61] = 16'd  123;  // (6,1)
        ac_l_len[8'h62] = 5'd12; ac_l_code[8'h62] = 16'd 4086;
        ac_l_len[8'h63] = 5'd16; ac_l_code[8'h63] = 16'd65446;
        ac_l_len[8'h64] = 5'd16; ac_l_code[8'h64] = 16'd65447;
        ac_l_len[8'h65] = 5'd16; ac_l_code[8'h65] = 16'd65448;
        ac_l_len[8'h66] = 5'd16; ac_l_code[8'h66] = 16'd65449;
        ac_l_len[8'h67] = 5'd16; ac_l_code[8'h67] = 16'd65450;
        ac_l_len[8'h68] = 5'd16; ac_l_code[8'h68] = 16'd65451;
        ac_l_len[8'h69] = 5'd16; ac_l_code[8'h69] = 16'd65452;
        ac_l_len[8'h6a] = 5'd16; ac_l_code[8'h6a] = 16'd65453;

        ac_l_len[8'h71] = 5'd 8; ac_l_code[8'h71] = 16'd  250;  // (7,1)
        ac_l_len[8'h72] = 5'd12; ac_l_code[8'h72] = 16'd 4087;
        ac_l_len[8'h73] = 5'd16; ac_l_code[8'h73] = 16'd65454;
        ac_l_len[8'h74] = 5'd16; ac_l_code[8'h74] = 16'd65455;
        ac_l_len[8'h75] = 5'd16; ac_l_code[8'h75] = 16'd65456;
        ac_l_len[8'h76] = 5'd16; ac_l_code[8'h76] = 16'd65457;
        ac_l_len[8'h77] = 5'd16; ac_l_code[8'h77] = 16'd65458;
        ac_l_len[8'h78] = 5'd16; ac_l_code[8'h78] = 16'd65459;
        ac_l_len[8'h79] = 5'd16; ac_l_code[8'h79] = 16'd65460;
        ac_l_len[8'h7a] = 5'd16; ac_l_code[8'h7a] = 16'd65461;

        ac_l_len[8'h81] = 5'd 9; ac_l_code[8'h81] = 16'd  504;  // (8,1)
        ac_l_len[8'h82] = 5'd15; ac_l_code[8'h82] = 16'd32704;
        ac_l_len[8'h83] = 5'd16; ac_l_code[8'h83] = 16'd65462;
        ac_l_len[8'h84] = 5'd16; ac_l_code[8'h84] = 16'd65463;
        ac_l_len[8'h85] = 5'd16; ac_l_code[8'h85] = 16'd65464;
        ac_l_len[8'h86] = 5'd16; ac_l_code[8'h86] = 16'd65465;
        ac_l_len[8'h87] = 5'd16; ac_l_code[8'h87] = 16'd65466;
        ac_l_len[8'h88] = 5'd16; ac_l_code[8'h88] = 16'd65467;
        ac_l_len[8'h89] = 5'd16; ac_l_code[8'h89] = 16'd65468;
        ac_l_len[8'h8a] = 5'd16; ac_l_code[8'h8a] = 16'd65469;

        ac_l_len[8'h91] = 5'd 9; ac_l_code[8'h91] = 16'd  505;  // (9,1)
        ac_l_len[8'h92] = 5'd16; ac_l_code[8'h92] = 16'd65470;
        ac_l_len[8'h93] = 5'd16; ac_l_code[8'h93] = 16'd65471;
        ac_l_len[8'h94] = 5'd16; ac_l_code[8'h94] = 16'd65472;
        ac_l_len[8'h95] = 5'd16; ac_l_code[8'h95] = 16'd65473;
        ac_l_len[8'h96] = 5'd16; ac_l_code[8'h96] = 16'd65474;
        ac_l_len[8'h97] = 5'd16; ac_l_code[8'h97] = 16'd65475;
        ac_l_len[8'h98] = 5'd16; ac_l_code[8'h98] = 16'd65476;
        ac_l_len[8'h99] = 5'd16; ac_l_code[8'h99] = 16'd65477;
        ac_l_len[8'h9a] = 5'd16; ac_l_code[8'h9a] = 16'd65478;

        ac_l_len[8'ha1] = 5'd 9; ac_l_code[8'ha1] = 16'd  506;  // (10,1)
        ac_l_len[8'ha2] = 5'd16; ac_l_code[8'ha2] = 16'd65479;
        ac_l_len[8'ha3] = 5'd16; ac_l_code[8'ha3] = 16'd65480;
        ac_l_len[8'ha4] = 5'd16; ac_l_code[8'ha4] = 16'd65481;
        ac_l_len[8'ha5] = 5'd16; ac_l_code[8'ha5] = 16'd65482;
        ac_l_len[8'ha6] = 5'd16; ac_l_code[8'ha6] = 16'd65483;
        ac_l_len[8'ha7] = 5'd16; ac_l_code[8'ha7] = 16'd65484;
        ac_l_len[8'ha8] = 5'd16; ac_l_code[8'ha8] = 16'd65485;
        ac_l_len[8'ha9] = 5'd16; ac_l_code[8'ha9] = 16'd65486;
        ac_l_len[8'haa] = 5'd16; ac_l_code[8'haa] = 16'd65487;

        ac_l_len[8'hb1] = 5'd10; ac_l_code[8'hb1] = 16'd 1017;  // (11,1)
        ac_l_len[8'hb2] = 5'd16; ac_l_code[8'hb2] = 16'd65488;
        ac_l_len[8'hb3] = 5'd16; ac_l_code[8'hb3] = 16'd65489;
        ac_l_len[8'hb4] = 5'd16; ac_l_code[8'hb4] = 16'd65490;
        ac_l_len[8'hb5] = 5'd16; ac_l_code[8'hb5] = 16'd65491;
        ac_l_len[8'hb6] = 5'd16; ac_l_code[8'hb6] = 16'd65492;
        ac_l_len[8'hb7] = 5'd16; ac_l_code[8'hb7] = 16'd65493;
        ac_l_len[8'hb8] = 5'd16; ac_l_code[8'hb8] = 16'd65494;
        ac_l_len[8'hb9] = 5'd16; ac_l_code[8'hb9] = 16'd65495;
        ac_l_len[8'hba] = 5'd16; ac_l_code[8'hba] = 16'd65496;

        ac_l_len[8'hc1] = 5'd10; ac_l_code[8'hc1] = 16'd 1018;  // (12,1)
        ac_l_len[8'hc2] = 5'd16; ac_l_code[8'hc2] = 16'd65497;
        ac_l_len[8'hc3] = 5'd16; ac_l_code[8'hc3] = 16'd65498;
        ac_l_len[8'hc4] = 5'd16; ac_l_code[8'hc4] = 16'd65499;
        ac_l_len[8'hc5] = 5'd16; ac_l_code[8'hc5] = 16'd65500;
        ac_l_len[8'hc6] = 5'd16; ac_l_code[8'hc6] = 16'd65501;
        ac_l_len[8'hc7] = 5'd16; ac_l_code[8'hc7] = 16'd65502;
        ac_l_len[8'hc8] = 5'd16; ac_l_code[8'hc8] = 16'd65503;
        ac_l_len[8'hc9] = 5'd16; ac_l_code[8'hc9] = 16'd65504;
        ac_l_len[8'hca] = 5'd16; ac_l_code[8'hca] = 16'd65505;

        ac_l_len[8'hd1] = 5'd11; ac_l_code[8'hd1] = 16'd 2040;  // (13,1)
        ac_l_len[8'hd2] = 5'd16; ac_l_code[8'hd2] = 16'd65506;
        ac_l_len[8'hd3] = 5'd16; ac_l_code[8'hd3] = 16'd65507;
        ac_l_len[8'hd4] = 5'd16; ac_l_code[8'hd4] = 16'd65508;
        ac_l_len[8'hd5] = 5'd16; ac_l_code[8'hd5] = 16'd65509;
        ac_l_len[8'hd6] = 5'd16; ac_l_code[8'hd6] = 16'd65510;
        ac_l_len[8'hd7] = 5'd16; ac_l_code[8'hd7] = 16'd65511;
        ac_l_len[8'hd8] = 5'd16; ac_l_code[8'hd8] = 16'd65512;
        ac_l_len[8'hd9] = 5'd16; ac_l_code[8'hd9] = 16'd65513;
        ac_l_len[8'hda] = 5'd16; ac_l_code[8'hda] = 16'd65514;

        ac_l_len[8'he1] = 5'd16; ac_l_code[8'he1] = 16'd65515;  // (14,1)
        ac_l_len[8'he2] = 5'd16; ac_l_code[8'he2] = 16'd65516;
        ac_l_len[8'he3] = 5'd16; ac_l_code[8'he3] = 16'd65517;
        ac_l_len[8'he4] = 5'd16; ac_l_code[8'he4] = 16'd65518;
        ac_l_len[8'he5] = 5'd16; ac_l_code[8'he5] = 16'd65519;
        ac_l_len[8'he6] = 5'd16; ac_l_code[8'he6] = 16'd65520;
        ac_l_len[8'he7] = 5'd16; ac_l_code[8'he7] = 16'd65521;
        ac_l_len[8'he8] = 5'd16; ac_l_code[8'he8] = 16'd65522;
        ac_l_len[8'he9] = 5'd16; ac_l_code[8'he9] = 16'd65523;
        ac_l_len[8'hea] = 5'd16; ac_l_code[8'hea] = 16'd65524;

        ac_l_len[8'hf0] = 5'd11; ac_l_code[8'hf0] = 16'd 2041;  // ZRL
        ac_l_len[8'hf1] = 5'd16; ac_l_code[8'hf1] = 16'd65525;  // (15,1)
        ac_l_len[8'hf2] = 5'd16; ac_l_code[8'hf2] = 16'd65526;
        ac_l_len[8'hf3] = 5'd16; ac_l_code[8'hf3] = 16'd65527;
        ac_l_len[8'hf4] = 5'd16; ac_l_code[8'hf4] = 16'd65528;
        ac_l_len[8'hf5] = 5'd16; ac_l_code[8'hf5] = 16'd65529;
        ac_l_len[8'hf6] = 5'd16; ac_l_code[8'hf6] = 16'd65530;
        ac_l_len[8'hf7] = 5'd16; ac_l_code[8'hf7] = 16'd65531;
        ac_l_len[8'hf8] = 5'd16; ac_l_code[8'hf8] = 16'd65532;
        ac_l_len[8'hf9] = 5'd16; ac_l_code[8'hf9] = 16'd65533;
        ac_l_len[8'hfa] = 5'd16; ac_l_code[8'hfa] = 16'd65534;

        // -----------------------------------------------------------
        // AC Chrominance table (JPEG standard, Table K.6)
        // -----------------------------------------------------------
        for (i = 0; i < 256; i = i + 1) begin
            ac_c_len[i]  = 5'd0;
            ac_c_code[i] = 16'd0;
        end

        ac_c_len[8'h00] = 5'd 2; ac_c_code[8'h00] = 16'd    0;  // EOB
        ac_c_len[8'h01] = 5'd 2; ac_c_code[8'h01] = 16'd    1;  // (0,1)
        ac_c_len[8'h02] = 5'd 3; ac_c_code[8'h02] = 16'd    4;
        ac_c_len[8'h03] = 5'd 4; ac_c_code[8'h03] = 16'd   10;
        ac_c_len[8'h04] = 5'd 5; ac_c_code[8'h04] = 16'd   24;
        ac_c_len[8'h05] = 5'd 5; ac_c_code[8'h05] = 16'd   25;
        ac_c_len[8'h06] = 5'd 6; ac_c_code[8'h06] = 16'd   56;
        ac_c_len[8'h07] = 5'd 7; ac_c_code[8'h07] = 16'd  120;
        ac_c_len[8'h08] = 5'd 9; ac_c_code[8'h08] = 16'd  500;
        ac_c_len[8'h09] = 5'd10; ac_c_code[8'h09] = 16'd 1014;
        ac_c_len[8'h0a] = 5'd11; ac_c_code[8'h0a] = 16'd 2038;

        ac_c_len[8'h11] = 5'd 4; ac_c_code[8'h11] = 16'd   11;  // (1,1)
        ac_c_len[8'h12] = 5'd 6; ac_c_code[8'h12] = 16'd   57;
        ac_c_len[8'h13] = 5'd 8; ac_c_code[8'h13] = 16'd  246;
        ac_c_len[8'h14] = 5'd 9; ac_c_code[8'h14] = 16'd  501;
        ac_c_len[8'h15] = 5'd12; ac_c_code[8'h15] = 16'd 4084;
        ac_c_len[8'h16] = 5'd11; ac_c_code[8'h16] = 16'd 2039;
        ac_c_len[8'h17] = 5'd16; ac_c_code[8'h17] = 16'd65416;
        ac_c_len[8'h18] = 5'd16; ac_c_code[8'h18] = 16'd65417;
        ac_c_len[8'h19] = 5'd16; ac_c_code[8'h19] = 16'd65418;
        ac_c_len[8'h1a] = 5'd16; ac_c_code[8'h1a] = 16'd65419;

        ac_c_len[8'h21] = 5'd 5; ac_c_code[8'h21] = 16'd   26;  // (2,1)
        ac_c_len[8'h22] = 5'd 8; ac_c_code[8'h22] = 16'd  247;
        ac_c_len[8'h23] = 5'd10; ac_c_code[8'h23] = 16'd 1015;
        ac_c_len[8'h24] = 5'd12; ac_c_code[8'h24] = 16'd 4085;
        ac_c_len[8'h25] = 5'd12; ac_c_code[8'h25] = 16'd 4086;
        ac_c_len[8'h26] = 5'd12; ac_c_code[8'h26] = 16'd 4087;
        ac_c_len[8'h27] = 5'd14; ac_c_code[8'h27] = 16'd16352;
        ac_c_len[8'h28] = 5'd15; ac_c_code[8'h28] = 16'd32706;
        ac_c_len[8'h29] = 5'd15; ac_c_code[8'h29] = 16'd32707;
        ac_c_len[8'h2a] = 5'd16; ac_c_code[8'h2a] = 16'd65420;

        ac_c_len[8'h31] = 5'd 5; ac_c_code[8'h31] = 16'd   27;  // (3,1)
        ac_c_len[8'h32] = 5'd 8; ac_c_code[8'h32] = 16'd  248;
        ac_c_len[8'h33] = 5'd10; ac_c_code[8'h33] = 16'd 1016;
        ac_c_len[8'h34] = 5'd16; ac_c_code[8'h34] = 16'd65421;
        ac_c_len[8'h35] = 5'd16; ac_c_code[8'h35] = 16'd65422;
        ac_c_len[8'h36] = 5'd16; ac_c_code[8'h36] = 16'd65423;
        ac_c_len[8'h37] = 5'd16; ac_c_code[8'h37] = 16'd65424;
        ac_c_len[8'h38] = 5'd16; ac_c_code[8'h38] = 16'd65425;
        ac_c_len[8'h39] = 5'd16; ac_c_code[8'h39] = 16'd65426;
        ac_c_len[8'h3a] = 5'd16; ac_c_code[8'h3a] = 16'd65427;

        ac_c_len[8'h41] = 5'd 6; ac_c_code[8'h41] = 16'd   58;  // (4,1)
        ac_c_len[8'h42] = 5'd 9; ac_c_code[8'h42] = 16'd  502;
        ac_c_len[8'h43] = 5'd16; ac_c_code[8'h43] = 16'd65428;
        ac_c_len[8'h44] = 5'd16; ac_c_code[8'h44] = 16'd65429;
        ac_c_len[8'h45] = 5'd16; ac_c_code[8'h45] = 16'd65430;
        ac_c_len[8'h46] = 5'd16; ac_c_code[8'h46] = 16'd65431;
        ac_c_len[8'h47] = 5'd16; ac_c_code[8'h47] = 16'd65432;
        ac_c_len[8'h48] = 5'd16; ac_c_code[8'h48] = 16'd65433;
        ac_c_len[8'h49] = 5'd16; ac_c_code[8'h49] = 16'd65434;
        ac_c_len[8'h4a] = 5'd16; ac_c_code[8'h4a] = 16'd65435;

        ac_c_len[8'h51] = 5'd 6; ac_c_code[8'h51] = 16'd   59;  // (5,1)
        ac_c_len[8'h52] = 5'd10; ac_c_code[8'h52] = 16'd 1017;
        ac_c_len[8'h53] = 5'd16; ac_c_code[8'h53] = 16'd65436;
        ac_c_len[8'h54] = 5'd16; ac_c_code[8'h54] = 16'd65437;
        ac_c_len[8'h55] = 5'd16; ac_c_code[8'h55] = 16'd65438;
        ac_c_len[8'h56] = 5'd16; ac_c_code[8'h56] = 16'd65439;
        ac_c_len[8'h57] = 5'd16; ac_c_code[8'h57] = 16'd65440;
        ac_c_len[8'h58] = 5'd16; ac_c_code[8'h58] = 16'd65441;
        ac_c_len[8'h59] = 5'd16; ac_c_code[8'h59] = 16'd65442;
        ac_c_len[8'h5a] = 5'd16; ac_c_code[8'h5a] = 16'd65443;

        ac_c_len[8'h61] = 5'd 7; ac_c_code[8'h61] = 16'd  121;  // (6,1)
        ac_c_len[8'h62] = 5'd11; ac_c_code[8'h62] = 16'd 2040;
        ac_c_len[8'h63] = 5'd16; ac_c_code[8'h63] = 16'd65444;
        ac_c_len[8'h64] = 5'd16; ac_c_code[8'h64] = 16'd65445;
        ac_c_len[8'h65] = 5'd16; ac_c_code[8'h65] = 16'd65446;
        ac_c_len[8'h66] = 5'd16; ac_c_code[8'h66] = 16'd65447;
        ac_c_len[8'h67] = 5'd16; ac_c_code[8'h67] = 16'd65448;
        ac_c_len[8'h68] = 5'd16; ac_c_code[8'h68] = 16'd65449;
        ac_c_len[8'h69] = 5'd16; ac_c_code[8'h69] = 16'd65450;
        ac_c_len[8'h6a] = 5'd16; ac_c_code[8'h6a] = 16'd65451;

        ac_c_len[8'h71] = 5'd 7; ac_c_code[8'h71] = 16'd  122;  // (7,1)
        ac_c_len[8'h72] = 5'd16; ac_c_code[8'h72] = 16'd65452;
        ac_c_len[8'h73] = 5'd16; ac_c_code[8'h73] = 16'd65453;
        ac_c_len[8'h74] = 5'd16; ac_c_code[8'h74] = 16'd65454;
        ac_c_len[8'h75] = 5'd16; ac_c_code[8'h75] = 16'd65455;
        ac_c_len[8'h76] = 5'd16; ac_c_code[8'h76] = 16'd65456;
        ac_c_len[8'h77] = 5'd16; ac_c_code[8'h77] = 16'd65457;
        ac_c_len[8'h78] = 5'd16; ac_c_code[8'h78] = 16'd65458;
        ac_c_len[8'h79] = 5'd16; ac_c_code[8'h79] = 16'd65459;
        ac_c_len[8'h7a] = 5'd16; ac_c_code[8'h7a] = 16'd65460;

        ac_c_len[8'h81] = 5'd 8; ac_c_code[8'h81] = 16'd  249;  // (8,1)
        ac_c_len[8'h82] = 5'd16; ac_c_code[8'h82] = 16'd65461;
        ac_c_len[8'h83] = 5'd16; ac_c_code[8'h83] = 16'd65462;
        ac_c_len[8'h84] = 5'd16; ac_c_code[8'h84] = 16'd65463;
        ac_c_len[8'h85] = 5'd16; ac_c_code[8'h85] = 16'd65464;
        ac_c_len[8'h86] = 5'd16; ac_c_code[8'h86] = 16'd65465;
        ac_c_len[8'h87] = 5'd16; ac_c_code[8'h87] = 16'd65466;
        ac_c_len[8'h88] = 5'd16; ac_c_code[8'h88] = 16'd65467;
        ac_c_len[8'h89] = 5'd16; ac_c_code[8'h89] = 16'd65468;
        ac_c_len[8'h8a] = 5'd16; ac_c_code[8'h8a] = 16'd65469;

        ac_c_len[8'h91] = 5'd 9; ac_c_code[8'h91] = 16'd  503;  // (9,1)
        ac_c_len[8'h92] = 5'd16; ac_c_code[8'h92] = 16'd65470;
        ac_c_len[8'h93] = 5'd16; ac_c_code[8'h93] = 16'd65471;
        ac_c_len[8'h94] = 5'd16; ac_c_code[8'h94] = 16'd65472;
        ac_c_len[8'h95] = 5'd16; ac_c_code[8'h95] = 16'd65473;
        ac_c_len[8'h96] = 5'd16; ac_c_code[8'h96] = 16'd65474;
        ac_c_len[8'h97] = 5'd16; ac_c_code[8'h97] = 16'd65475;
        ac_c_len[8'h98] = 5'd16; ac_c_code[8'h98] = 16'd65476;
        ac_c_len[8'h99] = 5'd16; ac_c_code[8'h99] = 16'd65477;
        ac_c_len[8'h9a] = 5'd16; ac_c_code[8'h9a] = 16'd65478;

        ac_c_len[8'ha1] = 5'd 9; ac_c_code[8'ha1] = 16'd  504;  // (10,1)
        ac_c_len[8'ha2] = 5'd16; ac_c_code[8'ha2] = 16'd65479;
        ac_c_len[8'ha3] = 5'd16; ac_c_code[8'ha3] = 16'd65480;
        ac_c_len[8'ha4] = 5'd16; ac_c_code[8'ha4] = 16'd65481;
        ac_c_len[8'ha5] = 5'd16; ac_c_code[8'ha5] = 16'd65482;
        ac_c_len[8'ha6] = 5'd16; ac_c_code[8'ha6] = 16'd65483;
        ac_c_len[8'ha7] = 5'd16; ac_c_code[8'ha7] = 16'd65484;
        ac_c_len[8'ha8] = 5'd16; ac_c_code[8'ha8] = 16'd65485;
        ac_c_len[8'ha9] = 5'd16; ac_c_code[8'ha9] = 16'd65486;
        ac_c_len[8'haa] = 5'd16; ac_c_code[8'haa] = 16'd65487;

        ac_c_len[8'hb1] = 5'd 9; ac_c_code[8'hb1] = 16'd  505;  // (11,1)
        ac_c_len[8'hb2] = 5'd16; ac_c_code[8'hb2] = 16'd65488;
        ac_c_len[8'hb3] = 5'd16; ac_c_code[8'hb3] = 16'd65489;
        ac_c_len[8'hb4] = 5'd16; ac_c_code[8'hb4] = 16'd65490;
        ac_c_len[8'hb5] = 5'd16; ac_c_code[8'hb5] = 16'd65491;
        ac_c_len[8'hb6] = 5'd16; ac_c_code[8'hb6] = 16'd65492;
        ac_c_len[8'hb7] = 5'd16; ac_c_code[8'hb7] = 16'd65493;
        ac_c_len[8'hb8] = 5'd16; ac_c_code[8'hb8] = 16'd65494;
        ac_c_len[8'hb9] = 5'd16; ac_c_code[8'hb9] = 16'd65495;
        ac_c_len[8'hba] = 5'd16; ac_c_code[8'hba] = 16'd65496;

        ac_c_len[8'hc1] = 5'd 9; ac_c_code[8'hc1] = 16'd  506;  // (12,1)
        ac_c_len[8'hc2] = 5'd16; ac_c_code[8'hc2] = 16'd65497;
        ac_c_len[8'hc3] = 5'd16; ac_c_code[8'hc3] = 16'd65498;
        ac_c_len[8'hc4] = 5'd16; ac_c_code[8'hc4] = 16'd65499;
        ac_c_len[8'hc5] = 5'd16; ac_c_code[8'hc5] = 16'd65500;
        ac_c_len[8'hc6] = 5'd16; ac_c_code[8'hc6] = 16'd65501;
        ac_c_len[8'hc7] = 5'd16; ac_c_code[8'hc7] = 16'd65502;
        ac_c_len[8'hc8] = 5'd16; ac_c_code[8'hc8] = 16'd65503;
        ac_c_len[8'hc9] = 5'd16; ac_c_code[8'hc9] = 16'd65504;
        ac_c_len[8'hca] = 5'd16; ac_c_code[8'hca] = 16'd65505;

        ac_c_len[8'hd1] = 5'd10; ac_c_code[8'hd1] = 16'd 1018;  // (13,1)
        ac_c_len[8'hd2] = 5'd16; ac_c_code[8'hd2] = 16'd65506;
        ac_c_len[8'hd3] = 5'd16; ac_c_code[8'hd3] = 16'd65507;
        ac_c_len[8'hd4] = 5'd16; ac_c_code[8'hd4] = 16'd65508;
        ac_c_len[8'hd5] = 5'd16; ac_c_code[8'hd5] = 16'd65509;
        ac_c_len[8'hd6] = 5'd16; ac_c_code[8'hd6] = 16'd65510;
        ac_c_len[8'hd7] = 5'd16; ac_c_code[8'hd7] = 16'd65511;
        ac_c_len[8'hd8] = 5'd16; ac_c_code[8'hd8] = 16'd65512;
        ac_c_len[8'hd9] = 5'd16; ac_c_code[8'hd9] = 16'd65513;
        ac_c_len[8'hda] = 5'd16; ac_c_code[8'hda] = 16'd65514;

        ac_c_len[8'he1] = 5'd16; ac_c_code[8'he1] = 16'd65515;  // (14,1)
        ac_c_len[8'he2] = 5'd16; ac_c_code[8'he2] = 16'd65516;
        ac_c_len[8'he3] = 5'd16; ac_c_code[8'he3] = 16'd65517;
        ac_c_len[8'he4] = 5'd16; ac_c_code[8'he4] = 16'd65518;
        ac_c_len[8'he5] = 5'd16; ac_c_code[8'he5] = 16'd65519;
        ac_c_len[8'he6] = 5'd16; ac_c_code[8'he6] = 16'd65520;
        ac_c_len[8'he7] = 5'd16; ac_c_code[8'he7] = 16'd65521;
        ac_c_len[8'he8] = 5'd16; ac_c_code[8'he8] = 16'd65522;
        ac_c_len[8'he9] = 5'd16; ac_c_code[8'he9] = 16'd65523;
        ac_c_len[8'hea] = 5'd16; ac_c_code[8'hea] = 16'd65524;

        ac_c_len[8'hf0] = 5'd11; ac_c_code[8'hf0] = 16'd 2041;  // ZRL
        ac_c_len[8'hf1] = 5'd16; ac_c_code[8'hf1] = 16'd65525;  // (15,1)
        ac_c_len[8'hf2] = 5'd16; ac_c_code[8'hf2] = 16'd65526;
        ac_c_len[8'hf3] = 5'd16; ac_c_code[8'hf3] = 16'd65527;
        ac_c_len[8'hf4] = 5'd16; ac_c_code[8'hf4] = 16'd65528;
        ac_c_len[8'hf5] = 5'd16; ac_c_code[8'hf5] = 16'd65529;
        ac_c_len[8'hf6] = 5'd16; ac_c_code[8'hf6] = 16'd65530;
        ac_c_len[8'hf7] = 5'd16; ac_c_code[8'hf7] = 16'd65531;
        ac_c_len[8'hf8] = 5'd16; ac_c_code[8'hf8] = 16'd65532;
        ac_c_len[8'hf9] = 5'd16; ac_c_code[8'hf9] = 16'd65533;
        ac_c_len[8'hfa] = 5'd16; ac_c_code[8'hfa] = 16'd65534;
    end

endmodule
