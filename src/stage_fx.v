// =============================================================================
// Module: stage_fx
// Description:
//   Phase 5 pure-RTL dynamic stage atmosphere & lighting effects (zero BRAM):
//     1. Dynamic elliptical ground drop-shadows beneath P1 and P2 on the stone
//        courtyard (y = 376..383) that shrink as each fighter jumps higher.
//     2. 8 hardware-animated drifting sakura (cherry blossom) petals floating
//        diagonally across the stage at 60 Hz (frame_tick) with gentle sway.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module stage_fx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_tick,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    // Fighter positions for dynamic ground shadows & MAX Super aura rings
    input  wire [9:0]  p1_x,
    input  wire [9:0]  p1_y_bot,
    input  wire [9:0]  p2_x,
    input  wire [9:0]  p2_y_bot,
    input  wire        p1_super_max,
    input  wire        p2_super_max,
    input  wire        flash_bit,
    // Outputs
    output wire        shadow_active, // 1 = darken background pixel for drop-shadow
    output wire        aura_active,   // 1 = draw MAX Super energy ring on stone floor
    output reg  [15:0] aura_rgb,
    output wire        petal_active,  // 1 = draw sakura petal pixel
    output reg  [15:0] petal_rgb
);

    localparam [9:0] FLOOR_Y = 10'd380;

    // -------------------------------------------------------------------------
    // 1. Dynamic Fighter Ground Drop-Shadows (y in [376..383])
    //    Width shrinks smoothly as fighter altitude (FLOOR_Y - y_bot) increases.
    // -------------------------------------------------------------------------
    wire [9:0] p1_alt = (FLOOR_Y > p1_y_bot) ? (FLOOR_Y - p1_y_bot) : 10'd0;
    wire [9:0] p2_alt = (FLOOR_Y > p2_y_bot) ? (FLOOR_Y - p2_y_bot) : 10'd0;

    // Half-width: 26 px on ground, shrinks by altitude/8 down to min 10 px
    wire [9:0] p1_shrink = {3'd0, p1_alt[9:3]};
    wire [9:0] p2_shrink = {3'd0, p2_alt[9:3]};
    wire [9:0] p1_half_w = (p1_shrink < 10'd16) ? (10'd26 - p1_shrink) : 10'd10;
    wire [9:0] p2_half_w = (p2_shrink < 10'd16) ? (10'd26 - p2_shrink) : 10'd10;

    wire [9:0] p1_cx = p1_x + 10'd32;
    wire [9:0] p2_cx = p2_x + 10'd32;

    wire [9:0] p1_dx = (pixel_x >= p1_cx) ? (pixel_x - p1_cx) : (p1_cx - pixel_x);
    wire [9:0] p2_dx = (pixel_x >= p2_cx) ? (pixel_x - p2_cx) : (p2_cx - pixel_x);

    // Taper outer rows (376, 383) slightly to form a clean elliptical shadow
    wire       in_sh_band = (pixel_y >= 10'd376) && (pixel_y <= 10'd383);
    wire [9:0] sh_taper   = ((pixel_y == 10'd376) || (pixel_y == 10'd383)) ? 10'd8 :
                            ((pixel_y == 10'd377) || (pixel_y == 10'd382)) ? 10'd4 : 10'd0;

    wire in_p1_shadow = in_sh_band && (p1_dx + sh_taper < p1_half_w);
    wire in_p2_shadow = in_sh_band && (p2_dx + sh_taper < p2_half_w);

    assign shadow_active = in_p1_shadow || in_p2_shadow;

    // -------------------------------------------------------------------------
    // 2. 12 Animated Drifting Sakura (Cherry Blossom) Petals
    // -------------------------------------------------------------------------
    localparam [15:0] COL_PETAL_LIGHT = 16'hFDFB; // Soft sakura pink
    localparam [15:0] COL_PETAL_DEEP  = 16'hF5B7; // Deeper blossom rose
    localparam [15:0] COL_P1_AURA_OUT = 16'h07FF; // Electric cyan MAX ring
    localparam [15:0] COL_P1_AURA_IN  = 16'hAFFF; // Aqua core highlight
    localparam [15:0] COL_P2_AURA_OUT = 16'hF81F; // Neon magenta MAX ring
    localparam [15:0] COL_P2_AURA_IN  = 16'hFDFF; // Sakura core highlight

    reg [9:0] px0, px1, px2, px3, px4, px5, px6, px7, px8, px9, px10, px11;
    reg [8:0] py0, py1, py2, py3, py4, py5, py6, py7, py8, py9, py10, py11;
    reg [5:0] sway_cnt;

    // Pulsing MAX Super ground energy rings around fighters' feet
    wire       in_aura_band = (pixel_y >= 10'd374) && (pixel_y <= 10'd384);
    wire [9:0] aura_taper   = ((pixel_y == 10'd374) || (pixel_y == 10'd384)) ? 10'd12 :
                              ((pixel_y == 10'd375) || (pixel_y == 10'd383)) ? 10'd7  :
                              ((pixel_y == 10'd376) || (pixel_y == 10'd382)) ? 10'd3  : 10'd0;
    wire [9:0] aura_r       = 10'd28 + {8'd0, sway_cnt[3:2]};
    wire [9:0] p1_ad        = p1_dx + aura_taper;
    wire [9:0] p2_ad        = p2_dx + aura_taper;
    wire       p1_aura_hit  = p1_super_max && in_aura_band && (p1_ad >= (aura_r - 10'd6)) && (p1_ad < aura_r);
    wire       p2_aura_hit  = p2_super_max && in_aura_band && (p2_ad >= (aura_r - 10'd6)) && (p2_ad < aura_r);
    wire       p1_aura_core = p1_aura_hit && (p1_ad >= (aura_r - 10'd4)) && (p1_ad < (aura_r - 10'd1));
    wire       p2_aura_core = p2_aura_hit && (p2_ad >= (aura_r - 10'd4)) && (p2_ad < (aura_r - 10'd1));

    assign aura_active = p1_aura_hit || p2_aura_hit;

    always @(*) begin
        if (p1_aura_hit)
            aura_rgb = (p1_aura_core || flash_bit) ? COL_P1_AURA_IN : COL_P1_AURA_OUT;
        else
            aura_rgb = (p2_aura_core || flash_bit) ? COL_P2_AURA_IN : COL_P2_AURA_OUT;
    end

    wire sway_dir = sway_cnt[5];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sway_cnt <= 6'd0;
            // Spread initial petal positions across the twilight sky & courtyard
            px0  <= 10'd72;   py0  <= 9'd68;
            px1  <= 10'd168;  py1  <= 9'd118;
            px2  <= 10'd264;  py2  <= 9'd82;
            px3  <= 10'd356;  py3  <= 9'd154;
            px4  <= 10'd448;  py4  <= 9'd96;
            px5  <= 10'd128;  py5  <= 9'd212;
            px6  <= 10'd312;  py6  <= 9'd248;
            px7  <= 10'd516;  py7  <= 9'd192;
            px8  <= 10'd44;   py8  <= 9'd280;
            px9  <= 10'd220;  py9  <= 9'd310;
            px10 <= 10'd410;  py10 <= 9'd270;
            px11 <= 10'd580;  py11 <= 9'd135;
        end else if (frame_tick) begin
            sway_cnt <= sway_cnt + 6'd1;

            // Advance X (gentle rightward breeze + sway) & Y (slow fall)
            px0  <= (px0  >= 10'd636) ? 10'd4  : (px0  + (sway_dir ? 10'd2 : 10'd1));
            py0  <= (py0  >= 9'd396)  ? 9'd40  : (py0  + 9'd1);

            px1  <= (px1  >= 10'd636) ? 10'd12 : (px1  + (sway_dir ? 10'd1 : 10'd2));
            py1  <= (py1  >= 9'd410)  ? 9'd52  : (py1  + ((sway_cnt[0]) ? 9'd1 : 9'd0));

            px2  <= (px2  >= 10'd636) ? 10'd20 : (px2  + 10'd1);
            py2  <= (py2  >= 9'd390)  ? 9'd48  : (py2  + 9'd1);

            px3  <= (px3  >= 10'd636) ? 10'd8  : (px3  + (sway_dir ? 10'd2 : 10'd1));
            py3  <= (py3  >= 9'd420)  ? 9'd60  : (py3  + ((sway_cnt[1:0] == 2'd0) ? 9'd2 : 9'd1));

            px4  <= (px4  >= 10'd636) ? 10'd32 : (px4  + 10'd1);
            py4  <= (py4  >= 9'd400)  ? 9'd44  : (py4  + ((sway_cnt[0]) ? 9'd1 : 9'd0));

            px5  <= (px5  >= 10'd636) ? 10'd16 : (px5  + (sway_dir ? 10'd1 : 10'd2));
            py5  <= (py5  >= 9'd430)  ? 9'd72  : (py5  + 9'd1);

            px6  <= (px6  >= 10'd636) ? 10'd24 : (px6  + 10'd2);
            py6  <= (py6  >= 9'd416)  ? 9'd56  : (py6  + ((sway_cnt[0]) ? 9'd1 : 9'd0));

            px7  <= (px7  >= 10'd636) ? 10'd40 : (px7  + 10'd1);
            py7  <= (py7  >= 9'd404)  ? 9'd64  : (py7  + 9'd1);

            px8  <= (px8  >= 10'd636) ? 10'd6  : (px8  + (sway_dir ? 10'd2 : 10'd1));
            py8  <= (py8  >= 9'd415)  ? 9'd76  : (py8  + 9'd1);

            px9  <= (px9  >= 10'd636) ? 10'd18 : (px9  + 10'd1);
            py9  <= (py9  >= 9'd408)  ? 9'd62  : (py9  + ((sway_cnt[0]) ? 9'd1 : 9'd0));

            px10 <= (px10 >= 10'd636) ? 10'd28 : (px10 + (sway_dir ? 10'd1 : 10'd2));
            py10 <= (py10 >= 9'd425)  ? 9'd48  : (py10 + 9'd1);

            px11 <= (px11 >= 10'd636) ? 10'd10 : (px11 + 10'd2);
            py11 <= (py11 >= 9'd398)  ? 9'd54  : (py11 + ((sway_cnt[0]) ? 9'd1 : 9'd0));
        end
    end

    // 4x2 / 3x2 pixel petal hit checks
    wire hit_p0  = (pixel_x >= px0)  && (pixel_x < (px0  + 10'd4)) && (pixel_y >= {1'b0, py0})  && (pixel_y < ({1'b0, py0}  + 10'd2));
    wire hit_p1  = (pixel_x >= px1)  && (pixel_x < (px1  + 10'd3)) && (pixel_y >= {1'b0, py1})  && (pixel_y < ({1'b0, py1}  + 10'd2));
    wire hit_p2  = (pixel_x >= px2)  && (pixel_x < (px2  + 10'd4)) && (pixel_y >= {1'b0, py2})  && (pixel_y < ({1'b0, py2}  + 10'd2));
    wire hit_p3  = (pixel_x >= px3)  && (pixel_x < (px3  + 10'd3)) && (pixel_y >= {1'b0, py3})  && (pixel_y < ({1'b0, py3}  + 10'd2));
    wire hit_p4  = (pixel_x >= px4)  && (pixel_x < (px4  + 10'd4)) && (pixel_y >= {1'b0, py4})  && (pixel_y < ({1'b0, py4}  + 10'd2));
    wire hit_p5  = (pixel_x >= px5)  && (pixel_x < (px5  + 10'd3)) && (pixel_y >= {1'b0, py5})  && (pixel_y < ({1'b0, py5}  + 10'd2));
    wire hit_p6  = (pixel_x >= px6)  && (pixel_x < (px6  + 10'd4)) && (pixel_y >= {1'b0, py6})  && (pixel_y < ({1'b0, py6}  + 10'd2));
    wire hit_p7  = (pixel_x >= px7)  && (pixel_x < (px7  + 10'd3)) && (pixel_y >= {1'b0, py7})  && (pixel_y < ({1'b0, py7}  + 10'd2));
    wire hit_p8  = (pixel_x >= px8)  && (pixel_x < (px8  + 10'd4)) && (pixel_y >= {1'b0, py8})  && (pixel_y < ({1'b0, py8}  + 10'd2));
    wire hit_p9  = (pixel_x >= px9)  && (pixel_x < (px9  + 10'd3)) && (pixel_y >= {1'b0, py9})  && (pixel_y < ({1'b0, py9}  + 10'd2));
    wire hit_p10 = (pixel_x >= px10) && (pixel_x < (px10 + 10'd4)) && (pixel_y >= {1'b0, py10}) && (pixel_y < ({1'b0, py10} + 10'd2));
    wire hit_p11 = (pixel_x >= px11) && (pixel_x < (px11 + 10'd3)) && (pixel_y >= {1'b0, py11}) && (pixel_y < ({1'b0, py11} + 10'd2));

    assign petal_active = hit_p0 | hit_p1 | hit_p2 | hit_p3 | hit_p4  | hit_p5 |
                          hit_p6 | hit_p7 | hit_p8 | hit_p9 | hit_p10 | hit_p11;

    always @(*) begin
        if (hit_p0 | hit_p2 | hit_p4 | hit_p6 | hit_p8 | hit_p10)
            petal_rgb = COL_PETAL_LIGHT;
        else
            petal_rgb = COL_PETAL_DEEP;
    end

endmodule
