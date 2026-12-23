// =============================================================================
// Module: round_manager
// Description:
//   Best-of-3 match & 4-character select controller running on 60 Hz frame_tick.
//   Game Modes (game_mode):
//     GM_SELECT     (0) - 2x2 Character + Color Select screen (live preview)
//     GM_INTRO      (1) - "ROUND 1/2/FINAL" -> "FIGHT!" intro banner (75f)
//     GM_FIGHT      (2) - Active 99->00 combat round
//     GM_ROUND_END  (3) - K.O. / TIME OVER / Winner banner (180f)
//     GM_MATCH_OVER (4) - First to 2 wins Championship screen
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module round_manager #(
    parameter START_IN_SELECT = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_tick,
    input  wire [7:0] p1_hp,
    input  wire [7:0] p2_hp,
    input  wire       rematch_btn,   // Space / Enter quick-start or rematch
    // 2x2 Character & Color Select inputs
    input  wire       p1_left,
    input  wire       p1_right,
    input  wire       p1_up,
    input  wire       p1_down,
    input  wire       p1_color_btn,
    input  wire       p1_confirm,
    input  wire       p2_left,
    input  wire       p2_right,
    input  wire       p2_up,
    input  wire       p2_down,
    input  wire       p2_color_btn,
    input  wire       p2_confirm,
    input  wire       select_back,   // Tab / Backspace to return to Select
    // Existing round outputs
    output reg  [6:0] timer_sec,     // 99..00
    output reg        round_over,    // 1 whenever live fighting is paused
    output reg        is_timeout,    // 1 = TIME OVER, 0 = K.O.
    output reg  [1:0] winner,        // 0 = DRAW, 1 = P1 WIN, 2 = P2 WIN
    output reg        round_reset,   // 1-frame_tick pulse (keeps super_meter)
    // Best-of-3 & Select outputs
    output reg  [2:0] game_mode,
    output reg  [1:0] round_num,     // 1, 2, 3
    output reg  [1:0] p1_wins,       // 0..2
    output reg  [1:0] p2_wins,       // 0..2
    output reg  [1:0] match_winner,  // 0 = NONE, 1 = P1, 2 = P2
    output reg  [1:0] p1_char,       // 0..3 (Ryuji, Cyber, Brawler, Striker)
    output reg  [1:0] p2_char,       // 0..3
    output reg  [1:0] p1_style,      // 0..3 (Blue, Crimson, Jade, Solar)
    output reg  [1:0] p2_style,      // 0..3
    output reg        p1_ready,
    output reg        p2_ready,
    output reg  [6:0] intro_cnt,     // 0..74
    output reg        match_reset    // 1-frame_tick pulse (clears super_meter)
);

    localparam [2:0] GM_SELECT     = 3'd0;
    localparam [2:0] GM_INTRO      = 3'd1;
    localparam [2:0] GM_FIGHT      = 3'd2;
    localparam [2:0] GM_ROUND_END  = 3'd3;
    localparam [2:0] GM_MATCH_OVER = 3'd4;

    localparam [1:0] WIN_DRAW = 2'd0;
    localparam [1:0] WIN_P1   = 2'd1;
    localparam [1:0] WIN_P2   = 2'd2;

    localparam [6:0] INTRO_FRAMES       = 7'd74;  // 75 frames (0..74) = ~1.25 s
    localparam [7:0] BANNER_HOLD_FRAMES = 8'd180; // 3 seconds at 60 Hz
    localparam [4:0] SELECT_HOLD_FRAMES = 5'd19;  // 20 frames after both ready

    reg [5:0] sec_frame_cnt;
    reg [7:0] banner_cnt;
    reg [4:0] ready_cnt;

    // Edge detectors for select-screen & match-over buttons
    reg p1_l_prev, p1_r_prev, p1_u_prev, p1_d_prev, p1_col_prev, p1_c_prev;
    reg p2_l_prev, p2_r_prev, p2_u_prev, p2_d_prev, p2_col_prev, p2_c_prev;
    reg rem_prev, sb_prev;

    wire p1_l_edge   = p1_left      && !p1_l_prev;
    wire p1_r_edge   = p1_right     && !p1_r_prev;
    wire p1_u_edge   = p1_up        && !p1_u_prev;
    wire p1_d_edge   = p1_down      && !p1_d_prev;
    wire p1_col_edge = p1_color_btn && !p1_col_prev;
    wire p1_c_edge   = p1_confirm   && !p1_c_prev;

    wire p2_l_edge   = p2_left      && !p2_l_prev;
    wire p2_r_edge   = p2_right     && !p2_r_prev;
    wire p2_u_edge   = p2_up        && !p2_u_prev;
    wire p2_d_edge   = p2_down      && !p2_d_prev;
    wire p2_col_edge = p2_color_btn && !p2_col_prev;
    wire p2_c_edge   = p2_confirm   && !p2_c_prev;

    wire rem_edge    = rematch_btn  && !rem_prev;
    wire sb_edge     = select_back  && !sb_prev;

    wire p1_ko   = (p1_hp == 8'd0);
    wire p2_ko   = (p2_hp == 8'd0);
    wire time_up = (timer_sec == 7'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sec_frame_cnt <= 6'd0;
            timer_sec     <= 7'd99;
            round_over    <= START_IN_SELECT ? 1'b1 : 1'b0;
            is_timeout    <= 1'b0;
            winner        <= WIN_DRAW;
            banner_cnt    <= 8'd0;
            ready_cnt     <= 5'd0;
            round_reset   <= 1'b0;
            match_reset   <= 1'b0;
            game_mode     <= START_IN_SELECT ? GM_SELECT : GM_FIGHT;
            round_num     <= 2'd1;
            p1_wins       <= 2'd0;
            p2_wins       <= 2'd0;
            match_winner  <= WIN_DRAW;
            p1_char       <= 2'd0; // Ryuji
            p2_char       <= 2'd1; // Cyber Ninja
            p1_style      <= 2'd0; // Blue native
            p2_style      <= 2'd1; // Crimson native
            p1_ready      <= 1'b0;
            p2_ready      <= 1'b0;
            intro_cnt     <= 7'd0;
            p1_l_prev     <= 1'b0; p1_r_prev <= 1'b0; p1_u_prev <= 1'b0;
            p1_d_prev     <= 1'b0; p1_col_prev <= 1'b0; p1_c_prev <= 1'b0;
            p2_l_prev     <= 1'b0; p2_r_prev <= 1'b0; p2_u_prev <= 1'b0;
            p2_d_prev     <= 1'b0; p2_col_prev <= 1'b0; p2_c_prev <= 1'b0;
            rem_prev      <= 1'b0; sb_prev <= 1'b0;
        end else if (frame_tick) begin
            p1_l_prev   <= p1_left;      p1_r_prev   <= p1_right;
            p1_u_prev   <= p1_up;        p1_d_prev   <= p1_down;
            p1_col_prev <= p1_color_btn; p1_c_prev   <= p1_confirm;
            p2_l_prev   <= p2_left;      p2_r_prev   <= p2_right;
            p2_u_prev   <= p2_up;        p2_d_prev   <= p2_down;
            p2_col_prev <= p2_color_btn; p2_c_prev   <= p2_confirm;
            rem_prev    <= rematch_btn;  sb_prev     <= select_back;
            round_reset <= 1'b0;
            match_reset <= 1'b0;

            case (game_mode)
                GM_SELECT: begin
                    round_over <= 1'b1;
                    is_timeout <= 1'b0;
                    winner     <= WIN_DRAW;

                    if (sb_edge) begin
                        p1_ready  <= 1'b0;
                        p2_ready  <= 1'b0;
                        ready_cnt <= 5'd0;
                    end else if (rem_edge) begin
                        p1_ready      <= 1'b1;
                        p2_ready      <= 1'b1;
                        ready_cnt     <= 5'd0;
                        p1_wins       <= 2'd0;
                        p2_wins       <= 2'd0;
                        match_winner  <= WIN_DRAW;
                        round_num     <= 2'd1;
                        timer_sec     <= 7'd99;
                        sec_frame_cnt <= 6'd0;
                        intro_cnt     <= 7'd0;
                        match_reset   <= 1'b1;
                        round_reset   <= 1'b1;
                        game_mode     <= GM_INTRO;
                    end else begin
                        // P1 2x2 grid navigation & color cycling
                        if (!p1_ready) begin
                            if (p1_l_edge || p1_r_edge) p1_char[0] <= ~p1_char[0];
                            if (p1_u_edge || p1_d_edge) p1_char[1] <= ~p1_char[1];
                            if (p1_col_edge)            p1_style   <= p1_style + 2'd1;
                            if (p1_c_edge)              p1_ready   <= 1'b1;
                        end
                        // P2 2x2 grid navigation & color cycling
                        if (!p2_ready) begin
                            if (p2_l_edge || p2_r_edge) p2_char[0] <= ~p2_char[0];
                            if (p2_u_edge || p2_d_edge) p2_char[1] <= ~p2_char[1];
                            if (p2_col_edge)            p2_style   <= p2_style + 2'd1;
                            if (p2_c_edge)              p2_ready   <= 1'b1;
                        end
                        if (p1_ready && p2_ready) begin
                            if (ready_cnt >= SELECT_HOLD_FRAMES) begin
                                ready_cnt     <= 5'd0;
                                p1_wins       <= 2'd0;
                                p2_wins       <= 2'd0;
                                match_winner  <= WIN_DRAW;
                                round_num     <= 2'd1;
                                timer_sec     <= 7'd99;
                                sec_frame_cnt <= 6'd0;
                                intro_cnt     <= 7'd0;
                                match_reset   <= 1'b1;
                                round_reset   <= 1'b1;
                                game_mode     <= GM_INTRO;
                            end else begin
                                ready_cnt <= ready_cnt + 5'd1;
                            end
                        end else begin
                            ready_cnt <= 5'd0;
                        end
                    end
                end

                GM_INTRO: begin
                    round_over <= 1'b1;
                    is_timeout <= 1'b0;
                    winner     <= WIN_DRAW;
                    if (intro_cnt >= INTRO_FRAMES) begin
                        intro_cnt     <= 7'd0;
                        sec_frame_cnt <= 6'd0;
                        round_over    <= 1'b0;
                        game_mode     <= GM_FIGHT;
                    end else begin
                        intro_cnt <= intro_cnt + 7'd1;
                    end
                end

                GM_FIGHT: begin
                    if (sb_edge) begin
                        p1_wins       <= 2'd0;
                        p2_wins       <= 2'd0;
                        match_winner  <= WIN_DRAW;
                        round_num     <= 2'd1;
                        p1_ready      <= 1'b0;
                        p2_ready      <= 1'b0;
                        ready_cnt     <= 5'd0;
                        timer_sec     <= 7'd99;
                        sec_frame_cnt <= 6'd0;
                        round_over    <= 1'b1;
                        is_timeout    <= 1'b0;
                        winner        <= WIN_DRAW;
                        match_reset   <= 1'b1;
                        round_reset   <= 1'b1;
                        game_mode     <= GM_SELECT;
                    end else if (p1_ko || p2_ko) begin
                        round_over <= 1'b1;
                        is_timeout <= 1'b0;
                        banner_cnt <= 8'd0;
                        game_mode  <= GM_ROUND_END;
                        if (p1_ko && p2_ko) begin
                            winner <= WIN_DRAW;
                        end else if (p2_ko) begin
                            winner <= WIN_P1;
                            if (p1_wins < 2'd2) p1_wins <= p1_wins + 2'd1;
                        end else begin
                            winner <= WIN_P2;
                            if (p2_wins < 2'd2) p2_wins <= p2_wins + 2'd1;
                        end
                    end else if (time_up) begin
                        round_over <= 1'b1;
                        is_timeout <= 1'b1;
                        banner_cnt <= 8'd0;
                        game_mode  <= GM_ROUND_END;
                        if (p1_hp > p2_hp) begin
                            winner <= WIN_P1;
                            if (p1_wins < 2'd2) p1_wins <= p1_wins + 2'd1;
                        end else if (p2_hp > p1_hp) begin
                            winner <= WIN_P2;
                            if (p2_wins < 2'd2) p2_wins <= p2_wins + 2'd1;
                        end else begin
                            winner <= WIN_DRAW;
                        end
                    end else begin
                        if (sec_frame_cnt == 6'd59) begin
                            sec_frame_cnt <= 6'd0;
                            timer_sec     <= timer_sec - 7'd1;
                        end else begin
                            sec_frame_cnt <= sec_frame_cnt + 6'd1;
                        end
                    end
                end

                GM_ROUND_END: begin
                    round_over <= 1'b1;
                    if ((banner_cnt >= BANNER_HOLD_FRAMES) ||
                        ((banner_cnt >= 8'd30) && rematch_btn)) begin
                        banner_cnt <= 8'd0;
                        is_timeout <= 1'b0;
                        if ((p1_wins >= 2'd2) || (p2_wins >= 2'd2)) begin
                            match_winner <= (p1_wins >= 2'd2) ? WIN_P1 : WIN_P2;
                            game_mode    <= GM_MATCH_OVER;
                        end else begin
                            winner        <= WIN_DRAW;
                            timer_sec     <= 7'd99;
                            sec_frame_cnt <= 6'd0;
                            intro_cnt     <= 7'd0;
                            if (round_num < 2'd3) round_num <= round_num + 2'd1;
                            round_reset   <= 1'b1;
                            game_mode     <= GM_INTRO;
                        end
                    end else begin
                        banner_cnt <= banner_cnt + 8'd1;
                        if (is_timeout && (banner_cnt == 8'd89)) begin
                            is_timeout <= 1'b0;
                        end
                    end
                end

                GM_MATCH_OVER: begin
                    round_over <= 1'b1;
                    is_timeout <= 1'b0;
                    if (sb_edge) begin
                        p1_wins       <= 2'd0;
                        p2_wins       <= 2'd0;
                        match_winner  <= WIN_DRAW;
                        winner        <= WIN_DRAW;
                        round_num     <= 2'd1;
                        p1_ready      <= 1'b0;
                        p2_ready      <= 1'b0;
                        ready_cnt     <= 5'd0;
                        timer_sec     <= 7'd99;
                        sec_frame_cnt <= 6'd0;
                        match_reset   <= 1'b1;
                        round_reset   <= 1'b1;
                        game_mode     <= GM_SELECT;
                    end else if (rem_edge) begin
                        p1_wins       <= 2'd0;
                        p2_wins       <= 2'd0;
                        match_winner  <= WIN_DRAW;
                        winner        <= WIN_DRAW;
                        round_num     <= 2'd1;
                        timer_sec     <= 7'd99;
                        sec_frame_cnt <= 6'd0;
                        intro_cnt     <= 7'd0;
                        match_reset   <= 1'b1;
                        round_reset   <= 1'b1;
                        game_mode     <= GM_INTRO;
                    end
                end

                default: begin
                    game_mode <= START_IN_SELECT ? GM_SELECT : GM_FIGHT;
                end
            endcase
        end
    end

endmodule
