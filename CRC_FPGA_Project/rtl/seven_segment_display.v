`timescale 1ns / 1ps
//==============================================================================
// seven_segment_display.v  -  4-digit hex driver for the Basys 3 display
//
// The four digits share one set of segment lines, so they are lit one at a time
// and cycled quickly (about 190 Hz for the whole display); the eye sees all
// four lit.  Both anodes (an) and segments (seg) are ACTIVE LOW on Basys 3.
// seg[0]=CA(a) ... seg[6]=CG(g).   an[0] is the RIGHT-most digit.
//==============================================================================
module seven_segment_display (
    input  wire        clk,        // 100 MHz
    input  wire [15:0] value,      // value[3:0] -> right-most digit
    output reg  [6:0]  seg,        // {g,f,e,d,c,b,a}, active low
    output reg  [3:0]  an,         // active low
    output wire        dp          // decimal point, kept off
);
    reg [17:0] refresh_cnt = 18'd0;
    always @(posedge clk) refresh_cnt <= refresh_cnt + 1'b1;

    wire [1:0] sel = refresh_cnt[17:16];   // each digit lit ~1.3 ms in turn

    reg [3:0] nibble;
    always @(*) begin
        case (sel)
            2'd0: begin an = 4'b1110; nibble = value[3:0];   end
            2'd1: begin an = 4'b1101; nibble = value[7:4];   end
            2'd2: begin an = 4'b1011; nibble = value[11:8];  end
            default: begin an = 4'b0111; nibble = value[15:12]; end
        endcase
    end

    always @(*) begin
        case (nibble)
            4'h0: seg = 7'b1000000;
            4'h1: seg = 7'b1111001;
            4'h2: seg = 7'b0100100;
            4'h3: seg = 7'b0110000;
            4'h4: seg = 7'b0011001;
            4'h5: seg = 7'b0010010;
            4'h6: seg = 7'b0000010;
            4'h7: seg = 7'b1111000;
            4'h8: seg = 7'b0000000;
            4'h9: seg = 7'b0010000;
            4'hA: seg = 7'b0001000;
            4'hB: seg = 7'b0000011;
            4'hC: seg = 7'b1000110;
            4'hD: seg = 7'b0100001;
            4'hE: seg = 7'b0000110;
            default: seg = 7'b0001110;   // F
        endcase
    end

    assign dp = 1'b1;   // decimal point off (active low)
endmodule
