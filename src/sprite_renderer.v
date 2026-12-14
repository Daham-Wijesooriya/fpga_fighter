// =============================================================================
// Module: sprite_renderer
// Description:
//   Combinational native 64x128 sprite coordinate mapper, animation frame
//   selector (9 frames incl. Kick), horizontal flipper, KO floor-rotation
//   mapper, and hitstun/KO color post-processor.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module sprite_renderer (
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [9:0]  fighter_x,     // Left edge of 64px hurtbox
    input  wire [9:0]  fighter_y_bot, // Feet Y coordinate
    input  wire        facing_right,
    input  wire [2:0]  state,
    input  wire        atk_is_kick,   // 1 = render Kick frame during ST_ATTACK
    input  wire [4:0]  anim_cnt,      // 60 Hz animation frame counter
    input  wire        hit_flash,     // 15 Hz hitstun strobe
    // BRAM ROM interface (native 64x128 x 9 frames -> 17-bit address)
    output wire [16:0] rom_addr,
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
    // Native 64x128 Bounding Box, Horizontal Flip & KO 90-Degree Floor Rotation
    // -------------------------------------------------------------------------
    wire is_ko = (state == ST_KO);

    // Standing/Normal box: 64 wide x 128 tall anchored at (fighter_x, fighter_y_bot)
    wire [9:0] norm_y0 = (fighter_y_bot >= 10'd128) ? (fighter_y_bot - 10'd128) : 10'd0;
    wire       in_norm = !is_ko &&
                         (pixel_x >= fighter_x) && (pixel_x < (fighter_x + 10'd64)) &&
                         (pixel_y >= norm_y0)   && (pixel_y < fighter_y_bot);

    wire [9:0] norm_lx = pixel_x - fighter_x;
    wire [9:0] norm_ly = pixel_y - norm_y0;
    wire [5:0] norm_sx = facing_right ? norm_lx[5:0] : (6'd63 - norm_lx[5:0]);
    wire [6:0] norm_sy = norm_ly[6:0];

    // KO box: fighter rotated 90 degrees onto back (128 wide x 64 tall on floor)
    wire [9:0] ko_x0 = (fighter_x >= 10'd32) ? (fighter_x - 10'd32) : 10'd0;
    wire [9:0] ko_x1 = ((ko_x0 + 10'd128) <= 10'd640) ? (ko_x0 + 10'd128) : 10'd640;
    wire [9:0] ko_y0 = (fighter_y_bot >= 10'd64) ? (fighter_y_bot - 10'd64) : 10'd0;
    wire       in_ko = is_ko &&
                       (pixel_x >= ko_x0) && (pixel_x < ko_x1) &&
                       (pixel_y >= ko_y0) && (pixel_y < fighter_y_bot);

    wire [9:0] ko_lx = pixel_x - ko_x0;
    wire [9:0] ko_ly = pixel_y - ko_y0;
    wire [6:0] ko_sy = facing_right ? ko_lx[6:0] : (7'd127 - ko_lx[6:0]);
    wire [5:0] ko_sx = ko_ly[5:0];

    wire       in_box = in_norm || in_ko;
    wire [5:0] spr_x  = is_ko ? ko_sx : norm_sx;
    wire [6:0] spr_y  = is_ko ? ko_sy : norm_sy;

    assign rom_addr      = {frame_id, spr_y, spr_x};
    assign sprite_active = in_box && rom_opaque;

    // Apply hitstun flash or KO dim tint
    always @(*) begin
        if ((state == ST_HITSTUN) && hit_flash) begin
            sprite_rgb = 16'hFFE0;
        end else if (is_ko) begin
            // Halve RGB565 brightness for defeated fighter
            sprite_rgb = {1'b0, rom_rgb[15:12], 1'b0, rom_rgb[10:6], 1'b0, rom_rgb[4:1]};
        end else begin
            sprite_rgb = rom_rgb;
        end
    end

endmodule
