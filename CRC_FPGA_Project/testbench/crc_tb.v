`timescale 1ns / 1ps
//==============================================================================
// crc_tb.v  -  SIMULATION-ONLY self-checking testbench (not synthesisable)
//
// Tests crc_generator and crc_checker (RD1105 default configuration) and a
// second pair configured with ALL four transpose/complement options on.
// A golden model written with a DIFFERENT algorithm (XOR the byte into the top
// of a 16-bit register, then 8 shift/XOR steps) cross-checks the RTL.
//==============================================================================
module crc_tb;

    reg clk = 1'b0;
    always #5 clk = ~clk;                         // 100 MHz

    reg rst = 1'b1;

    // ---- DUT pair 1: default configuration ----------------------------------
    reg         gen_ena = 1'b0;
    reg  [7:0]  gen_in  = 8'h00;
    wire [15:0] gen_crc;
    wire        gen_valid;

    reg         chk_ena = 1'b0;
    reg  [23:0] chk_in  = 24'h000000;
    wire [15:0] chk_out;
    wire        chk_done, frame_valid, frame_error;

    crc_generator u_gen (.clk(clk), .rst(rst), .data_ena(gen_ena), .input_data(gen_in),
                         .crc(gen_crc), .crc_valid(gen_valid));
    crc_checker   u_chk (.clk(clk), .rst(rst), .check_ena(chk_ena), .data_crc_input(chk_in),
                         .crc_checkout(chk_out), .check_done(chk_done),
                         .frame_valid(frame_valid), .frame_error(frame_error));

    // ---- DUT pair 2: all options enabled -------------------------------------
    wire [15:0] gen2_crc;
    wire        gen2_valid;
    wire [15:0] chk2_out;
    wire        chk2_done, frame2_valid, frame2_error;

    crc_generator #(.INPUT_DATA_TRANSPOSE(1), .CRC_TRANSPOSE(1),
                    .INPUT_DATA_COMPLEMENT(1), .CRC_COMPLEMENT(1))
        u_gen2 (.clk(clk), .rst(rst), .data_ena(gen_ena), .input_data(gen_in),
                .crc(gen2_crc), .crc_valid(gen2_valid));
    crc_checker   #(.INPUT_DATA_TRANSPOSE(1), .CRC_TRANSPOSE(1),
                    .INPUT_DATA_COMPLEMENT(1), .CRC_COMPLEMENT(1))
        u_chk2 (.clk(clk), .rst(rst), .check_ena(chk_ena), .data_crc_input(chk_in),
                .crc_checkout(chk2_out), .check_done(chk2_done),
                .frame_valid(frame2_valid), .frame_error(frame2_error));

    // ---- golden models (independent algorithm) --------------------------------
    function [15:0] golden_crc16;                 // CRC-16, poly 8005, init 0, MSB first
        input [7:0] d;
        reg [15:0] r;
        integer i;
        begin
            r = {d, 8'h00};
            for (i = 0; i < 8; i = i + 1)
                r = r[15] ? ((r << 1) ^ 16'h8005) : (r << 1);
            golden_crc16 = r;
        end
    endfunction

    function [7:0] rev8; input [7:0] d; integer i;
        begin for (i = 0; i < 8; i = i + 1) rev8[i] = d[7-i]; end
    endfunction
    function [15:0] rev16; input [15:0] d; integer i;
        begin for (i = 0; i < 16; i = i + 1) rev16[i] = d[15-i]; end
    endfunction

    // ---- bookkeeping ------------------------------------------------------------
    integer pass_cnt = 0, fail_cnt = 0;

    task report;                                   // prints one PASS/FAIL line
        input [319:0] name;
        input [23:0]  inputs;
        input [15:0]  expected;
        input [15:0]  actual;
        begin
            if (expected === actual) begin
                pass_cnt = pass_cnt + 1;
                $display("  [PASS] %0s | input=%h expected=%h actual=%h", name, inputs, expected, actual);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("  [FAIL] %0s | input=%h expected=%h actual=%h", name, inputs, expected, actual);
            end
        end
    endtask

    // ---- bus-functional tasks -----------------------------------------------------
    task do_generate;
        input  [7:0]  d;
        output [15:0] c;
        begin
            @(negedge clk); gen_in = d; gen_ena = 1'b1;
            @(negedge clk); gen_ena = 1'b0;        // result registered at the posedge between
            c = gen_crc;
        end
    endtask

    task do_check;
        input  [7:0]  d;
        input  [15:0] c;
        output [15:0] rem;
        begin
            @(negedge clk); chk_in = {d, c}; chk_ena = 1'b1;
            @(negedge clk); chk_ena = 1'b0;
            rem = chk_out;
        end
    endtask

    // ---- test variables ---------------------------------------------------------------
    reg  [15:0] crc_v, rem_v, crc2_v, exp2;
    reg  [7:0]  d2;
    integer     n, b, missed, total_err;

    initial begin
        $display("==============================================================");
        $display(" CRC generator / checker testbench  (poly 0x8005, 8-bit data)");
        $display("==============================================================");
        repeat (3) @(negedge clk);
        rst = 1'b0;
        repeat (2) @(negedge clk);

        // ---------------- Test 1 -----------------------------------------------------
        $display("\nTest 1: CRC of 8'hAA (Lattice RD1105 example), expected 16'h03FC");
        do_generate(8'hAA, crc_v);
        report("T1 generator AA", {16'h0000, 8'hAA}, 16'h03FC, crc_v);

        // ---------------- Test 2 -----------------------------------------------------
        $display("\nTest 2: checker on the good frame {AA,03FC}, expected remainder 0000");
        do_check(8'hAA, crc_v, rem_v);
        report("T2 checker good frame", {8'hAA, crc_v}, 16'h0000, rem_v);
        report("T2 frame_valid flag  ", {8'hAA, crc_v}, 16'h0001, {15'b0, frame_valid});
        report("T2 frame_error flag  ", {8'hAA, crc_v}, 16'h0000, {15'b0, frame_error});

        // ---------------- Test 3 -----------------------------------------------------
        $display("\nTest 3: flip data bit 0 (AA -> AB), checker must report an error");
        do_check(8'hAA ^ 8'h01, crc_v, rem_v);
        report("T3 remainder nonzero ", {8'hAB, crc_v}, 16'h0001, {15'b0, (rem_v != 16'h0000)});
        report("T3 frame_error flag  ", {8'hAB, crc_v}, 16'h0001, {15'b0, frame_error});
        $display("        (actual remainder = %h)", rem_v);

        // ---------------- Test 4 -----------------------------------------------------
        $display("\nTest 4: flip CRC bit 0 (03FC -> 03FD), checker must report an error");
        do_check(8'hAA, crc_v ^ 16'h0001, rem_v);
        report("T4 remainder nonzero ", {8'hAA, 16'h03FD}, 16'h0001, {15'b0, (rem_v != 16'h0000)});
        report("T4 frame_error flag  ", {8'hAA, 16'h03FD}, 16'h0001, {15'b0, frame_error});
        $display("        (actual remainder = %h)", rem_v);

        // ---------------- Test 5 -----------------------------------------------------
        $display("\nTest 5: additional patterns (RTL vs golden model, then checker on each)");
        begin : t5
            reg [7:0] pats [0:4];
            integer k;
            pats[0] = 8'h00; pats[1] = 8'hFF; pats[2] = 8'h55; pats[3] = 8'hA5; pats[4] = 8'hAA;
            for (k = 0; k < 5; k = k + 1) begin
                do_generate(pats[k], crc_v);
                report("T5 generator        ", {16'h0000, pats[k]}, golden_crc16(pats[k]), crc_v);
                do_check(pats[k], crc_v, rem_v);
                report("T5 checker good     ", {pats[k], crc_v}, 16'h0000, rem_v);
            end
        end

        // ---------------- Test 6: exhaustive ---------------------------------------------
        $display("\nTest 6: exhaustive - all 256 messages, all 8 data-bit and 16 CRC-bit single-bit errors");
        missed = 0; total_err = 0;
        for (n = 0; n < 256; n = n + 1) begin
            do_generate(n[7:0], crc_v);
            if (crc_v !== golden_crc16(n[7:0])) begin
                fail_cnt = fail_cnt + 1;
                $display("  [FAIL] generator mismatch for %h: got %h exp %h", n[7:0], crc_v, golden_crc16(n[7:0]));
            end
            do_check(n[7:0], crc_v, rem_v);
            if (rem_v !== 16'h0000) begin
                fail_cnt = fail_cnt + 1;
                $display("  [FAIL] good frame rejected for %h", n[7:0]);
            end
            for (b = 0; b < 8; b = b + 1) begin
                do_check(n[7:0] ^ (8'h01 << b), crc_v, rem_v);
                total_err = total_err + 1;
                if (rem_v === 16'h0000) missed = missed + 1;
            end
            for (b = 0; b < 16; b = b + 1) begin
                do_check(n[7:0], crc_v ^ (16'h0001 << b), rem_v);
                total_err = total_err + 1;
                if (rem_v === 16'h0000) missed = missed + 1;
            end
        end
        report("T6 undetected single-bit errors", 24'd0, 16'd0, missed[15:0]);
        $display("        (%0d single-bit errors injected, %0d missed)", total_err, missed);

        // ---------------- Test 7: transpose/complement options ---------------------------
        $display("\nTest 7: all options on (transpose + complement, data and CRC) - 256 messages");
        missed = 0;
        for (n = 0; n < 256; n = n + 1) begin
            d2   = ~rev8(n[7:0]);                       // input transpose then complement
            exp2 = ~rev16(golden_crc16(d2));            // CRC transpose then complement
            do_generate(n[7:0], crc2_v);
            crc_v = gen2_crc;
            if (crc_v !== exp2) begin
                fail_cnt = fail_cnt + 1;
                $display("  [FAIL] options-on generator %h: got %h exp %h", n[7:0], crc_v, exp2);
            end
            do_check(n[7:0], crc_v, rem_v);             // good frame -> chk2 must give 0
            if (chk2_out !== 16'h0000) begin
                fail_cnt = fail_cnt + 1;
                $display("  [FAIL] options-on checker rejected good frame %h", n[7:0]);
            end
            do_check(n[7:0] ^ 8'h10, crc_v, rem_v);     // corrupted -> must be nonzero
            if (chk2_out === 16'h0000) missed = missed + 1;
        end
        report("T7 undetected errors (options on)", 24'd0, 16'd0, missed[15:0]);

        // ---------------- summary ----------------------------------------------------------
        $display("\n==============================================================");
        if (fail_cnt == 0)
            $display(" ALL TESTS PASSED  (%0d checks passed, 0 failed)", pass_cnt);
        else
            $display(" TESTS FAILED: %0d failed, %0d passed", fail_cnt, pass_cnt);
        $display("==============================================================");
        $finish;
    end

    initial begin                                    // safety net
        #50_000_000;
        $display("TIMEOUT");
        $finish;
    end

    initial begin                                    // waveform dump (Vivado ignores it)
        $dumpfile("crc_tb.vcd");
        $dumpvars(0, crc_tb);
    end
endmodule
