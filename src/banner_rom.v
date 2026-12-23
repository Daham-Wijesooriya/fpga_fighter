// =============================================================================
// Module: banner_rom
// Description:
//   Synchronous Block RAM arcade banner ROM storing 8 custom pixel-art
//   banners (160x48 x 6-bit indexed = 61,440 entries, zero-padded to 65,536)
//   + 64-entry RGB565 palette LUT.
//     IDs 0..3: ko_p1_win, ko_p2_win, draw, time_over (GM_ROUND_END)
//     IDs 4..7: ROUND 1, ROUND 2, ROUND 3, FIGHT!      (GM_INTRO)
//   Rendered at 2x2 scale (320x96) centered at x in [160..479], y in [168..263].
//   Uses an isolated dont_touch bram_rom_8b (DATA_W=6) so Vivado infers
//   12 RAMB36E1 (0 extra BRAM vs previous 4-banner 8-bit ROM).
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
    input  wire [2:0]  game_mode,
    input  wire [1:0]  round_num,
    input  wire [6:0]  intro_cnt,
    input  wire        round_over,
    input  wire        is_timeout,
    input  wire [1:0]  winner,        // 0 = DRAW, 1 = P1 WIN, 2 = P2 WIN
    output reg         banner_active,
    output reg  [15:0] banner_rgb
);

    localparam [2:0] GM_INTRO     = 3'd1;
    localparam [2:0] GM_ROUND_END = 3'd3;

    localparam [9:0] BAN_X0 = 10'd160;
    localparam [9:0] BAN_X1 = 10'd480; // 320 px wide (160 * 2)
    localparam [9:0] BAN_Y0 = 10'd168;
    localparam [9:0] BAN_Y1 = 10'd264; // 96 px tall (48 * 2)

    wire show_banner = (game_mode == GM_INTRO) || (game_mode == GM_ROUND_END) || round_over;

    wire in_box = show_banner &&
                  (pixel_x >= BAN_X0) && (pixel_x < BAN_X1) &&
                  (pixel_y >= BAN_Y0) && (pixel_y < BAN_Y1);

    wire [9:0] lx = pixel_x - BAN_X0;
    wire [9:0] ly = pixel_y - BAN_Y0;
    wire [7:0] bx = in_box ? lx[8:1] : 8'd0; // 0..159
    wire [5:0] by = in_box ? ly[6:1] : 6'd0; // 0..47

    // Select banner ID:
    //   GM_INTRO:     4=ROUND 1, 5=ROUND 2, 6=ROUND 3, 7=FIGHT!
    //   GM_ROUND_END: 0=P1 KO,   1=P2 KO,   2=DRAW,    3=TIME OVER
    wire [2:0] intro_id = (intro_cnt >= 7'd45) ? 3'd7 :
                          (round_num == 2'd3)  ? 3'd6 :
                          (round_num == 2'd2)  ? 3'd5 : 3'd4;
    wire [2:0] end_id   = is_timeout       ? 3'd3 :
                          (winner == 2'd1) ? 3'd0 :
                          (winner == 2'd2) ? 3'd1 : 3'd2;
    wire [2:0] ban_id   = (game_mode == GM_INTRO) ? intro_id : end_id;

    // local_addr = by * 160 + bx = (by << 7) + (by << 5) + bx (0..7679)
    wire [12:0] local_addr = {by, 7'd0} + {2'd0, by, 5'd0} + {5'd0, bx};
    // base_addr  = ban_id * 7680 = (ban_id << 13) - (ban_id << 9) (0..53760)
    wire [15:0] base_addr  = {ban_id, 13'd0} - {4'd0, ban_id, 9'd0};
    wire [15:0] full_addr  = base_addr + {3'd0, local_addr};

    // Stage 1: Isolated hardware BRAM 5-bit pixel-index fetch (10 RAMB36E1)
    wire [4:0] idx_s1;

    (* dont_touch = "true" *)
    bram_rom_8b #(
        .DEPTH    (65536),
        .ADDR_W   (16),
        .DATA_W   (5),
        .MEM_FILE (BAN_MEM_FILE)
    ) u_ban_bram (
        .clk  (clk),
        .en   (in_box),
        .addr (full_addr),
        .dout (idx_s1)
    );

    // Stage 2: Compact 32-entry RGB565 palette LUT (distributed, 0 RAMB18E1)
    (* rom_style = "distributed" *)
    reg [15:0] pal_rom [0:31];

    initial begin
        $readmemh(PAL_MEM_FILE, pal_rom);
    end

    reg in_s1;

    always @(posedge clk) begin
        in_s1         <= in_box;
        banner_active <= in_s1 && (idx_s1 != 5'd0);
        banner_rgb    <= pal_rom[idx_s1];
    end

endmodule
