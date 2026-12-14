`timescale 1ns / 1ps
//==============================================================================
// crc_generator.v  -  Parameterised CRC generator (modelled on Lattice RD1105)
//
// Port names follow the Lattice reference design: clk, rst, data_ena,
// input_data, crc.  rst is ASYNCHRONOUS and ACTIVE-HIGH (as in RD1105).
//
// Maths (see README section 9): the message is followed by CRC_WIDTH zero bits
// and divided, modulo-2, by the generator polynomial.  The remainder is the CRC.
// With POLYNOMIAL = 16'h8005 (full polynomial 1_1000_0000_0000_0101) and
// input 8'hAA the result is 16'h03FC, exactly as in the Lattice document.
//
// WHY this implementation: dividing "message + n zeros" by the polynomial is
// identical to the classic shift-register form below (shift left; if the bit
// that falls out XOR the incoming message bit is 1, XOR in the polynomial).
// The register form needs no n-zero padding and synthesises to a small XOR tree.
//==============================================================================
module crc_generator #(
    parameter INPUT_DATA_WIDTH      = 8,
    parameter CRC_WIDTH             = 16,
    parameter [CRC_WIDTH-1:0] POLYNOMIAL = 16'h8005, // MSB (x^CRC_WIDTH) is implicit
    parameter INPUT_DATA_TRANSPOSE  = 0,   // 1 = bit-reverse input data first
    parameter CRC_TRANSPOSE         = 0,   // 1 = bit-reverse CRC result
    parameter INPUT_DATA_COMPLEMENT = 0,   // 1 = invert input data first
    parameter CRC_COMPLEMENT        = 0    // 1 = invert CRC result
)(
    input  wire                        clk,
    input  wire                        rst,        // async, active high
    input  wire                        data_ena,   // 1-cycle strobe: compute now
    input  wire [INPUT_DATA_WIDTH-1:0] input_data,
    output reg  [CRC_WIDTH-1:0]        crc,        // registered CRC result
    output reg                         crc_valid   // 1 cycle after data_ena
);

    // ---- helper: reverse the bit order of the input word --------------------
    function [INPUT_DATA_WIDTH-1:0] reverse_data;
        input [INPUT_DATA_WIDTH-1:0] d;
        integer k;
        begin
            for (k = 0; k < INPUT_DATA_WIDTH; k = k + 1)
                reverse_data[k] = d[INPUT_DATA_WIDTH-1-k];
        end
    endfunction

    // ---- helper: reverse the bit order of the CRC word ----------------------
    function [CRC_WIDTH-1:0] reverse_crc;
        input [CRC_WIDTH-1:0] c;
        integer k;
        begin
            for (k = 0; k < CRC_WIDTH; k = k + 1)
                reverse_crc[k] = c[CRC_WIDTH-1-k];
        end
    endfunction

    // ---- modulo-2 division, MSB first, register starts at 0 -----------------
    function [CRC_WIDTH-1:0] divide;
        input [INPUT_DATA_WIDTH-1:0] d;
        integer k;
        reg                  fb;
        reg [CRC_WIDTH-1:0]  r;
        begin
            r = {CRC_WIDTH{1'b0}};
            for (k = INPUT_DATA_WIDTH-1; k >= 0; k = k - 1) begin
                fb = r[CRC_WIDTH-1] ^ d[k];        // bit leaving ^ new data bit
                r  = {r[CRC_WIDTH-2:0], 1'b0};     // shift left by one
                if (fb) r = r ^ POLYNOMIAL;        // "subtract" polynomial (XOR)
            end
            divide = r;
        end
    endfunction

    // ---- pre-processing, division, post-processing (all combinational) ------
    wire [INPUT_DATA_WIDTH-1:0] data_t = (INPUT_DATA_TRANSPOSE  != 0) ? reverse_data(input_data) : input_data;
    wire [INPUT_DATA_WIDTH-1:0] data_c = (INPUT_DATA_COMPLEMENT != 0) ? ~data_t : data_t;
    wire [CRC_WIDTH-1:0]        crc_raw = divide(data_c);
    wire [CRC_WIDTH-1:0]        crc_t   = (CRC_TRANSPOSE  != 0) ? reverse_crc(crc_raw) : crc_raw;
    wire [CRC_WIDTH-1:0]        crc_c   = (CRC_COMPLEMENT != 0) ? ~crc_t : crc_t;

    // ---- output register: result is captured when data_ena is high ----------
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            crc       <= {CRC_WIDTH{1'b0}};
            crc_valid <= 1'b0;
        end else begin
            crc_valid <= data_ena;
            if (data_ena)
                crc <= crc_c;
        end
    end

endmodule
