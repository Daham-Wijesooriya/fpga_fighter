// =============================================================================
// Module: fighter_fsm
// Description:
//   Phase 3 arcade fighting-game finite state machine for a single fighter.
//   Updates strictly on the 1-cycle 60 Hz frame_tick pulse.
//
//   States:
//     ST_IDLE    (0) - Standing neutral
//     ST_WALK    (1) - Walking left or right
//     ST_JUMP    (2) - Airborne
//     ST_CROUCH  (3) - Grounded crouch
//     ST_ATTACK  (4) - Startup (4f) -> Active hitbox (7f) -> Recovery (9f)
//     ST_BLOCK   (5) - Blockstun (10f) after blocking while holding back
//     ST_HITSTUN (6) - Hitstun (16f normal / 24f super) with knockback
//     ST_KO      (7) - Knocked out (HP == 0)
//
//   Combat rules:
//     - Rising-edge triggered normal attack (F / J): 10 dmg, 2 chip, +15 super
//     - Super attack (G / K when super_meter == 100): 25 dmg, 6 chip, long reach
//     - Hold-back while grounded blocks incoming hits (chip leaves >= 1 HP)
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module fighter_fsm (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_tick,
    input  wire       round_reset,
    input  wire       round_over,
    // Controls
    input  wire       move_left,
    input  wire       move_right,
    input  wire       attack_btn,     // Fast punch
    input  wire       kick_btn,       // Medium/long-reach kick
    input  wire       super_btn,      // Super beam at 100% meter
    // Physics state feedback
    input  wire [9:0] x,
    input  wire [9:0] y_bottom,
    input  wire [7:0] height,
    input  wire       on_ground,
    input  wire       is_crouching,
    input  wire       facing_right,
    // Combat interaction with opponent
    input  wire       got_hit,        // Opponent's active hitbox overlaps our hurtbox
    input  wire       got_hit_kick,   // Incoming hit is a Kick
    input  wire       got_hit_super,  // Incoming hit is a Super attack
    input  wire       my_hit_landed,  // Our active hitbox overlapped opponent this tick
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
    output reg        atk_is_super,   // 1 if current attack is a Super attack
    output wire       atk_active,     // 1 during active frames before hit connects
    output wire       atk_box_vis,    // 1 during active frames (for visual hitbox draw)
    output wire [9:0] atk_x0,
    output wire [9:0] atk_x1,
    output wire [9:0] atk_y0,
    output wire [9:0] atk_y1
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

    localparam [4:0] SUP_ACTIVE_END    = 5'd15; // Super active frames 4..14 (11 frames)
    localparam [4:0] SUP_TOTAL_FRAMES  = 5'd28;

    localparam [4:0] BLOCKSTUN_FRAMES  = 5'd10;
    localparam [4:0] HITSTUN_NORMAL    = 5'd16;
    localparam [4:0] HITSTUN_KICK      = 5'd20;
    localparam [4:0] HITSTUN_SUPER     = 5'd24;

    localparam [7:0] DMG_NORMAL        = 8'd10;
    localparam [7:0] DMG_KICK          = 8'd15;
    localparam [7:0] DMG_SUPER         = 8'd25;
    localparam [7:0] CHIP_NORMAL       = 8'd2;
    localparam [7:0] CHIP_KICK         = 8'd3;
    localparam [7:0] CHIP_SUPER        = 8'd6;

    localparam [7:0] SUP_GAIN_HIT      = 8'd18;
    localparam [7:0] SUP_GAIN_KICK     = 8'd22;
    localparam [7:0] SUP_GAIN_BLOCKED  = 8'd10;
    localparam [7:0] SUP_GAIN_TAKEN    = 8'd12;

    localparam [9:0] FIGHTER_W         = 10'd64;
    localparam [9:0] PUNCH_REACH       = 10'd44;
    localparam [9:0] KICK_REACH        = 10'd60;
    localparam [9:0] SUPER_REACH       = 10'd96;

    // -------------------------------------------------------------------------
    // Internal Registers
    // -------------------------------------------------------------------------
    reg attack_prev;
    reg kick_prev;
    reg super_prev;
    reg hit_registered;

    wire attack_edge = attack_btn && !attack_prev;
    wire kick_edge   = kick_btn   && !kick_prev;
    wire super_edge  = super_btn  && !super_prev;

    // Hold-back to block when grounded and not committed to an attack/hitstun/KO
    wire holding_back = (facing_right && move_left && !move_right) ||
                        (!facing_right && move_right && !move_left);
    wire can_block    = on_ground && holding_back &&
                        (state != ST_ATTACK) && (state != ST_HITSTUN) && (state != ST_KO);

    assign move_lock  = round_over ||
                        (state == ST_ATTACK) || (state == ST_BLOCK) ||
                        (state == ST_HITSTUN) || (state == ST_KO);

    // Active hitbox window
    wire [4:0] active_start = atk_is_kick ? KICK_START : PUNCH_START;
    wire [4:0] active_end   = atk_is_super ? SUP_ACTIVE_END :
                              (atk_is_kick ? KICK_END : PUNCH_END);
    wire [4:0] total_end    = atk_is_super ? SUP_TOTAL_FRAMES :
                              (atk_is_kick ? KICK_TOTAL : PUNCH_TOTAL);

    wire in_active_window = (state == ST_ATTACK) &&
                            (state_timer >= active_start) &&
                            (state_timer < active_end);

    assign atk_box_vis = in_active_window;
    assign atk_active  = in_active_window && !hit_registered && !round_over;

    // Active Hitbox Coordinates (clamped safely to screen bounds)
    wire [9:0] reach = atk_is_super ? SUPER_REACH :
                       (atk_is_kick ? KICK_REACH : PUNCH_REACH);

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

    // Damage & super saturation helpers
    wire [7:0] raw_dmg  = got_hit_super ? DMG_SUPER  :
                          (got_hit_kick ? DMG_KICK   : DMG_NORMAL);
    wire [7:0] raw_chip = got_hit_super ? CHIP_SUPER :
                          (got_hit_kick ? CHIP_KICK  : CHIP_NORMAL);
    wire [4:0] raw_stun = got_hit_super ? HITSTUN_SUPER :
                          (got_hit_kick ? HITSTUN_KICK  : HITSTUN_NORMAL);

    wire [7:0] hp_after_hit   = (hp > raw_dmg) ? (hp - raw_dmg) : 8'd0;
    // Blocking chip damage never causes KO (leaves at least 1 HP)
    wire [7:0] hp_after_block = (hp > (raw_chip + 8'd1)) ? (hp - raw_chip)
                                                         : ((hp > 8'd1) ? 8'd1 : hp);

    function [7:0] add_super;
        input [7:0] cur;
        input [7:0] delta;
        reg   [8:0] sum;
        begin
            sum = {1'b0, cur} + {1'b0, delta};
            add_super = (sum > 9'd100) ? 8'd100 : sum[7:0];
        end
    endfunction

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
            super_prev     <= 1'b0;
            hit_registered <= 1'b0;
            atk_is_kick    <= 1'b0;
            atk_is_super   <= 1'b0;
            kb_pulse       <= 1'b0;
            kb_right       <= 1'b0;
            kb_heavy       <= 1'b0;
        end else if (frame_tick) begin
            attack_prev <= attack_btn;
            kick_prev   <= kick_btn;
            super_prev  <= super_btn;
            kb_pulse    <= 1'b0;

            if (round_reset) begin
                state          <= ST_IDLE;
                state_timer    <= 5'd0;
                hp             <= 8'd100;
                super_meter    <= 8'd0;
                hit_registered <= 1'b0;
                atk_is_kick    <= 1'b0;
                atk_is_super   <= 1'b0;
                kb_pulse       <= 1'b0;
            end else begin
                // Track if our own attack connected this tick (single-hit per swing)
                if (atk_active && my_hit_landed) begin
                    hit_registered <= 1'b1;
                    if (!atk_is_super) begin
                        super_meter <= add_super(super_meter, atk_is_kick ? SUP_GAIN_KICK : SUP_GAIN_HIT);
                    end
                end

                // Priority 1: Incoming Hit / Block / KO
                if (got_hit && !round_over && (state != ST_KO)) begin
                    kb_pulse <= 1'b1;
                    kb_right <= ~facing_right; // Push away from opponent
                    if (can_block) begin
                        state       <= ST_BLOCK;
                        state_timer <= BLOCKSTUN_FRAMES;
                        hp          <= hp_after_block;
                        kb_heavy    <= 1'b0;
                        super_meter <= add_super(super_meter, SUP_GAIN_BLOCKED);
                    end else begin
                        hp          <= hp_after_hit;
                        kb_heavy    <= 1'b1;
                        super_meter <= add_super(super_meter, SUP_GAIN_TAKEN);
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
                    // Freeze winner/survivor in neutral stance during KO banner
                    state       <= ST_IDLE;
                    state_timer <= 5'd0;
                end else begin
                    // Priority 2: Normal State Progression
                    case (state)
                        ST_ATTACK: begin
                            if (state_timer + 5'd1 >= total_end) begin
                                state        <= on_ground ? (is_crouching ? ST_CROUCH : ST_IDLE) : ST_JUMP;
                                state_timer  <= 5'd0;
                                atk_is_kick  <= 1'b0;
                                atk_is_super <= 1'b0;
                            end else begin
                                state_timer <= state_timer + 5'd1;
                            end
                        end

                        ST_BLOCK, ST_HITSTUN: begin
                            if (state_timer <= 5'd1) begin
                                state       <= on_ground ? ST_IDLE : ST_JUMP;
                                state_timer <= 5'd0;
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
                                atk_is_super   <= 1'b1;
                                super_meter    <= 8'd0;
                            end else if (kick_edge) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b1;
                                atk_is_super   <= 1'b0;
                            end else if (attack_edge) begin
                                state          <= ST_ATTACK;
                                state_timer    <= 5'd0;
                                hit_registered <= 1'b0;
                                atk_is_kick    <= 1'b0;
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
