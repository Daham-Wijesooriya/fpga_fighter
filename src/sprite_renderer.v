// =============================================================================
// Module: sprite_renderer
// Description:
//   Combinational sprite coordinate mapper, animation frame selector,
//   horizontal flipper, KO floor-rotation mapper, and 16-color RGB565 palette
//   LUT for a single 32x64 (rendered 2x2 = 64x128) arcade fighter sprite.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module sprite_renderer #(
    parameter IS_P2 = 0
) (
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [9:0]  fighter_x,     // Left edge of 64px hurtbox
    input  wire [9:0]  fighter_y_bot, // Feet Y coordinate
    input  wire        facing_right,
    input  wire [2:0]  state,
    input  wire        atk_is_kick,   // 1 = render Kick frame during ST_ATTACK
    input  wire [4:0]  anim_cnt,      // 60 Hz animation frame counter
    input  wire        hit_flash,     // 15 Hz hitstun strobe
    // BRAM ROM interface
    output wire [14:0] rom_addr,
    input  wire [3:0]  rom_pix,       // 4-bit palette index (0 = transparent)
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

    // Animation Frame Indices in fighter_sprites.mem
    localparam [3:0] FR_IDLE_0  = 4'd0;
    localparam [3:0] FR_IDLE_1  = 4'd1;
    localparam [3:0] FR_WALK_0  = 4'd2;
    localparam [3:0] FR_WALK_1  = 4'd3;
    localparam [3:0] FR_JUMP    = 4'd4;
    localparam [3:0] FR_CROUCH  = 4'd5;
    localparam [3:0] FR_ATTACK  = 4'd6;
    localparam [3:0] FR_HIT_KO  = 4'd7;
    localparam [3:0] FR_KICK    = 4'd8;

    // -------------------------------------------------------------------------
    // Animation Frame Selector
    // -------------------------------------------------------------------------
    reg [3:0] frame_id;
    always @(*) begin
        case (state)
            ST_IDLE:    frame_id = anim_cnt[4] ? FR_IDLE_1 : FR_IDLE_0;
            ST_WALK:    frame_id = anim_cnt[3] ? FR_WALK_1 : FR_WALK_0;
            ST_JUMP:    frame_id = FR_JUMP;
            ST_CROUCH:  frame_id = FR_CROUCH;
            ST_ATTACK:  frame_id = atk_is_kick ? FR_KICK : FR_ATTACK;
            ST_BLOCK:   frame_id = FR_IDLE_0;
            ST_HITSTUN: frame_id = FR_HIT_KO;
            ST_KO:      frame_id = FR_HIT_KO;
            default:    frame_id = FR_IDLE_0;
        endcase
    end

    // -------------------------------------------------------------------------
    // Bounding Box & 2x2 Scaled Texel Addressing (with Horizontal Flip & KO Lay)
    // -------------------------------------------------------------------------
    wire is_ko = (state == ST_KO);

    // Standing/Normal box: 64 wide x 128 tall anchored at (fighter_x, fighter_y_bot)
    wire [9:0] norm_y0 = (fighter_y_bot >= 10'd128) ? (fighter_y_bot - 10'd128) : 10'd0;
    wire       in_norm = !is_ko &&
                         (pixel_x >= fighter_x) && (pixel_x < (fighter_x + 10'd64)) &&
                         (pixel_y >= norm_y0)   && (pixel_y < fighter_y_bot);

    wire [9:0] norm_lx = pixel_x - fighter_x;
    wire [9:0] norm_ly = pixel_y - norm_y0;
    wire [4:0] norm_sx = facing_right ? norm_lx[5:1] : (5'd31 - norm_lx[5:1]);
    wire [5:0] norm_sy = norm_ly[6:1];

    // KO box: fighter rotated 90 degrees onto back (128 wide x 64 tall on floor)
    wire [9:0] ko_x0 = (fighter_x >= 10'd32) ? (fighter_x - 10'd32) : 10'd0;
    wire [9:0] ko_x1 = ((ko_x0 + 10'd128) <= 10'd640) ? (ko_x0 + 10'd128) : 10'd640;
    wire [9:0] ko_y0 = (fighter_y_bot >= 10'd64) ? (fighter_y_bot - 10'd64) : 10'd0;
    wire       in_ko = is_ko &&
                       (pixel_x >= ko_x0) && (pixel_x < ko_x1) &&
                       (pixel_y >= ko_y0) && (pixel_y < fighter_y_bot);

    wire [9:0] ko_lx = pixel_x - ko_x0;
    wire [9:0] ko_ly = pixel_y - ko_y0;
    // Map horizontal screen X -> sprite Y (head to feet), vertical Y -> sprite X
    wire [5:0] ko_sy = facing_right ? ko_lx[6:1] : (6'd63 - ko_lx[6:1]);
    wire [4:0] ko_sx = ko_ly[5:1];

    wire       in_box = in_norm || in_ko;
    wire [4:0] spr_x  = is_ko ? ko_sx : norm_sx;
    wire [5:0] spr_y  = is_ko ? ko_sy : norm_sy;

    assign rom_addr      = {frame_id, spr_y, spr_x};
    assign sprite_active = in_box && (rom_pix != 4'd0);

    // -------------------------------------------------------------------------
    // 16-Color RGB565 Fighter Palette LUT (P1 Cobalt/Cyan vs P2 Crimson/Gold)
    // -------------------------------------------------------------------------
    reg [15:0] pal_rgb;
    always @(*) begin
        if (IS_P2 == 0) begin
            // Player 1: Cobalt Blue & Gold Martial Artist
            case (rom_pix)
                4'd1:    pal_rgb = 16'h1083; // Outline
                4'd2:    pal_rgb = 16'h1190; // Gi dark blue
                4'd3:    pal_rgb = 16'h231C; // Gi arcade blue
                4'd4:    pal_rgb = 16'h5D1F; // Gi highlight
                4'd5:    pal_rgb = 16'hFEE6; // Gold headband & belt
                4'd6:    pal_rgb = 16'hC442; // Gold shadow
                4'd7:    pal_rgb = 16'hB3CA; // Skin shadow
                4'd8:    pal_rgb = 16'hF5B1; // Skin main
                4'd9:    pal_rgb = 16'hFED7; // Skin highlight
                4'd10:   pal_rgb = 16'h20E5; // Hair dark
                4'd11:   pal_rgb = 16'h4A0C; // Hair highlight
                4'd12:   pal_rgb = 16'hEF9F; // White hand wraps
                4'd13:   pal_rgb = 16'h075F; // Cyan energy trim
                4'd14:   pal_rgb = 16'h1929; // Pants / boots dark
                4'd15:   pal_rgb = 16'hFFFF; // Pure white glint
                default: pal_rgb = 16'h0000;
            endcase
        end else begin
            // Player 2: Crimson Red & Gold Rival Fighter
            case (rom_pix)
                4'd1:    pal_rgb = 16'h1862; // Outline
                4'd2:    pal_rgb = 16'h80A3; // Gi dark crimson
                4'd3:    pal_rgb = 16'hD926; // Gi arcade red
                4'd4:    pal_rgb = 16'hFB0B; // Gi highlight
                4'd5:    pal_rgb = 16'hFE04; // Gold headband & belt
                4'd6:    pal_rgb = 16'hBB61; // Gold shadow
                4'd7:    pal_rgb = 16'hB389; // Skin shadow
                4'd8:    pal_rgb = 16'hED70; // Skin main
                4'd9:    pal_rgb = 16'hFE95; // Skin highlight
                4'd10:   pal_rgb = 16'h18A3; // Hair dark
                4'd11:   pal_rgb = 16'h51A7; // Hair highlight
                4'd12:   pal_rgb = 16'hFF0F; // Gold gloves
                4'd13:   pal_rgb = 16'hFBC3; // Fiery orange trim
                4'd14:   pal_rgb = 16'h30A3; // Pants / boots dark
                4'd15:   pal_rgb = 16'hFFFF; // Pure white glint
                default: pal_rgb = 16'h0000;
            endcase
        end
    end

    // Apply hitstun white flash or KO dim tint
    always @(*) begin
        if ((state == ST_HITSTUN) && hit_flash) begin
            sprite_rgb = 16'hFFE0;
        end else if (is_ko) begin
            // Halve RGB565 brightness for defeated fighter
            sprite_rgb = {1'b0, pal_rgb[15:12], 1'b0, pal_rgb[10:6], 1'b0, pal_rgb[4:1]};
        end else begin
            sprite_rgb = pal_rgb;
        end
    end

endmodule
