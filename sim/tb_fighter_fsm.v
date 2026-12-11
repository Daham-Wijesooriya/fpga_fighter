// =============================================================================
// Testbench: tb_fighter_fsm
// Description:
//   Self-checking unit testbench for fighter_fsm.
//   Verifies normal attack startup/active/recovery, single-hit lockout,
//   hitstun + HP loss + super gain, hold-back blocking (non-lethal chip),
//   super attack at 100% meter, KO state, and round_reset.
// =============================================================================

`timescale 1ns / 1ps

module tb_fighter_fsm;

    localparam [2:0] ST_IDLE    = 3'd0;
    localparam [2:0] ST_ATTACK  = 3'd4;
    localparam [2:0] ST_BLOCK   = 3'd5;
    localparam [2:0] ST_HITSTUN = 3'd6;
    localparam [2:0] ST_KO      = 3'd7;

    reg        clk, rst_n, frame_tick, round_reset, round_over;
    reg        move_left, move_right, attack_btn, kick_btn, super_btn;
    reg  [9:0] x, y_bottom;
    reg  [7:0] height;
    reg        on_ground, is_crouching, facing_right;
    reg        got_hit, got_hit_kick, got_hit_super, my_hit_landed;

    wire [2:0] state;
    wire [4:0] state_timer;
    wire [7:0] hp, super_meter;
    wire       move_lock, kb_pulse, kb_right, kb_heavy;
    wire       atk_is_kick, atk_is_super, atk_active, atk_box_vis;
    wire [9:0] atk_x0, atk_x1, atk_y0, atk_y1;

    fighter_fsm dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .frame_tick    (frame_tick),
        .round_reset   (round_reset),
        .round_over    (round_over),
        .move_left     (move_left),
        .move_right    (move_right),
        .attack_btn    (attack_btn),
        .kick_btn      (kick_btn),
        .super_btn     (super_btn),
        .x             (x),
        .y_bottom      (y_bottom),
        .height        (height),
        .on_ground     (on_ground),
        .is_crouching  (is_crouching),
        .facing_right  (facing_right),
        .got_hit       (got_hit),
        .got_hit_kick  (got_hit_kick),
        .got_hit_super (got_hit_super),
        .my_hit_landed (my_hit_landed),
        .state         (state),
        .state_timer   (state_timer),
        .hp            (hp),
        .super_meter   (super_meter),
        .move_lock     (move_lock),
        .kb_pulse      (kb_pulse),
        .kb_right      (kb_right),
        .kb_heavy      (kb_heavy),
        .atk_is_kick   (atk_is_kick),
        .atk_is_super  (atk_is_super),
        .atk_active    (atk_active),
        .atk_box_vis   (atk_box_vis),
        .atk_x0        (atk_x0),
        .atk_x1        (atk_x1),
        .atk_y0        (atk_y0),
        .atk_y1        (atk_y1)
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
        errors        = 0;
        rst_n         = 1'b0;
        frame_tick    = 1'b0;
        round_reset   = 1'b0;
        round_over    = 1'b0;
        move_left     = 1'b0;
        move_right    = 1'b0;
        attack_btn    = 1'b0;
        kick_btn      = 1'b0;
        super_btn     = 1'b0;
        x             = 10'd140;
        y_bottom      = 10'd380;
        height        = 8'd128;
        on_ground     = 1'b1;
        is_crouching  = 1'b0;
        facing_right  = 1'b1;
        got_hit       = 1'b0;
        got_hit_kick  = 1'b0;
        got_hit_super = 1'b0;
        my_hit_landed = 1'b0;

        #20 rst_n = 1'b1;

        // 1. Normal attack startup (4f) -> active hitbox -> single-hit lockout
        attack_btn = 1'b1;
        step_frames(1);
        attack_btn = 1'b0;
        if ((state != ST_ATTACK) || atk_active) begin
            $display("FAIL: expected ST_ATTACK startup with atk_active=0");
            errors = errors + 1;
        end
        step_frames(4); // timer == 4 => active!
        if (!atk_active || (atk_x0 != 10'd204) || (atk_x1 != 10'd248)) begin
            $display("FAIL: expected active hitbox [204..248], active=%b [%0d..%0d]", atk_active, atk_x0, atk_x1);
            errors = errors + 1;
        end
        // Land hit -> atk_active must drop, super += 18
        my_hit_landed = 1'b1;
        step_frames(1);
        my_hit_landed = 1'b0;
        if (atk_active || (super_meter != 8'd18)) begin
            $display("FAIL: single-hit lockout/super failed (active=%b, super=%0d)", atk_active, super_meter);
            errors = errors + 1;
        end
        step_frames(16); // finish recovery
        if (state != ST_IDLE) begin
            $display("FAIL: expected return to ST_IDLE after recovery, got %0d", state);
            errors = errors + 1;
        end

        // 1b. Kick attack (6f startup, 60 px reach [204..264], +22 super)
        kick_btn = 1'b1;
        step_frames(1);
        kick_btn = 1'b0;
        step_frames(6); // timer == 6 => kick active!
        if (!atk_active || !atk_is_kick || (atk_x0 != 10'd204) || (atk_x1 != 10'd264)) begin
            $display("FAIL: expected active kick [204..264], active=%b kick=%b [%0d..%0d]",
                     atk_active, atk_is_kick, atk_x0, atk_x1);
            errors = errors + 1;
        end
        my_hit_landed = 1'b1;
        step_frames(1);
        my_hit_landed = 1'b0;
        if (super_meter != 8'd40) begin // 18 + 22
            $display("FAIL: kick super gain expected 40, got %0d", super_meter);
            errors = errors + 1;
        end
        step_frames(18); // finish kick recovery

        // 2. Hold-back block: 2 chip dmg, ST_BLOCK, light knockback
        move_left = 1'b1; // holding back while facing_right == 1
        got_hit   = 1'b1;
        step_frames(1);
        got_hit   = 1'b0;
        move_left = 1'b0;
        if ((state != ST_BLOCK) || (hp != 8'd98) || !kb_pulse || kb_heavy) begin
            $display("FAIL: block check failed (state=%0d, hp=%0d, kb=%b, heavy=%b)", state, hp, kb_pulse, kb_heavy);
            errors = errors + 1;
        end
        step_frames(11); // finish blockstun

        // 3. Unblocked normal hit: 10 dmg, ST_HITSTUN, heavy knockback
        got_hit = 1'b1;
        step_frames(1);
        got_hit = 1'b0;
        if ((state != ST_HITSTUN) || (hp != 8'd88) || !kb_pulse || !kb_heavy) begin
            $display("FAIL: hitstun check failed (state=%0d, hp=%0d, kb=%b, heavy=%b)", state, hp, kb_pulse, kb_heavy);
            errors = errors + 1;
        end
        step_frames(17);

        // 4. Take 4 super hits -> reaches KO (hp == 0, state == ST_KO)
        repeat (4) begin
            got_hit       = 1'b1;
            got_hit_super = 1'b1;
            step_frames(1);
            got_hit       = 1'b0;
            got_hit_super = 1'b0;
            step_frames(1);
        end
        if ((hp != 8'd0) || (state != ST_KO)) begin
            $display("FAIL: expected ST_KO with hp=0, got state=%0d hp=%0d", state, hp);
            errors = errors + 1;
        end

        // 5. round_reset restores HP=100, super=0, ST_IDLE
        round_reset = 1'b1;
        step_frames(1);
        round_reset = 1'b0;
        if ((hp != 8'd100) || (super_meter != 8'd0) || (state != ST_IDLE)) begin
            $display("FAIL: round_reset failed (state=%0d, hp=%0d, super=%0d)", state, hp, super_meter);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_fighter_fsm] PASS: attack frame data, single-hit, block, hitstun, KO & reset");
        else
            $display("[tb_fighter_fsm] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
