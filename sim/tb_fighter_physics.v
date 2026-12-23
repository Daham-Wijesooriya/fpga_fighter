// =============================================================================
// Testbench: tb_fighter_physics
// Description:
//   Self-checking unit testbench for fighter_physics.
//   Verifies walking, wall clamping, opponent pushbox blocking, jump arc &
//   landing, crouching height, move_lock, knockback impulse, KO height, and
//   round_reset.
// =============================================================================

`timescale 1ns / 1ps

module tb_fighter_physics;

    reg        clk, rst_n, frame_tick, round_reset;
    reg        move_left, move_right, jump, crouch;
    reg        move_lock, is_ko, kb_pulse, kb_right, kb_heavy;
    reg  [9:0] opp_x, opp_y_bottom;
    reg  [7:0] opp_height;

    reg  [1:0] char_id;
    wire [9:0] x, y_bottom;
    wire [7:0] height;
    wire       on_ground, is_crouching, facing_right, is_dashing;

    fighter_physics #(
        .INIT_X      (10'd140),
        .INIT_FACING (1'b1)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .frame_tick   (frame_tick),
        .round_reset  (round_reset),
        .char_id      (char_id),
        .move_left    (move_left),
        .move_right   (move_right),
        .jump         (jump),
        .crouch       (crouch),
        .move_lock    (move_lock),
        .is_ko        (is_ko),
        .kb_pulse     (kb_pulse),
        .kb_right     (kb_right),
        .kb_heavy     (kb_heavy),
        .opp_x        (opp_x),
        .opp_y_bottom (opp_y_bottom),
        .opp_height   (opp_height),
        .x            (x),
        .y_bottom     (y_bottom),
        .height       (height),
        .on_ground    (on_ground),
        .is_crouching (is_crouching),
        .facing_right (facing_right),
        .is_dashing   (is_dashing)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors;
    reg [9:0] saved_x;
    reg [9:0] min_y;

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
        errors       = 0;
        rst_n        = 1'b0;
        frame_tick   = 1'b0;
        round_reset  = 1'b0;
        char_id      = 2'd0;
        move_left    = 1'b0;
        move_right   = 1'b0;
        jump         = 1'b0;
        crouch       = 1'b0;
        move_lock    = 1'b0;
        is_ko        = 1'b0;
        kb_pulse     = 1'b0;
        kb_right     = 1'b0;
        kb_heavy     = 1'b0;
        opp_x        = 10'd436;
        opp_y_bottom = 10'd380;
        opp_height   = 8'd128;

        #20 rst_n = 1'b1;

        // 1. Walk left to STAGE_LEFT (16)
        move_left = 1'b1;
        step_frames(40);
        move_left = 1'b0;
        if (x != 10'd16) begin
            $display("FAIL: left wall clamp expected 16, got %0d", x);
            errors = errors + 1;
        end

        // 2. Walk right into opponent pushbox (436 - 64 = 372)
        move_right = 1'b1;
        step_frames(100);
        move_right = 1'b0;
        if (x != 10'd372) begin
            $display("FAIL: pushbox clamp expected 372, got %0d", x);
            errors = errors + 1;
        end

        // 3. Crouch reduces height to 84
        crouch = 1'b1;
        step_frames(1);
        if ((height != 8'd84) || !is_crouching) begin
            $display("FAIL: crouch expected height=84, got %0d", height);
            errors = errors + 1;
        end
        crouch = 1'b0;
        step_frames(1);

        // 4. Jump arc leaves floor and lands cleanly at y_bottom == 380
        jump  = 1'b1;
        min_y = 10'd380;
        step_frames(1);
        jump  = 1'b0;
        if (on_ground) begin
            $display("FAIL: fighter stayed grounded after jump");
            errors = errors + 1;
        end
        repeat (40) begin
            step_frames(1);
            if (y_bottom < min_y) min_y = y_bottom;
        end
        if ((min_y >= 10'd300) || !on_ground || (y_bottom != 10'd380)) begin
            $display("FAIL: jump arc invalid (min_y=%0d, y_bot=%0d, on_gnd=%b)", min_y, y_bottom, on_ground);
            errors = errors + 1;
        end

        // 5. move_lock prevents walking
        saved_x   = x;
        move_lock = 1'b1;
        move_left = 1'b1;
        step_frames(5);
        move_left = 1'b0;
        if (x != saved_x) begin
            $display("FAIL: fighter moved during move_lock (%0d -> %0d)", saved_x, x);
            errors = errors + 1;
        end

        // 6. Heavy knockback pushes fighter left even while move_lock is active
        kb_pulse = 1'b1;
        kb_right = 1'b0;
        kb_heavy = 1'b1;
        step_frames(1);
        kb_pulse = 1'b0;
        step_frames(10);
        if (x >= saved_x) begin
            $display("FAIL: knockback did not push left (%0d -> %0d)", saved_x, x);
            errors = errors + 1;
        end

        // 7. KO height & round_reset
        is_ko = 1'b1;
        #1;
        if (height != 8'd36) begin
            $display("FAIL: KO height expected 36, got %0d", height);
            errors = errors + 1;
        end
        is_ko       = 1'b0;
        move_lock   = 1'b0;
        round_reset = 1'b1;
        step_frames(1);
        round_reset = 1'b0;
        if ((x != 10'd140) || (y_bottom != 10'd380)) begin
            $display("FAIL: round_reset expected (140,380), got (%0d,%0d)", x, y_bottom);
            errors = errors + 1;
        end

        // 8. Double-tap forward dash & per-char movement speed check
        move_right = 1'b1; step_frames(1); move_right = 1'b0; step_frames(2);
        move_right = 1'b1; step_frames(1); move_right = 1'b0;
        if (!is_dashing) begin
            $display("FAIL: double-tap right did not trigger dash");
            errors = errors + 1;
        end
        saved_x = x;
        step_frames(3);
        if ((x - saved_x) < 10'd20) begin
            $display("FAIL: dash burst too slow (%0d -> %0d)", saved_x, x);
            errors = errors + 1;
        end
        round_reset = 1'b1; step_frames(1); round_reset = 1'b0;
        char_id = 2'd2; saved_x = x; // Brawler speed 3
        move_right = 1'b1; step_frames(2); move_right = 1'b0;
        if ((x - saved_x) != 10'd6) begin
            $display("FAIL: Brawler speed expected +6 in 2f, got %0d", (x - saved_x));
            errors = errors + 1;
        end
        char_id = 2'd1; saved_x = x; // Cyber speed 5
        move_right = 1'b1; step_frames(2); move_right = 1'b0;
        if ((x - saved_x) != 10'd10) begin
            $display("FAIL: Cyber speed expected +10 in 2f, got %0d", (x - saved_x));
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_fighter_physics] PASS: walk, clamp, pushbox, jump, crouch, dash, char speeds, lock, knockback, KO & reset");
        else
            $display("[tb_fighter_physics] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
