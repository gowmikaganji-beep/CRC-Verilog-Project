`timescale 1ns / 1ps
//==============================================================================
// crc_top.v  -  Basys 3 top level: CRC generator + checker demo
//
//  SWITCHES                                 BUTTONS (debounced, one action each)
//   sw[7:0]   message byte                   btnC  GENERATE  (latch sw[7:0], compute CRC)
//   sw[9:8]   unused                         btnU  SEND+CHECK (apply error, run checker)
//   sw[13:10] bit index to corrupt (0..15)   btnL  (hold) show RECEIVED CRC
//   sw[14]    error target: 0=data, 1=CRC    btnR  (hold) show {received data, sent data}
//   sw[15]    error enable                   btnD  RESET (hold)
//
//  DISPLAY  4 hex digits: CRC after GENERATE, checker remainder after CHECK
//  LEDs     led[7:0]  received data byte      led[15] VALID   led[14] ERROR
//           led[8]    btnL view active        led[13] CRC ready  led[12] check done
//           led[9]    btnR view active        led[11] data-error armed
//                                             led[10] CRC-error armed
//==============================================================================
module crc_top #(
    parameter integer DEBOUNCE_MS = 10          // testbench overrides this to simulate fast
)(
    input  wire        clk,                     // 100 MHz board clock (W5)
    input  wire [15:0] sw,
    input  wire        btnC, btnU, btnL, btnR, btnD,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire        dp,
    output wire [3:0]  an
);

    //--------------------------------------------------------------------------
    // 1. Button conditioning: synchronise, debounce, make one-clock pulses
    //--------------------------------------------------------------------------
    wire c_pulse, u_pulse, l_pulse, r_pulse, d_pulse;
    wire c_level, u_level, l_level, r_level, d_level;

    debounce #(.DEBOUNCE_MS(DEBOUNCE_MS)) db_c (.clk(clk), .btn_in(btnC), .btn_level(c_level), .btn_pulse(c_pulse));
    debounce #(.DEBOUNCE_MS(DEBOUNCE_MS)) db_u (.clk(clk), .btn_in(btnU), .btn_level(u_level), .btn_pulse(u_pulse));
    debounce #(.DEBOUNCE_MS(DEBOUNCE_MS)) db_l (.clk(clk), .btn_in(btnL), .btn_level(l_level), .btn_pulse(l_pulse));
    debounce #(.DEBOUNCE_MS(DEBOUNCE_MS)) db_r (.clk(clk), .btn_in(btnR), .btn_level(r_level), .btn_pulse(r_pulse));
    debounce #(.DEBOUNCE_MS(DEBOUNCE_MS)) db_d (.clk(clk), .btn_in(btnD), .btn_level(d_level), .btn_pulse(d_pulse));

    wire rst = d_level;                          // btnD held = reset everything

    //--------------------------------------------------------------------------
    // 2. State registers
    //--------------------------------------------------------------------------
    reg [7:0]  tx_data;       // message that was "transmitted" (latched at GENERATE)
    reg [7:0]  rx_data_r;     // message as "received" (after optional bit flip)
    reg [15:0] rx_crc_r;      // CRC as "received" (after optional bit flip)
    reg        gen_flag;      // a CRC has been generated
    reg        chk_flag;      // a check has been performed on the current CRC
    reg        view_check;    // 0 = display CRC, 1 = display checker remainder

    //--------------------------------------------------------------------------
    // 3. CRC generator  (RD1105 defaults: 8-bit data, 16-bit CRC, poly 0x8005)
    //--------------------------------------------------------------------------
    wire [15:0] gen_crc;
    wire        gen_crc_valid;
    wire        gen_start = c_pulse;

    crc_generator #(
        .INPUT_DATA_WIDTH(8), .CRC_WIDTH(16), .POLYNOMIAL(16'h8005),
        .INPUT_DATA_TRANSPOSE(0), .CRC_TRANSPOSE(0),
        .INPUT_DATA_COMPLEMENT(0), .CRC_COMPLEMENT(0)
    ) u_gen (
        .clk(clk), .rst(rst), .data_ena(gen_start),
        .input_data(sw[7:0]), .crc(gen_crc), .crc_valid(gen_crc_valid)
    );

    //--------------------------------------------------------------------------
    // 4. Error injection: flip ONE bit of the frame on its way to the checker
    //--------------------------------------------------------------------------
    wire        err_en  = sw[15];
    wire        err_crc = sw[14];                // 1 = corrupt CRC, 0 = corrupt data
    wire [3:0]  err_idx = sw[13:10];

    wire [7:0]  data_mask = (err_en && !err_crc) ? (8'h01   << err_idx[2:0]) : 8'h00;
    wire [15:0] crc_mask  = (err_en &&  err_crc) ? (16'h0001 << err_idx)      : 16'h0000;

    wire [7:0]  rx_data = tx_data ^ data_mask;   // stored message, maybe corrupted
    wire [15:0] rx_crc  = gen_crc ^ crc_mask;    // stored CRC, maybe corrupted

    //--------------------------------------------------------------------------
    // 5. CRC checker  (only allowed once a CRC exists)
    //--------------------------------------------------------------------------
    wire [15:0] chk_remainder;
    wire        chk_done, frame_valid, frame_error;
    wire        chk_start = u_pulse & gen_flag;

    crc_checker #(
        .INPUT_DATA_WIDTH(8), .CRC_WIDTH(16), .POLYNOMIAL(16'h8005),
        .INPUT_DATA_TRANSPOSE(0), .CRC_TRANSPOSE(0),
        .INPUT_DATA_COMPLEMENT(0), .CRC_COMPLEMENT(0)
    ) u_chk (
        .clk(clk), .rst(rst), .check_ena(chk_start),
        .data_crc_input({rx_data, rx_crc}),
        .crc_checkout(chk_remainder), .check_done(chk_done),
        .frame_valid(frame_valid), .frame_error(frame_error)
    );

    //--------------------------------------------------------------------------
    // 6. Control sequencing
    //--------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            tx_data    <= 8'h00;
            rx_data_r  <= 8'h00;
            rx_crc_r   <= 16'h0000;
            gen_flag   <= 1'b0;
            chk_flag   <= 1'b0;
            view_check <= 1'b0;
        end else begin
            if (gen_start) begin                 // new message: forget old results
                tx_data   <= sw[7:0];
                rx_data_r <= sw[7:0];
                gen_flag  <= 1'b0;
                chk_flag  <= 1'b0;
            end
            if (gen_crc_valid) begin             // CRC is ready one clock later
                gen_flag   <= 1'b1;
                rx_crc_r   <= gen_crc;
                view_check <= 1'b0;
            end
            if (chk_start) begin                 // remember what was sent to checker
                rx_data_r <= rx_data;
                rx_crc_r  <= rx_crc;
            end
            if (chk_done) begin
                chk_flag   <= 1'b1;
                view_check <= 1'b1;
            end
        end
    end

    //--------------------------------------------------------------------------
    // 7. Display and LEDs
    //--------------------------------------------------------------------------
    reg [15:0] disp_value;
    always @(*) begin
        if      (l_level)    disp_value = rx_crc_r;                 // received CRC
        else if (r_level)    disp_value = {rx_data_r, tx_data};     // received | sent
        else if (view_check) disp_value = chk_remainder;            // checker result
        else                 disp_value = gen_crc;                  // generated CRC
    end

    seven_segment_display u_disp (.clk(clk), .value(disp_value), .seg(seg), .an(an), .dp(dp));

    assign led[7:0]  = rx_data_r;
    assign led[8]    = l_level;
    assign led[9]    = r_level;
    assign led[10]   = err_en &  err_crc;
    assign led[11]   = err_en & ~err_crc;
    assign led[12]   = chk_flag;
    assign led[13]   = gen_flag;
    assign led[14]   = chk_flag & frame_error;
    assign led[15]   = chk_flag & frame_valid;

endmodule
