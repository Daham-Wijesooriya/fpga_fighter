// =============================================================================
// Module: hud_renderer
// Description:
//   Pure combinational Neo-Tokyo / Twilight Arcade HUD renderer (640x480,
//   16-bit RGB565) styled to match the twilight shrine & neon arcade stage.
//   Draws:
//     - Chamfered, beveled P1 & P2 health bars with 3-band glossy gold fill,
//       shaded crimson damage bar, subtle tick marks & P1/P2 neon accent bars
//     - Chamfered neon cyan/magenta center timer badge with shadowed 7-seg
//       digits (pulses urgent red-gold when <= 15s)
//     - Chamfered neon-trimmed bottom super meters with 3-band energy gradient
//       and pulsing gold glow when 100% ready
//     - Center KO / TIME / P1 WINS / P2 WINS / DRAW arcade banner
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module hud_renderer (
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [7:0]  p1_hp,      // 0..100
    input  wire [7:0]  p2_hp,      // 0..100
    input  wire [7:0]  p1_super,   // 0..100
    input  wire [7:0]  p2_super,   // 0..100
    input  wire [6:0]  timer_sec,  // 0..99
    input  wire        round_over, // 1 = show KO / TIME OVER banner
    input  wire        is_timeout, // 1 = TIME OVER, 0 = K.O.
    input  wire [1:0]  winner,     // 0 = DRAW, 1 = P1 WIN, 2 = P2 WIN
    input  wire        flash_bit,  // ~4 Hz blink bit for full super & banner
    output reg         hud_active,
    output reg  [15:0] hud_rgb
);

    // -------------------------------------------------------------------------
    // Twilight Neon Arcade RGB565 Palette (matches background.png)
    // -------------------------------------------------------------------------
    localparam [15:0] COL_OUTLINE     = 16'h1043; // Deep twilight ink outline
    localparam [15:0] COL_FRAME_HI    = 16'hEF7F; // Soft lavender-white highlight
    localparam [15:0] COL_FRAME_GOLD  = 16'hFD84; // Warm lantern gold trim
    localparam [15:0] COL_FRAME_DARK  = 16'h520A; // Twilight violet-bronze bevel

    // Glossy 3-band health fill (sunlit gold -> rich gold -> warm amber)
    localparam [15:0] COL_HP_HI       = 16'hFFF0;
    localparam [15:0] COL_HP_MID      = 16'hFE00;
    localparam [15:0] COL_HP_LO       = 16'hE440;
    localparam [15:0] COL_HP_TICK     = 16'hB300; // Subtle gold segment tick

    // Shaded lost-HP crimson fill
    localparam [15:0] COL_DMG_HI      = 16'h8845;
    localparam [15:0] COL_DMG_LO      = 16'h5023;

    // P1 / P2 neon accent strips
    localparam [15:0] COL_P1_NEON     = 16'h2E7F; // Electric arcade cyan-blue
    localparam [15:0] COL_P2_NEON     = 16'hFA53; // Neon sakura-crimson

    // Timer badge (matches "格闘 ARCADE" neon cyan + magenta sign)
    localparam [15:0] COL_TMR_BG_HI   = 16'h18C7; // Deep twilight navy
    localparam [15:0] COL_TMR_BG_LO   = 16'h1064; // Darker indigo lower half
    localparam [15:0] COL_NEON_CYAN   = 16'h07FF; // Neon cyan border
    localparam [15:0] COL_NEON_PINK   = 16'hF9F6; // Neon sakura-magenta border
    localparam [15:0] COL_TMR_DIG     = 16'hFFE8; // Bright gold digits
    localparam [15:0] COL_TMR_LOW     = 16'hFA66; // Urgent coral-red digits (<=15s)
    localparam [15:0] COL_TMR_SHAD    = 16'h0822; // Digit drop-shadow

    // Super meter 3-band neon energy gradient
    localparam [15:0] COL_SUP_HI      = 16'h8FFF; // Bright aqua-white sheen
    localparam [15:0] COL_SUP_MID     = 16'h06FF; // Vivid neon cyan
    localparam [15:0] COL_SUP_LO      = 16'h03D8; // Deep electric blue
    localparam [15:0] COL_SUP_MAX_HI  = 16'hFFFF; // Ready super white-gold sheen
    localparam [15:0] COL_SUP_MAX_MID = 16'hFFE0; // Ready super bright gold
    localparam [15:0] COL_SUP_MAX_LO  = 16'hFA00; // Ready super amber
    localparam [15:0] COL_SUP_BG_HI   = 16'h18A6; // Dark twilight empty gauge
    localparam [15:0] COL_SUP_BG_LO   = 16'h1043;
    localparam [15:0] COL_SUP_TICK    = 16'h52CE; // Twilight violet divider

    // Banner colors
    localparam [15:0] COL_BANNER_BG   = 16'h1064;
    localparam [15:0] COL_BANNER_KO   = 16'hF9A6;
    localparam [15:0] COL_WHITE       = 16'hFFFF;

    // -------------------------------------------------------------------------
    // HUD Layout Coordinates (640x480)
    // -------------------------------------------------------------------------
    // Top Health Bars: outer [22..49], inner [26..45] (200x20 inner)
    localparam [9:0] HP_OUT_Y0     = 10'd22;
    localparam [9:0] HP_OUT_Y1     = 10'd50;
    localparam [9:0] HP_IN_Y0      = 10'd26;
    localparam [9:0] HP_IN_Y1      = 10'd46;

    localparam [9:0] P1_HP_OUT_X0  = 10'd38;
    localparam [9:0] P1_HP_OUT_X1  = 10'd246;
    localparam [9:0] P1_HP_IN_X0   = 10'd42;
    localparam [9:0] P1_HP_IN_X1   = 10'd242;

    localparam [9:0] P2_HP_OUT_X0  = 10'd394;
    localparam [9:0] P2_HP_OUT_X1  = 10'd602;
    localparam [9:0] P2_HP_IN_X0   = 10'd398;
    localparam [9:0] P2_HP_IN_X1   = 10'd598;

    // Neon accent underline beneath each HP bar
    localparam [9:0] ACC_Y0        = 10'd51;
    localparam [9:0] ACC_Y1        = 10'd54;

    // Centered Neon Timer Badge: x in [286..353] (68px), y in [14..57] (44px)
    localparam [9:0] TMR_OUT_X0    = 10'd286;
    localparam [9:0] TMR_OUT_X1    = 10'd354;
    localparam [9:0] TMR_OUT_Y0    = 10'd14;
    localparam [9:0] TMR_OUT_Y1    = 10'd58;
    localparam [9:0] TMR_IN_X0     = 10'd290;
    localparam [9:0] TMR_IN_X1     = 10'd350;
    localparam [9:0] TMR_IN_Y0     = 10'd18;
    localparam [9:0] TMR_IN_Y1     = 10'd54;

    // Timer 7-segment digit boxes (16x24 each, centered inside badge)
    localparam [9:0] DIG_TENS_X0   = 10'd300;
    localparam [9:0] DIG_TENS_X1   = 10'd316;
    localparam [9:0] DIG_ONES_X0   = 10'd324;
    localparam [9:0] DIG_ONES_X1   = 10'd340;
    localparam [9:0] DIG_Y0        = 10'd24;
    localparam [9:0] DIG_Y1        = 10'd48;

    // Bottom Super-Meter Bars: outer [435..458], inner [439..454] (160x15 inner)
    localparam [9:0] SUP_OUT_Y0    = 10'd435;
    localparam [9:0] SUP_OUT_Y1    = 10'd458;
    localparam [9:0] SUP_IN_Y0     = 10'd439;
    localparam [9:0] SUP_IN_Y1     = 10'd454;

    localparam [9:0] P1_SUP_OUT_X0 = 10'd38;
    localparam [9:0] P1_SUP_OUT_X1 = 10'd206;
    localparam [9:0] P1_SUP_IN_X0  = 10'd42;
    localparam [9:0] P1_SUP_IN_X1  = 10'd202;

    localparam [9:0] P2_SUP_OUT_X0 = 10'd434;
    localparam [9:0] P2_SUP_OUT_X1 = 10'd602;
    localparam [9:0] P2_SUP_IN_X0  = 10'd438;
    localparam [9:0] P2_SUP_IN_X1  = 10'd598;

    // Live Super-Meter Fill Widths (0..100 scaled to 0..160 px via 1.625x clamp)
    wire [7:0] p1_sup_clamped = (p1_super > 8'd100) ? 8'd100 : p1_super;
    wire [7:0] p2_sup_clamped = (p2_super > 8'd100) ? 8'd100 : p2_super;
    wire [9:0] p1_sup_raw     = {2'd0, p1_sup_clamped} + {3'd0, p1_sup_clamped[7:1]} + {5'd0, p1_sup_clamped[7:3]};
    wire [9:0] p2_sup_raw     = {2'd0, p2_sup_clamped} + {3'd0, p2_sup_clamped[7:1]} + {5'd0, p2_sup_clamped[7:3]};
    wire [9:0] p1_sup_fill_w  = (p1_sup_raw > 10'd160) ? 10'd160 : p1_sup_raw;
    wire [9:0] p2_sup_fill_w  = (p2_sup_raw > 10'd160) ? 10'd160 : p2_sup_raw;
    wire       p1_sup_ready   = (p1_sup_clamped >= 8'd100);
    wire       p2_sup_ready   = (p2_sup_clamped >= 8'd100);

    // -------------------------------------------------------------------------
    // Center KO / Victory Banner (x in [186..453], y in [154..245])
    // -------------------------------------------------------------------------
    localparam [9:0] BAN_OUT_X0 = 10'd186;
    localparam [9:0] BAN_OUT_X1 = 10'd454;
    localparam [9:0] BAN_OUT_Y0 = 10'd154;
    localparam [9:0] BAN_OUT_Y1 = 10'd246;
    localparam [9:0] BAN_IN_X0  = 10'd192;
    localparam [9:0] BAN_IN_X1  = 10'd448;
    localparam [9:0] BAN_IN_Y0  = 10'd160;
    localparam [9:0] BAN_IN_Y1  = 10'd240;

    // 5x7 Block Font Bitmap Lookup (returns 5-bit row, MSB = left pixel)
    function [4:0] font5x7_row;
        input [4:0] ch;
        input [2:0] row;
        begin
            case (ch)
                5'd1: begin // 'K'
                    case (row)
                        3'd0, 3'd6: font5x7_row = 5'b10001;
                        3'd1, 3'd5: font5x7_row = 5'b10010;
                        3'd2, 3'd4: font5x7_row = 5'b10100;
                        3'd3:       font5x7_row = 5'b11000;
                        default:    font5x7_row = 5'b00000;
                    endcase
                end
                5'd2: begin // 'O'
                    case (row)
                        3'd0, 3'd6: font5x7_row = 5'b01110;
                        default:    font5x7_row = 5'b10001;
                    endcase
                end
                5'd3: begin // 'T'
                    case (row)
                        3'd0:    font5x7_row = 5'b11111;
                        default: font5x7_row = 5'b00100;
                    endcase
                end
                5'd4: begin // 'I'
                    case (row)
                        3'd0, 3'd6: font5x7_row = 5'b11111;
                        default:    font5x7_row = 5'b00100;
                    endcase
                end
                5'd5: begin // 'M'
                    case (row)
                        3'd0:    font5x7_row = 5'b10001;
                        3'd1:    font5x7_row = 5'b11011;
                        3'd2:    font5x7_row = 5'b10101;
                        default: font5x7_row = 5'b10001;
                    endcase
                end
                5'd6: begin // 'E'
                    case (row)
                        3'd0, 3'd6: font5x7_row = 5'b11111;
                        3'd3:       font5x7_row = 5'b11110;
                        default:    font5x7_row = 5'b10000;
                    endcase
                end
                5'd7: begin // 'P'
                    case (row)
                        3'd0, 3'd3: font5x7_row = 5'b11110;
                        3'd1, 3'd2: font5x7_row = 5'b10001;
                        default:    font5x7_row = 5'b10000;
                    endcase
                end
                5'd8: begin // '1'
                    case (row)
                        3'd0:    font5x7_row = 5'b00100;
                        3'd1:    font5x7_row = 5'b01100;
                        3'd6:    font5x7_row = 5'b11111;
                        default: font5x7_row = 5'b00100;
                    endcase
                end
                5'd9: begin // '2'
                    case (row)
                        3'd0:    font5x7_row = 5'b01110;
                        3'd1:    font5x7_row = 5'b10001;
                        3'd2:    font5x7_row = 5'b00010;
                        3'd3:    font5x7_row = 5'b00100;
                        3'd4:    font5x7_row = 5'b01000;
                        3'd5:    font5x7_row = 5'b10000;
                        3'd6:    font5x7_row = 5'b11111;
                        default: font5x7_row = 5'b00000;
                    endcase
                end
                5'd10: begin // 'W'
                    case (row)
                        3'd4:    font5x7_row = 5'b10101;
                        3'd5:    font5x7_row = 5'b11011;
                        3'd6:    font5x7_row = 5'b10001;
                        default: font5x7_row = 5'b10001;
                    endcase
                end
                5'd11: begin // 'N'
                    case (row)
                        3'd0, 3'd6: font5x7_row = 5'b10001;
                        3'd1:       font5x7_row = 5'b11001;
                        3'd2:       font5x7_row = 5'b10101;
                        3'd3:       font5x7_row = 5'b10011;
                        default:    font5x7_row = 5'b10001;
                    endcase
                end
                5'd12: begin // 'S'
                    case (row)
                        3'd0, 3'd3, 3'd6: font5x7_row = 5'b01110;
                        3'd1, 3'd2:       font5x7_row = 5'b10000;
                        default:          font5x7_row = 5'b00001;
                    endcase
                end
                5'd13: begin // 'D'
                    case (row)
                        3'd0, 3'd6: font5x7_row = 5'b11110;
                        default:    font5x7_row = 5'b10001;
                    endcase
                end
                5'd14: begin // 'R'
                    case (row)
                        3'd0, 3'd3: font5x7_row = 5'b11110;
                        3'd1, 3'd2: font5x7_row = 5'b10001;
                        3'd4:       font5x7_row = 5'b10100;
                        3'd5:       font5x7_row = 5'b10010;
                        3'd6:       font5x7_row = 5'b10001;
                        default:    font5x7_row = 5'b00000;
                    endcase
                end
                5'd15: begin // 'A'
                    case (row)
                        3'd0:    font5x7_row = 5'b01110;
                        3'd3:    font5x7_row = 5'b11111;
                        default: font5x7_row = 5'b10001;
                    endcase
                end
                default: font5x7_row = 5'b00000;
            endcase
        end
    endfunction

    // Chamfer helper: clips 2x2 corner pixels for sleek arcade badges
    function is_corner_cut;
        input [9:0] x;
        input [9:0] y;
        input [9:0] x0;
        input [9:0] x1;
        input [9:0] y0;
        input [9:0] y1;
        reg [9:0] dx_l, dx_r, dy_t, dy_b;
        begin
            dx_l = x - x0;
            dx_r = (x1 - 10'd1) - x;
            dy_t = y - y0;
            dy_b = (y1 - 10'd1) - y;
            is_corner_cut = ((dx_l + dy_t) < 10'd3) ||
                            ((dx_r + dy_t) < 10'd3) ||
                            ((dx_l + dy_b) < 10'd3) ||
                            ((dx_r + dy_b) < 10'd3);
        end
    endfunction

    // Banner text geometry
    wire in_ban_rect = round_over &&
                       (pixel_x >= BAN_OUT_X0) && (pixel_x < BAN_OUT_X1) &&
                       (pixel_y >= BAN_OUT_Y0) && (pixel_y < BAN_OUT_Y1);
    wire in_ban_out  = in_ban_rect && !is_corner_cut(pixel_x, pixel_y, BAN_OUT_X0, BAN_OUT_X1, BAN_OUT_Y0, BAN_OUT_Y1);
    wire in_ban_in   = round_over &&
                       (pixel_x >= BAN_IN_X0)  && (pixel_x < BAN_IN_X1) &&
                       (pixel_y >= BAN_IN_Y0)  && (pixel_y < BAN_IN_Y1);

    wire in_ban_row0 = in_ban_in && (pixel_x >= 10'd224) && (pixel_x < 10'd416) &&
                       (pixel_y >= 10'd168) && (pixel_y < 10'd196);
    wire in_ban_row1 = in_ban_in && (pixel_x >= 10'd224) && (pixel_x < 10'd416) &&
                       (pixel_y >= 10'd204) && (pixel_y < 10'd232);

    wire [9:0] ban_dx = pixel_x - 10'd224;
    wire [9:0] ban_dy = in_ban_row0 ? (pixel_y - 10'd168) : (pixel_y - 10'd204);

    reg [2:0] ban_cell;
    reg [9:0] ban_cx;
    always @(*) begin
        if      (ban_dx < 10'd24)  begin ban_cell = 3'd0; ban_cx = ban_dx;          end
        else if (ban_dx < 10'd48)  begin ban_cell = 3'd1; ban_cx = ban_dx - 10'd24; end
        else if (ban_dx < 10'd72)  begin ban_cell = 3'd2; ban_cx = ban_dx - 10'd48; end
        else if (ban_dx < 10'd96)  begin ban_cell = 3'd3; ban_cx = ban_dx - 10'd72; end
        else if (ban_dx < 10'd120) begin ban_cell = 3'd4; ban_cx = ban_dx - 10'd96; end
        else if (ban_dx < 10'd144) begin ban_cell = 3'd5; ban_cx = ban_dx - 10'd120; end
        else if (ban_dx < 10'd168) begin ban_cell = 3'd6; ban_cx = ban_dx - 10'd144; end
        else                       begin ban_cell = 3'd7; ban_cx = ban_dx - 10'd168; end
    end

    reg [4:0] ban_ch;
    always @(*) begin
        ban_ch = 5'd0;
        if (in_ban_row0) begin
            if (is_timeout) begin
                case (ban_cell)
                    3'd2: ban_ch = 5'd3; // T
                    3'd3: ban_ch = 5'd4; // I
                    3'd4: ban_ch = 5'd5; // M
                    3'd5: ban_ch = 5'd6; // E
                    default: ban_ch = 5'd0;
                endcase
            end else begin
                case (ban_cell)
                    3'd3: ban_ch = 5'd1; // K
                    3'd4: ban_ch = 5'd2; // O
                    default: ban_ch = 5'd0;
                endcase
            end
        end else if (in_ban_row1) begin
            if (winner == 2'd1) begin
                case (ban_cell)
                    3'd0: ban_ch = 5'd7;  // P
                    3'd1: ban_ch = 5'd8;  // 1
                    3'd3: ban_ch = 5'd10; // W
                    3'd4: ban_ch = 5'd4;  // I
                    3'd5: ban_ch = 5'd11; // N
                    3'd6: ban_ch = 5'd12; // S
                    default: ban_ch = 5'd0;
                endcase
            end else if (winner == 2'd2) begin
                case (ban_cell)
                    3'd0: ban_ch = 5'd7;  // P
                    3'd1: ban_ch = 5'd9;  // 2
                    3'd3: ban_ch = 5'd10; // W
                    3'd4: ban_ch = 5'd4;  // I
                    3'd5: ban_ch = 5'd11; // N
                    3'd6: ban_ch = 5'd12; // S
                    default: ban_ch = 5'd0;
                endcase
            end else begin
                case (ban_cell)
                    3'd2: ban_ch = 5'd13; // D
                    3'd3: ban_ch = 5'd14; // R
                    3'd4: ban_ch = 5'd15; // A
                    3'd5: ban_ch = 5'd10; // W
                    default: ban_ch = 5'd0;
                endcase
            end
        end
    end

    wire [2:0] font_col  = ban_cx[4:2];
    wire [2:0] font_row  = ban_dy[4:2];
    wire [4:0] font_bits = font5x7_row(ban_ch, font_row);
    wire       ban_px_on = (in_ban_row0 || in_ban_row1) && (font_col < 3'd5) &&
                           font_bits[3'd4 - font_col];

    // -------------------------------------------------------------------------
    // Clamped HP -> pixel width (0..100 scaled by 2 => 0..200 px)
    // -------------------------------------------------------------------------
    wire [7:0] p1_hp_clamped = (p1_hp > 8'd100) ? 8'd100 : p1_hp;
    wire [7:0] p2_hp_clamped = (p2_hp > 8'd100) ? 8'd100 : p2_hp;
    wire [9:0] p1_fill_w     = {1'b0, p1_hp_clamped, 1'b0};
    wire [9:0] p2_fill_w     = {1'b0, p2_hp_clamped, 1'b0};

    // -------------------------------------------------------------------------
    // Combinational BCD split for timer_sec (0..99)
    // -------------------------------------------------------------------------
    wire [6:0] timer_clamped = (timer_sec > 7'd99) ? 7'd99 : timer_sec;
    reg  [3:0] timer_tens;
    reg  [6:0] timer_ones_full;
    wire [3:0] timer_ones = timer_ones_full[3:0];

    always @(*) begin
        if (timer_clamped >= 7'd90) begin
            timer_tens = 4'd9; timer_ones_full = timer_clamped - 7'd90;
        end else if (timer_clamped >= 7'd80) begin
            timer_tens = 4'd8; timer_ones_full = timer_clamped - 7'd80;
        end else if (timer_clamped >= 7'd70) begin
            timer_tens = 4'd7; timer_ones_full = timer_clamped - 7'd70;
        end else if (timer_clamped >= 7'd60) begin
            timer_tens = 4'd6; timer_ones_full = timer_clamped - 7'd60;
        end else if (timer_clamped >= 7'd50) begin
            timer_tens = 4'd5; timer_ones_full = timer_clamped - 7'd50;
        end else if (timer_clamped >= 7'd40) begin
            timer_tens = 4'd4; timer_ones_full = timer_clamped - 7'd40;
        end else if (timer_clamped >= 7'd30) begin
            timer_tens = 4'd3; timer_ones_full = timer_clamped - 7'd30;
        end else if (timer_clamped >= 7'd20) begin
            timer_tens = 4'd2; timer_ones_full = timer_clamped - 7'd20;
        end else if (timer_clamped >= 7'd10) begin
            timer_tens = 4'd1; timer_ones_full = timer_clamped - 7'd10;
        end else begin
            timer_tens = 4'd0; timer_ones_full = timer_clamped;
        end
    end

    // -------------------------------------------------------------------------
    // 7-Segment Digit Helper Functions (16x24 pixel glyph + 2px shadow)
    // -------------------------------------------------------------------------
    function [6:0] seg7_mask;
        input [3:0] digit;
        begin
            case (digit)
                4'd0:    seg7_mask = 7'b1111110;
                4'd1:    seg7_mask = 7'b0110000;
                4'd2:    seg7_mask = 7'b1101101;
                4'd3:    seg7_mask = 7'b1111001;
                4'd4:    seg7_mask = 7'b0110011;
                4'd5:    seg7_mask = 7'b1011011;
                4'd6:    seg7_mask = 7'b1011111;
                4'd7:    seg7_mask = 7'b1110000;
                4'd8:    seg7_mask = 7'b1111111;
                4'd9:    seg7_mask = 7'b1111011;
                default: seg7_mask = 7'b0000000;
            endcase
        end
    endfunction

    function seg7_pixel_on;
        input [3:0] digit;
        input [4:0] lx; // 0..15
        input [4:0] ly; // 0..23
        reg   [6:0] m;
        begin
            m = seg7_mask(digit);
            seg7_pixel_on =
                (m[6] && (ly < 5'd4))                          || // a: top
                (m[5] && (lx >= 5'd12) && (ly < 5'd13))        || // b: top-right
                (m[4] && (lx >= 5'd12) && (ly >= 5'd11))       || // c: bottom-right
                (m[3] && (ly >= 5'd20))                        || // d: bottom
                (m[2] && (lx < 5'd4)   && (ly >= 5'd11))       || // e: bottom-left
                (m[1] && (lx < 5'd4)   && (ly < 5'd13))        || // f: top-left
                (m[0] && (ly >= 5'd10) && (ly < 5'd14));          // g: middle
        end
    endfunction

    wire in_tens_dig  = (pixel_x >= DIG_TENS_X0) && (pixel_x < DIG_TENS_X1) &&
                        (pixel_y >= DIG_Y0)      && (pixel_y < DIG_Y1);
    wire in_ones_dig  = (pixel_x >= DIG_ONES_X0) && (pixel_x < DIG_ONES_X1) &&
                        (pixel_y >= DIG_Y0)      && (pixel_y < DIG_Y1);

    wire in_tens_sh   = (pixel_x >= (DIG_TENS_X0 + 10'd2)) && (pixel_x < (DIG_TENS_X1 + 10'd2)) &&
                        (pixel_y >= (DIG_Y0 + 10'd2))      && (pixel_y < (DIG_Y1 + 10'd2));
    wire in_ones_sh   = (pixel_x >= (DIG_ONES_X0 + 10'd2)) && (pixel_x < (DIG_ONES_X1 + 10'd2)) &&
                        (pixel_y >= (DIG_Y0 + 10'd2))      && (pixel_y < (DIG_Y1 + 10'd2));

    wire [9:0] tens_lx_full = pixel_x - DIG_TENS_X0;
    wire [9:0] ones_lx_full = pixel_x - DIG_ONES_X0;
    wire [9:0] dig_ly_full  = pixel_y - DIG_Y0;

    wire [9:0] tens_sx_full = pixel_x - (DIG_TENS_X0 + 10'd2);
    wire [9:0] ones_sx_full = pixel_x - (DIG_ONES_X0 + 10'd2);
    wire [9:0] dig_sy_full  = pixel_y - (DIG_Y0 + 10'd2);

    wire tens_px_on = in_tens_dig && seg7_pixel_on(timer_tens, tens_lx_full[4:0], dig_ly_full[4:0]);
    wire ones_px_on = in_ones_dig && seg7_pixel_on(timer_ones, ones_lx_full[4:0], dig_ly_full[4:0]);
    wire dig_sh_on  = (in_tens_sh && seg7_pixel_on(timer_tens, tens_sx_full[4:0], dig_sy_full[4:0])) ||
                      (in_ones_sh && seg7_pixel_on(timer_ones, ones_sx_full[4:0], dig_sy_full[4:0]));

    wire timer_urgent = (timer_clamped <= 7'd15) && flash_bit;

    // -------------------------------------------------------------------------
    // Region Decode Wires (with chamfered corners)
    // -------------------------------------------------------------------------
    wire in_p1_hp_rect = (pixel_x >= P1_HP_OUT_X0) && (pixel_x < P1_HP_OUT_X1) &&
                         (pixel_y >= HP_OUT_Y0)    && (pixel_y < HP_OUT_Y1);
    wire in_p1_hp_out  = in_p1_hp_rect && !is_corner_cut(pixel_x, pixel_y, P1_HP_OUT_X0, P1_HP_OUT_X1, HP_OUT_Y0, HP_OUT_Y1);
    wire in_p1_hp_in   = (pixel_x >= P1_HP_IN_X0)  && (pixel_x < P1_HP_IN_X1) &&
                         (pixel_y >= HP_IN_Y0)     && (pixel_y < HP_IN_Y1);

    wire in_p2_hp_rect = (pixel_x >= P2_HP_OUT_X0) && (pixel_x < P2_HP_OUT_X1) &&
                         (pixel_y >= HP_OUT_Y0)    && (pixel_y < HP_OUT_Y1);
    wire in_p2_hp_out  = in_p2_hp_rect && !is_corner_cut(pixel_x, pixel_y, P2_HP_OUT_X0, P2_HP_OUT_X1, HP_OUT_Y0, HP_OUT_Y1);
    wire in_p2_hp_in   = (pixel_x >= P2_HP_IN_X0)  && (pixel_x < P2_HP_IN_X1) &&
                         (pixel_y >= HP_IN_Y0)     && (pixel_y < HP_IN_Y1);

    wire in_p1_acc     = (pixel_x >= (P1_HP_OUT_X0 + 10'd6)) && (pixel_x < (P1_HP_OUT_X1 - 10'd6)) &&
                         (pixel_y >= ACC_Y0)                 && (pixel_y < ACC_Y1);
    wire in_p2_acc     = (pixel_x >= (P2_HP_OUT_X0 + 10'd6)) && (pixel_x < (P2_HP_OUT_X1 - 10'd6)) &&
                         (pixel_y >= ACC_Y0)                 && (pixel_y < ACC_Y1);

    wire in_tmr_rect   = (pixel_x >= TMR_OUT_X0) && (pixel_x < TMR_OUT_X1) &&
                         (pixel_y >= TMR_OUT_Y0) && (pixel_y < TMR_OUT_Y1);
    wire in_tmr_out    = in_tmr_rect && !is_corner_cut(pixel_x, pixel_y, TMR_OUT_X0, TMR_OUT_X1, TMR_OUT_Y0, TMR_OUT_Y1);
    wire in_tmr_in     = (pixel_x >= TMR_IN_X0)  && (pixel_x < TMR_IN_X1) &&
                         (pixel_y >= TMR_IN_Y0)  && (pixel_y < TMR_IN_Y1);

    wire in_p1_sup_rect = (pixel_x >= P1_SUP_OUT_X0) && (pixel_x < P1_SUP_OUT_X1) &&
                          (pixel_y >= SUP_OUT_Y0)    && (pixel_y < SUP_OUT_Y1);
    wire in_p1_sup_out  = in_p1_sup_rect && !is_corner_cut(pixel_x, pixel_y, P1_SUP_OUT_X0, P1_SUP_OUT_X1, SUP_OUT_Y0, SUP_OUT_Y1);
    wire in_p1_sup_in   = (pixel_x >= P1_SUP_IN_X0)  && (pixel_x < P1_SUP_IN_X1) &&
                          (pixel_y >= SUP_IN_Y0)     && (pixel_y < SUP_IN_Y1);

    wire in_p2_sup_rect = (pixel_x >= P2_SUP_OUT_X0) && (pixel_x < P2_SUP_OUT_X1) &&
                          (pixel_y >= SUP_OUT_Y0)    && (pixel_y < SUP_OUT_Y1);
    wire in_p2_sup_out  = in_p2_sup_rect && !is_corner_cut(pixel_x, pixel_y, P2_SUP_OUT_X0, P2_SUP_OUT_X1, SUP_OUT_Y0, SUP_OUT_Y1);
    wire in_p2_sup_in   = (pixel_x >= P2_SUP_IN_X0)  && (pixel_x < P2_SUP_IN_X1) &&
                          (pixel_y >= SUP_IN_Y0)     && (pixel_y < SUP_IN_Y1);

    // Glossy 3-band vertical gradient colors
    wire [15:0] hp_grad_rgb  = (pixel_y < (HP_IN_Y0 + 10'd5))  ? COL_HP_HI  :
                               (pixel_y < (HP_IN_Y0 + 10'd14)) ? COL_HP_MID : COL_HP_LO;
    wire [15:0] dmg_grad_rgb = (pixel_y < (HP_IN_Y0 + 10'd10)) ? COL_DMG_HI : COL_DMG_LO;

    wire [15:0] sup_norm_rgb = (pixel_y < (SUP_IN_Y0 + 10'd4))  ? COL_SUP_HI  :
                               (pixel_y < (SUP_IN_Y0 + 10'd10)) ? COL_SUP_MID : COL_SUP_LO;
    wire [15:0] sup_max_rgb  = (pixel_y < (SUP_IN_Y0 + 10'd4))  ? COL_SUP_MAX_HI  :
                               (pixel_y < (SUP_IN_Y0 + 10'd10)) ? COL_SUP_MAX_MID : COL_SUP_MAX_LO;
    wire [15:0] sup_bg_rgb   = (pixel_y < (SUP_IN_Y0 + 10'd7))  ? COL_SUP_BG_HI : COL_SUP_BG_LO;

    // Subtle 25% tick markers inside HP bars
    wire p1_hp_tick = (pixel_x == 10'd92)  || (pixel_x == 10'd142) || (pixel_x == 10'd192);
    wire p2_hp_tick = (pixel_x == 10'd448) || (pixel_x == 10'd498) || (pixel_x == 10'd548);

    // -------------------------------------------------------------------------
    // Combinational HUD Pixel Output
    // -------------------------------------------------------------------------
    always @(*) begin
        hud_active = 1'b0;
        hud_rgb    = 16'h0000;

        if (in_p1_hp_out) begin
            hud_active = 1'b1;
            if (!in_p1_hp_in) begin
                // Outer 1px ink outline + beveled gold/bronze arcade frame
                if ((pixel_y == HP_OUT_Y0) || (pixel_y == (HP_OUT_Y1 - 10'd1)) ||
                    (pixel_x == P1_HP_OUT_X0) || (pixel_x == (P1_HP_OUT_X1 - 10'd1)))
                    hud_rgb = COL_OUTLINE;
                else if (pixel_y < (HP_OUT_Y0 + 10'd3))
                    hud_rgb = COL_FRAME_HI;
                else if (pixel_y >= (HP_OUT_Y1 - 10'd3))
                    hud_rgb = COL_FRAME_DARK;
                else
                    hud_rgb = COL_FRAME_GOLD;
            end else if (pixel_x >= (P1_HP_IN_X1 - p1_fill_w)) begin
                hud_rgb = p1_hp_tick ? COL_HP_TICK : hp_grad_rgb;
            end else begin
                hud_rgb = dmg_grad_rgb;
            end
        end else if (in_p2_hp_out) begin
            hud_active = 1'b1;
            if (!in_p2_hp_in) begin
                if ((pixel_y == HP_OUT_Y0) || (pixel_y == (HP_OUT_Y1 - 10'd1)) ||
                    (pixel_x == P2_HP_OUT_X0) || (pixel_x == (P2_HP_OUT_X1 - 10'd1)))
                    hud_rgb = COL_OUTLINE;
                else if (pixel_y < (HP_OUT_Y0 + 10'd3))
                    hud_rgb = COL_FRAME_HI;
                else if (pixel_y >= (HP_OUT_Y1 - 10'd3))
                    hud_rgb = COL_FRAME_DARK;
                else
                    hud_rgb = COL_FRAME_GOLD;
            end else if (pixel_x < (P2_HP_IN_X0 + p2_fill_w)) begin
                hud_rgb = p2_hp_tick ? COL_HP_TICK : hp_grad_rgb;
            end else begin
                hud_rgb = dmg_grad_rgb;
            end
        end else if (in_p1_acc) begin
            hud_active = 1'b1;
            hud_rgb    = (pixel_y == (ACC_Y1 - 10'd1)) ? COL_OUTLINE : COL_P1_NEON;
        end else if (in_p2_acc) begin
            hud_active = 1'b1;
            hud_rgb    = (pixel_y == (ACC_Y1 - 10'd1)) ? COL_OUTLINE : COL_P2_NEON;
        end else if (in_tmr_out) begin
            hud_active = 1'b1;
            if (!in_tmr_in) begin
                // Neon cyan upper rim + sakura-magenta lower rim (matches ARCADE sign)
                if ((pixel_y == TMR_OUT_Y0) || (pixel_y == (TMR_OUT_Y1 - 10'd1)) ||
                    (pixel_x == TMR_OUT_X0) || (pixel_x == (TMR_OUT_X1 - 10'd1)))
                    hud_rgb = COL_OUTLINE;
                else if (pixel_y < 10'd36)
                    hud_rgb = COL_NEON_CYAN;
                else
                    hud_rgb = COL_NEON_PINK;
            end else if (tens_px_on || ones_px_on) begin
                hud_rgb = timer_urgent ? COL_TMR_LOW : COL_TMR_DIG;
            end else if (dig_sh_on) begin
                hud_rgb = COL_TMR_SHAD;
            end else begin
                hud_rgb = (pixel_y < 10'd36) ? COL_TMR_BG_HI : COL_TMR_BG_LO;
            end
        end else if (in_p1_sup_out) begin
            hud_active = 1'b1;
            if (!in_p1_sup_in) begin
                if ((pixel_y == SUP_OUT_Y0) || (pixel_y == (SUP_OUT_Y1 - 10'd1)) ||
                    (pixel_x == P1_SUP_OUT_X0) || (pixel_x == (P1_SUP_OUT_X1 - 10'd1)))
                    hud_rgb = COL_OUTLINE;
                else if (p1_sup_ready && flash_bit)
                    hud_rgb = COL_SUP_MAX_MID;
                else if (pixel_y < (SUP_OUT_Y0 + 10'd3))
                    hud_rgb = COL_NEON_CYAN;
                else
                    hud_rgb = COL_P1_NEON;
            end else if ((pixel_x == 10'd82) || (pixel_x == 10'd122) || (pixel_x == 10'd162)) begin
                hud_rgb = COL_SUP_TICK;
            end else if (pixel_x < (P1_SUP_IN_X0 + p1_sup_fill_w)) begin
                hud_rgb = (p1_sup_ready && flash_bit) ? sup_max_rgb : sup_norm_rgb;
            end else begin
                hud_rgb = sup_bg_rgb;
            end
        end else if (in_p2_sup_out) begin
            hud_active = 1'b1;
            if (!in_p2_sup_in) begin
                if ((pixel_y == SUP_OUT_Y0) || (pixel_y == (SUP_OUT_Y1 - 10'd1)) ||
                    (pixel_x == P2_SUP_OUT_X0) || (pixel_x == (P2_SUP_OUT_X1 - 10'd1)))
                    hud_rgb = COL_OUTLINE;
                else if (p2_sup_ready && flash_bit)
                    hud_rgb = COL_SUP_MAX_MID;
                else if (pixel_y < (SUP_OUT_Y0 + 10'd3))
                    hud_rgb = COL_NEON_PINK;
                else
                    hud_rgb = COL_P2_NEON;
            end else if ((pixel_x == 10'd478) || (pixel_x == 10'd518) || (pixel_x == 10'd558)) begin
                hud_rgb = COL_SUP_TICK;
            end else if (pixel_x >= (P2_SUP_IN_X1 - p2_sup_fill_w)) begin
                hud_rgb = (p2_sup_ready && flash_bit) ? sup_max_rgb : sup_norm_rgb;
            end else begin
                hud_rgb = sup_bg_rgb;
            end
        end else if (in_ban_out) begin
            hud_active = 1'b1;
            if (!in_ban_in) begin
                if ((pixel_y == BAN_OUT_Y0) || (pixel_y == (BAN_OUT_Y1 - 10'd1)) ||
                    (pixel_x == BAN_OUT_X0) || (pixel_x == (BAN_OUT_X1 - 10'd1)))
                    hud_rgb = COL_OUTLINE;
                else if (flash_bit)
                    hud_rgb = COL_FRAME_GOLD;
                else if (pixel_y < 10'd200)
                    hud_rgb = COL_NEON_CYAN;
                else
                    hud_rgb = COL_NEON_PINK;
            end else if (ban_px_on) begin
                if (in_ban_row0) begin
                    hud_rgb = is_timeout ? COL_TMR_DIG : COL_BANNER_KO;
                end else begin
                    hud_rgb = (winner == 2'd1) ? COL_P1_NEON :
                              (winner == 2'd2) ? COL_P2_NEON : COL_WHITE;
                end
            end else begin
                hud_rgb = COL_BANNER_BG;
            end
        end
    end

endmodule
