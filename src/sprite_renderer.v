// =============================================================================
// Module: sprite_renderer
// Description:
//   Phase 6 native 64x128 sprite animation & transform mapper (zero extra BRAM).
//   Features:
//     - 3-phase attack choreography (startup wind-up -> forward strike lunge ->
//       recovery follow-through) for Punch, Kick, and Super
//     - Smooth 4-step walk cycle (WALK_0 -> IDLE_0 -> WALK_1 -> IDLE_1) with
//       subtle vertical stride bob
//     - Dynamic jump apex / landing transition
//     - Braced block recoil slide & cyan guard shimmer
//     - 3-stage KO fall animation (airborne stagger -> fall -> 90-deg floor
//       slam with bounce)
//     - Hardware horizontal flipping & hitstun flash
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module sprite_renderer (
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [9:0]  fighter_x,     // Left edge of 64px hurtbox (or 128px if scale_2x)
    input  wire [9:0]  fighter_y_bot, // Feet Y coordinate
    input  wire        scale_2x,      // 1 = 128x256 Select Screen preview; 0 = 64x128 gameplay
    input  wire        facing_right,
    input  wire [2:0]  state,
    input  wire [4:0]  state_timer,   // Current FSM frame counter
    input  wire        atk_is_kick,   // 1 = Kick move during ST_ATTACK
    input  wire        atk_is_special,// 1 = Special fireball cast during ST_ATTACK
    input  wire        atk_is_super,  // 1 = Super move during ST_ATTACK
    input  wire [4:0]  ko_anim_cnt,   // 0..24 KO fall animation timer
    input  wire [4:0]  anim_cnt,      // 60 Hz animation counter
    input  wire        hit_flash,     // 15 Hz hitstun strobe
    input  wire        is_dashing,    // Dash/backstep lean & speed-line tint
    // BRAM ROM interface (compact 64x112 x 9 frames -> 16-bit address, 65,536 depth)
    output wire [15:0] rom_addr,
    input  wire        rom_opaque,    // 1 = non-transparent pixel
    input  wire [15:0] rom_rgb,       // RGB565 color from fighter palette ROM
    // Compositor output
    output wire        sprite_active,
    output reg  [15:0] sprite_rgb
);

    // State Encoding (matches fighter_fsm)
    localparam [2:0] ST_IDLE    = 3'd0;
    localparam [2:0] ST_WALK    = 3'd1;
    localparam [2:0] ST_JUMP    = 3'd2;
    localparam [2:0] ST_CROUCH  = 3'd3;
    localparam [2:0] ST_ATTACK  = 3'd4;
    localparam [2:0] ST_BLOCK   = 3'd5;
    localparam [2:0] ST_HITSTUN = 3'd6;
    localparam [2:0] ST_KO      = 3'd7;

    // Animation Frame Indices in p1_sprites.mem / p2_sprites.mem
    localparam [3:0] FR_IDLE_0  = 4'd0;
    localparam [3:0] FR_IDLE_1  = 4'd1;
    localparam [3:0] FR_WALK_0  = 4'd2;
    localparam [3:0] FR_WALK_1  = 4'd3;
    localparam [3:0] FR_JUMP    = 4'd4;
    localparam [3:0] FR_CROUCH  = 4'd5;
    localparam [3:0] FR_ATTACK  = 4'd6;
    localparam [3:0] FR_HIT_KO  = 4'd7;
    localparam [3:0] FR_KICK    = 4'd8;

    // Attack phase thresholds (matching fighter_fsm frame data)
    wire [4:0] atk_act_start = atk_is_kick ? 5'd6  : 5'd4;
    wire [4:0] atk_act_end   = atk_is_super ? 5'd15 : (atk_is_kick ? 5'd14 : 5'd11);
    wire       atk_in_start  = (state == ST_ATTACK) && (state_timer < atk_act_start);
    wire       atk_in_act    = (state == ST_ATTACK) && (state_timer >= atk_act_start) && (state_timer < atk_act_end);
    wire       atk_in_follow = (state == ST_ATTACK) && (state_timer >= atk_act_end) && (state_timer < (atk_act_end + 5'd4));

    // KO fall phases: 0..7 airborne stagger, 8..15 falling, 16..24 flat slam + bounce
    wire is_ko       = (state == ST_KO);
    wire ko_stagger  = is_ko && (ko_anim_cnt < 5'd8);
    wire ko_falling  = is_ko && (ko_anim_cnt >= 5'd8) && (ko_anim_cnt < 5'd16);
    wire ko_flat     = is_ko && (ko_anim_cnt >= 5'd16);
    wire ko_bounce   = is_ko && (ko_anim_cnt >= 5'd16) && (ko_anim_cnt < 5'd20);

    // -------------------------------------------------------------------------
    // 1. Multi-Phase Animation Frame Selector & Visual Motion Offsets
    // -------------------------------------------------------------------------
    reg [3:0]        frame_id;
    reg signed [5:0] fwd_off; // Signed offset along facing direction (+ = forward)
    reg signed [5:0] y_off;   // Signed vertical visual offset (- = up)

    always @(*) begin
        frame_id = FR_IDLE_0;
        fwd_off  = 6'sd0;
        y_off    = 6'sd0;

        case (state)
            ST_IDLE: begin
                if (is_dashing) begin
                    frame_id = FR_WALK_0;
                    fwd_off  = 6'sd4;
                end else begin
                    frame_id = anim_cnt[4] ? FR_IDLE_1 : FR_IDLE_0;
                end
            end

            ST_WALK: begin
                if (is_dashing) begin
                    frame_id = FR_WALK_0;
                    fwd_off  = 6'sd4;
                    y_off    = -6'sd2;
                end else begin
                    // Smooth 4-phase stride cycle with subtle vertical step bob
                    case (anim_cnt[4:3])
                        2'd0: begin frame_id = FR_WALK_0; y_off = -6'sd2; end
                        2'd1: begin frame_id = FR_IDLE_0; y_off =  6'sd0; end
                        2'd2: begin frame_id = FR_WALK_1; y_off = -6'sd2; end
                        2'd3: begin frame_id = FR_IDLE_1; y_off =  6'sd0; end
                    endcase
                end
            end

            ST_JUMP: begin
                // Tucked jump pose at apex, landing-ready stride near floor
                if (fighter_y_bot < 10'd348)
                    frame_id = FR_JUMP;
                else
                    frame_id = FR_WALK_0;
            end

            ST_CROUCH: begin
                frame_id = FR_CROUCH;
            end

            ST_ATTACK: begin
                if (atk_is_special) begin
                    // Fireball cast: brief crouch charge -> forward ki-blast thrust
                    if (state_timer < 5'd7) begin
                        frame_id = FR_CROUCH;
                        fwd_off  = -6'sd4;
                    end else if (state_timer < 5'd18) begin
                        frame_id = FR_ATTACK;
                        fwd_off  = 6'sd7;
                    end else begin
                        frame_id = FR_IDLE_1;
                        fwd_off  = 6'sd2;
                    end
                end else if (atk_in_start) begin
                    // Startup anticipation wind-up
                    frame_id = atk_is_super ? FR_CROUCH : FR_WALK_1;
                    fwd_off  = -6'sd4;
                end else if (atk_in_act) begin
                    // Active strike lunge
                    frame_id = atk_is_kick ? FR_KICK : FR_ATTACK;
                    fwd_off  = atk_is_super ? 6'sd10 : (atk_is_kick ? 6'sd8 : 6'sd6);
                end else if (atk_in_follow) begin
                    // Follow-through ease back
                    frame_id = atk_is_kick ? FR_KICK : FR_ATTACK;
                    fwd_off  = 6'sd3;
                end else begin
                    // Recovery back to guard stance
                    frame_id = FR_IDLE_1;
                    fwd_off  = 6'sd1;
                end
            end

            ST_BLOCK: begin
                // Braced guard with subtle knockback recoil
                frame_id = FR_IDLE_1;
                fwd_off  = (state_timer > 5'd5) ? -6'sd4 : -6'sd2;
            end

            ST_HITSTUN: begin
                // Recoil jitter during hitstun
                frame_id = FR_HIT_KO;
                fwd_off  = hit_flash ? -6'sd5 : -6'sd2;
            end

            ST_KO: begin
                frame_id = FR_HIT_KO;
                if (ko_stagger) begin
                    fwd_off = -6'sd6;
                    y_off   = -6'sd12;
                end else if (ko_falling) begin
                    fwd_off = -6'sd10;
                    y_off   = -6'sd4;
                end else if (ko_bounce) begin
                    fwd_off = -6'sd12;
                    y_off   = -6'sd4;
                end else begin
                    fwd_off = -6'sd12;
                    y_off   =  6'sd0;
                end
            end

            default: begin
                frame_id = FR_IDLE_0;
            end
        endcase
    end

    // Convert signed facing-relative offset into screen X/Y coordinates
    wire signed [10:0] dx_signed = facing_right ? $signed({{5{fwd_off[5]}}, fwd_off})
                                                : -$signed({{5{fwd_off[5]}}, fwd_off});
    wire signed [10:0] dy_signed = $signed({{5{y_off[5]}}, y_off});

    wire signed [10:0] rx_raw = $signed({1'b0, fighter_x})     + dx_signed;
    wire signed [10:0] ry_raw = $signed({1'b0, fighter_y_bot}) + dy_signed;

    wire [9:0] render_x     = (rx_raw < 11'sd0)   ? 10'd0   :
                              (rx_raw > 11'sd576) ? 10'd576 : rx_raw[9:0];
    wire [9:0] render_y_bot = (ry_raw < 11'sd128) ? 10'd128 :
                              (ry_raw > 11'sd479) ? 10'd479 : ry_raw[9:0];

    // -------------------------------------------------------------------------
    // 2. Native 64x128 Bounding Box, Horizontal Flip & KO Floor Slam Rotation
    // -------------------------------------------------------------------------
    // Upright box (native 64x128 gameplay or 128x256 Select Screen preview)
    wire [9:0] box_w   = scale_2x ? 10'd128 : 10'd64;
    wire [9:0] box_h   = scale_2x ? 10'd256 : 10'd128;
    wire [9:0] norm_y0 = (render_y_bot >= box_h) ? (render_y_bot - box_h) : 10'd0;
    wire       in_norm = !ko_flat &&
                         (pixel_x >= render_x) && (pixel_x < (render_x + box_w)) &&
                         (pixel_y >= norm_y0)  && (pixel_y < render_y_bot);

    wire [9:0] norm_lx    = pixel_x - render_x;
    wire [9:0] norm_ly    = pixel_y - norm_y0;
    wire [5:0] norm_lx_sc = scale_2x ? norm_lx[6:1] : norm_lx[5:0];
    wire [6:0] norm_ly_sc = scale_2x ? norm_ly[7:1] : norm_ly[6:0];
    wire [5:0] norm_sx    = facing_right ? norm_lx_sc : (6'd63 - norm_lx_sc);
    wire [6:0] norm_sy    = norm_ly_sc;

    // Flat KO box: fighter rotated 90 degrees onto back (128 wide x 64 tall)
    wire [9:0] ko_x0 = (render_x >= 10'd32) ? (render_x - 10'd32) : 10'd0;
    wire [9:0] ko_x1 = ((ko_x0 + 10'd128) <= 10'd640) ? (ko_x0 + 10'd128) : 10'd640;
    wire [9:0] ko_y0 = render_y_bot - 10'd64;
    wire       in_ko = ko_flat &&
                       (pixel_x >= ko_x0) && (pixel_x < ko_x1) &&
                       (pixel_y >= ko_y0) && (pixel_y < render_y_bot);

    wire [9:0] ko_lx = pixel_x - ko_x0;
    wire [9:0] ko_ly = pixel_y - ko_y0;
    wire [6:0] ko_sy = facing_right ? ko_lx[6:0] : (7'd127 - ko_lx[6:0]);
    wire [5:0] ko_sx = ko_ly[5:0];

    wire       in_box   = in_norm || in_ko;
    wire [5:0] spr_x    = ko_flat ? ko_sx : norm_sx;
    wire [6:0] raw_sy   = ko_flat ? ko_sy : norm_sy;
    wire       in_spr_y = (raw_sy >= 7'd16);
    wire [6:0] spr_y    = in_spr_y ? (raw_sy - 7'd16) : 7'd0;

    // frame_id * 7168 = (frame_id << 13) - (frame_id << 10) (zero DSPs)
    wire [16:0] fr_base = {frame_id, 13'd0} - {3'd0, frame_id, 10'd0};
    assign rom_addr      = fr_base[15:0] + {3'd0, spr_y, spr_x};
    assign sprite_active = in_box && in_spr_y && rom_opaque;

    // -------------------------------------------------------------------------
    // 3. Visual Tint Post-Processing (Super Charge, Dash Streak, Hitstun, KO)
    // -------------------------------------------------------------------------
    always @(*) begin
        if (((state == ST_HITSTUN) || ko_stagger) && hit_flash) begin
            sprite_rgb = 16'hFFE0;
        end else if (atk_in_start && atk_is_super && hit_flash) begin
            // Golden anticipation flash during Super startup charge
            sprite_rgb = 16'hFFF0;
        end else if ((state == ST_ATTACK) && atk_is_special && (state_timer < 5'd7) && hit_flash) begin
            // Bright cyan-white ki charge pulse during fireball windup
            sprite_rgb = 16'hAFFF;
        end else if (is_dashing && pixel_y[1] && hit_flash) begin
            // Crisp cyan-white dash speed-streak shimmer
            sprite_rgb = 16'hAFFF;
        end else if (ko_flat) begin
            // Halve RGB565 brightness once defeated fighter hits the ground
            sprite_rgb = {1'b0, rom_rgb[15:12], 1'b0, rom_rgb[10:6], 1'b0, rom_rgb[4:1]};
        end else begin
            sprite_rgb = rom_rgb;
        end
    end

endmodule
