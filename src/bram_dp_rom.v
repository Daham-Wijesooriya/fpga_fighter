// =============================================================================
// Module: bram_dp_rom
// Description:
//   Isolated Vivado UG901 True Dual-Port Block RAM template.
//   Marked dont_touch so Vivado preserves the write-enable ports (tied low for
//   ROM use) and infers true dual-port RAMB36E1 (15 tiles/char instead of 25)
//   without duplicating the array or absorbing into downstream palette ROMs.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

(* dont_touch = "true" *)
module bram_dp_rom #(
    parameter integer DEPTH    = 73728,
    parameter integer ADDR_W   = 17,
    parameter integer DATA_W   = 5,
    parameter         MEM_FILE = "char0_sprites.mem"
) (
    input  wire              clk,
    input  wire              en_a,
    input  wire              we_a,
    input  wire [DATA_W-1:0] din_a,
    input  wire [ADDR_W-1:0] addr_a,
    output reg  [DATA_W-1:0] dout_a,
    input  wire              en_b,
    input  wire              we_b,
    input  wire [DATA_W-1:0] din_b,
    input  wire [ADDR_W-1:0] addr_b,
    output reg  [DATA_W-1:0] dout_b
);

    (* ram_style = "block" *) reg [DATA_W-1:0] mem [0:DEPTH-1];

    initial begin
        $readmemh(MEM_FILE, mem);
    end

    always @(posedge clk) begin
        if (en_a) begin
            if (we_a)
                mem[addr_a] <= din_a;
            dout_a <= mem[addr_a];
        end
    end

    always @(posedge clk) begin
        if (en_b) begin
            if (we_b)
                mem[addr_b] <= din_b;
            dout_b <= mem[addr_b];
        end
    end

endmodule
