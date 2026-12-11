// =============================================================================
// Testbench: tb_round_manager
// Description:
//   Self-checking unit testbench for round_manager.
//   Verifies 60 Hz -> 1 Hz countdown, KO winner detection, early rematch reset,
//   double-KO draw, TIME OVER winner by HP, and 180-frame auto-reset.
// =============================================================================

`timescale 1ns / 1ps

module tb_round_manager;

    reg        clk, rst_n, frame_tick, rematch_btn;
    reg  [7:0] p1_hp, p2_hp;

    wire [6:0] timer_sec;
    wire       round_over, is_timeout, round_reset;
    wire [1:0] winner;

    round_manager dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .frame_tick  (frame_tick),
        .p1_hp       (p1_hp),
        .p2_hp       (p2_hp),
        .rematch_btn (rematch_btn),
        .timer_sec   (timer_sec),
        .round_over  (round_over),
        .is_timeout  (is_timeout),
        .winner      (winner),
        .round_reset (round_reset)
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
        p1_hp       = 8'd100;
        p2_hp       = 8'd100;

        #20 rst_n = 1'b1;

        // 1. 60 frame_ticks decrement timer 99 -> 98
        step_frames(60);
        if (timer_sec != 7'd98) begin
            $display("FAIL: expected timer=98 after 60 frames, got %0d", timer_sec);
            errors = errors + 1;
        end

        // 2. P2 KO -> P1 wins (winner == 1, is_timeout == 0)
        p2_hp = 8'd0;
        step_frames(1);
        if (!round_over || is_timeout || (winner != 2'd1)) begin
            $display("FAIL: P1 KO win failed (over=%b, to=%b, win=%0d)", round_over, is_timeout, winner);
            errors = errors + 1;
        end

        // 3. Instant rematch after 30f guard resets round & timer=99
        step_frames(31);
        p2_hp       = 8'd100;
        rematch_btn = 1'b1;
        step_frames(1);
        rematch_btn = 1'b0;
        if (!round_reset || round_over || (timer_sec != 7'd99)) begin
            $display("FAIL: rematch reset failed (rst=%b, over=%b, tmr=%0d)", round_reset, round_over, timer_sec);
            errors = errors + 1;
        end

        // 4. Double KO -> DRAW (winner == 0) + 180-frame auto-reset
        p1_hp = 8'd0;
        p2_hp = 8'd0;
        step_frames(1);
        if (!round_over || (winner != 2'd0)) begin
            $display("FAIL: double KO draw failed (over=%b, win=%0d)", round_over, winner);
            errors = errors + 1;
        end
        p1_hp = 8'd40;
        p2_hp = 8'd80;
        step_frames(181);
        if (!round_reset || round_over) begin
            $display("FAIL: 180f auto-reset failed (rst=%b, over=%b)", round_reset, round_over);
            errors = errors + 1;
        end

        // 5. TIME OVER: run 99 seconds (5940 frames) + 1 tick -> P2 wins by HP
        step_frames(5941);
        if (!round_over || !is_timeout || (winner != 2'd2)) begin
            $display("FAIL: TIME OVER P2 win failed (over=%b, to=%b, win=%0d, tmr=%0d)",
                     round_over, is_timeout, winner, timer_sec);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_round_manager] PASS: countdown, KO, rematch, draw, auto-reset & TIME OVER");
        else
            $display("[tb_round_manager] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
