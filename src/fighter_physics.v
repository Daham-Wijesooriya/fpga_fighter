// =============================================================================
// Module: fighter_physics
// Description:
//   60 Hz arcade fighting-game movement & jump physics for a single fighter.
//   Updates strictly on the 1-cycle frame_tick pulse from vga_sync.
//   Features:
//     - Horizontal walking with stage wall clamping
//     - Grounded body-overlap pushbox prevention (jump-over still allowed)
//     - Jumping with signed vertical velocity & gravity (~120 px jump arc)
//     - Grounded crouching (reduces hurtbox height from 128 px to 84 px)
//     - Auto-facing toward opponent when grounded
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module fighter_physics #(
    parameter [9:0] INIT_X      = 10'd140,
    parameter       INIT_FACING = 1'b1     // 1 = facing right, 0 = facing left
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_tick,
    input  wire       round_reset,
    // Controls & Combat Hooks
    input  wire       move_left,
    input  wire       move_right,
    input  wire       jump,
    input  wire       crouch,
    input  wire       move_lock,     // Lock player movement during attack/hit/block/KO
    input  wire       is_ko,         // Collapsed KO height
    input  wire       kb_pulse,      // 1-tick knockback impulse
    input  wire       kb_right,      // 1 = push right, 0 = push left
    input  wire       kb_heavy,      // 1 = heavy hit knockback, 0 = light block pushback
    // Opponent position (for auto-facing & horizontal body collision)
    input  wire [9:0] opp_x,
    input  wire [9:0] opp_y_bottom,
    input  wire [7:0] opp_height,
    // Fighter state outputs
    output reg  [9:0] x,            // Left edge X coordinate
    output reg  [9:0] y_bottom,     // Feet Y coordinate (<= FLOOR_Y)
    output wire [7:0] height,       // Current hurtbox height (128, 84, or 36 when KO)
    output reg        on_ground,
    output reg        is_crouching,
    output reg        facing_right
);

    // -------------------------------------------------------------------------
    // Stage & Physics Constants
    // -------------------------------------------------------------------------
    localparam [9:0] FLOOR_Y     = 10'd380;
    localparam [9:0] FIGHTER_W   = 10'd64;
    localparam [7:0] STAND_H     = 8'd128;
    localparam [7:0] CROUCH_H    = 8'd84;
    localparam [7:0] KO_H        = 8'd36;

    localparam [9:0] STAGE_LEFT  = 10'd16;
    localparam [9:0] STAGE_RIGHT = 10'd560; // 624 - 64

    localparam [9:0] WALK_SPEED  = 10'd4;   // 4 px/frame = 240 px/s
    localparam signed [7:0] JUMP_VEL    = -8'sd15;
    localparam signed [7:0] GRAVITY     =  8'sd1;
    localparam signed [7:0] MAX_FALL    =  8'sd16;

    // -------------------------------------------------------------------------
    // Internal State
    // -------------------------------------------------------------------------
    reg signed [7:0] vy;
    reg signed [4:0] kb_vx; // Decaying horizontal knockback velocity (-16..+15)

    assign height = is_ko ? KO_H : (is_crouching ? CROUCH_H : STAND_H);

    // Combinational next-position helpers
    reg  [9:0] x_cand;
    wire       want_crouch = on_ground && crouch && !jump && !move_lock;
    wire [9:0] my_top      = y_bottom - {2'd0, height};
    wire [9:0] opp_top     = opp_y_bottom - {2'd0, opp_height};
    wire       y_overlap   = (y_bottom > opp_top) && (my_top < opp_y_bottom);

    // Next Y using explicitly signed 11-bit arithmetic to avoid unsigned promotion
    wire signed [10:0] vy_ext   = $signed({{3{vy[7]}}, vy});
    wire signed [10:0] y_signed = $signed({1'b0, y_bottom}) + vy_ext;

    // Signed knockback displacement helper
    wire signed [10:0] kb_ext   = $signed({{6{kb_vx[4]}}, kb_vx});
    wire signed [10:0] x_kb_raw = $signed({1'b0, x}) + kb_ext;

    always @(*) begin
        x_cand = x;
        if (kb_vx != 5'sd0) begin
            // Apply horizontal knockback clamped to stage walls
            if (x_kb_raw < $signed({1'b0, STAGE_LEFT}))
                x_cand = STAGE_LEFT;
            else if (x_kb_raw > $signed({1'b0, STAGE_RIGHT}))
                x_cand = STAGE_RIGHT;
            else
                x_cand = x_kb_raw[9:0];
        end else if (!move_lock && !want_crouch) begin
            if (move_left && !move_right) begin
                if (x > (STAGE_LEFT + WALK_SPEED))
                    x_cand = x - WALK_SPEED;
                else
                    x_cand = STAGE_LEFT;
            end else if (move_right && !move_left) begin
                if ((x + WALK_SPEED) < STAGE_RIGHT)
                    x_cand = x + WALK_SPEED;
                else
                    x_cand = STAGE_RIGHT;
            end
        end

        // Prevent walking through opponent when vertically overlapping
        if (y_overlap && !is_ko) begin
            if ((x < opp_x) && ((x_cand + FIGHTER_W) > opp_x)) begin
                if (opp_x >= (STAGE_LEFT + FIGHTER_W))
                    x_cand = opp_x - FIGHTER_W;
                else
                    x_cand = STAGE_LEFT;
            end else if ((x > opp_x) && (x_cand < (opp_x + FIGHTER_W))) begin
                if ((opp_x + FIGHTER_W) <= STAGE_RIGHT)
                    x_cand = opp_x + FIGHTER_W;
                else
                    x_cand = STAGE_RIGHT;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 60 Hz Synchronous Physics Update
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x            <= INIT_X;
            y_bottom     <= FLOOR_Y;
            vy           <= 8'sd0;
            kb_vx        <= 5'sd0;
            on_ground    <= 1'b1;
            is_crouching <= 1'b0;
            facing_right <= INIT_FACING;
        end else if (frame_tick) begin
            if (round_reset) begin
                x            <= INIT_X;
                y_bottom     <= FLOOR_Y;
                vy           <= 8'sd0;
                kb_vx        <= 5'sd0;
                on_ground    <= 1'b1;
                is_crouching <= 1'b0;
                facing_right <= INIT_FACING;
            end else begin
                // Horizontal position update
                x <= x_cand;

                // Knockback velocity impulse & friction decay
                if (kb_pulse) begin
                    if (kb_heavy)
                        kb_vx <= kb_right ? 5'sd8 : -5'sd8;
                    else
                        kb_vx <= kb_right ? 5'sd5 : -5'sd5;
                end else if (kb_vx > 5'sd0) begin
                    kb_vx <= kb_vx - 5'sd1;
                end else if (kb_vx < 5'sd0) begin
                    kb_vx <= kb_vx + 5'sd1;
                end

                // Auto-face opponent when grounded and not locked in combat
                if (on_ground && !move_lock) begin
                    if (x_cand < opp_x)
                        facing_right <= 1'b1;
                    else if (x_cand > opp_x)
                        facing_right <= 1'b0;
                end

                // Vertical physics: jump impulse, gravity, floor landing
                if (on_ground) begin
                    if (jump && !move_lock) begin
                        vy           <= JUMP_VEL;
                        on_ground    <= 1'b0;
                        is_crouching <= 1'b0;
                    end else begin
                        vy           <= 8'sd0;
                        y_bottom     <= FLOOR_Y;
                        is_crouching <= (!move_lock) ? crouch : 1'b0;
                    end
                end else begin
                    is_crouching <= 1'b0;
                    if (y_signed >= $signed({1'b0, FLOOR_Y})) begin
                        y_bottom  <= FLOOR_Y;
                        vy        <= 8'sd0;
                        on_ground <= 1'b1;
                    end else begin
                        y_bottom <= y_signed[9:0];
                        if (vy < MAX_FALL)
                            vy <= vy + GRAVITY;
                    end
                end
            end
        end
    end

endmodule
