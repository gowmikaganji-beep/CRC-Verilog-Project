`timescale 1ns / 1ps
//==============================================================================
// crc_checker.v  -  Parameterised CRC checker (modelled on Lattice RD1105)
//
// Port names follow the Lattice reference design: clk, rst, check_ena,
// data_crc_input, crc_checkout.  data_crc_input is the received frame
// {data, crc} (data in the upper bits).  rst is async, active high.
//
// Principle: pass the whole frame (message followed by its CRC) through the
// same modulo-2 division.  Remainder (crc_checkout) == 0  ->  no error detected.
// RD1105 example: 24'hAA03FC  ->  crc_checkout = 16'h0000.
//
// With CRC_TRANSPOSE / CRC_COMPLEMENT set, the CRC field of the frame is first
// converted back to its raw form, so a good frame still gives 0.  (RD1105 only
// documents the default configuration; this extension is our own design choice.)
//==============================================================================
module crc_checker #(
    parameter INPUT_DATA_WIDTH      = 8,
    parameter CRC_WIDTH             = 16,
    parameter [CRC_WIDTH-1:0] POLYNOMIAL = 16'h8005,
    parameter INPUT_DATA_TRANSPOSE  = 0,
    parameter CRC_TRANSPOSE         = 0,
    parameter INPUT_DATA_COMPLEMENT = 0,
    parameter CRC_COMPLEMENT        = 0
)(
    input  wire                                   clk,
    input  wire                                   rst,        // async, active high
    input  wire                                   check_ena,  // 1-cycle strobe
    input  wire [INPUT_DATA_WIDTH+CRC_WIDTH-1:0]  data_crc_input,
    output reg  [CRC_WIDTH-1:0]                   crc_checkout, // remainder, 0 = good
    output reg                                    check_done,   // 1 cycle after check_ena
    output wire                                   frame_valid,  // remainder == 0
    output wire                                   frame_error   // remainder != 0
);

    // ---- split the frame -----------------------------------------------------
    wire [INPUT_DATA_WIDTH-1:0] rx_data = data_crc_input[INPUT_DATA_WIDTH+CRC_WIDTH-1 : CRC_WIDTH];
    wire [CRC_WIDTH-1:0]        rx_crc  = data_crc_input[CRC_WIDTH-1 : 0];

    function [INPUT_DATA_WIDTH-1:0] reverse_data;
        input [INPUT_DATA_WIDTH-1:0] d;
        integer k;
        begin
            for (k = 0; k < INPUT_DATA_WIDTH; k = k + 1)
                reverse_data[k] = d[INPUT_DATA_WIDTH-1-k];
        end
    endfunction

    function [CRC_WIDTH-1:0] reverse_crc;
        input [CRC_WIDTH-1:0] c;
        integer k;
        begin
            for (k = 0; k < CRC_WIDTH; k = k + 1)
                reverse_crc[k] = c[CRC_WIDTH-1-k];
        end
    endfunction

    // ---- divide the message bits, then the CRC bits, by the polynomial -------
    function [CRC_WIDTH-1:0] divide_frame;
        input [INPUT_DATA_WIDTH-1:0] d;
        input [CRC_WIDTH-1:0]        c;
        integer k;
        reg                  fb;
        reg [CRC_WIDTH-1:0]  r;
        begin
            r = {CRC_WIDTH{1'b0}};
            for (k = INPUT_DATA_WIDTH-1; k >= 0; k = k - 1) begin   // message bits
                fb = r[CRC_WIDTH-1] ^ d[k];
                r  = {r[CRC_WIDTH-2:0], 1'b0};
                if (fb) r = r ^ POLYNOMIAL;
            end
            for (k = CRC_WIDTH-1; k >= 0; k = k - 1) begin          // CRC bits
                fb = r[CRC_WIDTH-1] ^ c[k];
                r  = {r[CRC_WIDTH-2:0], 1'b0};
                if (fb) r = r ^ POLYNOMIAL;
            end
            divide_frame = r;
        end
    endfunction

    // ---- same input pre-processing as the generator --------------------------
    wire [INPUT_DATA_WIDTH-1:0] data_t = (INPUT_DATA_TRANSPOSE  != 0) ? reverse_data(rx_data) : rx_data;
    wire [INPUT_DATA_WIDTH-1:0] data_c = (INPUT_DATA_COMPLEMENT != 0) ? ~data_t : data_t;

    // ---- undo the generator's output post-processing on the received CRC -----
    wire [CRC_WIDTH-1:0] crc_u = (CRC_COMPLEMENT != 0) ? ~rx_crc : rx_crc;
    wire [CRC_WIDTH-1:0] crc_r = (CRC_TRANSPOSE  != 0) ? reverse_crc(crc_u) : crc_u;

    wire [CRC_WIDTH-1:0] remainder = divide_frame(data_c, crc_r);

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            crc_checkout <= {CRC_WIDTH{1'b0}};
            check_done   <= 1'b0;
        end else begin
            check_done <= check_ena;
            if (check_ena)
                crc_checkout <= remainder;
        end
    end

    // Only meaningful after check_done has pulsed at least once.
    assign frame_valid = (crc_checkout == {CRC_WIDTH{1'b0}});
    assign frame_error = ~frame_valid;

endmodule
