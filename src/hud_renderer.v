// =============================================================================
// Module: hud_renderer
// Description:
//   Pure combinational live segmented HP bar fill renderer aligned inside the
//   new pixel-art Top HUD chrome frame troughs (rendered by ui_art_rom.v):
//     - P1 inner trough: x in [44..243] (200 px), y in [39..53] (15 px),
//       draining left -> center
//     - P2 inner trough: x in [396..595] (200 px), y in [39..53] (15 px),
//       draining right -> center
//   Horizontal Green -> Lime -> Yellow -> Orange -> Red arcade fill gradient
//   with glossy top highlight, deep bottom bevel, crisp 1 px segment dividers
//   every 8 px, and shaded dark crimson lost-HP fill.
//   Module port list kept backward-compatible with top_fighter.v.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module hud_renderer (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_tick,
    input  wire        in_select,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [7:0]  p1_hp,      // 0..100
    input  wire [7:0]  p2_hp,      // 0..100
    input  wire [7:0]  p1_super,   // Unused here (drawn in ui_art_rom.v)
    input  wire [7:0]  p2_super,   // Unused here (drawn in ui_art_rom.v)
    input  wire [6:0]  timer_sec,  // Unused here (drawn in ui_art_rom.v)
    input  wire        round_over, // Unused here (drawn in banner_rom.v)
    input  wire        is_timeout, // Unused here (drawn in banner_rom.v)
    input  wire [1:0]  winner,     // Unused here (drawn in banner_rom.v)
    input  wire [1:0]  p1_wins,    // Unused here (drawn in ui_art_rom.v)
    input  wire [1:0]  p2_wins,    // Unused here (drawn in ui_art_rom.v)
    input  wire [3:0]  p1_combo,   // Unused here (drawn in ui_art_rom.v)
    input  wire [3:0]  p2_combo,   // Unused here (drawn in ui_art_rom.v)
    input  wire        flash_bit,  // Low-HP danger pulse
    output reg         hud_active,
    output reg  [15:0] hud_rgb
);

    // Inner HP Trough Bounds (aligned to Top HUD 288x36 frame @ x=32..608, y=10..82)
    localparam [9:0] HP_IN_Y0    = 10'd39;
    localparam [9:0] HP_IN_Y1    = 10'd54; // 15 px tall

    localparam [9:0] P1_HP_X0    = 10'd44;
    localparam [9:0] P1_HP_X1    = 10'd244; // 200 px wide (0..100 HP x 2)

    localparam [9:0] P2_HP_X0    = 10'd396;
    localparam [9:0] P2_HP_X1    = 10'd596; // 200 px wide (0..100 HP x 2)

    // Shaded lost-HP dark crimson, delayed red-trail drain, & danger pulse colors
    localparam [15:0] COL_DMG_HI   = 16'h5823;
    localparam [15:0] COL_DMG_LO   = 16'h3802;
    localparam [15:0] COL_TRAIL_HI = 16'hFA24;
    localparam [15:0] COL_TRAIL_LO = 16'hD802;
    localparam [15:0] COL_DANGER   = 16'hFCAA;
    localparam [15:0] COL_DIV      = 16'h1064;

    // Clamped HP -> pixel width (0..100 scaled by 2 => 0..200 px)
    wire [7:0] p1_hp_clamped = (p1_hp > 8'd100) ? 8'd100 : p1_hp;
    wire [7:0] p2_hp_clamped = (p2_hp > 8'd100) ? 8'd100 : p2_hp;

    // Delayed red-trail damage ghost bars (0.3 s hold -> -1 HP/frame slide)
    reg [7:0] p1_trail_hp, p2_trail_hp, p1_hp_prev, p2_hp_prev;
    reg [4:0] p1_trail_hold, p2_trail_hold;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p1_trail_hp   <= 8'd100;
            p2_trail_hp   <= 8'd100;
            p1_hp_prev    <= 8'd100;
            p2_hp_prev    <= 8'd100;
            p1_trail_hold <= 5'd0;
            p2_trail_hold <= 5'd0;
        end else if (in_select) begin
            p1_trail_hp   <= 8'd100;
            p2_trail_hp   <= 8'd100;
            p1_hp_prev    <= 8'd100;
            p2_hp_prev    <= 8'd100;
            p1_trail_hold <= 5'd0;
            p2_trail_hold <= 5'd0;
        end else if (frame_tick) begin
            p1_hp_prev <= p1_hp_clamped;
            p2_hp_prev <= p2_hp_clamped;

            if (p1_hp_clamped > p1_trail_hp) begin
                p1_trail_hp   <= p1_hp_clamped;
                p1_trail_hold <= 5'd0;
            end else if (p1_hp_clamped < p1_hp_prev) begin
                p1_trail_hold <= 5'd18;
            end else if (p1_trail_hold != 5'd0) begin
                p1_trail_hold <= p1_trail_hold - 5'd1;
            end else if (p1_trail_hp > p1_hp_clamped) begin
                p1_trail_hp <= p1_trail_hp - 8'd1;
            end

            if (p2_hp_clamped > p2_trail_hp) begin
                p2_trail_hp   <= p2_hp_clamped;
                p2_trail_hold <= 5'd0;
            end else if (p2_hp_clamped < p2_hp_prev) begin
                p2_trail_hold <= 5'd18;
            end else if (p2_trail_hold != 5'd0) begin
                p2_trail_hold <= p2_trail_hold - 5'd1;
            end else if (p2_trail_hp > p2_hp_clamped) begin
                p2_trail_hp <= p2_trail_hp - 8'd1;
            end
        end
    end

    wire [9:0] p1_fill_w  = {1'b0, p1_hp_clamped, 1'b0};
    wire [9:0] p2_fill_w  = {1'b0, p2_hp_clamped, 1'b0};
    wire [9:0] p1_trail_w = {1'b0, p1_trail_hp, 1'b0};
    wire [9:0] p2_trail_w = {1'b0, p2_trail_hp, 1'b0};
    wire       p1_danger  = (p1_hp_clamped <= 8'd25) && flash_bit;
    wire       p2_danger  = (p2_hp_clamped <= 8'd25) && flash_bit;

    wire in_hp_y   = (pixel_y >= HP_IN_Y0) && (pixel_y < HP_IN_Y1);
    wire in_p1_hp  = in_hp_y && (pixel_x >= P1_HP_X0) && (pixel_x < P1_HP_X1);
    wire in_p2_hp  = in_hp_y && (pixel_x >= P2_HP_X0) && (pixel_x < P2_HP_X1);

    // Relative X offset inside trough (0..199)
    wire [9:0] p1_dx = pixel_x - P1_HP_X0;
    wire [9:0] p2_dx = pixel_x - P2_HP_X0;

    // Distance from OUTER edge (0 = healthy green end, 199 = critical red center)
    wire [9:0] grad_pos = in_p1_hp ? p1_dx : (10'd199 - p2_dx);
    wire [2:0] seg_mod  = in_p1_hp ? p1_dx[2:0] : p2_dx[2:0];
    wire       is_div   = (seg_mod == 3'd0) && (in_p1_hp ? (p1_dx != 10'd0) : (p2_dx != 10'd0));

    wire is_top_hi = (pixel_y < (HP_IN_Y0 + 10'd3));
    wire is_bot_lo = (pixel_y >= (HP_IN_Y1 - 10'd3));

    // Horizontal 5-band arcade health gradient with glossy top sheen & bottom bevel
    reg [15:0] hp_band_rgb;
    always @(*) begin
        if (grad_pos < 10'd48) begin
            // Band 0: Neon Green
            hp_band_rgb = is_top_hi ? 16'h8FF0 : (is_bot_lo ? 16'h0C64 : 16'h1F68);
        end else if (grad_pos < 10'd92) begin
            // Band 1: Electric Lime
            hp_band_rgb = is_top_hi ? 16'hCFF0 : (is_bot_lo ? 16'h5CA1 : 16'h9FE4);
        end else if (grad_pos < 10'd136) begin
            // Band 2: Arcade Gold / Yellow
            hp_band_rgb = is_top_hi ? 16'hFFF0 : (is_bot_lo ? 16'hCC20 : 16'hFFE0);
        end else if (grad_pos < 10'd172) begin
            // Band 3: Fiery Orange
            hp_band_rgb = is_top_hi ? 16'hFE8A : (is_bot_lo ? 16'hB240 : 16'hFC40);
        end else begin
            // Band 4: Critical Red-Orange
            hp_band_rgb = is_top_hi ? 16'hFD4B : (is_bot_lo ? 16'h90C1 : 16'hF9A4);
        end
    end

    wire [15:0] dmg_rgb   = (pixel_y < (HP_IN_Y0 + 10'd7)) ? COL_DMG_HI   : COL_DMG_LO;
    wire [15:0] trail_rgb = (pixel_y < (HP_IN_Y0 + 10'd5)) ? COL_TRAIL_HI : COL_TRAIL_LO;

    always @(*) begin
        hud_active = 1'b0;
        hud_rgb    = 16'h0000;

        if (in_p1_hp) begin
            hud_active = 1'b1;
            if (is_div)
                hud_rgb = COL_DIV;
            else if (pixel_x >= (P1_HP_X1 - p1_fill_w))
                hud_rgb = p1_danger ? COL_DANGER : hp_band_rgb;
            else if (pixel_x >= (P1_HP_X1 - p1_trail_w))
                hud_rgb = trail_rgb;
            else
                hud_rgb = dmg_rgb;
        end else if (in_p2_hp) begin
            hud_active = 1'b1;
            if (is_div)
                hud_rgb = COL_DIV;
            else if (pixel_x < (P2_HP_X0 + p2_fill_w))
                hud_rgb = p2_danger ? COL_DANGER : hp_band_rgb;
            else if (pixel_x < (P2_HP_X0 + p2_trail_w))
                hud_rgb = trail_rgb;
            else
                hud_rgb = dmg_rgb;
        end
    end

endmodule
