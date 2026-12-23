// =============================================================================
// Module: bram_rom_8b
// Description:
//   Textbook Xilinx UG901 single-port synchronous 8-bit Block RAM ROM wrapper.
//   Keeping the large 8-bit ROM in its own isolated module with dont_touch
//   prevents Vivado from absorbing its output register into downstream palette
//   ROMs and guarantees 100% hardware RAMB36E1 inference (zero LUT explosion).
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module bram_rom_8b #(
    parameter DEPTH    = 73728,
    parameter ADDR_W   = 17,
    parameter DATA_W   = 8,
    parameter MEM_FILE = "p1_sprites.mem"
) (
    input  wire              clk,
    input  wire              en,
    input  wire [ADDR_W-1:0] addr,
    output reg  [DATA_W-1:0] dout
);

    (* rom_style = "block" *)
    reg [DATA_W-1:0] rom [0:DEPTH-1];

    initial begin
        $readmemh(MEM_FILE, rom);
    end

    always @(posedge clk) begin
        if (en)
            dout <= rom[addr];
    end

endmodule
