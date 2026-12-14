// =============================================================================
// Module: bg_rom
// Description:
//   Synchronous Block RAM stage background ROM storing a 320x240 16-bit RGB565
//   image (76,800 x 16-bit = ~35 RAMB36E1 on Zynq-7020), integer-scaled 2x2
//   to 640x480 VGA. Clocked at 125 MHz (settled 4 cycles before pix_ce).
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module bg_rom #(
    parameter MEM_FILE = "bg_stage.mem"
) (
    input  wire              clk,
    input  wire [9:0]        pixel_x,
    input  wire [9:0]        pixel_y,
    input  wire signed [4:0] parallax_x, // Subtle +/-8 texel skyline parallax pan
    output reg  [15:0]       bg_rgb
);

    (* rom_style = "block" *)
    reg [15:0] rom [0:76799];

    initial begin
        $readmemh(MEM_FILE, rom);
    end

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

    // 2-stage registered BRAM read (merges DOA_REG into RAMB36E1 for fast timing)
    reg [15:0] bg_s1;
    always @(posedge clk) begin
        bg_s1  <= rom[addr];
        bg_rgb <= bg_s1;
    end

endmodule
