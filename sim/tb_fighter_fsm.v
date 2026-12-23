// =============================================================================
// Testbench: tb_fighter_fsm
// Description:
//   Self-checking unit testbench for Phase 7 fighter_fsm.
//   Verifies Punch/Kick/Special frame data, proj_spawn pulse, Punch->Kick->Special
//   chain cancels, 3-hit combo counter & damage scaling, hit_tog/blk_tog toggles,
//   hold-back blocking, KO, round_reset preserving super_meter, and match_reset.
// =============================================================================

`timescale 1ns / 1ps

module tb_fighter_fsm;

    localparam [2:0] ST_IDLE    = 3'd0;
    localparam [2:0] ST_ATTACK  = 3'd4;
    localparam [2:0] ST_BLOCK   = 3'd5;
    localparam [2:0] ST_HITSTUN = 3'd6;
    localparam [2:0] ST_KO      = 3'd7;

    reg        clk, rst_n, frame_tick, round_reset, match_reset, round_over;
    reg  [1:0] char_id, opp_char_id;
    reg        move_left, move_right, attack_btn, kick_btn, special_btn, super_btn;
    reg  [9:0] x, y_bottom;
    reg  [7:0] height;
    reg        on_ground, is_crouching, facing_right;
    reg        proj_active_in, got_hit_proj, my_proj_hit;
    reg        got_hit, got_hit_kick, got_hit_super, my_hit_landed;

    wire [2:0] state;
    wire [4:0] state_timer;
    wire [7:0] hp, super_meter;
    wire       move_lock, kb_pulse, kb_right, kb_heavy;
    wire       atk_is_kick, atk_is_special, atk_is_super, proj_spawn;
    wire       atk_active, atk_box_vis;
    wire [9:0] atk_x0, atk_x1, atk_y0, atk_y1;
    wire [3:0] combo_disp;
    wire       hit_tog, blk_tog;

    fighter_fsm dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .frame_tick     (frame_tick),
        .round_reset    (round_reset),
        .match_reset    (match_reset),
        .round_over     (round_over),
        .char_id        (char_id),
        .opp_char_id    (opp_char_id),
        .move_left      (move_left),
        .move_right     (move_right),
        .attack_btn     (attack_btn),
        .kick_btn       (kick_btn),
        .special_btn    (special_btn),
        .super_btn      (super_btn),
        .x              (x),
        .y_bottom       (y_bottom),
        .height         (height),
        .on_ground      (on_ground),
        .is_crouching   (is_crouching),
        .facing_right   (facing_right),
        .proj_active_in (proj_active_in),
        .got_hit_proj   (got_hit_proj),
        .my_proj_hit    (my_proj_hit),
        .got_hit        (got_hit),
        .got_hit_kick   (got_hit_kick),
        .got_hit_super  (got_hit_super),
        .my_hit_landed  (my_hit_landed),
        .state          (state),
        .state_timer    (state_timer),
        .hp             (hp),
        .super_meter    (super_meter),
        .move_lock      (move_lock),
        .kb_pulse       (kb_pulse),
        .kb_right       (kb_right),
        .kb_heavy       (kb_heavy),
        .atk_is_kick    (atk_is_kick),
        .atk_is_special (atk_is_special),
        .atk_is_super   (atk_is_super),
        .proj_spawn     (proj_spawn),
        .atk_active     (atk_active),
        .atk_box_vis    (atk_box_vis),
        .atk_x0         (atk_x0),
        .atk_x1         (atk_x1),
        .atk_y0         (atk_y0),
        .atk_y1         (atk_y1),
        .combo_disp     (combo_disp),
        .hit_tog        (hit_tog),
        .blk_tog        (blk_tog)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors;
    reg saved_htog, saved_btog;
    reg [7:0] saved_super;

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
        errors         = 0;
        rst_n          = 1'b0;
        frame_tick     = 1'b0;
        round_reset    = 1'b0;
        match_reset    = 1'b0;
        round_over     = 1'b0;
        char_id        = 2'd0;
        opp_char_id    = 2'd0;
        move_left      = 1'b0;
        move_right     = 1'b0;
        attack_btn     = 1'b0;
        kick_btn       = 1'b0;
        special_btn    = 1'b0;
        super_btn      = 1'b0;
        x              = 10'd140;
        y_bottom       = 10'd380;
        height         = 8'd128;
        on_ground      = 1'b1;
        is_crouching   = 1'b0;
        facing_right   = 1'b1;
        proj_active_in = 1'b0;
        got_hit_proj   = 1'b0;
        my_proj_hit    = 1'b0;
        got_hit        = 1'b0;
        got_hit_kick   = 1'b0;
        got_hit_super  = 1'b0;
        my_hit_landed  = 1'b0;

        #20 rst_n = 1'b1;

        // 1. Punch startup -> active -> hit -> chain-cancel into Kick -> chain-cancel into Special!
        attack_btn = 1'b1;
        step_frames(1);
        attack_btn = 1'b0;
        if ((state != ST_ATTACK) || atk_active) begin
            $display("FAIL: expected ST_ATTACK startup with atk_active=0");
            errors = errors + 1;
        end
        step_frames(4); // timer == 4 => punch active
        if (!atk_active || (atk_x0 != 10'd204) || (atk_x1 != 10'd248)) begin
            $display("FAIL: expected active punch hitbox [204..248], got active=%b [%0d..%0d]", atk_active, atk_x0, atk_x1);
            errors = errors + 1;
        end
        my_hit_landed = 1'b1;
        step_frames(1);
        my_hit_landed = 1'b0;
        if (atk_active || (super_meter != 8'd18)) begin
            $display("FAIL: punch hit lockout/super failed (active=%b, super=%0d)", atk_active, super_meter);
            errors = errors + 1;
        end

        // Chain cancel Punch -> Kick
        kick_btn = 1'b1;
        step_frames(1);
        kick_btn = 1'b0;
        if (!atk_is_kick || (state != ST_ATTACK)) begin
            $display("FAIL: Punch->Kick chain cancel failed");
            errors = errors + 1;
        end
        step_frames(6); // timer == 6 => kick active [204..264]
        if (!atk_active || (atk_x1 != 10'd264)) begin
            $display("FAIL: expected active kick [204..264], got active=%b x1=%0d", atk_active, atk_x1);
            errors = errors + 1;
        end
        my_hit_landed = 1'b1;
        step_frames(1);
        my_hit_landed = 1'b0;
        if (super_meter != 8'd40) begin // 18 + 22
            $display("FAIL: kick super expected 40, got %0d", super_meter);
            errors = errors + 1;
        end

        // Chain cancel Kick -> Special fireball (+6 super = 46), verify proj_spawn at timer == 7
        special_btn = 1'b1;
        step_frames(1);
        special_btn = 1'b0;
        if (!atk_is_special || atk_active || (super_meter != 8'd46)) begin
            $display("FAIL: Kick->Special cancel failed (spec=%b, act=%b, sup=%0d)",
                     atk_is_special, atk_active, super_meter);
            errors = errors + 1;
        end
        step_frames(7); // timer == 7 => proj_spawn!
        #1;
        if (!proj_spawn) begin
            $display("FAIL: proj_spawn did not assert at timer==7 (tmr=%0d)", state_timer);
            errors = errors + 1;
        end
        step_frames(18); // finish special recovery
        if (state != ST_IDLE) begin
            $display("FAIL: expected ST_IDLE after special recovery, got %0d", state);
            errors = errors + 1;
        end

        // 2. Hold-back block: 2 chip dmg, ST_BLOCK, blk_tog toggles
        saved_btog = blk_tog;
        move_left  = 1'b1;
        got_hit    = 1'b1;
        step_frames(1);
        got_hit    = 1'b0;
        move_left  = 1'b0;
        if ((state != ST_BLOCK) || (hp != 8'd98) || !kb_pulse || kb_heavy || (blk_tog == saved_btog)) begin
            $display("FAIL: block check failed (state=%0d, hp=%0d, btog=%b)", state, hp, blk_tog);
            errors = errors + 1;
        end
        step_frames(11);

        // 3. 3-hit combo counter & damage scaling (10 -> 9 -> 8? Wait: 10, 15->14, 12->9)
        // Hit 1: Punch (10 dmg -> hp=88, combo=1)
        saved_htog = hit_tog;
        got_hit    = 1'b1;
        step_frames(1);
        got_hit    = 1'b0;
        if ((state != ST_HITSTUN) || (hp != 8'd88) || (combo_disp != 4'd1) || (hit_tog == saved_htog)) begin
            $display("FAIL: combo hit 1 failed (hp=%0d, cmb=%0d, htog=%b)", hp, combo_disp, hit_tog);
            errors = errors + 1;
        end
        // Hit 2: Kick while in HITSTUN (15 - 1 = 14 dmg -> hp=74, combo=2)
        saved_htog   = hit_tog;
        got_hit      = 1'b1;
        got_hit_kick = 1'b1;
        step_frames(1);
        got_hit      = 1'b0;
        got_hit_kick = 1'b0;
        if ((hp != 8'd74) || (combo_disp != 4'd2) || (hit_tog == saved_htog)) begin
            $display("FAIL: combo hit 2 scaling failed (hp=%0d, cmb=%0d)", hp, combo_disp);
            errors = errors + 1;
        end
        // Hit 3: Projectile while in HITSTUN (12 - 3 = 9 dmg -> hp=65, combo=3)
        got_hit_proj = 1'b1;
        step_frames(1);
        got_hit_proj = 1'b0;
        if ((hp != 8'd65) || (combo_disp != 4'd3)) begin
            $display("FAIL: combo hit 3 proj scaling failed (hp=%0d, cmb=%0d)", hp, combo_disp);
            errors = errors + 1;
        end

        // 4. round_reset restores HP=100, ST_IDLE, combo=0 while PRESERVING super_meter!
        saved_super = super_meter;
        round_reset = 1'b1;
        step_frames(1);
        round_reset = 1'b0;
        if ((hp != 8'd100) || (state != ST_IDLE) || (combo_disp != 4'd0) || (super_meter != saved_super)) begin
            $display("FAIL: round_reset failed (hp=%0d, st=%0d, cmb=%0d, sup=%0d vs %0d)",
                     hp, state, combo_disp, super_meter, saved_super);
            errors = errors + 1;
        end

        // 5. match_reset clears super_meter to 0
        match_reset = 1'b1;
        step_frames(1);
        match_reset = 1'b0;
        if (super_meter != 8'd0) begin
            $display("FAIL: match_reset did not clear super_meter (%0d)", super_meter);
            errors = errors + 1;
        end

        // 6. Combo scaling on chained Super hits:
        //    Hit 1: 25 (75 HP), Hit 2: 22 (53 HP), Hit 3: 19 (34 HP), Hit 4: 15 (19 HP)
        repeat (4) begin
            got_hit       = 1'b1;
            got_hit_super = 1'b1;
            step_frames(1);
            got_hit       = 1'b0;
            got_hit_super = 1'b0;
            step_frames(1);
        end
        if ((hp != 8'd19) || (state != ST_HITSTUN)) begin
            $display("FAIL: 4 chained supers expected hp=19 HITSTUN, got state=%0d hp=%0d", state, hp);
            errors = errors + 1;
        end
        // 2 more scaled supers finish the KO (19 -> 4 -> 0)
        repeat (2) begin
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

        // 7. Per-character archetype checks (Brawler damage & Striker kick reach)
        round_reset = 1'b1; step_frames(1); round_reset = 1'b0;
        opp_char_id = 2'd2; // Brawler punch = 13 dmg
        got_hit = 1'b1; step_frames(1); got_hit = 1'b0;
        if (hp != 8'd87) begin
            $display("FAIL: Brawler punch expected hp=87, got %0d", hp);
            errors = errors + 1;
        end
        round_reset = 1'b1; step_frames(1); round_reset = 1'b0;
        char_id = 2'd3; opp_char_id = 2'd0; // Striker kick reach = 70 px
        kick_btn = 1'b1; step_frames(1); kick_btn = 1'b0;
        step_frames(6);
        if ((atk_x1 - atk_x0) != 10'd70) begin
            $display("FAIL: Striker kick reach expected 70, got %0d", (atk_x1 - atk_x0));
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_fighter_fsm] PASS: special, chain cancels, combo scaling, archetypes, block, KO, round/match reset");
        else
            $display("[tb_fighter_fsm] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
