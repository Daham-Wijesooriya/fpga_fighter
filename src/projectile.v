// =============================================================================
// Module: projectile
// Description:
//   Zero-BRAM pure-RTL 2-player fireball / ki-blast projectile engine with
//   procedural animated comet renderer.
//   - 1 active projectile per fighter, traveling at 7 px/frame
//   - Projectile-vs-projectile clash cancels both and outputs midpoint (clash_x/y)
//   - Projectile-vs-fighter AABB collision against opponent hurtbox
//   - Palette matches each player's selected fighter style (Classic/Shadow/Jade/Solar)
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module projectile #(
    parameter integer ENABLE_PROC_RENDER = 1 // 0 when proj_rom.v handles rendering
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_tick,
    input  wire        round_reset,
    input  wire        round_over,
    // Raster & animation inputs
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [4:0]  anim_cnt,
    // Player 1 fighter & spawn
    input  wire        p1_spawn,
    input  wire [9:0]  p1_x,
    input  wire [9:0]  p1_y_bot,
    input  wire        p1_facing,
    input  wire [7:0]  p1_h,
    input  wire [1:0]  p1_style,
    // Player 2 fighter & spawn
    input  wire        p2_spawn,
    input  wire [9:0]  p2_x,
    input  wire [9:0]  p2_y_bot,
    input  wire        p2_facing,
    input  wire [7:0]  p2_h,
    input  wire [1:0]  p2_style,
    // Projectile state & collision outputs
    output reg         p1_proj_on,
    output reg         p2_proj_on,
    output wire        p1_proj_hit,   // P1 fireball hits P2 hurtbox
    output wire        p2_proj_hit,   // P2 fireball hits P1 hurtbox
    output wire        proj_clash,    // Both fireballs collide
    output wire [9:0]  clash_x,
    output wire [9:0]  clash_y,
    output reg  [9:0]  p1_proj_x,
    output reg  [9:0]  p1_proj_y,
    output reg         p1_proj_dir,
    output reg  [9:0]  p2_proj_x,
    output reg  [9:0]  p2_proj_y,
    output reg         p2_proj_dir,
    // Compositor output
    output wire        proj_active,
    output reg  [15:0] proj_rgb
);

    localparam [9:0] PROJ_SPEED = 10'd7;
    localparam [9:0] FIGHTER_W  = 10'd64;
    localparam [9:0] BOUND_MIN  = 10'd10;
    localparam [9:0] BOUND_MAX  = 10'd630;
    localparam [9:0] HALF_W     = 10'd12;
    localparam [9:0] HALF_H     = 10'd10;

    localparam [15:0] COL_CORE  = 16'hFFFF;

    // -------------------------------------------------------------------------
    // Combinational Hitbox vs. Hurtbox & Fireball-vs-Fireball Clash Detection
    // -------------------------------------------------------------------------
    wire [9:0] abs_dx = (p1_proj_x >= p2_proj_x) ? (p1_proj_x - p2_proj_x)
                                                 : (p2_proj_x - p1_proj_x);
    wire [9:0] abs_dy = (p1_proj_y >= p2_proj_y) ? (p1_proj_y - p2_proj_y)
                                                 : (p2_proj_y - p1_proj_y);

    assign proj_clash = !round_over && p1_proj_on && p2_proj_on &&
                        (abs_dx < 10'd28) && (abs_dy < 10'd22);

    wire [10:0] cx_sum = {1'b0, p1_proj_x} + {1'b0, p2_proj_x};
    wire [10:0] cy_sum = {1'b0, p1_proj_y} + {1'b0, p2_proj_y};
    assign clash_x = cx_sum[10:1];
    assign clash_y = cy_sum[10:1];

    // Hurtboxes
    wire [9:0] p1_x1 = p1_x + FIGHTER_W;
    wire [9:0] p1_y0 = p1_y_bot - {2'd0, p1_h};
    wire [9:0] p2_x1 = p2_x + FIGHTER_W;
    wire [9:0] p2_y0 = p2_y_bot - {2'd0, p2_h};

    // Clamped projectile AABBs
    wire [9:0] p1_bx0 = (p1_proj_x > HALF_W) ? (p1_proj_x - HALF_W) : 10'd0;
    wire [9:0] p1_bx1 = p1_proj_x + HALF_W;
    wire [9:0] p1_by0 = (p1_proj_y > HALF_H) ? (p1_proj_y - HALF_H) : 10'd0;
    wire [9:0] p1_by1 = p1_proj_y + HALF_H;

    wire [9:0] p2_bx0 = (p2_proj_x > HALF_W) ? (p2_proj_x - HALF_W) : 10'd0;
    wire [9:0] p2_bx1 = p2_proj_x + HALF_W;
    wire [9:0] p2_by0 = (p2_proj_y > HALF_H) ? (p2_proj_y - HALF_H) : 10'd0;
    wire [9:0] p2_by1 = p2_proj_y + HALF_H;

    assign p1_proj_hit = !round_over && !proj_clash && p1_proj_on &&
                         (p1_bx0 < p2_x1) && (p1_bx1 > p2_x) &&
                         (p1_by0 < p2_y_bot) && (p1_by1 > p2_y0);

    assign p2_proj_hit = !round_over && !proj_clash && p2_proj_on &&
                         (p2_bx0 < p1_x1) && (p2_bx1 > p1_x) &&
                         (p2_by0 < p1_y_bot) && (p2_by1 > p1_y0);

    // Safe spawn X/Y helpers
    wire [9:0] p1_sp_raw = p1_facing ? (p1_x + 10'd68)
                                     : ((p1_x >= 10'd4) ? (p1_x - 10'd4) : 10'd4);
    wire [9:0] p1_sp_x   = (p1_sp_raw < BOUND_MIN) ? BOUND_MIN :
                           (p1_sp_raw > BOUND_MAX) ? BOUND_MAX : p1_sp_raw;
    wire [9:0] p1_sp_y   = (p1_y_bot >= 10'd72) ? (p1_y_bot - 10'd72) : 10'd10;

    wire [9:0] p2_sp_raw = p2_facing ? (p2_x + 10'd68)
                                     : ((p2_x >= 10'd4) ? (p2_x - 10'd4) : 10'd4);
    wire [9:0] p2_sp_x   = (p2_sp_raw < BOUND_MIN) ? BOUND_MIN :
                           (p2_sp_raw > BOUND_MAX) ? BOUND_MAX : p2_sp_raw;
    wire [9:0] p2_sp_y   = (p2_y_bot >= 10'd72) ? (p2_y_bot - 10'd72) : 10'd10;

    // -------------------------------------------------------------------------
    // 60 Hz Synchronous Projectile Movement & Lifecycle
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p1_proj_on  <= 1'b0;
            p1_proj_x   <= 10'd0;
            p1_proj_y   <= 10'd0;
            p1_proj_dir <= 1'b1;
            p2_proj_on  <= 1'b0;
            p2_proj_x   <= 10'd0;
            p2_proj_y   <= 10'd0;
            p2_proj_dir <= 1'b0;
        end else if (frame_tick) begin
            if (round_reset || round_over) begin
                p1_proj_on <= 1'b0;
                p2_proj_on <= 1'b0;
            end else begin
                // P1 projectile update
                if (p1_proj_on) begin
                    if (proj_clash || p1_proj_hit) begin
                        p1_proj_on <= 1'b0;
                    end else if (p1_proj_dir) begin
                        if ((p1_proj_x + PROJ_SPEED) >= BOUND_MAX)
                            p1_proj_on <= 1'b0;
                        else
                            p1_proj_x <= p1_proj_x + PROJ_SPEED;
                    end else begin
                        if (p1_proj_x <= (BOUND_MIN + PROJ_SPEED))
                            p1_proj_on <= 1'b0;
                        else
                            p1_proj_x <= p1_proj_x - PROJ_SPEED;
                    end
                end else if (p1_spawn) begin
                    p1_proj_on  <= 1'b1;
                    p1_proj_x   <= p1_sp_x;
                    p1_proj_y   <= p1_sp_y;
                    p1_proj_dir <= p1_facing;
                end

                // P2 projectile update
                if (p2_proj_on) begin
                    if (proj_clash || p2_proj_hit) begin
                        p2_proj_on <= 1'b0;
                    end else if (p2_proj_dir) begin
                        if ((p2_proj_x + PROJ_SPEED) >= BOUND_MAX)
                            p2_proj_on <= 1'b0;
                        else
                            p2_proj_x <= p2_proj_x + PROJ_SPEED;
                    end else begin
                        if (p2_proj_x <= (BOUND_MIN + PROJ_SPEED))
                            p2_proj_on <= 1'b0;
                        else
                            p2_proj_x <= p2_proj_x - PROJ_SPEED;
                    end
                end else if (p2_spawn) begin
                    p2_proj_on  <= 1'b1;
                    p2_proj_x   <= p2_sp_x;
                    p2_proj_y   <= p2_sp_y;
                    p2_proj_dir <= p2_facing;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Procedural Animated Fireball / Comet Renderer (style-tinted, optional)
    // -------------------------------------------------------------------------
    generate
    if (ENABLE_PROC_RENDER != 0) begin : gen_proc_render
        function [15:0] proj_hi_col;
            input [1:0] style;
            input       is_p2;
            begin
                case (style)
                    2'd1:    proj_hi_col = 16'hF9FF; // Shadow: neon magenta
                    2'd2:    proj_hi_col = 16'h87F0; // Jade: bright lime-green
                    2'd3:    proj_hi_col = 16'hFFE8; // Solar: blazing gold
                    default: proj_hi_col = is_p2 ? 16'hFA60 : 16'h07FF; // Classic: orange / cyan
                endcase
            end
        endfunction

        function [15:0] proj_lo_col;
            input [1:0] style;
            input       is_p2;
            begin
                case (style)
                    2'd1:    proj_lo_col = 16'h91BF; // Shadow: deep violet
                    2'd2:    proj_lo_col = 16'h0668; // Jade: emerald
                    2'd3:    proj_lo_col = 16'hFC00; // Solar: amber
                    default: proj_lo_col = is_p2 ? 16'hF8A4 : 16'h24DF; // Classic: crimson / electric blue
                endcase
            end
        endfunction

        // Flicker ripple derived from anim_cnt & pixel position (purely combinational)
        wire flicker = anim_cnt[1];

        // P1 comet distances
        wire [9:0] p1_abs_x  = (pixel_x >= p1_proj_x) ? (pixel_x - p1_proj_x) : (p1_proj_x - pixel_x);
        wire [9:0] p1_abs_y  = (pixel_y >= p1_proj_y) ? (pixel_y - p1_proj_y) : (p1_proj_y - pixel_y);
        wire       p1_behind = p1_proj_dir ? (pixel_x < p1_proj_x) : (pixel_x > p1_proj_x);
        wire [9:0] p1_dist   = p1_abs_x + {p1_abs_y[8:0], 1'b0}; // Oval shape
        wire [9:0] p1_wave   = {8'd0, (p1_abs_x[2:1] ^ anim_cnt[2:1])};
        wire       p1_core   = p1_proj_on && (p1_dist < (flicker ? 10'd12 : 10'd10));
        wire       p1_halo   = p1_proj_on && (p1_dist < (flicker ? 10'd21 : 10'd18));
        wire       p1_tail   = p1_proj_on && p1_behind && (p1_abs_x < 10'd34) &&
                               ((p1_abs_y + p1_wave) < (10'd12 - {2'd0, p1_abs_x[9:2]}));
        wire       p1_px_on  = p1_core || p1_halo || p1_tail;

        // P2 comet distances
        wire [9:0] p2_abs_x  = (pixel_x >= p2_proj_x) ? (pixel_x - p2_proj_x) : (p2_proj_x - pixel_x);
        wire [9:0] p2_abs_y  = (pixel_y >= p2_proj_y) ? (pixel_y - p2_proj_y) : (p2_proj_y - pixel_y);
        wire       p2_behind = p2_proj_dir ? (pixel_x < p2_proj_x) : (pixel_x > p2_proj_x);
        wire [9:0] p2_dist   = p2_abs_x + {p2_abs_y[8:0], 1'b0};
        wire [9:0] p2_wave   = {8'd0, (p2_abs_x[2:1] ^ anim_cnt[2:1])};
        wire       p2_core   = p2_proj_on && (p2_dist < (flicker ? 10'd12 : 10'd10));
        wire       p2_halo   = p2_proj_on && (p2_dist < (flicker ? 10'd21 : 10'd18));
        wire       p2_tail   = p2_proj_on && p2_behind && (p2_abs_x < 10'd34) &&
                               ((p2_abs_y + p2_wave) < (10'd12 - {2'd0, p2_abs_x[9:2]}));
        wire       p2_px_on  = p2_core || p2_halo || p2_tail;

        assign proj_active = p1_px_on || p2_px_on;

        always @(*) begin
            proj_rgb = 16'h0000;
            if (p1_px_on) begin
                if (p1_core)
                    proj_rgb = COL_CORE;
                else if (p1_halo && (p1_dist < 10'd16))
                    proj_rgb = proj_hi_col(p1_style, 1'b0);
                else if (p1_tail && (p1_abs_x < 10'd22) && (p1_abs_y < 10'd5))
                    proj_rgb = proj_hi_col(p1_style, 1'b0);
                else
                    proj_rgb = proj_lo_col(p1_style, 1'b0);
            end else if (p2_px_on) begin
                if (p2_core)
                    proj_rgb = COL_CORE;
                else if (p2_halo && (p2_dist < 10'd16))
                    proj_rgb = proj_hi_col(p2_style, 1'b1);
                else if (p2_tail && (p2_abs_x < 10'd22) && (p2_abs_y < 10'd5))
                    proj_rgb = proj_hi_col(p2_style, 1'b1);
                else
                    proj_rgb = proj_lo_col(p2_style, 1'b1);
            end
        end
    end else begin : gen_no_proc_render
        assign proj_active = 1'b0;
        always @(*) proj_rgb = 16'h0000;
    end
    endgenerate

endmodule
