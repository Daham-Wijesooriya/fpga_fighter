// =============================================================================
// Module: sprite_rom
// Description:
//   Dual-port synchronous Block RAM sprite ROM storing 8 animation frames of
//   32x64 4-bit indexed pixel-art sprites (16,384 x 4-bit = 64 Kbits, fits in
//   two Xilinx RAMB36E1 primitives).
//   Port A serves Player 1 and Port B serves Player 2 simultaneously on the
//   125 MHz system clock (1-cycle latency, settled 4 cycles before pix_ce).
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module sprite_rom #(
    parameter MEM_FILE = "fighter_sprites.mem"
) (
    input  wire        clk,
    input  wire [14:0] addr_a,
    output reg  [3:0]  dout_a,
    input  wire [14:0] addr_b,
    output reg  [3:0]  dout_b
);

    (* rom_style = "block" *)
    reg [3:0] rom [0:18431];

    initial begin
        $readmemh(MEM_FILE, rom);
    end

    always @(posedge clk) begin
        dout_a <= rom[addr_a];
        dout_b <= rom[addr_b];
    end

endmodule
