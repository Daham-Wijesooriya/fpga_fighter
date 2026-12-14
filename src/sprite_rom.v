// =============================================================================
// Module: sprite_rom
// Description:
//   Single-fighter synchronous Block RAM sprite + palette ROM storing 9 frames
//   of native 64x128 8-bit indexed pixel art (73,728 x 8-bit) plus a 256-entry
//   16-bit RGB565 palette LUT.
//   Uses an isolated dont_touch bram_rom_8b instance so Vivado guarantees
//   RAMB36E1 inference (0 LUT ROMs). 2-cycle read on 125 MHz clock.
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

    // Clamp address safely inside 0..73727
    wire [16:0] safe_addr = (addr < 17'd73728) ? addr : 17'd0;

    // Stage 1: Isolated hardware BRAM pixel-index fetch
    wire [7:0] idx_s1;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (73728),
        .ADDR_W   (17),
        .MEM_FILE (SPR_MEM_FILE)
    ) u_spr_bram (
        .clk  (clk),
        .addr (safe_addr),
        .dout (idx_s1)
    );

    // Stage 2: Hardware BRAM 256-color RGB565 palette lookup (RAMB18E1)
    (* rom_style = "block" *)
    reg [15:0] pal_rom [0:255];

    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    always @(posedge clk) begin
        pix_idx    <= idx_s1;
        pix_opaque <= (idx_s1 != 8'd0);
        pix_rgb    <= pal_rom[idx_s1];
    end

endmodule
