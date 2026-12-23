// =============================================================================
// Module: bg_rom
// Description:
//   6-bit indexed synchronous Block RAM stage background ROM (320x240 =
//   76,800 entries -> 18 RAMB36E1, saving 6 BRAMs vs 8-bit) +
//   64-entry RGB565 palette ROM, integer-scaled 2x2 to 640x480 VGA with
//   skyline parallax. 2-cycle registered read on clk (125 MHz).
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module bg_rom #(
    parameter BG_MEM_FILE    = "bg_stage.mem",
    parameter BG_HI_MEM_FILE = "bg_stage_hi.mem",
    parameter PAL_MEM_FILE   = "bg_palette.mem"
) (
    input  wire              clk,
    input  wire              en,
    input  wire [9:0]        pixel_x,
    input  wire [9:0]        pixel_y,
    input  wire signed [4:0] parallax_x, // Subtle +/-8 texel skyline parallax pan
    output reg  [15:0]       bg_rgb
);

    // 2x2 integer scale: 640x480 -> 320x240 (with skyline parallax on upper half)
    wire [8:0] base_x = (pixel_x < 10'd640) ? pixel_x[9:1] : 9'd0;
    wire [7:0] bg_y   = (pixel_y < 10'd480) ? pixel_y[8:1] : 8'd0;

    wire signed [9:0] pan_ext   = $signed({{5{parallax_x[4]}}, parallax_x});
    wire signed [9:0] shifted_x = $signed({1'b0, base_x}) +
                                  ((pixel_y < 10'd240) ? pan_ext : 10'sd0);

    wire [8:0] bg_x = (shifted_x < 10'sd0)   ? 9'd0   :
                      (shifted_x > 10'sd319) ? 9'd319 :
                                               shifted_x[8:0];

    // bg_y * 320 + bg_x = (bg_y * 256) + (bg_y * 64) + bg_x (zero DSPs)
    wire [16:0] addr = {1'b0, bg_y, 8'd0} + {3'd0, bg_y, 6'd0} + {8'd0, bg_x};

    wire [5:0] bg_lo_idx, bg_hi_idx;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (65536),
        .ADDR_W   (16),
        .DATA_W   (6),
        .MEM_FILE (BG_MEM_FILE)
    ) u_bg_lo (
        .clk  (clk),
        .en   (en && !addr[16]),
        .addr (addr[15:0]),
        .dout (bg_lo_idx)
    );

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (16384),
        .ADDR_W   (14),
        .DATA_W   (6),
        .MEM_FILE (BG_HI_MEM_FILE)
    ) u_bg_hi (
        .clk  (clk),
        .en   (en && addr[16]),
        .addr (addr[13:0]),
        .dout (bg_hi_idx)
    );

    (* rom_style = "distributed" *)
    reg [15:0] pal_rom [0:63];

    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    reg en_s1, bank_s1;
    wire [5:0] bg_idx = bank_s1 ? bg_hi_idx : bg_lo_idx;
    always @(posedge clk) begin
        en_s1   <= en;
        bank_s1 <= addr[16];
        if (en_s1)
            bg_rgb <= pal_rom[bg_idx];
    end

endmodule
