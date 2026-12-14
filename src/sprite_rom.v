// =============================================================================
// Module: sprite_rom
// Description:
//   Single-fighter synchronous Block RAM sprite + palette ROM storing 9 frames
//   of native 64x128 8-bit indexed pixel art (73,728 x 8-bit = ~17 RAMB36E1)
//   plus a 256-entry 16-bit RGB565 palette LUT.
//   2-cycle synchronous read on the 125 MHz clock (settled 2+ cycles before
//   the 25 MHz pix_ce latches VGA outputs -> zero horizontal pixel shift).
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module sprite_rom #(
    parameter SPR_MEM_FILE = "p1_sprites.mem",
    parameter PAL_MEM_FILE = "p1_palette.mem"
) (
    input  wire        clk,
    input  wire [16:0] addr,
    output reg  [7:0]  pix_idx,
    output reg         pix_opaque,
    output reg  [15:0] pix_rgb
);

    (* rom_style = "block" *)
    reg [7:0]  spr_rom [0:73727];

    (* rom_style = "distributed" *)
    reg [15:0] pal_rom [0:255];

    initial begin
        $readmemh(SPR_MEM_FILE, spr_rom);
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    // Clamp address safely inside 0..73727
    wire [16:0] safe_addr = (addr < 17'd73728) ? addr : 17'd0;

    // Stage 1: BRAM pixel-index fetch
    reg [7:0] idx_s1;
    always @(posedge clk) begin
        idx_s1 <= spr_rom[safe_addr];
    end

    // Stage 2: 256-color RGB565 palette lookup (aligned with pix_idx/pix_opaque)
    always @(posedge clk) begin
        pix_idx    <= idx_s1;
        pix_opaque <= (idx_s1 != 8'd0);
        pix_rgb    <= pal_rom[idx_s1];
    end

endmodule
