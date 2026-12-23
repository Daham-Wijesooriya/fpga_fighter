// =============================================================================
// Module: select_bg_rom
// Description:
//   Exact 320x240 6-bit indexed BRAM Select Screen background (76,800 x 6b =
//   18 RAMB36E1 on Zynq-7020) + 64-entry RGB565 palette ROM, integer-scaled
//   2x2 to 640x480 VGA. Static fighters are cleanly erased in select_bg.mem
//   so live 2x scaled roster fighters stand inside the P1 & P2 cards!
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module select_bg_rom #(
    parameter SEL_MEM_FILE    = "select_bg.mem",
    parameter SEL_HI_MEM_FILE = "select_bg_hi.mem",
    parameter PAL_MEM_FILE    = "select_bg_palette.mem"
) (
    input  wire        clk,
    input  wire        en,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    output reg  [15:0] sel_bg_rgb
);

    wire [8:0] sx = (pixel_x < 10'd640) ? pixel_x[9:1] : 9'd0;
    wire [7:0] sy = (pixel_y < 10'd480) ? pixel_y[8:1] : 8'd0;

    // sy * 320 + sx = (sy << 8) + (sy << 6) + sx (zero DSPs)
    wire [16:0] addr = {1'b0, sy, 8'd0} + {3'd0, sy, 6'd0} + {8'd0, sx};

    wire [5:0] sel_lo_idx, sel_hi_idx;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (65536),
        .ADDR_W   (16),
        .DATA_W   (6),
        .MEM_FILE (SEL_MEM_FILE)
    ) u_sel_lo (
        .clk  (clk),
        .en   (en && !addr[16]),
        .addr (addr[15:0]),
        .dout (sel_lo_idx)
    );

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (16384),
        .ADDR_W   (14),
        .DATA_W   (6),
        .MEM_FILE (SEL_HI_MEM_FILE)
    ) u_sel_hi (
        .clk  (clk),
        .en   (en && addr[16]),
        .addr (addr[13:0]),
        .dout (sel_hi_idx)
    );

    (* rom_style = "distributed" *)
    reg [15:0] pal_rom [0:63];

    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    reg en_s1, bank_s1;
    wire [5:0] sel_idx = bank_s1 ? sel_hi_idx : sel_lo_idx;
    always @(posedge clk) begin
        en_s1   <= en;
        bank_s1 <= addr[16];
        if (en_s1)
            sel_bg_rgb <= pal_rom[sel_idx];
    end

endmodule
