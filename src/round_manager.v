// =============================================================================
// Module: round_manager
// Description:
//   Phase 3 arcade round controller running on the 60 Hz frame_tick pulse.
//   - Drives the 99 -> 00 countdown round timer during active combat
//   - Detects KO (either HP == 0) and TIME OVER (timer == 0)
//   - Latches winner (P1, P2, or DRAW) and holds the end-of-round banner for
//     3 seconds (180 frames) before automatically starting a new round
//     (or immediately when rematch_btn is pressed)
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module round_manager (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_tick,
    input  wire [7:0] p1_hp,
    input  wire [7:0] p2_hp,
    input  wire       rematch_btn,   // Optional Space/Enter instant rematch
    output reg  [6:0] timer_sec,     // 99..00
    output reg        round_over,    // 1 during KO / TIME OVER banner
    output reg        is_timeout,    // 1 = TIME OVER, 0 = K.O.
    output reg  [1:0] winner,        // 0 = DRAW, 1 = P1 WIN, 2 = P2 WIN
    output reg        round_reset    // 1-frame_tick pulse to reset fighters
);

    localparam [1:0] WIN_DRAW = 2'd0;
    localparam [1:0] WIN_P1   = 2'd1;
    localparam [1:0] WIN_P2   = 2'd2;

    localparam [7:0] BANNER_HOLD_FRAMES = 8'd180; // 3 seconds at 60 Hz

    reg [5:0] sec_frame_cnt;
    reg [7:0] banner_cnt;

    wire p1_ko    = (p1_hp == 8'd0);
    wire p2_ko    = (p2_hp == 8'd0);
    wire time_up  = (timer_sec == 7'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sec_frame_cnt <= 6'd0;
            timer_sec     <= 7'd99;
            round_over    <= 1'b0;
            is_timeout    <= 1'b0;
            winner        <= WIN_DRAW;
            banner_cnt    <= 8'd0;
            round_reset   <= 1'b0;
        end else if (frame_tick) begin
            round_reset <= 1'b0;

            if (!round_over) begin
                // Check for KO first, then TIME OVER
                if (p1_ko || p2_ko) begin
                    round_over <= 1'b1;
                    is_timeout <= 1'b0;
                    banner_cnt <= 8'd0;
                    if (p1_ko && p2_ko)      winner <= WIN_DRAW;
                    else if (p2_ko)          winner <= WIN_P1;
                    else                     winner <= WIN_P2;
                end else if (time_up) begin
                    round_over <= 1'b1;
                    is_timeout <= 1'b1;
                    banner_cnt <= 8'd0;
                    if (p1_hp > p2_hp)       winner <= WIN_P1;
                    else if (p2_hp > p1_hp)  winner <= WIN_P2;
                    else                     winner <= WIN_DRAW;
                end else begin
                    // Normal 60 Hz -> 1 Hz countdown
                    if (sec_frame_cnt == 6'd59) begin
                        sec_frame_cnt <= 6'd0;
                        timer_sec     <= timer_sec - 7'd1;
                    end else begin
                        sec_frame_cnt <= sec_frame_cnt + 6'd1;
                    end
                end
            end else begin
                // Hold KO/Victory banner, then auto-reset (or allow early rematch)
                if ((banner_cnt >= BANNER_HOLD_FRAMES) ||
                    ((banner_cnt >= 8'd30) && rematch_btn)) begin
                    round_over    <= 1'b0;
                    is_timeout    <= 1'b0;
                    winner        <= WIN_DRAW;
                    timer_sec     <= 7'd99;
                    sec_frame_cnt <= 6'd0;
                    banner_cnt    <= 8'd0;
                    round_reset   <= 1'b1;
                end else begin
                    banner_cnt <= banner_cnt + 8'd1;
                    // On TIME OVER, show "TIME OVER" for 1.5s (90f), then
                    // switch to the winner banner (P1 WINS / P2 WINS / DRAW)
                    if (is_timeout && (banner_cnt == 8'd89)) begin
                        is_timeout <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
