// =============================================================================
// Testbench: tb_round_manager
// Description:
//   Self-checking unit testbench for 4-character Best-of-3 round_manager.
//   Verifies 2x2 character grid selection, color cycling, confirm lock-in,
//   GM_INTRO -> GM_FIGHT, Best-of-3 scoring, draw, TIME OVER, match over & back.
// =============================================================================

`timescale 1ns / 1ps

module tb_round_manager;

    localparam [2:0] GM_SELECT     = 3'd0;
    localparam [2:0] GM_INTRO      = 3'd1;
    localparam [2:0] GM_FIGHT      = 3'd2;
    localparam [2:0] GM_ROUND_END  = 3'd3;
    localparam [2:0] GM_MATCH_OVER = 3'd4;

    reg        clk, rst_n, frame_tick, rematch_btn;
    reg        p1_left, p1_right, p1_up, p1_down, p1_color_btn, p1_confirm;
    reg        p2_left, p2_right, p2_up, p2_down, p2_color_btn, p2_confirm;
    reg        select_back;
    reg  [7:0] p1_hp, p2_hp;

    wire [6:0] timer_sec;
    wire       round_over, is_timeout, round_reset, match_reset;
    wire [1:0] winner, round_num, p1_wins, p2_wins, match_winner;
    wire [2:0] game_mode;
    wire [1:0] p1_char, p2_char, p1_style, p2_style;
    wire       p1_ready, p2_ready;
    wire [6:0] intro_cnt;

    round_manager #(
        .START_IN_SELECT (1)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .frame_tick   (frame_tick),
        .p1_hp        (p1_hp),
        .p2_hp        (p2_hp),
        .rematch_btn  (rematch_btn),
        .p1_left      (p1_left),
        .p1_right     (p1_right),
        .p1_up        (p1_up),
        .p1_down      (p1_down),
        .p1_color_btn (p1_color_btn),
        .p1_confirm   (p1_confirm),
        .p2_left      (p2_left),
        .p2_right     (p2_right),
        .p2_up        (p2_up),
        .p2_down      (p2_down),
        .p2_color_btn (p2_color_btn),
        .p2_confirm   (p2_confirm),
        .select_back  (select_back),
        .timer_sec    (timer_sec),
        .round_over   (round_over),
        .is_timeout   (is_timeout),
        .winner       (winner),
        .round_reset  (round_reset),
        .game_mode    (game_mode),
        .round_num    (round_num),
        .p1_wins      (p1_wins),
        .p2_wins      (p2_wins),
        .match_winner (match_winner),
        .p1_char      (p1_char),
        .p2_char      (p2_char),
        .p1_style     (p1_style),
        .p2_style     (p2_style),
        .p1_ready     (p1_ready),
        .p2_ready     (p2_ready),
        .intro_cnt    (intro_cnt),
        .match_reset  (match_reset)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors;

    task step_frames;
        input integer n;
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) begin
                @(negedge clk);
                frame_tick = 1'b1;
                @(posedge clk);
                @(negedge clk);
                frame_tick = 1'b0;
            end
        end
    endtask

    initial begin
        errors      = 0;
        rst_n       = 1'b0;
        frame_tick  = 1'b0;
        rematch_btn = 1'b0;
        p1_left=0; p1_right=0; p1_up=0; p1_down=0; p1_color_btn=0; p1_confirm=0;
        p2_left=0; p2_right=0; p2_up=0; p2_down=0; p2_color_btn=0; p2_confirm=0;
        select_back = 1'b0;
        p1_hp       = 8'd100;
        p2_hp       = 8'd100;

        #20 rst_n = 1'b1;

        // 1. Boots in GM_SELECT (p1=0 Ryuji blue, p2=1 Cyber crimson)
        if ((game_mode != GM_SELECT) || (p1_char != 2'd0) || (p2_char != 2'd1)) begin
            $display("FAIL: initial select state wrong (mode=%0d p1c=%0d p2c=%0d)", game_mode, p1_char, p2_char);
            errors = errors + 1;
        end
        // Move P1 down -> char 2 (Brawler), P1 color x2 -> style 2 (Jade)
        p1_down = 1'b1; step_frames(1); p1_down = 1'b0; step_frames(1);
        p1_color_btn = 1'b1; step_frames(1); p1_color_btn = 1'b0; step_frames(1);
        p1_color_btn = 1'b1; step_frames(1); p1_color_btn = 1'b0; step_frames(1);
        // Move P2 down -> char 3 (Striker), P2 color x2 -> style 3 (Solar)
        p2_down = 1'b1; step_frames(1); p2_down = 1'b0; step_frames(1);
        p2_color_btn = 1'b1; step_frames(1); p2_color_btn = 1'b0; step_frames(1);
        p2_color_btn = 1'b1; step_frames(1); p2_color_btn = 1'b0; step_frames(1);
        if ((p1_char != 2'd2) || (p2_char != 2'd3) || (p1_style != 2'd2) || (p2_style != 2'd3)) begin
            $display("FAIL: 2x2 select failed (p1=%0d/%0d p2=%0d/%0d)", p1_char, p1_style, p2_char, p2_style);
            errors = errors + 1;
        end

        // Confirm both players -> GM_INTRO
        p1_confirm = 1'b1; p2_confirm = 1'b1; step_frames(1);
        p1_confirm = 1'b0; p2_confirm = 1'b0;
        step_frames(22);
        if ((game_mode != GM_INTRO) || (round_num != 2'd1)) begin
            $display("FAIL: expected GM_INTRO R1, got mode=%0d r=%0d", game_mode, round_num);
            errors = errors + 1;
        end

        // 2. Finish GM_INTRO -> GM_FIGHT, countdown 99 -> 98
        step_frames(75);
        step_frames(60);
        if ((game_mode != GM_FIGHT) || (timer_sec != 7'd98)) begin
            $display("FAIL: expected GM_FIGHT tmr=98, got mode=%0d tmr=%0d", game_mode, timer_sec);
            errors = errors + 1;
        end

        // 3. Round 1 P1 KO -> Round 2 (round_reset=1, match_reset=0)
        p2_hp = 8'd0; step_frames(1);
        p2_hp = 8'd100; step_frames(31);
        rematch_btn = 1'b1; step_frames(1); rematch_btn = 1'b0;
        if ((game_mode != GM_INTRO) || (round_num != 2'd2) || !round_reset || match_reset || (p1_wins != 2'd1)) begin
            $display("FAIL: R1->R2 failed");
            errors = errors + 1;
        end
        step_frames(75);

        // 4. Round 2 double KO -> Draw -> Round 3
        p1_hp = 8'd0; p2_hp = 8'd0; step_frames(1);
        p1_hp = 8'd40; p2_hp = 8'd80; step_frames(181);
        step_frames(75);
        if ((round_num != 2'd3) || (p1_wins != 2'd1) || (p2_wins != 2'd0)) begin
            $display("FAIL: R2 double KO failed");
            errors = errors + 1;
        end

        // 5. Round 3 TIME OVER -> P2 wins (1-1)
        step_frames(5941);
        if (!is_timeout || (winner != 2'd2) || (p2_wins != 2'd1)) begin
            $display("FAIL: R3 TIME OVER failed");
            errors = errors + 1;
        end
        p1_hp = 8'd100; p2_hp = 8'd100;
        step_frames(181);
        step_frames(75);

        // 6. Sudden-death P1 win -> GM_MATCH_OVER
        p2_hp = 8'd0; step_frames(1);
        p2_hp = 8'd100; step_frames(181);
        if ((game_mode != GM_MATCH_OVER) || (match_winner != 2'd1) || (p1_wins != 2'd2)) begin
            $display("FAIL: GM_MATCH_OVER failed");
            errors = errors + 1;
        end

        // 7. select_back -> GM_SELECT
        select_back = 1'b1; step_frames(1); select_back = 1'b0;
        if ((game_mode != GM_SELECT) || !match_reset || (p1_wins != 2'd0)) begin
            $display("FAIL: select_back return failed");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_round_manager] PASS: 2x2 char select, color cycle, Best-of-3, draw, TIME OVER & return");
        else
            $display("[tb_round_manager] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
