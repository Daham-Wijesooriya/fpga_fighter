// =============================================================================
// Module: palette_swap
// Description:
//   Zero-BRAM real-time RGB565 fighter style/color recolorer.
//   Preserves dark ink outlines, neutral grays/whites, and warm skin tones
//   while smoothly shifting saturated gi/accent pixels across 4 themes while
//   retaining the sprite's original 256-color luminance shading.
//     0 = BLUE / P1 NATIVE (original Row-0 art untouched)
//     1 = CRIMSON / P2 NATIVE (original Row-1 art untouched from roster_rom)
//     2 = JADE    (emerald dragon green)
//     3 = SOLAR   (blazing amber-gold)
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module palette_swap (
    input  wire [1:0]  style,
    input  wire [15:0] rgb_in,
    output reg  [15:0] rgb_out
);

    wire [4:0] r  = rgb_in[15:11];
    wire [5:0] g  = rgb_in[10:5];
    wire [4:0] b  = rgb_in[4:0];
    wire [4:0] g5 = g[5:1];

    // 5-bit channel peak, minimum, and saturation
    wire [4:0] pk_rg = (r >= g5) ? r : g5;
    wire [4:0] pk    = (pk_rg >= b) ? pk_rg : b;

    wire [4:0] mn_rg = (r <= g5) ? r : g5;
    wire [4:0] mn    = (mn_rg <= b) ? mn_rg : b;

    wire [4:0] sat   = pk - mn;

    // Detect dark outlines, neutral gray/white, and warm skin tones
    wire is_dark = (pk < 5'd6);
    wire is_gray = (sat < 5'd4);
    wire is_skin = (r >= 5'd18) && (g >= ({1'b0, r} + 6'd4)) &&
                   (b >= 5'd7)  && (r > (b + 5'd4));

    wire preserve = (style <= 2'd1) || is_dark || is_gray || is_skin;

    // Shade-preserving recolor terms (exact bit widths)
    wire [4:0] jd_r = mn;
    wire [5:0] jd_g = {pk, pk[4]};
    wire [4:0] jd_b = {2'b00, pk[4:2]} + {1'b0, mn[4:1]};

    wire [4:0] sl_r = pk;
    wire [5:0] sl_g = {1'b0, pk} + {2'b00, pk[4:1]}; // Warm amber-gold (0.75x red)
    wire [4:0] sl_b = {1'b0, mn[4:1]};

    always @(*) begin
        if (preserve) begin
            rgb_out = rgb_in;
        end else begin
            case (style)
                2'd2:    rgb_out = {jd_r, jd_g, jd_b}; // JADE
                2'd3:    rgb_out = {sl_r, sl_g, sl_b}; // SOLAR
                default: rgb_out = rgb_in;
            endcase
        end
    end

endmodule
