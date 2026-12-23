// =============================================================================
// Module: ui_art_rom
// Description:
//   Unified 32 KB 8-bit indexed pixel-art UI BRAM ROM (8 RAMB36E1) + 256-color
//   RGB565 palette:
//     Region A [    0.. 8191]: 2 x 128x32 Combo Badges ("HITS! COMBO" / "SUPER")
//     Region B [ 8192..10495]: 4 x 24x24  Round Win Gems (empty/cyan/pink/star)
//     Region G [10496..11391]: 64x14      P1 Empty Super Meter Trough
//     Region H [11392..12287]: 64x14      P2 Empty Super Meter Trough
//     Region C [12288..14847]: 10 x 16x16 Golden Italic Digits 0..9 (2x2 Timer+Combo)
//     Region I [14848..16303]: 4 x 26x14  Level Badges (LV.1, LV.2, LV.3, MAX)
//     Region D [16384..26751]: 288x36     Top Full-Width HUD Chrome Frame
//     Region E [26752..29663]: 112x26     P1 Cyan Super Meter ("MAX LV.3")
//     Region F [29664..32575]: 112x26     P2 Pink Super Meter ("MAX LV.3")
//   Zero-BRAM super meter animation engine:
//     - Smooth 60 Hz fill/drain easing (+2 charge / -6 super drain, 17 frames)
//     - Hit-gain surge flash (brightens filled energy cells for 6 frames)
//     - Sweeping diagonal plasma shimmer wave (2x speed at 100% MAX LV.3)
//     - Incandescent glowing charge-tip frontier on partial bars
//     - 5 Hz MAX ready pulse + alternating LV.3 / MAX badges + pulsing "SUPER" header
//   Zero DSP multipliers, 2-cycle read on clk.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module ui_art_rom #(
    parameter UI_MEM_FILE  = "ui_art.mem",
    parameter PAL_MEM_FILE = "ui_palette.mem"
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_tick,
    input  wire [5:0]  anim_cnt,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [2:0]  game_mode,
    input  wire [6:0]  timer_sec,
    input  wire [7:0]  p1_super,
    input  wire [7:0]  p2_super,
    input  wire [1:0]  p1_wins,
    input  wire [1:0]  p2_wins,
    input  wire [3:0]  p1_combo,
    input  wire [3:0]  p2_combo,
    input  wire        flash_bit,
    output reg         ui_art_active,
    output reg  [15:0] ui_art_rgb
);

    localparam [2:0]  GM_SELECT    = 3'd0;
    localparam [15:0] COL_TMR_BG   = 16'h1908; // Measured timer interior RGB(30,35,65)
    localparam [15:0] COL_TMR_URG  = 16'hFA66; // Urgent coral-red low timer tint
    localparam [15:0] COL_WHITE    = 16'hFFFF; // Plasma wave / tip core white
    localparam [15:0] COL_AQUA_HI  = 16'hAFFF; // P1 aqua plasma sheen
    localparam [15:0] COL_PINK_HI  = 16'hFDFE; // P2 sakura plasma sheen
    localparam [15:0] COL_GOLD_HI  = 16'hFFE0; // Radiant MAX LV.3 gold
    localparam [15:0] COL_GOLD_AMB = 16'hFCA0; // Warm MAX LV.3 amber

    wire in_select = (game_mode == GM_SELECT);

    // -------------------------------------------------------------------------
    // Smooth 60 Hz Super Meter Fill/Drain Easing & Charge Surge Flash
    // -------------------------------------------------------------------------
    wire [7:0] p1_sup_c = (p1_super > 8'd100) ? 8'd100 : p1_super;
    wire [7:0] p2_sup_c = (p2_super > 8'd100) ? 8'd100 : p2_super;

    reg [7:0] p1_disp_sup,  p2_disp_sup;
    reg [2:0] p1_surge_tmr, p2_surge_tmr;
    reg [3:0] max_blink_cnt;
    wire      max_blink_bit = (max_blink_cnt >= 4'd6); // 5.0 Hz at 60 Hz frame rate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p1_disp_sup   <= 8'd0;
            p2_disp_sup   <= 8'd0;
            p1_surge_tmr  <= 3'd0;
            p2_surge_tmr  <= 3'd0;
            max_blink_cnt <= 4'd0;
        end else if (in_select) begin
            p1_disp_sup   <= 8'd0;
            p2_disp_sup   <= 8'd0;
            p1_surge_tmr  <= 3'd0;
            p2_surge_tmr  <= 3'd0;
            max_blink_cnt <= 4'd0;
        end else if (frame_tick) begin
            max_blink_cnt <= (max_blink_cnt == 4'd11) ? 4'd0 : (max_blink_cnt + 4'd1);

            // P1 smooth ease up (+2/f) / rapid spend drain (-6/f, 17f) + surge reload
            if (p1_disp_sup < p1_sup_c) begin
                p1_disp_sup  <= ((p1_sup_c - p1_disp_sup) > 8'd2) ? (p1_disp_sup + 8'd2) : p1_sup_c;
                p1_surge_tmr <= 3'd6;
            end else if (p1_disp_sup > p1_sup_c) begin
                p1_disp_sup  <= ((p1_disp_sup - p1_sup_c) > 8'd6) ? (p1_disp_sup - 8'd6) : p1_sup_c;
                if (p1_surge_tmr != 3'd0)
                    p1_surge_tmr <= p1_surge_tmr - 3'd1;
            end else if (p1_surge_tmr != 3'd0) begin
                p1_surge_tmr <= p1_surge_tmr - 3'd1;
            end

            // P2 smooth ease up (+2/f) / rapid spend drain (-6/f, 17f) + surge reload
            if (p2_disp_sup < p2_sup_c) begin
                p2_disp_sup  <= ((p2_sup_c - p2_disp_sup) > 8'd2) ? (p2_disp_sup + 8'd2) : p2_sup_c;
                p2_surge_tmr <= 3'd6;
            end else if (p2_disp_sup > p2_sup_c) begin
                p2_disp_sup  <= ((p2_disp_sup - p2_sup_c) > 8'd6) ? (p2_disp_sup - 8'd6) : p2_sup_c;
                if (p2_surge_tmr != 3'd0)
                    p2_surge_tmr <= p2_surge_tmr - 3'd1;
            end else if (p2_surge_tmr != 3'd0) begin
                p2_surge_tmr <= p2_surge_tmr - 3'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Combinational BCD split for timer_sec (0..99)
    // -------------------------------------------------------------------------
    wire [6:0] timer_clamped = (timer_sec > 7'd99) ? 7'd99 : timer_sec;
    reg  [3:0] tmr_tens;
    reg  [6:0] tmr_ones_full;
    wire [3:0] tmr_ones = tmr_ones_full[3:0];

    always @(*) begin
        if      (timer_clamped >= 7'd90) begin tmr_tens = 4'd9; tmr_ones_full = timer_clamped - 7'd90; end
        else if (timer_clamped >= 7'd80) begin tmr_tens = 4'd8; tmr_ones_full = timer_clamped - 7'd80; end
        else if (timer_clamped >= 7'd70) begin tmr_tens = 4'd7; tmr_ones_full = timer_clamped - 7'd70; end
        else if (timer_clamped >= 7'd60) begin tmr_tens = 4'd6; tmr_ones_full = timer_clamped - 7'd60; end
        else if (timer_clamped >= 7'd50) begin tmr_tens = 4'd5; tmr_ones_full = timer_clamped - 7'd50; end
        else if (timer_clamped >= 7'd40) begin tmr_tens = 4'd4; tmr_ones_full = timer_clamped - 7'd40; end
        else if (timer_clamped >= 7'd30) begin tmr_tens = 4'd3; tmr_ones_full = timer_clamped - 7'd30; end
        else if (timer_clamped >= 7'd20) begin tmr_tens = 4'd2; tmr_ones_full = timer_clamped - 7'd20; end
        else if (timer_clamped >= 7'd10) begin tmr_tens = 4'd1; tmr_ones_full = timer_clamped - 7'd10; end
        else                             begin tmr_tens = 4'd0; tmr_ones_full = timer_clamped;         end
    end

    wire tmr_urgent = (timer_clamped <= 7'd15) && flash_bit;

    // -------------------------------------------------------------------------
    // Center Timer Big 2x2 Golden Italic Digits (Region C 16x16, 0 extra BRAM)
    // -------------------------------------------------------------------------
    wire in_tmr_y  = !in_select && (pixel_y >= 10'd30) && (pixel_y < 10'd62);
    wire in_tmr_d0 = in_tmr_y && (pixel_x >= 10'd288) && (pixel_x < 10'd320);
    wire in_tmr_d1 = in_tmr_y && (pixel_x >= 10'd320) && (pixel_x < 10'd352);
    wire in_tmr    = in_tmr_d0 || in_tmr_d1;

    wire [3:0]  tmr_val  = in_tmr_d0 ? tmr_tens : tmr_ones;
    wire [9:0]  tmr_x0   = in_tmr_d0 ? 10'd288 : 10'd320;
    wire [9:0]  tmr_lx   = pixel_x - tmr_x0;
    wire [9:0]  tmr_ly   = pixel_y - 10'd30;
    wire [14:0] tmr_addr = 15'd12288 + {3'd0, tmr_val, tmr_ly[4:1], tmr_lx[4:1]};

    // -------------------------------------------------------------------------
    // Region B: 4 x 24x24 Round Win Gems (tucked on lower lip of Top HUD frame)
    // -------------------------------------------------------------------------
    wire in_gem_y = !in_select && (pixel_y >= 10'd62) && (pixel_y < 10'd86);
    wire in_gp1_2 = in_gem_y && (pixel_x >= 10'd200) && (pixel_x < 10'd224);
    wire in_gp1_1 = in_gem_y && (pixel_x >= 10'd232) && (pixel_x < 10'd256);
    wire in_gp2_1 = in_gem_y && (pixel_x >= 10'd384) && (pixel_x < 10'd408);
    wire in_gp2_2 = in_gem_y && (pixel_x >= 10'd416) && (pixel_x < 10'd440);
    wire in_gem   = in_gp1_1 || in_gp1_2 || in_gp2_1 || in_gp2_2;

    wire [1:0] gem_id = in_gp1_1 ? ((p1_wins >= 2'd1) ? 2'd1 : 2'd0) :
                        in_gp1_2 ? ((p1_wins >= 2'd2) ? 2'd1 : 2'd0) :
                        in_gp2_1 ? ((p2_wins >= 2'd1) ? 2'd2 : 2'd0) :
                                   ((p2_wins >= 2'd2) ? 2'd2 : 2'd0);
    wire [9:0] gem_x0 = in_gp1_1 ? 10'd232 : (in_gp1_2 ? 10'd200 : (in_gp2_1 ? 10'd384 : 10'd416));
    wire [9:0] gem_lx = pixel_x - gem_x0;
    wire [9:0] gem_ly = pixel_y - 10'd62;
    wire [14:0] gem_off  = {4'd0, gem_id, 9'd0} + {7'd0, gem_id, 6'd0};
    wire [14:0] gem_yoff = {6'd0, gem_ly[4:0], 4'd0} + {7'd0, gem_ly[4:0], 3'd0};
    wire [14:0] gem_addr = 15'd8192 + gem_off + gem_yoff + {10'd0, gem_lx[4:0]};

    // -------------------------------------------------------------------------
    // Region D: Top Full-Width HUD Chrome Frame (288x36 scaled 2x2 -> 576x72)
    // -------------------------------------------------------------------------
    wire in_top_hud = !in_select &&
                      (pixel_x >= 10'd32) && (pixel_x < 10'd608) &&
                      (pixel_y >= 10'd10) && (pixel_y < 10'd82);
    wire [9:0] hud_lx = pixel_x - 10'd32;
    wire [9:0] hud_ly = pixel_y - 10'd10;
    wire [8:0] hud_tx = hud_lx[9:1]; // 0..287
    wire [5:0] hud_ty = hud_ly[6:1]; // 0..35
    wire [14:0] hud_addr = 15'd16384 + {1'b0, hud_ty, 8'd0} + {4'd0, hud_ty, 5'd0} + {6'd0, hud_tx};

    // -------------------------------------------------------------------------
    // Region A & C: Combo Badges (128x32) & Golden Italic Digits (16x16)
    // -------------------------------------------------------------------------
    wire p1_show = !in_select && (p1_combo >= 4'd2);
    wire p2_show = !in_select && (p2_combo >= 4'd2);
    wire p1_two  = (p1_combo >= 4'd10);
    wire p2_two  = (p2_combo >= 4'd10);

    wire in_p1_d0 = p1_show && (pixel_y >= 10'd100) && (pixel_y < 10'd116) &&
                    (pixel_x >= 10'd38) && (pixel_x < 10'd54);
    wire in_p1_d1 = p1_show && p1_two && (pixel_y >= 10'd100) && (pixel_y < 10'd116) &&
                    (pixel_x >= 10'd54) && (pixel_x < 10'd70);
    wire [9:0] p1_bx0 = p1_two ? 10'd72 : 10'd56;
    wire in_p1_bd = p1_show && (pixel_y >= 10'd92) && (pixel_y < 10'd124) &&
                    (pixel_x >= p1_bx0) && (pixel_x < (p1_bx0 + 10'd128));

    wire [9:0] p2_d0_x0 = p2_two ? 10'd438 : 10'd454;
    wire in_p2_d0 = p2_show && (pixel_y >= 10'd100) && (pixel_y < 10'd116) &&
                    (pixel_x >= p2_d0_x0) && (pixel_x < (p2_d0_x0 + 10'd16));
    wire in_p2_d1 = p2_show && p2_two && (pixel_y >= 10'd100) && (pixel_y < 10'd116) &&
                    (pixel_x >= 10'd454) && (pixel_x < 10'd470);
    wire in_p2_bd = p2_show && (pixel_y >= 10'd92) && (pixel_y < 10'd124) &&
                    (pixel_x >= 10'd472) && (pixel_x < 10'd600);

    wire in_dig = in_p1_d0 || in_p1_d1 || in_p2_d0 || in_p2_d1;
    wire in_bdg = in_p1_bd || in_p2_bd;

    wire [3:0] p1_ones = p1_two ? (p1_combo - 4'd10) : p1_combo;
    wire [3:0] p2_ones = p2_two ? (p2_combo - 4'd10) : p2_combo;

    wire [3:0] dig_val = in_p1_d0 ? (p1_two ? 4'd1 : p1_ones) :
                         in_p1_d1 ? p1_ones :
                         in_p2_d0 ? (p2_two ? 4'd1 : p2_ones) : p2_ones;
    wire [9:0] dig_x0  = in_p1_d0 ? 10'd38 :
                         in_p1_d1 ? 10'd54 :
                         in_p2_d0 ? p2_d0_x0 : 10'd454;
    wire [9:0] dig_lx  = pixel_x - dig_x0;
    wire [9:0] dig_ly  = pixel_y - 10'd100;
    wire [14:0] dig_addr = 15'd12288 + {3'd0, dig_val, dig_ly[3:0], dig_lx[3:0]};

    wire       bdg_id = in_p1_bd ? (p1_combo >= 4'd4) : (p2_combo >= 4'd4);
    wire [9:0] bdg_x0 = in_p1_bd ? p1_bx0 : 10'd472;
    wire [9:0] bdg_lx = pixel_x - bdg_x0;
    wire [9:0] bdg_ly = pixel_y - 10'd92;
    wire [14:0] bdg_addr = {2'd0, bdg_id, bdg_ly[4:0], bdg_lx[6:0]};

    // -------------------------------------------------------------------------
    // Regions E, F, G, H: P1 Cyan & P2 Pink Super Meters + Empty Trough Mux
    // -------------------------------------------------------------------------
    wire in_sup_y  = !in_select && (pixel_y >= 10'd420) && (pixel_y < 10'd472);
    wire in_p1_sup = in_sup_y && (pixel_x >= 10'd16)  && (pixel_x < 10'd240);
    wire in_p2_sup = in_sup_y && (pixel_x >= 10'd400) && (pixel_x < 10'd624);

    wire [9:0] sup_lx = in_p1_sup ? (pixel_x - 10'd16) : (pixel_x - 10'd400);
    wire [9:0] sup_ly = pixel_y - 10'd420;
    wire [6:0] sup_tx = sup_lx[7:1]; // 0..111
    wire [4:0] sup_ty = sup_ly[5:1]; // 0..25

    // Display widths driven by smoothly eased p1_disp_sup / p2_disp_sup (0..128 px)
    wire [9:0] p1_sup_w   = {2'd0, p1_disp_sup} + {4'd0, p1_disp_sup[7:2]} + {7'd0, p1_disp_sup[7:5]};
    wire [9:0] p2_sup_w   = {2'd0, p2_disp_sup} + {4'd0, p2_disp_sup[7:2]} + {7'd0, p2_disp_sup[7:5]};
    wire       p1_sup_max = (p1_disp_sup >= 8'd100);
    wire       p2_sup_max = (p2_disp_sup >= 8'd100);

    // Exact 64x14 trough coordinates matching Regions G & H
    wire in_emp_y  = (pixel_y >= 10'd428) && (pixel_y < 10'd456);
    wire p1_in_tr  = in_p1_sup && in_emp_y && (pixel_x >= 10'd46)  && (pixel_x < 10'd174);
    wire p2_in_tr  = in_p2_sup && in_emp_y && (pixel_x >= 10'd466) && (pixel_x < 10'd594);

    // Slant offset matching the cell dividers ('\' on P1, '/' on P2)
    wire [9:0] sl_off = (pixel_y >= 10'd439) ? ((pixel_y - 10'd439) >> 1) : 10'd0;

    wire [9:0] p1_tip_x = 10'd46 + p1_sup_w + sl_off;
    wire [9:0] p2_tip_x = 10'd594 - p2_sup_w - sl_off;

    wire p1_use_emp = p1_in_tr && !p1_sup_max &&
                      ((p1_disp_sup == 8'd0) || (pixel_x >= p1_tip_x));
    wire p2_use_emp = p2_in_tr && !p2_sup_max &&
                      ((p2_disp_sup == 8'd0) || (pixel_x < p2_tip_x));

    wire p1_filled = p1_in_tr && !p1_use_emp;
    wire p2_filled = p2_in_tr && !p2_use_emp;

    // Restrict shimmer/tip/surge strictly to cell interiors (never touch "SUPER" header!)
    wire in_fx_lo_y = (pixel_y >= 10'd439) && (pixel_y < 10'd454);
    wire in_fx_hi_y = (pixel_y >= 10'd430) && (pixel_y < 10'd454);
    wire p1_fx_ok   = p1_filled && (((pixel_x < 10'd80)  && in_fx_hi_y) || in_fx_lo_y);
    wire p2_fx_ok   = p2_filled && (((pixel_x >= 10'd560) && in_fx_hi_y) || in_fx_lo_y);

    // Sweeping diagonal plasma shimmer wave (2x speed at 100% MAX LV.3)
    wire [9:0] wave_off     = {2'd0, anim_cnt, 2'd0};      // 0..252 (sweep + pause)
    wire [9:0] wave_off_max = {3'd0, anim_cnt[4:0], 2'd0}; // 0..124 (continuous rapid)
    wire [9:0] p1_wx = 10'd46  + (p1_sup_max ? wave_off_max : wave_off) + sl_off;
    wire [9:0] p2_wx = 10'd594 - (p2_sup_max ? wave_off_max : wave_off) - sl_off;

    wire [9:0] p1_wdx = (pixel_x >= p1_wx) ? (pixel_x - p1_wx) : (p1_wx - pixel_x);
    wire [9:0] p2_wdx = (pixel_x >= p2_wx) ? (pixel_x - p2_wx) : (p2_wx - pixel_x);

    wire p1_shimmer      = p1_fx_ok && (p1_wdx <= 10'd5);
    wire p1_shimmer_core = p1_fx_ok && (p1_wdx <= 10'd2);
    wire p2_shimmer      = p2_fx_ok && (p2_wdx <= 10'd5);
    wire p2_shimmer_core = p2_fx_ok && (p2_wdx <= 10'd2);

    // Incandescent charge-tip frontier on partial bars (wider during surge!)
    wire [9:0] p1_tip_w = (p1_surge_tmr != 3'd0) ? 10'd8 : 10'd4;
    wire [9:0] p2_tip_w = (p2_surge_tmr != 3'd0) ? 10'd8 : 10'd4;
    wire p1_on_tip = p1_fx_ok && !p1_sup_max && (pixel_x < p1_tip_x) &&
                     ((p1_tip_x - pixel_x) <= p1_tip_w);
    wire p2_on_tip = p2_fx_ok && !p2_sup_max && (pixel_x >= p2_tip_x) &&
                     ((pixel_x - p2_tip_x) < p2_tip_w);

    wire p1_surge_on  = p1_fx_ok && (p1_surge_tmr != 3'd0);
    wire p2_surge_on  = p2_fx_ok && (p2_surge_tmr != 3'd0);
    wire p1_max_pulse = p1_fx_ok && p1_sup_max && max_blink_bit;
    wire p2_max_pulse = p2_fx_ok && p2_sup_max && max_blink_bit;

    // Full super meter address: sup_ty * 112 = (sup_ty << 7) - (sup_ty << 4)
    wire [14:0] sup_yoff      = {3'd0, sup_ty, 7'd0} - {6'd0, sup_ty, 4'd0};
    wire [14:0] sup_full_addr = (in_p1_sup ? 15'd26752 : 15'd29664) + sup_yoff + {8'd0, sup_tx};

    // Empty trough address (64-wide, zero adders/multipliers!)
    wire [4:0]  emp_ty       = sup_ty - 5'd4;
    wire [6:0]  p1_emp_tx    = sup_tx - 7'd15;
    wire [6:0]  p2_emp_tx    = sup_tx - 7'd33;
    wire [14:0] sup_emp_addr = p1_use_emp ? (15'd10496 + {5'd0, emp_ty[3:0], p1_emp_tx[5:0]})
                                          : (15'd11392 + {5'd0, emp_ty[3:0], p2_emp_tx[5:0]});

    wire [14:0] sup_addr = (p1_use_emp || p2_use_emp) ? sup_emp_addr : sup_full_addr;

    // MAX LV.3 wing dim (< 100%) / 4-phase electrified gold overdrive (100%)
    wire in_sup_wing_y = (pixel_y >= 10'd440) && (pixel_y < 10'd462);
    wire in_p1_wing    = in_p1_sup && in_sup_wing_y && (pixel_x >= 10'd180) && (pixel_x < 10'd220);
    wire in_p2_wing    = in_p2_sup && in_sup_wing_y && (pixel_x >= 10'd420) && (pixel_x < 10'd460);
    wire wing_dim      = (in_p1_wing && !p1_sup_max) || (in_p2_wing && !p2_sup_max);
    wire wing_glow     = (in_p1_wing && p1_sup_max) || (in_p2_wing && p2_sup_max);

    // Subtle "SUPER" header text pulse when 100% ready
    wire in_sup_hdr_y = (pixel_y >= 10'd420) && (pixel_y < 10'd432);
    wire sup_hdr_glow = ((in_p1_sup && p1_sup_max && in_sup_hdr_y && (pixel_x >= 10'd70)  && (pixel_x < 10'd154)) ||
                         (in_p2_sup && p2_sup_max && in_sup_hdr_y && (pixel_x >= 10'd486) && (pixel_x < 10'd570)))
                        && anim_cnt[3];

    // -------------------------------------------------------------------------
    // Region I: 4 x 26x14 Super Level Badges (LV.1, LV.2, LV.3, MAX) at 2x2
    // -------------------------------------------------------------------------
    wire in_lvl_y  = !in_select && (pixel_y >= 10'd438) && (pixel_y < 10'd466);
    wire in_p1_lvl = in_lvl_y && (pixel_x >= 10'd244) && (pixel_x < 10'd296);
    wire in_p2_lvl = in_lvl_y && (pixel_x >= 10'd344) && (pixel_x < 10'd396);
    wire in_lvl    = in_p1_lvl || in_p2_lvl;

    wire [9:0]  lvl_lx = in_p1_lvl ? (pixel_x - 10'd244) : (pixel_x - 10'd344);
    wire [9:0]  lvl_ly = pixel_y - 10'd438;
    wire [4:0]  lvl_tx = lvl_lx[5:1]; // 0..25
    wire [3:0]  lvl_ty = lvl_ly[4:1]; // 0..13

    wire [7:0]  lvl_sup   = in_p1_lvl ? p1_disp_sup : p2_disp_sup;
    wire        lvl_dim   = in_lvl && (lvl_sup <= 8'd33);
    wire        lvl_pulse = in_lvl && (lvl_sup >= 8'd100) && max_blink_bit;
    wire [1:0]  lvl_id    = (lvl_sup >= 8'd100) ? (max_blink_bit ? 2'd3 : 2'd2) :
                            (lvl_sup >= 8'd67)  ? 2'd1 : 2'd0;

    wire [14:0] lvl_base = (lvl_id == 2'd0) ? 15'd14848 :
                           (lvl_id == 2'd1) ? 15'd15212 :
                           (lvl_id == 2'd2) ? 15'd15576 : 15'd15940;
    wire [14:0] lvl_yoff = {7'd0, lvl_ty, 4'd0} + {8'd0, lvl_ty, 3'd0} + {10'd0, lvl_ty, 1'd0};
    wire [14:0] lvl_addr = lvl_base + lvl_yoff + {10'd0, lvl_tx};

    // -------------------------------------------------------------------------
    // Priority-encoded BRAM address mux
    // -------------------------------------------------------------------------
    wire in_any = in_tmr || in_gem || in_top_hud || in_dig || in_bdg || in_lvl || in_p1_sup || in_p2_sup;
    wire [14:0] rom_addr = in_tmr     ? tmr_addr :
                           in_gem     ? gem_addr :
                           in_top_hud ? hud_addr :
                           in_dig     ? dig_addr :
                           in_bdg     ? bdg_addr :
                           in_lvl     ? lvl_addr :
                           (in_p1_sup || in_p2_sup) ? sup_addr : 15'd0;

    wire [7:0] rom_idx;

    bram_rom_8b #(
        .DEPTH    (32768),
        .ADDR_W   (15),
        .DATA_W   (8),
        .MEM_FILE (UI_MEM_FILE)
    ) u_ui_mem (
        .clk  (clk),
        .en   (in_any),
        .addr (rom_addr),
        .dout (rom_idx)
    );

    reg [15:0] pal_rom [0:255];
    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    // Stage 1 pipeline flags aligned with bram_rom_8b output (rom_idx)
    reg       in_s1, in_tmr_s1, tmr_urg_s1;
    reg       p1_shim_s1, p1_shcore_s1, p2_shim_s1, p2_shcore_s1;
    reg       p1_tip_s1, p2_tip_s1, p1_surge_s1, p2_surge_s1;
    reg       p1_max_pulse_s1, p2_max_pulse_s1;
    reg       sup_hdr_glow_s1, wing_dim_s1, wing_glow_s1;
    reg       lvl_dim_s1, lvl_pulse_s1;
    reg [1:0] max_phase_s1;

    wire [15:0] pal_col = pal_rom[rom_idx];
    wire [4:0]  pr = pal_col[15:11];
    wire [5:0]  pg = pal_col[10:5];
    wire [4:0]  pb = pal_col[4:0];

    // Preserves dark metallic slanted dividers on shimmer/tip/surge
    wire is_p1_energy = (pg > 6'd28) && (pb > 5'd16);
    wire is_p2_energy = (pr > 5'd18) && (pb > 5'd10);
    wire is_bright_px = (pr > 5'd14) || (pg > 6'd28) || (pb > 5'd14);
    wire is_glow_px   = ((pg > 6'd30) && (pb > 5'd18)) ||
                        ((pr > 5'd18) && (pb > 5'd12));
    wire is_gold_dig  = (pr > 5'd16) && (pg > 6'd20);

    // Saturating surge brighten (+4 R / +8 G / +4 B)
    wire [4:0] pr_s = (pr <= 5'd27) ? (pr + 5'd4) : 5'd31;
    wire [5:0] pg_s = (pg <= 6'd55) ? (pg + 6'd8) : 6'd63;
    wire [4:0] pb_s = (pb <= 5'd27) ? (pb + 5'd4) : 5'd31;
    wire [15:0] surge_col = {pr_s, pg_s, pb_s};

    // 4-phase electrified gold cycle for 100% MAX LV.3 text
    wire [15:0] max_gold_col = (max_phase_s1 == 2'd0) ? COL_WHITE    :
                               (max_phase_s1 == 2'd2) ? COL_GOLD_AMB : COL_GOLD_HI;

    always @(posedge clk) begin
        in_s1           <= in_any;
        in_tmr_s1       <= in_tmr;
        tmr_urg_s1      <= tmr_urgent;
        p1_shim_s1      <= p1_shimmer;
        p1_shcore_s1    <= p1_shimmer_core;
        p2_shim_s1      <= p2_shimmer;
        p2_shcore_s1    <= p2_shimmer_core;
        p1_tip_s1       <= p1_on_tip;
        p2_tip_s1       <= p2_on_tip;
        p1_surge_s1     <= p1_surge_on;
        p2_surge_s1     <= p2_surge_on;
        p1_max_pulse_s1 <= p1_max_pulse;
        p2_max_pulse_s1 <= p2_max_pulse;
        sup_hdr_glow_s1 <= sup_hdr_glow;
        wing_dim_s1     <= wing_dim;
        wing_glow_s1    <= wing_glow;
        lvl_dim_s1      <= lvl_dim;
        lvl_pulse_s1    <= lvl_pulse;
        max_phase_s1    <= anim_cnt[4:3];

        if (in_tmr_s1) begin
            ui_art_active <= 1'b1;
            if (rom_idx == 8'd0)
                ui_art_rgb <= COL_TMR_BG;
            else if (tmr_urg_s1 && is_gold_dig)
                ui_art_rgb <= COL_TMR_URG;
            else
                ui_art_rgb <= pal_col;
        end else begin
            ui_art_active <= in_s1 && (rom_idx != 8'd0);
            if (p1_tip_s1 && is_p1_energy)
                ui_art_rgb <= COL_WHITE;
            else if (p2_tip_s1 && is_p2_energy)
                ui_art_rgb <= COL_WHITE;
            else if (p1_shcore_s1 && is_p1_energy)
                ui_art_rgb <= COL_WHITE;
            else if (p2_shcore_s1 && is_p2_energy)
                ui_art_rgb <= COL_WHITE;
            else if (p1_shim_s1 && is_p1_energy)
                ui_art_rgb <= COL_AQUA_HI;
            else if (p2_shim_s1 && is_p2_energy)
                ui_art_rgb <= COL_PINK_HI;
            else if (((p1_surge_s1 || p1_max_pulse_s1) && is_p1_energy) ||
                     ((p2_surge_s1 || p2_max_pulse_s1) && is_p2_energy))
                ui_art_rgb <= surge_col;
            else if (sup_hdr_glow_s1 && is_bright_px)
                ui_art_rgb <= surge_col;
            else if (wing_dim_s1 && is_bright_px)
                ui_art_rgb <= {1'b0, pr[4:1], 1'b0, pg[5:1], 1'b0, pb[4:1]};
            else if (wing_glow_s1 && is_glow_px)
                ui_art_rgb <= max_gold_col;
            else if (lvl_dim_s1)
                ui_art_rgb <= {1'b0, pr[4:1], 1'b0, pg[5:1], 1'b0, pb[4:1]};
            else if (lvl_pulse_s1 && is_bright_px)
                ui_art_rgb <= surge_col;
            else
                ui_art_rgb <= pal_col;
        end
    end

endmodule
