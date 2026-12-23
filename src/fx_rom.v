// =============================================================================
// Module: fx_rom
// Description:
//   Shared synchronous Block RAM attack FX renderer storing 3 custom pixel-art
//   effects (3 x 64x64 x 8-bit = 12,288 bytes, ~4 RAMB36E1 + 1 RAMB18E1 pal):
//     ID 0: Punch plasma burst (rendered 64x64 centered on punch hitbox)
//     ID 1: Kick crescent slash (rendered 64x64, flipped by facing_right)
//     ID 2: Super energy nova (rendered 2x2 = 128x128 centered on super hitbox)
//   Uses an isolated dont_touch bram_rom_8b instance for guaranteed BRAM
//   inference and zero LUT explosion. Serves both P1 and P2 simultaneously.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module fx_rom #(
    parameter FX_MEM_FILE  = "attack_fx.mem",
    parameter PAL_MEM_FILE = "fx_palette.mem"
) (
    input  wire        clk,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    // Player 1 active attack FX inputs
    input  wire        p1_vis,
    input  wire        p1_is_kick,
    input  wire        p1_is_super,
    input  wire        p1_facing,
    input  wire [9:0]  p1_atk_x0,
    input  wire [9:0]  p1_atk_x1,
    input  wire [9:0]  p1_atk_y0,
    input  wire [9:0]  p1_atk_y1,
    // Player 2 active attack FX inputs
    input  wire        p2_vis,
    input  wire        p2_is_kick,
    input  wire        p2_is_super,
    input  wire        p2_facing,
    input  wire [9:0]  p2_atk_x0,
    input  wire [9:0]  p2_atk_x1,
    input  wire [9:0]  p2_atk_y0,
    input  wire [9:0]  p2_atk_y1,
    // Compositor output
    output reg         fx_active,
    output reg  [15:0] fx_rgb
);

    // -------------------------------------------------------------------------
    // P1 FX Bounding Box (64x64 for punch/kick, 128x128 for super)
    // -------------------------------------------------------------------------
    wire [10:0] p1_xsum = {1'b0, p1_atk_x0} + {1'b0, p1_atk_x1};
    wire [10:0] p1_ysum = {1'b0, p1_atk_y0} + {1'b0, p1_atk_y1};
    wire [9:0]  p1_cx   = p1_xsum[10:1];
    wire [9:0]  p1_cy   = p1_ysum[10:1];
    wire [9:0]  p1_half = p1_is_super ? 10'd64 : 10'd32;
    wire [9:0]  p1_size = p1_is_super ? 10'd128 : 10'd64;

    wire [9:0]  p1_bx0  = (p1_cx >= p1_half) ? (p1_cx - p1_half) : 10'd0;
    wire [9:0]  p1_by0  = (p1_cy >= p1_half) ? (p1_cy - p1_half) : 10'd0;
    wire        in_p1_fx = p1_vis &&
                           (pixel_x >= p1_bx0) && (pixel_x < (p1_bx0 + p1_size)) &&
                           (pixel_y >= p1_by0) && (pixel_y < (p1_by0 + p1_size));

    wire [9:0]  p1_lx   = pixel_x - p1_bx0;
    wire [9:0]  p1_ly   = pixel_y - p1_by0;
    wire [5:0]  p1_tx_r = p1_is_super ? p1_lx[6:1] : p1_lx[5:0];
    wire [5:0]  p1_ty   = p1_is_super ? p1_ly[6:1] : p1_ly[5:0];
    // Flip kick crescent so curved sweeping arc leads forward
    wire [5:0]  p1_tx   = (p1_is_kick && p1_facing) ? (6'd63 - p1_tx_r) :
                          (!p1_is_kick && !p1_facing) ? (6'd63 - p1_tx_r) : p1_tx_r;
    wire [1:0]  p1_id   = p1_is_super ? 2'd2 : (p1_is_kick ? 2'd1 : 2'd0);

    // -------------------------------------------------------------------------
    // P2 FX Bounding Box (64x64 for punch/kick, 128x128 for super)
    // -------------------------------------------------------------------------
    wire [10:0] p2_xsum = {1'b0, p2_atk_x0} + {1'b0, p2_atk_x1};
    wire [10:0] p2_ysum = {1'b0, p2_atk_y0} + {1'b0, p2_atk_y1};
    wire [9:0]  p2_cx   = p2_xsum[10:1];
    wire [9:0]  p2_cy   = p2_ysum[10:1];
    wire [9:0]  p2_half = p2_is_super ? 10'd64 : 10'd32;
    wire [9:0]  p2_size = p2_is_super ? 10'd128 : 10'd64;

    wire [9:0]  p2_bx0  = (p2_cx >= p2_half) ? (p2_cx - p2_half) : 10'd0;
    wire [9:0]  p2_by0  = (p2_cy >= p2_half) ? (p2_cy - p2_half) : 10'd0;
    wire        in_p2_fx = p2_vis &&
                           (pixel_x >= p2_bx0) && (pixel_x < (p2_bx0 + p2_size)) &&
                           (pixel_y >= p2_by0) && (pixel_y < (p2_by0 + p2_size));

    wire [9:0]  p2_lx   = pixel_x - p2_bx0;
    wire [9:0]  p2_ly   = pixel_y - p2_by0;
    wire [5:0]  p2_tx_r = p2_is_super ? p2_lx[6:1] : p2_lx[5:0];
    wire [5:0]  p2_ty   = p2_is_super ? p2_ly[6:1] : p2_ly[5:0];
    wire [5:0]  p2_tx   = (p2_is_kick && p2_facing) ? (6'd63 - p2_tx_r) :
                          (!p2_is_kick && !p2_facing) ? (6'd63 - p2_tx_r) : p2_tx_r;
    wire [1:0]  p2_id   = p2_is_super ? 2'd2 : (p2_is_kick ? 2'd1 : 2'd0);

    // Mux active player into the shared 12,288 x 8-bit BRAM
    wire        in_any  = in_p1_fx || in_p2_fx;
    wire [1:0]  sel_id  = in_p1_fx ? p1_id : p2_id;
    wire [5:0]  sel_ty  = in_p1_fx ? p1_ty : p2_ty;
    wire [5:0]  sel_tx  = in_p1_fx ? p1_tx : p2_tx;

    wire [13:0] fx_addr = in_any ? {sel_id, sel_ty, sel_tx} : 14'd0;

    // Stage 1: Isolated hardware BRAM 6-bit pixel-index fetch (3 RAMB36E1)
    wire [5:0] idx_s1;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (16384),
        .ADDR_W   (14),
        .DATA_W   (6),
        .MEM_FILE (FX_MEM_FILE)
    ) u_fx_bram (
        .clk  (clk),
        .en   (in_any),
        .addr (fx_addr),
        .dout (idx_s1)
    );

    // Stage 2: Compact 64-entry RGB565 palette LUT (distributed, 0 RAMB18E1)
    (* rom_style = "distributed" *)
    reg [15:0] pal_rom [0:63];

    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    reg in_s1;

    always @(posedge clk) begin
        in_s1     <= in_any;
        fx_active <= in_s1 && (idx_s1 != 6'd0);
        fx_rgb    <= pal_rom[idx_s1];
    end

endmodule
