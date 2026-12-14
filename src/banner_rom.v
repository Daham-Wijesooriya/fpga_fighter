// =============================================================================
// Module: banner_rom
// Description:
//   Synchronous Block RAM arcade banner ROM storing 4 custom pixel-art
//   round-end banners (160x64 x 8-bit indexed = 40,960 bytes) + 256-entry
//   RGB565 palette LUT. Rendered at 2x2 scale (320x128) centered at
//   x in [160..479], y in [148..275].
//   Uses an isolated dont_touch bram_rom_8b instance so Vivado guarantees
//   RAMB36E1 inference (0 LUT ROMs).
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module banner_rom #(
    parameter BAN_MEM_FILE = "banners.mem",
    parameter PAL_MEM_FILE = "banner_palette.mem"
) (
    input  wire        clk,
    input  wire [9:0]  pixel_x,
    input  wire [9:0]  pixel_y,
    input  wire        round_over,
    input  wire        is_timeout,
    input  wire [1:0]  winner,        // 0 = DRAW, 1 = P1 WIN, 2 = P2 WIN
    output wire        banner_active,
    output reg  [15:0] banner_rgb
);

    localparam [9:0] BAN_X0 = 10'd160;
    localparam [9:0] BAN_X1 = 10'd480; // 320 px wide (160 * 2)
    localparam [9:0] BAN_Y0 = 10'd148;
    localparam [9:0] BAN_Y1 = 10'd276; // 128 px tall (64 * 2)

    wire in_box = round_over &&
                  (pixel_x >= BAN_X0) && (pixel_x < BAN_X1) &&
                  (pixel_y >= BAN_Y0) && (pixel_y < BAN_Y1);

    wire [9:0] lx = pixel_x - BAN_X0;
    wire [9:0] ly = pixel_y - BAN_Y0;
    wire [7:0] bx = in_box ? lx[8:1] : 8'd0; // 0..159
    wire [5:0] by = in_box ? ly[6:1] : 6'd0; // 0..63

    // Select banner ID: 3=TIME OVER, 0=P1 KO, 1=P2 KO, 2=DRAW
    wire [1:0] ban_id = is_timeout       ? 2'd3 :
                        (winner == 2'd1) ? 2'd0 :
                        (winner == 2'd2) ? 2'd1 : 2'd2;

    // local_addr = by * 160 + bx = (by << 7) + (by << 5) + bx (0..10239)
    wire [13:0] local_addr = {1'b0, by, 7'd0} + {3'd0, by, 5'd0} + {6'd0, bx};
    // base_addr  = ban_id * 10240 = (ban_id << 13) + (ban_id << 11)
    wire [15:0] base_addr  = {1'b0, ban_id, 13'd0} + {3'd0, ban_id, 11'd0};
    wire [15:0] full_addr  = base_addr + {2'd0, local_addr};

    // Stage 1: Isolated hardware BRAM pixel-index fetch
    wire [7:0] idx_s1;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (40960),
        .ADDR_W   (16),
        .MEM_FILE (BAN_MEM_FILE)
    ) u_ban_bram (
        .clk  (clk),
        .addr (full_addr),
        .dout (idx_s1)
    );

    // Stage 2: Hardware BRAM 256-color RGB565 palette lookup (RAMB18E1)
    (* rom_style = "block" *)
    reg [15:0] pal_rom [0:255];

    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    reg opaque_s2;

    always @(posedge clk) begin
        opaque_s2  <= (idx_s1 != 8'd0);
        banner_rgb <= pal_rom[idx_s1];
    end

    assign banner_active = in_box && opaque_s2;

endmodule
