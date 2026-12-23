// =============================================================================
// Module: combat_fx
// Description:
//   Phase 6 pure-RTL arcade impact & animation feel engine (zero BRAM):
//     1. Hitstop (impact freeze-frames): pauses physics/FSM for 3f (punch),
//        4f (kick), or 6f (super/KO) on impact for chunky arcade feel.
//     2. Decaying camera screen-shake offset (shake_x, shake_y) on heavy hits,
//        supers, and KOs.
//     3. Animated starburst Hit-Sparks (white-gold expanding 8-ray burst) and
//        Block-Sparks (cyan-white diamond ring + parry streaks) spawned at the
//        exact contact point between fighters.
//     4. Stone courtyard landing & KO-slam dust puffs.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module combat_fx #(
    parameter integer ENABLE_HIT_SPARK = 1 // 0 disables red/orange starburst lines on hit
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_tick,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    // Combat & landing event triggers (evaluated on frame_tick)
    input  wire        trig_hit,      // Unblocked hit landed
    input  wire        trig_block,    // Blocked hit landed
    input  wire        trig_heavy,    // Kick or Super impact
    input  wire        trig_super,    // Super or KO impact (strongest)
    input  wire [9:0]  impact_x,      // Contact X coordinate
    input  wire [9:0]  impact_y,      // Contact Y coordinate
    input  wire        trig_dust,     // Jump landing or KO floor slam
    input  wire [9:0]  dust_x,        // Dust center X coordinate
    // Outputs
    output wire        hitstop_active,
    output wire signed [3:0] shake_x,
    output wire signed [3:0] shake_y,
    output wire        spark_active,
    output reg  [15:0] spark_rgb,
    output wire        dust_active,
    output wire [15:0] dust_rgb
);

    // -------------------------------------------------------------------------
    // Palette
    // -------------------------------------------------------------------------
    localparam [15:0] COL_CORE_WHITE  = 16'hFFFF;
    localparam [15:0] COL_HIT_GOLD    = 16'hFFE0;
    localparam [15:0] COL_HIT_ORANGE  = 16'hFA60;
    localparam [15:0] COL_HIT_CRIMSON = 16'hF8A4;
    localparam [15:0] COL_BLK_CYAN    = 16'h07FF;
    localparam [15:0] COL_BLK_BLUE    = 16'h34DF;
    localparam [15:0] COL_DUST_LIGHT  = 16'hBDF7; // Dusty stone mist
    localparam [15:0] COL_DUST_DIM    = 16'h8C71;

    // -------------------------------------------------------------------------
    // 1. Hitstop & Screen Shake State
    // -------------------------------------------------------------------------
    reg [2:0] hitstop_cnt;
    reg [3:0] shake_cnt;
    reg       shake_heavy;

    assign hitstop_active = (hitstop_cnt != 3'd0);

    // Alternating decaying shake offset (-4..+4 px)
    wire [2:0] shake_mag = (shake_cnt == 4'd0) ? 3'd0 :
                           (shake_heavy && (shake_cnt >= 4'd6)) ? 3'd4 :
                           (shake_cnt >= 4'd4) ? 3'd3 : 3'd2;

    assign shake_x = (shake_cnt == 4'd0) ? 4'sd0 :
                     shake_cnt[0]        ? $signed({1'b0, shake_mag}) :
                                           -$signed({1'b0, shake_mag});
    assign shake_y = (shake_cnt == 4'd0) ? 4'sd0 :
                     shake_cnt[1]        ? $signed({2'b00, shake_mag[2:1]}) :
                                           -$signed({2'b00, shake_mag[2:1]});

    // -------------------------------------------------------------------------
    // 2. Hit-Spark / Block-Spark State
    // -------------------------------------------------------------------------
    reg       sp_on;
    reg       sp_is_block;
    reg [3:0] sp_frame; // 0..11
    reg [9:0] sp_x;
    reg [9:0] sp_y;

    // -------------------------------------------------------------------------
    // 3. Landing / KO-Slam Dust Puff State
    // -------------------------------------------------------------------------
    reg       du_on;
    reg [3:0] du_frame; // 0..9
    reg [9:0] du_x;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hitstop_cnt <= 3'd0;
            shake_cnt   <= 4'd0;
            shake_heavy <= 1'b0;
            sp_on       <= 1'b0;
            sp_is_block <= 1'b0;
            sp_frame    <= 4'd0;
            sp_x        <= 10'd320;
            sp_y        <= 10'd300;
            du_on       <= 1'b0;
            du_frame    <= 4'd0;
            du_x        <= 10'd320;
        end else if (frame_tick) begin
            // Hitstop countdown
            if (trig_hit && !hitstop_active) begin
                hitstop_cnt <= trig_super ? 3'd6 : (trig_heavy ? 3'd4 : 3'd3);
            end else if (trig_block && !hitstop_active) begin
                hitstop_cnt <= 3'd2;
            end else if (hitstop_cnt > 3'd0) begin
                hitstop_cnt <= hitstop_cnt - 3'd1;
            end

            // Screen shake trigger & decay
            if (trig_hit) begin
                shake_cnt   <= trig_super ? 4'd12 : (trig_heavy ? 4'd8 : 4'd5);
                shake_heavy <= trig_super | trig_heavy;
            end else if (trig_block) begin
                shake_cnt   <= 4'd3;
                shake_heavy <= 1'b0;
            end else if (shake_cnt > 4'd0) begin
                shake_cnt <= shake_cnt - 4'd1;
            end

            // Spark animation trigger & progression (advances even during hitstop!)
            if (trig_hit || trig_block) begin
                sp_on       <= 1'b1;
                sp_is_block <= trig_block && !trig_hit;
                sp_frame    <= 4'd0;
                sp_x        <= impact_x;
                sp_y        <= impact_y;
            end else if (sp_on) begin
                if (sp_frame >= (sp_is_block ? 4'd8 : 4'd11)) begin
                    sp_on <= 1'b0;
                end else begin
                    sp_frame <= sp_frame + 4'd1;
                end
            end

            // Dust puff trigger & progression
            if (trig_dust) begin
                du_on    <= 1'b1;
                du_frame <= 4'd0;
                du_x     <= dust_x;
            end else if (du_on) begin
                if (du_frame >= 4'd9) begin
                    du_on <= 1'b0;
                end else begin
                    du_frame <= du_frame + 4'd1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Combinational Starburst Hit-Spark & Block-Spark Renderer
    // -------------------------------------------------------------------------
    wire [9:0] dx = (pixel_x >= sp_x) ? (pixel_x - sp_x) : (sp_x - pixel_x);
    wire [9:0] dy = (pixel_y >= sp_y) ? (pixel_y - sp_y) : (sp_y - pixel_y);
    wire [9:0] manhattan = dx + dy;
    wire [9:0] diag_diff = (dx >= dy) ? (dx - dy) : (dy - dx);

    // Expanding outer radius & inner hollow radius as sp_frame advances
    wire [9:0] outer_r = 10'd12 + {4'd0, sp_frame, 2'd0}; // 12 -> 56 px
    wire [9:0] inner_r = (sp_frame >= 4'd3) ? ({5'd0, sp_frame - 4'd3, 1'd0} + 10'd4) : 10'd0;

    // Core flash diamond (frames 0..5)
    wire in_core = sp_on && (sp_frame < 4'd6) && (manhattan < (10'd16 - {5'd0, sp_frame, 1'b0}));

    // 8-direction starburst rays (horizontal, vertical, and 45-degree diagonals)
    wire on_axis_ray = ((dy <= 10'd2) && (dx >= inner_r) && (dx < outer_r)) ||
                       ((dx <= 10'd2) && (dy >= inner_r) && (dy < outer_r));
    wire on_diag_ray = (diag_diff <= 10'd2) && (manhattan >= inner_r) && (manhattan < outer_r);

    // Block diamond ring (hollow expanding diamond)
    wire on_blk_ring = (manhattan >= (outer_r - 10'd5)) && (manhattan < outer_r);
    wire on_blk_diag = (diag_diff <= 10'd1) && (manhattan >= (outer_r - 10'd10)) && (manhattan < (outer_r + 10'd4));

    wire hit_spark_px = sp_on && !sp_is_block && (in_core || on_axis_ray || on_diag_ray);
    wire blk_spark_px = sp_on &&  sp_is_block && (in_core || on_blk_ring || on_blk_diag);

    assign spark_active = ((ENABLE_HIT_SPARK != 0) && hit_spark_px) || blk_spark_px;

    always @(*) begin
        if (in_core) begin
            spark_rgb = COL_CORE_WHITE;
        end else if (sp_is_block) begin
            spark_rgb = (manhattan >= (outer_r - 10'd2)) ? COL_CORE_WHITE :
                        (sp_frame < 4'd5)                ? COL_BLK_CYAN   : COL_BLK_BLUE;
        end else begin
            if (sp_frame < 4'd4)
                spark_rgb = (manhattan < (outer_r >> 1)) ? COL_CORE_WHITE : COL_HIT_GOLD;
            else if (sp_frame < 4'd8)
                spark_rgb = (on_axis_ray) ? COL_HIT_GOLD : COL_HIT_ORANGE;
            else
                spark_rgb = COL_HIT_CRIMSON;
        end
    end

    // -------------------------------------------------------------------------
    // Combinational Ground Landing / KO Dust Puff Renderer (y = 368..381)
    // -------------------------------------------------------------------------
    wire [9:0] du_spread = 10'd10 + {4'd0, du_frame, 2'd0}; // Left & right puffs spread outward
    wire [9:0] du_y      = 10'd376 - {6'd0, du_frame};      // Gently rises as it dissipates
    wire [9:0] du_rad    = (du_frame < 4'd5) ? (10'd6 + {6'd0, du_frame[2:0], 1'b0})
                                             : (10'd12 - {5'd0, (du_frame - 4'd4), 1'b0});

    wire [9:0] lx_c = (du_x >= du_spread) ? (du_x - du_spread) : 10'd0;
    wire [9:0] rx_c = ((du_x + du_spread) < 10'd639) ? (du_x + du_spread) : 10'd639;

    wire [9:0] d_lx = (pixel_x >= lx_c) ? (pixel_x - lx_c) : (lx_c - pixel_x);
    wire [9:0] d_rx = (pixel_x >= rx_c) ? (pixel_x - rx_c) : (rx_c - pixel_x);
    wire [9:0] d_y  = (pixel_y >= du_y) ? (pixel_y - du_y) : (du_y - pixel_y);

    // Checkerboard stipple on late frames so dust fades cleanly into the stone floor
    wire stipple_ok = (du_frame < 4'd5) || ((pixel_x[0] ^ pixel_y[0]) == 1'b0);

    assign dust_active = du_on && stipple_ok &&
                         (((d_lx + {d_y[8:0], 1'b0}) < du_rad) ||
                          ((d_rx + {d_y[8:0], 1'b0}) < du_rad));
    assign dust_rgb    = (du_frame < 4'd4) ? COL_DUST_LIGHT : COL_DUST_DIM;

endmodule
