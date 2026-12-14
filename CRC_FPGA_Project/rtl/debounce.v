`timescale 1ns / 1ps
//==============================================================================
// debounce.v  -  Button synchroniser + debouncer + one-shot pulse generator
//
// 1. Two flip-flops synchronise the asynchronous button to clk (avoids
//    metastability).
// 2. The synchronised value must differ from the current clean output for
//    DEBOUNCE_MS milliseconds in a row before the output changes, so contact
//    bounce (a few ms of chatter) is ignored.
// 3. btn_pulse is high for exactly ONE clock cycle on each clean press, so one
//    physical press triggers one operation however long it is held.
//==============================================================================
module debounce #(
    parameter integer CLK_FREQ_HZ = 100_000_000,
    parameter integer DEBOUNCE_MS = 10
)(
    input  wire clk,
    input  wire btn_in,      // raw, asynchronous, bouncy
    output reg  btn_level,   // clean level (stays high while held)
    output wire btn_pulse    // 1-clock pulse on clean rising edge
);
    localparam integer MAX_COUNT = (CLK_FREQ_HZ / 1000) * DEBOUNCE_MS;

    reg sync0 = 1'b0, sync1 = 1'b0;
    reg level_d = 1'b0;
    reg [$clog2(MAX_COUNT+1)-1:0] cnt = 0;

    initial btn_level = 1'b0;

    always @(posedge clk) begin
        sync0   <= btn_in;
        sync1   <= sync0;
        level_d <= btn_level;

        if (sync1 == btn_level) begin
            cnt <= 0;                       // input agrees with output: no change pending
        end else if (cnt == MAX_COUNT - 1) begin
            btn_level <= sync1;             // stable long enough: accept new value
            cnt       <= 0;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end

    assign btn_pulse = btn_level & ~level_d;
endmodule
