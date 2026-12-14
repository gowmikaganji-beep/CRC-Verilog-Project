`timescale 1ns / 1ps
//==============================================================================
// crc_top_tb.v  -  SIMULATION-ONLY test of the whole board interface
//
// Drives the switches and buttons of crc_top exactly like a person would,
// including contact bounce, and decodes the multiplexed seven-segment display
// back into a 16-bit number.  DEBOUNCE_MS is shortened to 1 ms to keep the
// simulation fast (the real design uses 10 ms).
//==============================================================================
module crc_top_tb;

    reg         clk = 1'b0;
    always #5 clk = ~clk;

    reg  [15:0] sw   = 16'h0000;
    reg         btnC = 0, btnU = 0, btnL = 0, btnR = 0, btnD = 0;
    wire [15:0] led;
    wire [6:0]  seg;
    wire        dp;
    wire [3:0]  an;

    crc_top #(.DEBOUNCE_MS(1)) dut (
        .clk(clk), .sw(sw), .btnC(btnC), .btnU(btnU), .btnL(btnL), .btnR(btnR), .btnD(btnD),
        .led(led), .seg(seg), .dp(dp), .an(an));

    integer pass_cnt = 0, fail_cnt = 0;
    integer gen_pulses = 0;
    always @(posedge clk) if (dut.gen_crc_valid) gen_pulses = gen_pulses + 1;

    // ---- seven-segment decoder (active-low segments, inverse of the RTL table) ----
    function [3:0] seg2hex;
        input [6:0] s;
        begin
            case (s)
                7'b1000000: seg2hex = 4'h0;  7'b1111001: seg2hex = 4'h1;
                7'b0100100: seg2hex = 4'h2;  7'b0110000: seg2hex = 4'h3;
                7'b0011001: seg2hex = 4'h4;  7'b0010010: seg2hex = 4'h5;
                7'b0000010: seg2hex = 4'h6;  7'b1111000: seg2hex = 4'h7;
                7'b0000000: seg2hex = 4'h8;  7'b0010000: seg2hex = 4'h9;
                7'b0001000: seg2hex = 4'hA;  7'b0000011: seg2hex = 4'hB;
                7'b1000110: seg2hex = 4'hC;  7'b0100001: seg2hex = 4'hD;
                7'b0000110: seg2hex = 4'hE;  7'b0001110: seg2hex = 4'hF;
                default:    seg2hex = 4'hX;
            endcase
        end
    endfunction

    task read_display;                       // samples all four digits as the hardware multiplexes them
        output [15:0] v;
        integer n;
        reg [3:0] want;
        begin
            v = 16'h0000;
            for (n = 0; n < 4; n = n + 1) begin
                want = ~(4'b0001 << n);      // an[n] low
                @(posedge clk);
                while (an !== want) @(posedge clk);
                #1 v[4*n +: 4] = seg2hex(seg);
            end
        end
    endtask

    // ---- human-like button press: bounce on press, hold, bounce on release ----------
    reg [4:0] last_mask = 5'b0;

    task press;
        input [4:0]   mask;                  // {btnD,btnR,btnL,btnU,btnC}
        input integer hold_ns;
        integer i;
        begin
            last_mask = mask;
            for (i = 0; i < 5; i = i + 1) begin   // contact bounce on press
                {btnD,btnR,btnL,btnU,btnC} = mask;  #3000;
                {btnD,btnR,btnL,btnU,btnC} = 5'b0;  #2000;
            end
            {btnD,btnR,btnL,btnU,btnC} = mask;  #(hold_ns);
        end
    endtask

    task release_all;
        integer i;
        begin
            for (i = 0; i < 5; i = i + 1) begin   // contact bounce on release
                {btnD,btnR,btnL,btnU,btnC} = 5'b0;  #2000;
                {btnD,btnR,btnL,btnU,btnC} = last_mask;  #1000;
            end
            {btnD,btnR,btnL,btnU,btnC} = 5'b0;
            #2_000_000;                            // > debounce time so the level is low again
        end
    endtask

    task expect16;
        input [255:0] name;
        input [15:0]  expected;
        input [15:0]  actual;
        begin
            if (expected === actual) begin
                pass_cnt = pass_cnt + 1;
                $display("  [PASS] %0s expected=%h actual=%h", name, expected, actual);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("  [FAIL] %0s expected=%h actual=%h", name, expected, actual);
            end
        end
    endtask

    reg [15:0] shown;

    initial begin
        $display("Board-level test of crc_top (buttons, switches, LEDs, 7-segment)");
        #1000;
        press(5'b10000, 3_000_000);  release_all;      // btnD = reset
        read_display(shown);
        expect16("after reset: display", 16'h0000, shown);

        // ---- Example 1: generate CRC of AA ------------------------------------------
        $display("\nExample 1: sw=00AA, press btnC (GENERATE)");
        sw = 16'h00AA;
        press(5'b00001, 8_000_000);  release_all;     // held 8 ms: must trigger ONCE
        read_display(shown);
        expect16("display = CRC",            16'h03FC, shown);
        expect16("led[13] CRC ready",        16'h0001, {15'b0, led[13]});
        expect16("led[12] check done",       16'h0000, {15'b0, led[12]});
        expect16("generator fired once",     16'd1,    gen_pulses[15:0]);

        // ---- Example 2: good frame ------------------------------------------------
        $display("\nExample 2: press btnU (CHECK), no error injected");
        press(5'b00010, 3_000_000);  release_all; // btnU = bit 1
        read_display(shown);
        expect16("display = remainder",      16'h0000, shown);
        expect16("led[15] VALID",            16'h0001, {15'b0, led[15]});
        expect16("led[14] ERROR",            16'h0000, {15'b0, led[14]});

        // ---- Example 3: data bit 3 flipped -------------------------------------------
        $display("\nExample 3: error armed on data bit 3 (sw15=1, sw14=0, sw13:10=0011)");
        sw = 16'h0000 | (1<<15) | (3<<10) | 16'h00AA;
        press(5'b00010, 3_000_000);  release_all;
        read_display(shown);
        expect16("remainder nonzero",        16'h0001, {15'b0, (shown != 16'h0000)});
        expect16("led[14] ERROR",            16'h0001, {15'b0, led[14]});
        expect16("led[15] VALID",            16'h0000, {15'b0, led[15]});
        expect16("led[11] data-error armed", 16'h0001, {15'b0, led[11]});
        expect16("led[7:0] received data A2",16'h00A2, {8'b0, led[7:0]});
        press(5'b01000, 3_000_000);  read_display(shown);  release_all;   // hold btnR
        expect16("btnR view {rx,tx}",        16'hA2AA, shown);

        // ---- Example 4: CRC bit 5 flipped ---------------------------------------------
        $display("\nExample 4: error armed on CRC bit 5 (sw15=1, sw14=1, sw13:10=0101)");
        sw = 16'h0000 | (1<<15) | (1<<14) | (5<<10) | 16'h00AA;
        press(5'b00010, 3_000_000);  release_all;
        expect16("led[14] ERROR",            16'h0001, {15'b0, led[14]});
        expect16("led[10] CRC-error armed",  16'h0001, {15'b0, led[10]});
        press(5'b00100, 3_000_000);  read_display(shown);  release_all;   // hold btnL
        expect16("btnL view received CRC",   16'h03DC, shown);

        // ---- Example 5: switches changed after GENERATE must not matter ----------------
        $display("\nExample 5: clear error switches and change message switches, press btnU");
        sw = 16'h0012;
        press(5'b00010, 3_000_000);  release_all;
        read_display(shown);
        expect16("display = remainder",      16'h0000, shown);
        expect16("led[15] VALID",            16'h0001, {15'b0, led[15]});
        expect16("led[7:0] still AA",        16'h00AA, {8'b0, led[7:0]});

        // ---- Example 6: new message 55 -------------------------------------------------
        $display("\nExample 6: sw=0055, press btnC");
        sw = 16'h0055;
        press(5'b00001, 3_000_000);  release_all;
        read_display(shown);
        expect16("display = CRC of 55",      16'h01FE, shown);
        expect16("led[12] cleared",          16'h0000, {15'b0, led[12]});

        // ---- Example 7: btnU before any generate is ignored -------------------------------
        $display("\nExample 7: reset, then btnU with nothing generated");
        press(5'b10000, 3_000_000);  release_all;
        press(5'b00010, 3_000_000);  release_all;
        expect16("led[12] stays 0",          16'h0000, {15'b0, led[12]});
        expect16("led[15] stays 0",          16'h0000, {15'b0, led[15]});

        $display("\n==============================================================");
        if (fail_cnt == 0) $display(" TOP-LEVEL TEST PASSED (%0d checks)", pass_cnt);
        else               $display(" TOP-LEVEL TEST FAILED: %0d failed, %0d passed", fail_cnt, pass_cnt);
        $display("==============================================================");
        $finish;
    end

    initial begin #400_000_000; $display("TIMEOUT"); $finish; end
endmodule
