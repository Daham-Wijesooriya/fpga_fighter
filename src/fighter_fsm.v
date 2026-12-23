// =============================================================================
// Module: fighter_fsm
// Description:
//   Phase 7 arcade fighting-game finite state machine for a single fighter.
//   Updates strictly on the 1-cycle 60 Hz frame_tick pulse.
//
//   States:
//     ST_IDLE    (0) - Standing neutral
//     ST_WALK    (1) - Walking left or right
//     ST_JUMP    (2) - Airborne
//     ST_CROUCH  (3) - Grounded crouch
//     ST_ATTACK  (4) - Punch / Kick / Special fireball cast / Super
//     ST_BLOCK   (5) - Blockstun (10f) after blocking while holding back
//     ST_HITSTUN (6) - Hitstun (16f punch / 18f proj / 20f kick / 24f super)
//     ST_KO      (7) - Knocked out (HP == 0)
//
//   Phase 7 features:
//     - Special fireball move (R / Numpad 5 / I): spawns projectile at f=7,
//       20f cooldown, 1 active projectile per fighter, +6 super on cast
//     - Chain cancels: Punch -> Kick -> Special -> Super on hit
//     - Combo tracking & arcade damage scaling (100% / 87.5% / 75% / 62.5%)
//     - Glitch-free impact toggles (hit_tog / blk_tog) for combo/proj FX
//     - Best-of-3 round_reset preserves super_meter; match_reset clears it
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module fighter_fsm (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_tick,
    input  wire       round_reset,    // Resets HP/pos/state; preserves super_meter
    input  wire       match_reset,    // Full match reset (clears super_meter)
    input  wire       round_over,
    // Fighter archetypes (0 Ryuji, 1 Cyber, 2 Brawler, 3 Striker)
    input  wire [1:0] char_id,
    input  wire [1:0] opp_char_id,
    // Controls
    input  wire       move_left,
    input  wire       move_right,
    input  wire       attack_btn,     // Fast punch
    input  wire       kick_btn,       // Medium/long-reach kick
    input  wire       special_btn,    // Fireball / Ki-blast special move
    input  wire       super_btn,      // Super beam at 100% meter
    // Physics state feedback
    input  wire [9:0] x,
    input  wire [9:0] y_bottom,
    input  wire [7:0] height,
    input  wire       on_ground,
    input  wire       is_crouching,
    input  wire       facing_right,
    // Projectile interaction
    input  wire       proj_active_in, // 1 while my fireball is still on screen
    input  wire       got_hit_proj,   // Opponent's fireball hit my hurtbox
    input  wire       my_proj_hit,    // My fireball hit opponent this tick
    // Combat interaction with opponent
    input  wire       got_hit,        // Opponent's active melee hitbox overlaps hurtbox
    input  wire       got_hit_kick,   // Incoming melee hit is a Kick
    input  wire       got_hit_super,  // Incoming melee hit is a Super attack
    input  wire       my_hit_landed,  // Our active melee hitbox overlapped opponent
    // FSM & Combat outputs
    output reg  [2:0] state,
    output reg  [4:0] state_timer,
    output reg  [7:0] hp,             // 0..100
    output reg  [7:0] super_meter,    // 0..100
    output wire       move_lock,      // Prevents walking/jumping during attack/hit/block/KO
    output reg        kb_pulse,       // 1-frame_tick knockback trigger for fighter_physics
    output reg        kb_right,       // Knockback direction (1 = push right, 0 = push left)
    output reg        kb_heavy,       // 1 = heavy knockback (hit), 0 = light (block)
    output reg        atk_is_kick,    // 1 if current attack is a Kick
    output reg        atk_is_special, // 1 if current attack is a Special fireball
    output reg        atk_is_super,   // 1 if current attack is a Super attack
    output wire       proj_spawn,     // 1-frame_tick pulse to spawn fireball
    output wire       atk_active,     // 1 during active melee frames before hit connects
    output wire       atk_box_vis,    // 1 during active melee frames (for FX draw)
    output wire [9:0] atk_x0,
    output wire [9:0] atk_x1,
    output wire [9:0] atk_y0,
    output wire [9:0] atk_y1,
    // Combo & FX event outputs
    output reg  [3:0] combo_disp,     // Hits taken in current/recent combo (0..15)
    output reg        hit_tog,        // Toggles on every unblocked hit taken
    output reg        blk_tog         // Toggles on every blocked hit taken
);

    // -------------------------------------------------------------------------
    // State Encoding
    // -------------------------------------------------------------------------
    localparam [2:0] ST_IDLE    = 3'd0;
    localparam [2:0] ST_WALK    = 3'd1;
    localparam [2:0] ST_JUMP    = 3'd2;
    localparam [2:0] ST_CROUCH  = 3'd3;
    localparam [2:0] ST_ATTACK  = 3'd4;
    localparam [2:0] ST_BLOCK   = 3'd5;
    localparam [2:0] ST_HITSTUN = 3'd6;
    localparam [2:0] ST_KO      = 3'd7;

    // -------------------------------------------------------------------------
    // Frame Data & Damage Constants
    // -------------------------------------------------------------------------
    localparam [4:0] PUNCH_START       = 5'd4;
    localparam [4:0] PUNCH_END         = 5'd11; // Active frames 4..10 (7 frames)
    localparam [4:0] PUNCH_TOTAL       = 5'd20;

    localparam [4:0] KICK_START        = 5'd6;
    localparam [4:0] KICK_END          = 5'd14; // Active frames 6..13 (8 frames)
    localparam [4:0] KICK_TOTAL        = 5'd24;

    localparam [4:0] SPEC_SPAWN        = 5'd7;  // Spawn fireball on frame 7
    localparam [4:0] SPEC_TOTAL        = 5'd24;
    localparam [4:0] SPEC_CD_FRAMES    = 5'd20; // Cooldown between casts

    localparam [4:0] SUP_ACTIVE_END    = 5'd15; // Super active frames 4..14 (11 frames)
    localparam [4:0] SUP_TOTAL_FRAMES  = 5'd28;

    localparam [4:0] BLOCKSTUN_FRAMES  = 5'd10;
    localparam [4:0] HITSTUN_NORMAL    = 5'd16;
    localparam [4:0] HITSTUN_PROJ      = 5'd18;
    localparam [4:0] HITSTUN_KICK      = 5'd20;
    localparam [4:0] HITSTUN_SUPER     = 5'd24;

    localparam [7:0] DMG_NORMAL        = 8'd10;
    localparam [7:0] DMG_PROJ          = 8'd12;
    localparam [7:0] DMG_KICK          = 8'd15;
    localparam [7:0] DMG_SUPER         = 8'd25;
    localparam [7:0] CHIP_NORMAL       = 8'd2;
    localparam [7:0] CHIP_PROJ         = 8'd3;
    localparam [7:0] CHIP_KICK         = 8'd3;
    localparam [7:0] CHIP_SUPER        = 8'd6;

    localparam [7:0] SUP_GAIN_HIT      = 8'd18;
    localparam [7:0] SUP_GAIN_KICK     = 8'd22;
    localparam [7:0] SUP_GAIN_SPEC     = 8'd6;
    localparam [7:0] SUP_GAIN_PROJ_HIT = 8'd10;
    localparam [7:0] SUP_GAIN_BLOCKED  = 8'd10;
    localparam [7:0] SUP_GAIN_TAKEN    = 8'd12;

    localparam [5:0] COMBO_VIS_FRAMES  = 6'd54; // ~0.9 s display linger

    localparam [9:0] FIGHTER_W         = 10'd64;
    localparam [9:0] PUNCH_REACH       = 10'd44;
    localparam [9:0] KICK_REACH        = 10'd60;
    localparam [9:0] SUPER_REACH       = 10'd96;

    // -------------------------------------------------------------------------
    // Internal Registers
    // -------------------------------------------------------------------------
    reg       attack_prev;
    reg       kick_prev;
    reg       special_prev;
    reg       super_prev;
    reg       hit_registered;
    reg [4:0] spec_cd;
    reg [3:0] combo_taken;
    reg [5:0] combo_vis_tmr;

    wire attack_edge  = attack_btn  && !attack_prev;
    wire kick_edge    = kick_btn    && !kick_prev;
    wire special_edge = special_btn && !special_prev;
    wire super_edge   = super_btn   && !super_prev;

    wire can_special  = !proj_active_in && (spec_cd == 5'd0);

    // Hold-back to block when grounded and not committed to an attack/hitstun/KO
    wire holding_back = (facing_right && move_left && !move_right) ||
                        (!facing_right && move_right && !move_left);
    wire can_block    = on_ground && holding_back &&
                        (state != ST_ATTACK) && (state != ST_HITSTUN) && (state != ST_KO);

    assign move_lock  = round_over ||
                        (state == ST_ATTACK) || (state == ST_BLOCK) ||
                        (state == ST_HITSTUN) || (state == ST_KO);

    // Projectile spawn pulse (fires once at SPEC_SPAWN frame of ST_ATTACK)
    assign proj_spawn = (state == ST_ATTACK) && atk_is_special &&
                        (state_timer == SPEC_SPAWN) && !round_over;

    // Per-character combat archetypes (char_id 0 == exact baseline)
    wire [4:0] punch_start   = (char_id == 2'd1) ? 5'd3 : PUNCH_START;
    wire [4:0] kick_start    = (char_id == 2'd1) ? 5'd5 :
                               (char_id == 2'd2) ? 5'd7 : KICK_START;
    wire [9:0] kick_reach    = (char_id == 2'd3) ? 10'd70 : KICK_REACH;
    wire [7:0] sup_gain_kick = (char_id == 2'd3) ? 8'd26 : SUP_GAIN_KICK;

    wire [7:0] dmg_normal = (opp_char_id == 2'd2) ? 8'd13 :
                            (opp_char_id == 2'd1) ? 8'd9  : DMG_NORMAL;
    wire [7:0] dmg_proj   = (opp_char_id == 2'd2) ? 8'd14 :
                            (opp_char_id == 2'd1) ? 8'd11 : DMG_PROJ;
    wire [7:0] dmg_kick   = (opp_char_id == 2'd2) ? 8'd19 :
                            (opp_char_id == 2'd3) ? 8'd18 :
                            (opp_char_id == 2'd1) ? 8'd13 : DMG_KICK;
    wire [7:0] dmg_super  = (opp_char_id == 2'd2) ? 8'd30 :
                            (opp_char_id == 2'd3) ? 8'd26 :
                            (opp_char_id == 2'd1) ? 8'd23 : DMG_SUPER;

    // Active melee hitbox window (disabled during Special fireball cast)
    wire [4:0] active_start = atk_is_kick ? kick_start : punch_start;
    wire [4:0] active_end   = atk_is_super ? SUP_ACTIVE_END :
                              (atk_is_kick ? KICK_END : PUNCH_END);
    wire [4:0] total_end    = atk_is_super   ? SUP_TOTAL_FRAMES :
                              atk_is_special ? SPEC_TOTAL       :
                              (atk_is_kick   ? KICK_TOTAL : PUNCH_TOTAL);

    wire in_active_window = (state == ST_ATTACK) && !atk_is_special &&
                            (state_timer >= active_start) &&
                            (state_timer < active_end);

    assign atk_box_vis = in_active_window;
    assign atk_active  = in_active_window && !hit_registered && !round_over;

    // Active Hitbox Coordinates (clamped safely to screen bounds)
    wire [9:0] reach = atk_is_super ? SUPER_REACH :
                       (atk_is_kick ? kick_reach : PUNCH_REACH);

    assign atk_x0 = facing_right ? (x + FIGHTER_W)
                                 : ((x >= reach) ? (x - reach) : 10'd0);
    assign atk_x1 = facing_right ? (((x + FIGHTER_W + reach) < 10'd640) ? (x + FIGHTER_W + reach) : 10'd640)
                                 : x;

    // Vertical hitbox placement (mid-chest punch, mid-low kick, tall super)
    wire [9:0] box_y_off = atk_is_super ? 10'd104 :
                           atk_is_kick  ? 10'd64  :
                           (is_crouching ? 10'd58 : 10'd96);
    wire [9:0] box_h     = atk_is_super ? 10'd48 :
                           atk_is_kick  ? 10'd28 : 10'd24;

    assign atk_y0 = (y_bottom >= box_y_off) ? (y_bottom - box_y_off) : 10'd0;
    assign atk_y1 = atk_y0 + box_h;

    // Damage, chip & hitstun selection (priority: Super > Kick > Proj > Punch)
    wire any_hit = got_hit || got_hit_proj;

    wire [7:0] raw_dmg  = got_hit_super ? dmg_super  :
                          got_hit_kick  ? dmg_kick   :
                          got_hit_proj  ? dmg_proj   : dmg_normal;
    wire [7:0] raw_chip = got_hit_super ? CHIP_SUPER :
                          got_hit_kick  ? CHIP_KICK  :
                          got_hit_proj  ? CHIP_PROJ  : CHIP_NORMAL;
    wire [4:0] raw_stun = got_hit_super ? HITSTUN_SUPER :
                          got_hit_kick  ? HITSTUN_KICK  :
                          got_hit_proj  ? HITSTUN_PROJ  : HITSTUN_NORMAL;

    // Arcade combo damage scaling (shift-add only, 0 multipliers):
    //   hit 1: 100%, hit 2: 87.5%, hit 3: 75%, hit 4+: 62.5% (min 2 dmg)
    reg [7:0] scaled_dmg_calc;
    always @(*) begin
        if (state == ST_HITSTUN) begin
            if (combo_taken == 4'd1)
                scaled_dmg_calc = raw_dmg - {3'd0, raw_dmg[7:3]};
            else if (combo_taken == 4'd2)
                scaled_dmg_calc = raw_dmg - {2'd0, raw_dmg[7:2]};
            else
                scaled_dmg_calc = {1'b0, raw_dmg[7:1]} + {3'd0, raw_dmg[7:3]};
        end else begin
            scaled_dmg_calc = raw_dmg;
        end
    end

    wire [7:0] scaled_dmg     = (scaled_dmg_calc < 8'd2) ? 8'd2 : scaled_dmg_calc;
    wire [7:0] hp_after_hit   = (hp > scaled_dmg) ? (hp - scaled_dmg) : 8'd0;
    // Blocking chip damage never causes KO (leaves at least 1 HP)
    wire [7:0] hp_after_block = (hp > (raw_chip + 8'd1)) ? (hp - raw_chip)
                                                         : ((hp > 8'd1) ? 8'd1 : hp);

    wire [3:0] next_combo = (state == ST_HITSTUN)
                            ? ((combo_taken < 4'd15) ? (combo_taken + 4'd1) : 4'd15)
                            : 4'd1;

    function [7:0] add_super;
        input [7:0] cur;
        input [7:0] delta;
        reg   [8:0] sum;
        begin
            sum = {1'b0, cur} + {1'b0, delta};
            add_super = (sum > 9'd100) ? 8'd100 : sum[7:0];
        end
    endfunction

    // Chain-cancel eligibility during ST_ATTACK
    wire cancel_window = !atk_is_super &&
                         (hit_registered || (atk_is_special && (state_timer > 5'd9)));
    wire do_cancel_sup  = cancel_window && super_edge && (super_meter >= 8'd100);
    wire do_cancel_spec = cancel_window && !atk_is_special && hit_registered &&
                          special_edge && can_special;
    wire do_cancel_kick = cancel_window && !atk_is_kick && !atk_is_special &&
                          hit_registered && kick_edge;

    // -------------------------------------------------------------------------
    // 60 Hz Synchronous FSM Update
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_IDLE;
            state_timer    <= 5'd0;
            hp             <= 8'd100;
            super_meter    <= 8'd0;
            attack_prev    <= 1'b0;
            kick_prev      <= 1'b0;
            special_prev   <= 1'b0;
            super_prev     <= 1'b0;
            hit_registered <= 1'b0;
            spec_cd        <= 5'd0;
            combo_taken    <= 4'd0;
            combo_disp     <= 4'd0;
            combo_vis_tmr  <= 6'd0;
            atk_is_kick    <= 1'b0;
            atk_is_special <= 1'b0;
            atk_is_super   <= 1'b0;
            kb_pulse       <= 1'b0;
            kb_right       <= 1'b0;
            kb_heavy       <= 1'b0;
            hit_tog        <= 1'b0;
            blk_tog        <= 1'b0;
        end else if (frame_tick) begin
            attack_prev  <= attack_btn;
            kick_prev    <= kick_btn;
            special_prev <= special_btn;
            super_prev   <= super_btn;
            kb_pulse     <= 1'b0;

            if (round_reset || match_reset) begin
                state          <= ST_IDLE;
                state_timer    <= 5'd0;
                hp             <= 8'd100;
                if (match_reset)
                    super_meter <= 8'd0;
                hit_registered <= 1'b0;
                spec_cd        <= 5'd0;
                combo_taken    <= 4'd0;
                combo_disp     <= 4'd0;
                combo_vis_tmr  <= 6'd0;
                atk_is_kick    <= 1'b0;
                atk_is_special <= 1'b0;
                atk_is_super   <= 1'b0;
                kb_pulse       <= 1'b0;
            end else begin
                // Special cooldown decrement
                if (spec_cd > 5'd0)
                    spec_cd <= spec_cd - 5'd1;

                // Combo display linger countdown
                if (combo_vis_tmr > 6'd0) begin
                    combo_vis_tmr <= combo_vis_tmr - 6'd1;
                    if (combo_vis_tmr == 6'd1)
                        combo_disp <= 4'd0;
                end

                // Track if our own melee attack connected this tick (single-hit per swing)
                if (atk_active && my_hit_landed) begin
                    hit_registered <= 1'b1;
                    if (!atk_is_super) begin
                        super_meter <= add_super(super_meter, atk_is_kick ? sup_gain_kick : SUP_GAIN_HIT);
                    end
                end else if (my_proj_hit) begin
                    super_meter <= add_super(super_meter, SUP_GAIN_PROJ_HIT);
                end

                // Priority 1: Incoming Hit / Block / KO (melee or projectile)
                if (any_hit && !round_over && (state != ST_KO)) begin
                    kb_pulse <= 1'b1;
                    kb_right <= ~facing_right; // Push away from opponent
                    if (can_block) begin
                        state       <= ST_BLOCK;
                        state_timer <= BLOCKSTUN_FRAMES;
                        hp          <= hp_after_block;
                        kb_heavy    <= 1'b0;
                        combo_taken <= 4'd0;
                        blk_tog     <= ~blk_tog;
                        super_meter <= add_super(super_meter, SUP_GAIN_BLOCKED);
                    end else begin
                        hp            <= hp_after_hit;
                        kb_heavy      <= 1'b1;
                        combo_taken   <= next_combo;
                        combo_disp    <= next_combo;
                        combo_vis_tmr <= COMBO_VIS_FRAMES;
                        hit_tog       <= ~hit_tog;
                        super_meter   <= add_super(super_meter, SUP_GAIN_TAKEN);
                        if (hp_after_hit == 8'd0) begin
                            state       <= ST_KO;
                            state_timer <= 5'd0;
                        end else begin
                            state       <= ST_HITSTUN;
                            state_timer <= raw_stun;
                        end
                    end
                end else if (state == ST_KO) begin
                    // Remain KO'd until round_reset
                    state <= ST_KO;
                end else if (round_over) begin
                    // Freeze winner/survivor in neutral stance during intro/banners
                    state          <= ST_IDLE;
                    state_timer    <= 5'd0;
                    atk_is_kick    <= 1'b0;
                    atk_is_special <= 1'b0;
                    atk_is_super   <= 1'b0;
                end else begin
                    // Priority 2: Normal State Progression & Chain Cancels
                    case (state)
                        ST_ATTACK: begin
                            if (do_cancel_sup) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b0;
                                atk_is_special <= 1'b0;
                                atk_is_super   <= 1'b1;
                                super_meter    <= 8'd0;
                            end else if (do_cancel_spec) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b0;
                                atk_is_special <= 1'b1;
                                atk_is_super   <= 1'b0;
                                spec_cd        <= SPEC_CD_FRAMES;
                                super_meter    <= add_super(super_meter, SUP_GAIN_SPEC);
                            end else if (do_cancel_kick) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b1;
                                atk_is_special <= 1'b0;
                                atk_is_super   <= 1'b0;
                            end else if (state_timer + 5'd1 >= total_end) begin
                                state          <= on_ground ? (is_crouching ? ST_CROUCH : ST_IDLE) : ST_JUMP;
                                state_timer    <= 5'd0;
                                atk_is_kick    <= 1'b0;
                                atk_is_special <= 1'b0;
                                atk_is_super   <= 1'b0;
                            end else begin
                                state_timer <= state_timer + 5'd1;
                            end
                        end

                        ST_BLOCK, ST_HITSTUN: begin
                            if (state_timer <= 5'd1) begin
                                state       <= on_ground ? ST_IDLE : ST_JUMP;
                                state_timer <= 5'd0;
                                combo_taken <= 4'd0;
                            end else begin
                                state_timer <= state_timer - 5'd1;
                            end
                        end

                        default: begin
                            // Neutral states (IDLE, WALK, JUMP, CROUCH)
                            if (super_edge && (super_meter >= 8'd100)) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b0;
                                atk_is_special <= 1'b0;
                                atk_is_super   <= 1'b1;
                                super_meter    <= 8'd0;
                            end else if (special_edge && can_special) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b0;
                                atk_is_special <= 1'b1;
                                atk_is_super   <= 1'b0;
                                spec_cd        <= SPEC_CD_FRAMES;
                                super_meter    <= add_super(super_meter, SUP_GAIN_SPEC);
                            end else if (kick_edge) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b1;
                                atk_is_special <= 1'b0;
                                atk_is_super   <= 1'b0;
                            end else if (attack_edge) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b0;
                                atk_is_special <= 1'b0;
                                atk_is_super   <= 1'b0;
                            end else if (!on_ground) begin
                                state <= ST_JUMP;
                            end else if (is_crouching) begin
                                state <= ST_CROUCH;
                            end else if (move_left ^ move_right) begin
                                state <= ST_WALK;
                            end else begin
                                state <= ST_IDLE;
                            end
                        end
                    endcase
                end
            end
        end
    end

endmodule
