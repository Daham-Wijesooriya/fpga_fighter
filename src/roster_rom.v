// =============================================================================
// Module: roster_rom
// Description:
//   4-Character dual-port 5-bit indexed BRAM sprite roster (native 64x128 x 9
//   frames per fighter) with shared 256-entry RGB565 palette ROM:
//     char_id 0: Ryuji       (char0_sprites.mem)
//     char_id 1: Cyber Ninja (char1_sprites.mem)
//     char_id 2: Brawler     (char2_sprites.mem)
//     char_id 3: Striker     (char3_sprites.mem)
//   Each character has 2 artist-drawn 32-color palette banks (0 = P1, 1 = P2).
//   2-cycle synchronous pipeline on clk settles cleanly before 25 MHz pix_ce.
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module roster_rom #(
    parameter CHAR0_MEM_FILE  = "char0_sprites.mem",
    parameter CHAR1_MEM_FILE  = "char1_sprites.mem",
    parameter CHAR2_MEM_FILE  = "char2_sprites.mem",
    parameter CHAR3_MEM_FILE  = "char3_sprites.mem",
    parameter ROSTER_PAL_FILE = "roster_palette.mem"
) (
    input  wire        clk,
    // Player 1 port
    input  wire [1:0]  p1_char,
    input  wire        p1_pal_bank,
    input  wire [16:0] p1_addr,
    output reg  [4:0]  p1_idx,
    output reg         p1_opaque,
    output reg  [15:0] p1_rgb,
    // Player 2 port
    input  wire [1:0]  p2_char,
    input  wire        p2_pal_bank,
    input  wire [16:0] p2_addr,
    output reg  [4:0]  p2_idx,
    output reg         p2_opaque,
    output reg  [15:0] p2_rgb
);

    wire [4:0] c0_a, c0_b, c1_a, c1_b, c2_a, c2_b, c3_a, c3_b;

    bram_dp_rom #(.DEPTH(73728), .ADDR_W(17), .DATA_W(5), .MEM_FILE(CHAR0_MEM_FILE)) u_c0 (
        .clk(clk),
        .en_a(p1_char == 2'd0), .we_a(1'b0), .din_a(5'd0), .addr_a(p1_addr), .dout_a(c0_a),
        .en_b(p2_char == 2'd0), .we_b(1'b0), .din_b(5'd0), .addr_b(p2_addr), .dout_b(c0_b)
    );
    bram_dp_rom #(.DEPTH(73728), .ADDR_W(17), .DATA_W(5), .MEM_FILE(CHAR1_MEM_FILE)) u_c1 (
        .clk(clk),
        .en_a(p1_char == 2'd1), .we_a(1'b0), .din_a(5'd0), .addr_a(p1_addr), .dout_a(c1_a),
        .en_b(p2_char == 2'd1), .we_b(1'b0), .din_b(5'd0), .addr_b(p2_addr), .dout_b(c1_b)
    );
    bram_dp_rom #(.DEPTH(73728), .ADDR_W(17), .DATA_W(5), .MEM_FILE(CHAR2_MEM_FILE)) u_c2 (
        .clk(clk),
        .en_a(p1_char == 2'd2), .we_a(1'b0), .din_a(5'd0), .addr_a(p1_addr), .dout_a(c2_a),
        .en_b(p2_char == 2'd2), .we_b(1'b0), .din_b(5'd0), .addr_b(p2_addr), .dout_b(c2_b)
    );
    bram_dp_rom #(.DEPTH(73728), .ADDR_W(17), .DATA_W(5), .MEM_FILE(CHAR3_MEM_FILE)) u_c3 (
        .clk(clk),
        .en_a(p1_char == 2'd3), .we_a(1'b0), .din_a(5'd0), .addr_a(p1_addr), .dout_a(c3_a),
        .en_b(p2_char == 2'd3), .we_b(1'b0), .din_b(5'd0), .addr_b(p2_addr), .dout_b(c3_b)
    );

    // Stage 1 metadata aligned with BRAM read outputs
    reg [1:0] p1_char_s1, p2_char_s1;
    reg       p1_bank_s1, p2_bank_s1;

    always @(posedge clk) begin
        p1_char_s1 <= p1_char;
        p1_bank_s1 <= p1_pal_bank;
        p2_char_s1 <= p2_char;
        p2_bank_s1 <= p2_pal_bank;
    end

    wire [4:0] p1_idx_s1 = (p1_char_s1 == 2'd0) ? c0_a :
                           (p1_char_s1 == 2'd1) ? c1_a :
                           (p1_char_s1 == 2'd2) ? c2_a : c3_a;

    wire [4:0] p2_idx_s1 = (p2_char_s1 == 2'd0) ? c0_b :
                           (p2_char_s1 == 2'd1) ? c1_b :
                           (p2_char_s1 == 2'd2) ? c2_b : c3_b;

    // Shared 256-entry RGB565 roster palette (4 chars x 2 banks x 32 colors)
    reg [15:0] pal_rom [0:255];

    initial begin
        $readmemh(ROSTER_PAL_FILE, pal_rom);
    end

    wire [7:0] p1_pal_addr = {p1_char_s1, p1_bank_s1, p1_idx_s1};
    wire [7:0] p2_pal_addr = {p2_char_s1, p2_bank_s1, p2_idx_s1};

    // Stage 2: palette lookup
    always @(posedge clk) begin
        p1_idx    <= p1_idx_s1;
        p1_opaque <= (p1_idx_s1 != 5'd0);
        p1_rgb    <= pal_rom[p1_pal_addr];

        p2_idx    <= p2_idx_s1;
        p2_opaque <= (p2_idx_s1 != 5'd0);
        p2_rgb    <= pal_rom[p2_pal_addr];
    end

endmodule
