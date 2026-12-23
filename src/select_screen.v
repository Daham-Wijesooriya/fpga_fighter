// =============================================================================
// Module: select_screen
// Description:
//   Dynamic interactive overlay drawn on top of the exact Select Screen mockup
//   BRAM (select_bg_rom.v), plus the GM_MATCH_OVER championship panel:
//     - GM_SELECT (0): Glowing Cyan/Pink portrait cursors on the 2x2 grid,
//       white/gold active swatch cursors under P1 & P2, and pulsing READY!
//     - GM_MATCH_OVER (4): Championship victory card with score & prompts
//   (GM_INTRO banners are now rendered in pixel art by banner_rom.v.)
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module select_screen (
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [2:0]  game_mode,
    input  wire [1:0]  round_num,
    input  wire [6:0]  intro_cnt,
    input  wire [1:0]  p1_char,
    input  wire [1:0]  p2_char,
    input  wire [1:0]  p1_style,
    input  wire [1:0]  p2_style,
    input  wire        p1_ready,
    input  wire        p2_ready,
    input  wire [1:0]  p1_wins,
    input  wire [1:0]  p2_wins,
    input  wire [1:0]  match_winner,
    input  wire        flash_bit,
    output reg         ui_active,
    output reg  [15:0] ui_rgb
);

    localparam [2:0] GM_SELECT     = 3'd0;
    localparam [2:0] GM_MATCH_OVER = 3'd4;

    localparam [15:0] COL_INK       = 16'h0822;
    localparam [15:0] COL_PANEL_BG  = 16'h1064;
    localparam [15:0] COL_PANEL_HI  = 16'h18C7;
    localparam [15:0] COL_NEON_CYAN = 16'h07FF;
    localparam [15:0] COL_CYAN_CORE = 16'hAFFF;
    localparam [15:0] COL_NEON_PINK = 16'hF9F6;
    localparam [15:0] COL_PINK_CORE = 16'hFDFF;
    localparam [15:0] COL_GOLD      = 16'hFFE0;
    localparam [15:0] COL_GOLD_HI   = 16'hFFF4;
    localparam [15:0] COL_WHITE     = 16'hFFFF;
    localparam [15:0] COL_SILVER    = 16'hCE79;
    localparam [15:0] COL_READY     = 16'h07E8;

    function is_cut;
        input [9:0] x;
        input [9:0] y;
        input [9:0] x0;
        input [9:0] x1;
        input [9:0] y0;
        input [9:0] y1;
        reg   [9:0] dxl, dxr, dyt, dyb;
        begin
            dxl = x - x0;
            dxr = (x1 - 10'd1) - x;
            dyt = y - y0;
            dyb = (y1 - 10'd1) - y;
            is_cut = ((dxl + dyt) < 10'd5) || ((dxr + dyt) < 10'd5) ||
                     ((dxl + dyb) < 10'd5) || ((dxr + dyb) < 10'd5);
        end
    endfunction

    // Compact 5x7 ASCII Font
    function [4:0] glyph_row;
        input [7:0] ch;
        input [2:0] r;
        begin
            case (ch)
                "A": case (r) 3'd0: glyph_row=5'b01110; 3'd3: glyph_row=5'b11111; default: glyph_row=5'b10001; endcase
                "B": case (r) 3'd0,3'd3,3'd6: glyph_row=5'b11110; default: glyph_row=5'b10001; endcase
                "C": case (r) 3'd0,3'd6: glyph_row=5'b01111; default: glyph_row=5'b10000; endcase
                "D": case (r) 3'd0,3'd6: glyph_row=5'b11110; default: glyph_row=5'b10001; endcase
                "E": case (r) 3'd0,3'd6: glyph_row=5'b11111; 3'd3: glyph_row=5'b11110; default: glyph_row=5'b10000; endcase
                "F": case (r) 3'd0: glyph_row=5'b11111; 3'd3: glyph_row=5'b11110; default: glyph_row=5'b10000; endcase
                "G": case (r) 3'd0,3'd6: glyph_row=5'b01110; 3'd3: glyph_row=5'b10111; 3'd4,3'd5: glyph_row=5'b10001; default: glyph_row=5'b10000; endcase
                "H": case (r) 3'd3: glyph_row=5'b11111; default: glyph_row=5'b10001; endcase
                "I": case (r) 3'd0,3'd6: glyph_row=5'b11111; default: glyph_row=5'b00100; endcase
                "L": case (r) 3'd6: glyph_row=5'b11111; default: glyph_row=5'b10000; endcase
                "M": case (r) 3'd1: glyph_row=5'b11011; 3'd2: glyph_row=5'b10101; default: glyph_row=5'b10001; endcase
                "N": case (r) 3'd1: glyph_row=5'b11001; 3'd2: glyph_row=5'b10101; 3'd3: glyph_row=5'b10011; default: glyph_row=5'b10001; endcase
                "O": case (r) 3'd0,3'd6: glyph_row=5'b01110; default: glyph_row=5'b10001; endcase
                "P": case (r) 3'd0,3'd3: glyph_row=5'b11110; 3'd1,3'd2: glyph_row=5'b10001; default: glyph_row=5'b10000; endcase
                "R": case (r) 3'd0,3'd3: glyph_row=5'b11110; 3'd1,3'd2: glyph_row=5'b10001; 3'd4: glyph_row=5'b10100; 3'd5: glyph_row=5'b10010; 3'd6: glyph_row=5'b10001; default: glyph_row=5'b00000; endcase
                "S": case (r) 3'd0,3'd3,3'd6: glyph_row=5'b01111; 3'd1,3'd2: glyph_row=5'b10000; default: glyph_row=5'b00001; endcase
                "T": case (r) 3'd0: glyph_row=5'b11111; default: glyph_row=5'b00100; endcase
                "U": case (r) 3'd6: glyph_row=5'b01110; default: glyph_row=5'b10001; endcase
                "Y": case (r) 3'd0,3'd1: glyph_row=5'b10001; 3'd2: glyph_row=5'b01010; default: glyph_row=5'b00100; endcase
                "0": case (r) 3'd0,3'd6: glyph_row=5'b01110; 3'd2: glyph_row=5'b10011; 3'd3: glyph_row=5'b10101; 3'd4: glyph_row=5'b11001; default: glyph_row=5'b10001; endcase
                "1": case (r) 3'd0: glyph_row=5'b00100; 3'd1: glyph_row=5'b01100; 3'd6: glyph_row=5'b11111; default: glyph_row=5'b00100; endcase
                "2": case (r) 3'd0: glyph_row=5'b01110; 3'd1: glyph_row=5'b10001; 3'd2: glyph_row=5'b00010; 3'd3: glyph_row=5'b00100; 3'd4: glyph_row=5'b01000; 3'd5: glyph_row=5'b10000; 3'd6: glyph_row=5'b11111; default: glyph_row=5'b00000; endcase
                "!": case (r) 3'd5: glyph_row=5'b00000; default: glyph_row=5'b00100; endcase
                ":": case (r) 3'd2,3'd4: glyph_row=5'b00100; default: glyph_row=5'b00000; endcase
                "-": case (r) 3'd3: glyph_row=5'b01110; default: glyph_row=5'b00000; endcase
                default: glyph_row = 5'b00000;
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // GM_SELECT Dynamic Cursors aligned exactly to select_screen_ref.jpg
    //   Portrait outer brass boxes in VGA coords:
    //     0 (TL Ryuji):   [205..311] x [133..261]
    //     1 (TR Cyber):   [329..435] x [133..261]
    //     2 (BL Brawler): [205..311] x [276..404]
    //     3 (BR Striker): [329..435] x [276..404]
    // -------------------------------------------------------------------------
    function in_cursor_ring;
        input [9:0] x;
        input [9:0] y;
        input [1:0] cid;
        reg [9:0] ox0, ox1, oy0, oy1;
        begin
            ox0 = cid[0] ? 10'd325 : 10'd201;
            ox1 = cid[0] ? 10'd439 : 10'd315;
            oy0 = cid[1] ? 10'd272 : 10'd129;
            oy1 = cid[1] ? 10'd408 : 10'd265;
            in_cursor_ring = (x >= ox0) && (x < ox1) && (y >= oy0) && (y < oy1) &&
                             !((x >= (ox0 + 10'd7)) && (x < (ox1 - 10'd7)) &&
                               (y >= (oy0 + 10'd7)) && (y < (oy1 - 10'd7)));
        end
    endfunction

    function in_cursor_core;
        input [9:0] x;
        input [9:0] y;
        input [1:0] cid;
        reg [9:0] ox0, ox1, oy0, oy1;
        begin
            ox0 = cid[0] ? 10'd327 : 10'd203;
            ox1 = cid[0] ? 10'd437 : 10'd313;
            oy0 = cid[1] ? 10'd274 : 10'd131;
            oy1 = cid[1] ? 10'd406 : 10'd263;
            in_cursor_core = (x >= ox0) && (x < ox1) && (y >= oy0) && (y < oy1) &&
                             !((x >= (ox0 + 10'd3)) && (x < (ox1 - 10'd3)) &&
                               (y >= (oy0 + 10'd3)) && (y < (oy1 - 10'd3)));
        end
    endfunction

    wire p1_cur_ring = in_cursor_ring(pixel_x, pixel_y, p1_char);
    wire p1_cur_core = in_cursor_core(pixel_x, pixel_y, p1_char);
    wire p2_cur_ring = in_cursor_ring(pixel_x, pixel_y, p2_char);
    wire p2_cur_core = in_cursor_core(pixel_x, pixel_y, p2_char);

    // Active color swatch cursor frames aligned to mockup swatch squares
    //   P1: x0 = 42, 74, 106, 138 (w=26), y = [428..457]
    //   P2: x0 = 476, 508, 540, 572 (w=26), y = [428..457]
    wire [9:0] p1_sx0 = (p1_style == 2'd0) ? 10'd41  :
                        (p1_style == 2'd1) ? 10'd74  :
                        (p1_style == 2'd2) ? 10'd106 : 10'd138;
    wire [9:0] p2_sx0 = (p2_style == 2'd0) ? 10'd476 :
                        (p2_style == 2'd1) ? 10'd508 :
                        (p2_style == 2'd2) ? 10'd540 : 10'd572;

    // Exact RGB565 swatch fill colors (prevents 64-color palette drift on Jade!)
    function [15:0] sw_col_main;
        input [1:0] st;
        begin
            case (st)
                2'd1:    sw_col_main = 16'hE189; // Crimson / Pink
                2'd2:    sw_col_main = 16'h16EA; // Jade Emerald Green
                2'd3:    sw_col_main = 16'hFC80; // Solar Amber-Gold
                default: sw_col_main = 16'h24DF; // Classic Blue
            endcase
        end
    endfunction

    function [15:0] sw_col_hi;
        input [1:0] st;
        begin
            case (st)
                2'd1:    sw_col_hi = 16'hFA53;
                2'd2:    sw_col_hi = 16'h87F0;
                2'd3:    sw_col_hi = 16'hFFE8;
                default: sw_col_hi = 16'h5E7F;
            endcase
        end
    endfunction

    wire p1_sw_y = (pixel_y >= 10'd431) && (pixel_y < 10'd454);
    wire in_p1_swf0 = p1_sw_y && (pixel_x >= 10'd44)  && (pixel_x < 10'd64);
    wire in_p1_swf1 = p1_sw_y && (pixel_x >= 10'd77)  && (pixel_x < 10'd97);
    wire in_p1_swf2 = p1_sw_y && (pixel_x >= 10'd109) && (pixel_x < 10'd129);
    wire in_p1_swf3 = p1_sw_y && (pixel_x >= 10'd141) && (pixel_x < 10'd161);
    wire in_p1_swf  = in_p1_swf0 || in_p1_swf1 || in_p1_swf2 || in_p1_swf3;
    wire [1:0] p1_swf_id = in_p1_swf3 ? 2'd3 : (in_p1_swf2 ? 2'd2 : (in_p1_swf1 ? 2'd1 : 2'd0));

    wire in_p2_swf0 = p1_sw_y && (pixel_x >= 10'd479) && (pixel_x < 10'd499);
    wire in_p2_swf1 = p1_sw_y && (pixel_x >= 10'd511) && (pixel_x < 10'd531);
    wire in_p2_swf2 = p1_sw_y && (pixel_x >= 10'd543) && (pixel_x < 10'd563);
    wire in_p2_swf3 = p1_sw_y && (pixel_x >= 10'd575) && (pixel_x < 10'd595);
    wire in_p2_swf  = in_p2_swf0 || in_p2_swf1 || in_p2_swf2 || in_p2_swf3;
    wire [1:0] p2_swf_id = in_p2_swf3 ? 2'd3 : (in_p2_swf2 ? 2'd2 : (in_p2_swf1 ? 2'd1 : 2'd0));

    wire p1_sw_cur = (pixel_x >= p1_sx0) && (pixel_x < (p1_sx0 + 10'd26)) &&
                     (pixel_y >= 10'd428) && (pixel_y < 10'd457) &&
                     !((pixel_x >= (p1_sx0 + 10'd3)) && (pixel_x < (p1_sx0 + 10'd23)) &&
                       (pixel_y >= 10'd431) && (pixel_y < 10'd454));

    wire p2_sw_cur = (pixel_x >= p2_sx0) && (pixel_x < (p2_sx0 + 10'd26)) &&
                     (pixel_y >= 10'd428) && (pixel_y < 10'd457) &&
                     !((pixel_x >= (p2_sx0 + 10'd3)) && (pixel_x < (p2_sx0 + 10'd23)) &&
                       (pixel_y >= 10'd431) && (pixel_y < 10'd454));

    // Zero-divider cell/sub-pixel helpers (eliminates 8 hardware integer dividers)
    function [8:0] div12_rem;
        input [9:0] dx;
        reg   [4:0] q;
        reg   [9:0] r;
        begin
            // Returns {cell[4:0], rem[3:0]}; covers 0..239
            if      (dx < 10'd12)  begin q = 5'd0;  r = dx;           end
            else if (dx < 10'd24)  begin q = 5'd1;  r = dx - 10'd12;  end
            else if (dx < 10'd36)  begin q = 5'd2;  r = dx - 10'd24;  end
            else if (dx < 10'd48)  begin q = 5'd3;  r = dx - 10'd36;  end
            else if (dx < 10'd60)  begin q = 5'd4;  r = dx - 10'd48;  end
            else if (dx < 10'd72)  begin q = 5'd5;  r = dx - 10'd60;  end
            else if (dx < 10'd84)  begin q = 5'd6;  r = dx - 10'd72;  end
            else if (dx < 10'd96)  begin q = 5'd7;  r = dx - 10'd84;  end
            else if (dx < 10'd108) begin q = 5'd8;  r = dx - 10'd96;  end
            else if (dx < 10'd120) begin q = 5'd9;  r = dx - 10'd108; end
            else if (dx < 10'd132) begin q = 5'd10; r = dx - 10'd120; end
            else if (dx < 10'd144) begin q = 5'd11; r = dx - 10'd132; end
            else if (dx < 10'd156) begin q = 5'd12; r = dx - 10'd144; end
            else if (dx < 10'd168) begin q = 5'd13; r = dx - 10'd156; end
            else if (dx < 10'd180) begin q = 5'd14; r = dx - 10'd168; end
            else if (dx < 10'd192) begin q = 5'd15; r = dx - 10'd180; end
            else if (dx < 10'd204) begin q = 5'd16; r = dx - 10'd192; end
            else if (dx < 10'd216) begin q = 5'd17; r = dx - 10'd204; end
            else if (dx < 10'd228) begin q = 5'd18; r = dx - 10'd216; end
            else                   begin q = 5'd19; r = dx - 10'd228; end
            div12_rem = {q, r[3:0]};
        end
    endfunction

    function [2:0] div3_idx;
        input [4:0] v;
        begin
            if      (v < 5'd3)  div3_idx = 3'd0;
            else if (v < 5'd6)  div3_idx = 3'd1;
            else if (v < 5'd9)  div3_idx = 3'd2;
            else if (v < 5'd12) div3_idx = 3'd3;
            else if (v < 5'd15) div3_idx = 3'd4;
            else if (v < 5'd18) div3_idx = 3'd5;
            else                div3_idx = 3'd6;
        end
    endfunction

    // READY! stamp centered near bottom of P1 / P2 card
    wire in_p1_rdy_bg = p1_ready && (pixel_x >= 10'd56)  && (pixel_x < 10'd148) && (pixel_y >= 10'd378) && (pixel_y < 10'd400);
    wire in_p1_rdy_tx = p1_ready && (pixel_x >= 10'd66)  && (pixel_x < 10'd138) && (pixel_y >= 10'd382) && (pixel_y < 10'd396);
    wire [9:0] p1r_dx = in_p1_rdy_tx ? (pixel_x - 10'd66) : 10'd0;
    wire [9:0] p1r_dy = pixel_y - 10'd382;
    wire [8:0] p1r_dr = div12_rem(p1r_dx);
    wire [2:0] p1r_c  = p1r_dr[6:4];
    wire [3:0] p1r_cx = p1r_dr[3:0];
    reg  [7:0] p1r_ch;
    always @(*) case (p1r_c) 3'd0: p1r_ch="R"; 3'd1: p1r_ch="E"; 3'd2: p1r_ch="A"; 3'd3: p1r_ch="D"; 3'd4: p1r_ch="Y"; 3'd5: p1r_ch="!"; default: p1r_ch=" "; endcase
    wire [4:0] p1r_b  = glyph_row(p1r_ch, p1r_dy[3:1]);
    wire       p1r_on = in_p1_rdy_tx && (p1r_cx[3:1] < 3'd5) && p1r_b[3'd4 - p1r_cx[3:1]];

    wire in_p2_rdy_bg = p2_ready && (pixel_x >= 10'd491) && (pixel_x < 10'd583) && (pixel_y >= 10'd378) && (pixel_y < 10'd400);
    wire in_p2_rdy_tx = p2_ready && (pixel_x >= 10'd501) && (pixel_x < 10'd573) && (pixel_y >= 10'd382) && (pixel_y < 10'd396);
    wire [9:0] p2r_dx = in_p2_rdy_tx ? (pixel_x - 10'd501) : 10'd0;
    wire [9:0] p2r_dy = pixel_y - 10'd382;
    wire [8:0] p2r_dr = div12_rem(p2r_dx);
    wire [2:0] p2r_c  = p2r_dr[6:4];
    wire [3:0] p2r_cx = p2r_dr[3:0];
    reg  [7:0] p2r_ch;
    always @(*) case (p2r_c) 3'd0: p2r_ch="R"; 3'd1: p2r_ch="E"; 3'd2: p2r_ch="A"; 3'd3: p2r_ch="D"; 3'd4: p2r_ch="Y"; 3'd5: p2r_ch="!"; default: p2r_ch=" "; endcase
    wire [4:0] p2r_b  = glyph_row(p2r_ch, p2r_dy[3:1]);
    wire       p2r_on = in_p2_rdy_tx && (p2r_cx[3:1] < 3'd5) && p2r_b[3'd4 - p2r_cx[3:1]];

    // -------------------------------------------------------------------------
    // GM_MATCH_OVER Championship Panel
    // -------------------------------------------------------------------------
    wire in_mo_r = (pixel_x >= 10'd112) && (pixel_x < 10'd528) && (pixel_y >= 10'd128) && (pixel_y < 10'd304);
    wire in_mo_b = in_mo_r && !is_cut(pixel_x, pixel_y, 10'd112, 10'd528, 10'd128, 10'd304);
    wire in_mo_i = (pixel_x >= 10'd118) && (pixel_x < 10'd522) && (pixel_y >= 10'd134) && (pixel_y < 10'd298);

    wire in_mo_l1 = (pixel_x >= 10'd212) && (pixel_x < 10'd428) && (pixel_y >= 10'd154) && (pixel_y < 10'd175);
    wire [9:0] mo1_dx = in_mo_l1 ? (pixel_x - 10'd212) : 10'd0;
    wire [9:0] mo1_dy = in_mo_l1 ? (pixel_y - 10'd154) : 10'd0;
    reg  [3:0] mo1_c;
    reg  [9:0] mo1_r;
    always @(*) begin
        if      (mo1_dx < 10'd18)  begin mo1_c = 4'd0;  mo1_r = mo1_dx;          end
        else if (mo1_dx < 10'd36)  begin mo1_c = 4'd1;  mo1_r = mo1_dx - 10'd18; end
        else if (mo1_dx < 10'd54)  begin mo1_c = 4'd2;  mo1_r = mo1_dx - 10'd36; end
        else if (mo1_dx < 10'd72)  begin mo1_c = 4'd3;  mo1_r = mo1_dx - 10'd54; end
        else if (mo1_dx < 10'd90)  begin mo1_c = 4'd4;  mo1_r = mo1_dx - 10'd72; end
        else if (mo1_dx < 10'd108) begin mo1_c = 4'd5;  mo1_r = mo1_dx - 10'd90; end
        else if (mo1_dx < 10'd126) begin mo1_c = 4'd6;  mo1_r = mo1_dx - 10'd108;end
        else if (mo1_dx < 10'd144) begin mo1_c = 4'd7;  mo1_r = mo1_dx - 10'd126;end
        else if (mo1_dx < 10'd162) begin mo1_c = 4'd8;  mo1_r = mo1_dx - 10'd144;end
        else if (mo1_dx < 10'd180) begin mo1_c = 4'd9;  mo1_r = mo1_dx - 10'd162;end
        else if (mo1_dx < 10'd198) begin mo1_c = 4'd10; mo1_r = mo1_dx - 10'd180;end
        else                       begin mo1_c = 4'd11; mo1_r = mo1_dx - 10'd198;end
    end
    wire [2:0] mo1_col_f = div3_idx(mo1_r[4:0]);
    wire [2:0] mo1_row_f = div3_idx(mo1_dy[4:0]);
    reg [7:0] mo1_ch;
    always @(*) case (mo1_c)
        4'd0: mo1_ch="P"; 4'd1: mo1_ch=(match_winner==2'd2)?"2":"1"; 4'd2: mo1_ch=" ";
        4'd3: mo1_ch="C"; 4'd4: mo1_ch="H"; 4'd5: mo1_ch="A"; 4'd6: mo1_ch="M";
        4'd7: mo1_ch="P"; 4'd8: mo1_ch="I"; 4'd9: mo1_ch="O"; 4'd10: mo1_ch="N"; 4'd11: mo1_ch="!";
        default: mo1_ch=" ";
    endcase
    wire [4:0] mo1_b  = glyph_row(mo1_ch, mo1_row_f);
    wire       mo1_on = in_mo_l1 && (mo1_col_f < 3'd5) && mo1_b[3'd4 - mo1_col_f];

    wire in_mo_l2 = (pixel_x >= 10'd248) && (pixel_x < 10'd392) && (pixel_y >= 10'd196) && (pixel_y < 10'd210);
    wire [9:0] mo2_dx = in_mo_l2 ? (pixel_x - 10'd248) : 10'd0;
    wire [9:0] mo2_dy = pixel_y - 10'd196;
    wire [8:0] mo2_dr = div12_rem(mo2_dx);
    wire [3:0] mo2_c  = mo2_dr[7:4];
    wire [3:0] mo2_cx = mo2_dr[3:0];
    reg [7:0] mo2_ch;
    always @(*) case (mo2_c)
        4'd0: mo2_ch="S"; 4'd1: mo2_ch="C"; 4'd2: mo2_ch="O"; 4'd3: mo2_ch="R"; 4'd4: mo2_ch="E";
        4'd5: mo2_ch=" "; 4'd6: mo2_ch=" "; 4'd7: mo2_ch=8'd48+{6'd0,p1_wins};
        4'd8: mo2_ch=" "; 4'd9: mo2_ch="-"; 4'd10: mo2_ch=" "; 4'd11: mo2_ch=8'd48+{6'd0,p2_wins};
        default: mo2_ch=" ";
    endcase
    wire [4:0] mo2_b  = glyph_row(mo2_ch, mo2_dy[3:1]);
    wire       mo2_on = in_mo_l2 && (mo2_cx[3:1] < 3'd5) && mo2_b[3'd4 - mo2_cx[3:1]];

    wire in_mo_l3 = (pixel_x >= 10'd230) && (pixel_x < 10'd410) && (pixel_y >= 10'd234) && (pixel_y < 10'd248);
    wire [9:0] mo3_dx = in_mo_l3 ? (pixel_x - 10'd230) : 10'd0;
    wire [9:0] mo3_dy = pixel_y - 10'd234;
    wire [8:0] mo3_dr = div12_rem(mo3_dx);
    wire [3:0] mo3_c  = mo3_dr[7:4];
    wire [3:0] mo3_cx = mo3_dr[3:0];
    reg [7:0] mo3_ch;
    always @(*) case (mo3_c)
        4'd0: mo3_ch="E"; 4'd1: mo3_ch="N"; 4'd2: mo3_ch="T"; 4'd3: mo3_ch="E"; 4'd4: mo3_ch="R";
        4'd5: mo3_ch=" "; 4'd6: mo3_ch=":"; 4'd7: mo3_ch=" ";
        4'd8: mo3_ch="R"; 4'd9: mo3_ch="E"; 4'd10: mo3_ch="M"; 4'd11: mo3_ch="A"; 4'd12: mo3_ch="T"; 4'd13: mo3_ch="C"; 4'd14: mo3_ch="H";
        default: mo3_ch=" ";
    endcase
    wire [4:0] mo3_b  = glyph_row(mo3_ch, mo3_dy[3:1]);
    wire       mo3_on = in_mo_l3 && (mo3_cx[3:1] < 3'd5) && mo3_b[3'd4 - mo3_cx[3:1]];

    wire in_mo_l4 = (pixel_x >= 10'd200) && (pixel_x < 10'd440) && (pixel_y >= 10'd262) && (pixel_y < 10'd276);
    wire [9:0] mo4_dx = in_mo_l4 ? (pixel_x - 10'd200) : 10'd0;
    wire [9:0] mo4_dy = pixel_y - 10'd262;
    wire [8:0] mo4_dr = div12_rem(mo4_dx);
    wire [4:0] mo4_c  = mo4_dr[8:4];
    wire [3:0] mo4_cx = mo4_dr[3:0];
    reg [7:0] mo4_ch;
    always @(*) case (mo4_c)
        5'd0: mo4_ch="T"; 5'd1: mo4_ch="A"; 5'd2: mo4_ch="B"; 5'd3: mo4_ch=" "; 5'd4: mo4_ch=":"; 5'd5: mo4_ch=" ";
        5'd6: mo4_ch="S"; 5'd7: mo4_ch="E"; 5'd8: mo4_ch="L"; 5'd9: mo4_ch="E"; 5'd10: mo4_ch="C"; 5'd11: mo4_ch="T";
        5'd12: mo4_ch=" "; 5'd13: mo4_ch="F"; 5'd14: mo4_ch="I"; 5'd15: mo4_ch="G"; 5'd16: mo4_ch="H"; 5'd17: mo4_ch="T"; 5'd18: mo4_ch="E"; 5'd19: mo4_ch="R";
        default: mo4_ch=" ";
    endcase
    wire [4:0] mo4_b  = glyph_row(mo4_ch, mo4_dy[3:1]);
    wire       mo4_on = in_mo_l4 && (mo4_cx[3:1] < 3'd5) && mo4_b[3'd4 - mo4_cx[3:1]];

    // -------------------------------------------------------------------------
    // Main Overlay Output
    // -------------------------------------------------------------------------
    always @(*) begin
        ui_active = 1'b0;
        ui_rgb    = 16'h0000;

        if (game_mode == GM_SELECT) begin
            if (p1_cur_ring && p2_cur_ring) begin
                ui_active = 1'b1;
                if (p1_cur_core || p2_cur_core)
                    ui_rgb = flash_bit ? COL_CYAN_CORE : COL_PINK_CORE;
                else
                    ui_rgb = flash_bit ? COL_NEON_CYAN : COL_NEON_PINK;
            end else if (p1_cur_ring) begin
                ui_active = 1'b1;
                ui_rgb    = p1_cur_core ? COL_CYAN_CORE : COL_NEON_CYAN;
            end else if (p2_cur_ring) begin
                ui_active = 1'b1;
                ui_rgb    = p2_cur_core ? COL_PINK_CORE : COL_NEON_PINK;
            end else if (p1_sw_cur) begin
                ui_active = 1'b1;
                ui_rgb    = flash_bit ? COL_WHITE : COL_GOLD;
            end else if (p2_sw_cur) begin
                ui_active = 1'b1;
                ui_rgb    = flash_bit ? COL_WHITE : COL_GOLD;
            end else if (in_p1_swf) begin
                ui_active = 1'b1;
                ui_rgb    = (pixel_y < 10'd441) ? sw_col_hi(p1_swf_id) : sw_col_main(p1_swf_id);
            end else if (in_p2_swf) begin
                ui_active = 1'b1;
                ui_rgb    = (pixel_y < 10'd441) ? sw_col_hi(p2_swf_id) : sw_col_main(p2_swf_id);
            end else if (in_p1_rdy_bg) begin
                ui_active = 1'b1;
                ui_rgb    = p1r_on ? (flash_bit ? COL_WHITE : COL_READY) : COL_INK;
            end else if (in_p2_rdy_bg) begin
                ui_active = 1'b1;
                ui_rgb    = p2r_on ? (flash_bit ? COL_WHITE : COL_READY) : COL_INK;
            end
        end else if (game_mode == GM_MATCH_OVER) begin
            if (in_mo_b) begin
                ui_active = 1'b1;
                if (!in_mo_i) begin
                    if ((pixel_y == 10'd128) || (pixel_y == 10'd303) ||
                        (pixel_x == 10'd112) || (pixel_x == 10'd527))
                        ui_rgb = COL_INK;
                    else if (flash_bit)
                        ui_rgb = COL_GOLD;
                    else
                        ui_rgb = (match_winner == 2'd2) ? COL_NEON_PINK : COL_NEON_CYAN;
                end else if (mo1_on) begin
                    ui_rgb = (match_winner == 2'd2) ? COL_NEON_PINK : COL_NEON_CYAN;
                end else if (mo2_on) begin
                    ui_rgb = COL_GOLD_HI;
                end else if (mo3_on) begin
                    ui_rgb = flash_bit ? COL_GOLD : COL_WHITE;
                end else if (mo4_on) begin
                    ui_rgb = COL_SILVER;
                end else begin
                    ui_rgb = (pixel_y < 10'd216) ? COL_PANEL_HI : COL_PANEL_BG;
                end
            end
        end
    end

endmodule
