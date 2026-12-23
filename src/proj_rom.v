// =============================================================================
// Module: proj_rom
// Description:
//   8-frame animated 64x32 pixel-art fireball BRAM renderer (16 KB, 8-bit
//   indexed + 256-color RGB565 palette).
//     Frames 0..3: Cyan plasma fireball (used for styles 0, 2, 3)
//     Frames 4..7: Pink/orange fireball (used for style 1)
//   Horizontally flips sprite when projectile travels left.
//   Applies palette_swap for Jade (style 2) & Solar (style 3) tints.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module proj_rom #(
    parameter PROJ_MEM_FILE = "projectiles.mem",
    parameter PAL_MEM_FILE  = "proj_palette.mem"
) (
    input  wire        clk,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire [4:0]  anim_cnt,
    // Player 1 projectile
    input  wire        p1_on,
    input  wire [9:0]  p1_x,
    input  wire [9:0]  p1_y,
    input  wire        p1_dir,
    input  wire [1:0]  p1_style,
    // Player 2 projectile
    input  wire        p2_on,
    input  wire [9:0]  p2_x,
    input  wire [9:0]  p2_y,
    input  wire        p2_dir,
    input  wire [1:0]  p2_style,
    // Compositor output (2-cycle pipeline on clk)
    output reg         proj_active,
    output wire [15:0] proj_rgb
);

    wire [9:0] p1_x0 = (p1_x >= 10'd32) ? (p1_x - 10'd32) : 10'd0;
    wire [9:0] p1_y0 = (p1_y >= 10'd16) ? (p1_y - 10'd16) : 10'd0;
    wire       in_p1 = p1_on &&
                       (pixel_x >= p1_x0) && (pixel_x < (p1_x0 + 10'd64)) &&
                       (pixel_y >= p1_y0) && (pixel_y < (p1_y0 + 10'd32));

    wire [9:0] p2_x0 = (p2_x >= 10'd32) ? (p2_x - 10'd32) : 10'd0;
    wire [9:0] p2_y0 = (p2_y >= 10'd16) ? (p2_y - 10'd16) : 10'd0;
    wire       in_p2 = p2_on &&
                       (pixel_x >= p2_x0) && (pixel_x < (p2_x0 + 10'd64)) &&
                       (pixel_y >= p2_y0) && (pixel_y < (p2_y0 + 10'd32));

    wire       in_any = in_p1 || in_p2;
    wire [1:0] sel_st = in_p1 ? p1_style : p2_style;
    wire       sel_dr = in_p1 ? p1_dir   : p2_dir;

    wire [9:0] lx_full = in_p1 ? (pixel_x - p1_x0) : (pixel_x - p2_x0);
    wire [9:0] ly_full = in_p1 ? (pixel_y - p1_y0) : (pixel_y - p2_y0);

    // Flip horizontally when moving left (raw art faces right!)
    wire [5:0]  tx = sel_dr ? lx_full[5:0] : (6'd63 - lx_full[5:0]);
    wire [4:0]  ty = ly_full[4:0];
    wire [12:0] rom_addr = {anim_cnt[3:2], ty, tx};

    wire [5:0] rom_idx;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (8192),
        .ADDR_W   (13),
        .DATA_W   (6),
        .MEM_FILE (PROJ_MEM_FILE)
    ) u_proj_mem (
        .clk  (clk),
        .en   (in_any),
        .addr (rom_addr),
        .dout (rom_idx)
    );

    (* rom_style = "distributed" *)
    reg [15:0] pal_rom [0:127];
    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    reg        in_s1, in_s2;
    reg [1:0]  st_s1, st_s2;
    reg [15:0] raw_rgb;
    wire [6:0] pal_addr = {(st_s1 == 2'd1), rom_idx};

    always @(posedge clk) begin
        in_s1       <= in_any;
        st_s1       <= sel_st;

        in_s2       <= in_s1;
        st_s2       <= st_s1;
        proj_active <= in_s1 && (rom_idx != 6'd0);
        raw_rgb     <= pal_rom[pal_addr];
    end

    // Apply palette_swap only for Jade (2) & Solar (3); Blue (0) & Pink (1) are native!
    wire [1:0] swap_style = (st_s2 >= 2'd2) ? st_s2 : 2'd0;
    palette_swap u_proj_pal (
        .style   (swap_style),
        .rgb_in  (raw_rgb),
        .rgb_out (proj_rgb)
    );

endmodule
