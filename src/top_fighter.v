// =============================================================================
// Module: top_fighter
// Description:
//   Top-level RTL module for Phase 2 of the 2-player 2D arcade fighting game
//   on the NI/Digilent DSDB (Zynq-7020).
//   - 125 MHz -> 25 MHz synchronous pixel clock enable (divide-by-5)
//   - PS/2 Set-2 keyboard receiver & 2-player decoder (+ onboard btn[3:0] P1 fallback)
//   - 60 Hz fighter movement, jumping, gravity, crouching & stage boundaries
//   - Live 60 Hz countdown round timer
//   - 3-layer priority compositor (HUD -> Dynamic Fighters -> Dusk Sky & Floor)
//   - Strictly forces RGB outputs to 0 during blanking intervals
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module top_fighter (
    input  wire       clk_100mhz, // Connected to NI DSDB L18 (125 MHz oscillator)
    input  wire       rst_n,      // Active-low reset (sw[0])
    input  wire       ps2_clk,    // USB-HID PS/2 clock (Y11)
    input  wire       ps2_data,   // USB-HID PS/2 data  (R7)
    input  wire [3:0] btn,        // Onboard buttons fallback for P1 (L, R, Jump, Crouch)
    output reg  [4:0] vga_r,
    output reg  [5:0] vga_g,
    output reg  [4:0] vga_b,
    output reg        hsync,
    output reg        vsync
);

    // -------------------------------------------------------------------------
    // Pixel Clock Enable: 125 MHz (NI DSDB L18) -> 25 MHz (divide-by-5)
    // Uses a synchronous clock enable on the single 125 MHz clock domain so
    // Vivado sees zero derived/gated clocks and exact 25.000 MHz VGA timing.
    // -------------------------------------------------------------------------
    reg [2:0] clk_div_cnt;
    reg       pix_ce;

    always @(posedge clk_100mhz or negedge rst_n) begin
        if (!rst_n) begin
            clk_div_cnt <= 3'd0;
            pix_ce      <= 1'b0;
        end else if (clk_div_cnt == 3'd4) begin
            clk_div_cnt <= 3'd0;
            pix_ce      <= 1'b1;
        end else begin
            clk_div_cnt <= clk_div_cnt + 3'd1;
            pix_ce      <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // VGA Timing Generator (640x480 @ 60Hz)
    // -------------------------------------------------------------------------
    wire       hsync_raw;
    wire       vsync_raw;
    wire       video_active;
    wire [9:0] pixel_x;
    wire [9:0] pixel_y;
    wire       frame_tick; // 1-cycle 60 Hz pulse at start of vertical blanking

    vga_sync u_vga_sync (
        .clk          (clk_100mhz),
        .pix_ce       (pix_ce),
        .rst_n        (rst_n),
        .hsync        (hsync_raw),
        .vsync        (vsync_raw),
        .video_active (video_active),
        .pixel_x      (pixel_x),
        .pixel_y      (pixel_y),
        .frame_tick   (frame_tick)
    );

    // -------------------------------------------------------------------------
    // 2-Player Input: PS/2 Keyboard + 2-FF Synchronized Onboard Buttons
    // -------------------------------------------------------------------------
    wire       ps2_rx_done;
    wire [7:0] ps2_rx_data;

    ps2_rx u_ps2_rx (
        .clk      (clk_100mhz),
        .rst_n    (rst_n),
        .ps2_clk  (ps2_clk),
        .ps2_data (ps2_data),
        .rx_done  (ps2_rx_done),
        .rx_data  (ps2_rx_data)
    );

    wire kb_p1_left, kb_p1_right, kb_p1_jump, kb_p1_crouch, kb_p1_attack;
    wire kb_p2_left, kb_p2_right, kb_p2_jump, kb_p2_crouch, kb_p2_attack;

    keyboard_decoder u_kbd (
        .clk       (clk_100mhz),
        .rst_n     (rst_n),
        .rx_done   (ps2_rx_done),
        .rx_data   (ps2_rx_data),
        .p1_left   (kb_p1_left),
        .p1_right  (kb_p1_right),
        .p1_jump   (kb_p1_jump),
        .p1_crouch (kb_p1_crouch),
        .p1_attack (kb_p1_attack),
        .p2_left   (kb_p2_left),
        .p2_right  (kb_p2_right),
        .p2_jump   (kb_p2_jump),
        .p2_crouch (kb_p2_crouch),
        .p2_attack (kb_p2_attack)
    );

    // Synchronize onboard pushbuttons for quick board-only testing of P1
    reg [3:0] btn_s0;
    reg [3:0] btn_s1;

    always @(posedge clk_100mhz or negedge rst_n) begin
        if (!rst_n) begin
            btn_s0 <= 4'd0;
            btn_s1 <= 4'd0;
        end else begin
            btn_s0 <= btn;
            btn_s1 <= btn_s0;
        end
    end

    wire p1_left   = kb_p1_left   | btn_s1[0];
    wire p1_right  = kb_p1_right  | btn_s1[1];
    wire p1_jump   = kb_p1_jump   | btn_s1[2];
    wire p1_crouch = kb_p1_crouch | btn_s1[3];

    // -------------------------------------------------------------------------
    // 60 Hz Fighter Physics (P1 & P2)
    // -------------------------------------------------------------------------
    wire [9:0] p1_x, p1_y_bot;
    wire [7:0] p1_h;
    wire       p1_on_ground, p1_crouching, p1_facing;

    wire [9:0] p2_x, p2_y_bot;
    wire [7:0] p2_h;
    wire       p2_on_ground, p2_crouching, p2_facing;

    fighter_physics #(
        .INIT_X      (10'd140),
        .INIT_FACING (1'b1)
    ) u_p1_phys (
        .clk          (clk_100mhz),
        .rst_n        (rst_n),
        .frame_tick   (frame_tick),
        .move_left    (p1_left),
        .move_right   (p1_right),
        .jump         (p1_jump),
        .crouch       (p1_crouch),
        .opp_x        (p2_x),
        .opp_y_bottom (p2_y_bot),
        .opp_height   (p2_h),
        .x            (p1_x),
        .y_bottom     (p1_y_bot),
        .height       (p1_h),
        .on_ground    (p1_on_ground),
        .is_crouching (p1_crouching),
        .facing_right (p1_facing)
    );

    fighter_physics #(
        .INIT_X      (10'd436),
        .INIT_FACING (1'b0)
    ) u_p2_phys (
        .clk          (clk_100mhz),
        .rst_n        (rst_n),
        .frame_tick   (frame_tick),
        .move_left    (kb_p2_left),
        .move_right   (kb_p2_right),
        .jump         (kb_p2_jump),
        .crouch       (kb_p2_crouch),
        .opp_x        (p1_x),
        .opp_y_bottom (p1_y_bot),
        .opp_height   (p1_h),
        .x            (p2_x),
        .y_bottom     (p2_y_bot),
        .height       (p2_h),
        .on_ground    (p2_on_ground),
        .is_crouching (p2_crouching),
        .facing_right (p2_facing)
    );

    // -------------------------------------------------------------------------
    // Live 60 Hz Round Countdown Timer (99 -> 00)
    // -------------------------------------------------------------------------
    reg [5:0] sec_frame_cnt;
    reg [6:0] timer_sec;

    always @(posedge clk_100mhz or negedge rst_n) begin
        if (!rst_n) begin
            sec_frame_cnt <= 6'd0;
            timer_sec     <= 7'd99;
        end else if (frame_tick) begin
            if (sec_frame_cnt == 6'd59) begin
                sec_frame_cnt <= 6'd0;
                if (timer_sec > 7'd0) begin
                    timer_sec <= timer_sec - 7'd1;
                end
            end else begin
                sec_frame_cnt <= sec_frame_cnt + 6'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Layer 1: Arcade HUD Renderer
    // -------------------------------------------------------------------------
    // HP combat damage will be wired in Phase 3
    localparam [7:0] INIT_P1_HP = 8'd100;
    localparam [7:0] INIT_P2_HP = 8'd100;

    wire        hud_active;
    wire [15:0] hud_rgb;

    hud_renderer u_hud_renderer (
        .pixel_x    (pixel_x),
        .pixel_y    (pixel_y),
        .p1_hp      (INIT_P1_HP),
        .p2_hp      (INIT_P2_HP),
        .timer_sec  (timer_sec),
        .hud_active (hud_active),
        .hud_rgb    (hud_rgb)
    );

    // -------------------------------------------------------------------------
    // Layer 2: Dynamic White-Box Fighters (standing / crouching / jumping)
    // -------------------------------------------------------------------------
    localparam [9:0] FLOOR_Y      = 10'd380;
    localparam [9:0] FIGHTER_W    = 10'd64;

    localparam [15:0] COL_P1_BODY = 16'h129F; // Solid arcade blue
    localparam [15:0] COL_P2_BODY = 16'hD8E3; // Solid arcade red
    localparam [15:0] COL_HURTBOX = 16'h07FF; // 2-pixel cyan hurtbox outline
    localparam [15:0] COL_VISOR   = 16'hFFFF; // White facing indicator

    wire [9:0] p1_x1 = p1_x + FIGHTER_W;
    wire [9:0] p1_y0 = p1_y_bot - {2'd0, p1_h};
    wire [9:0] p1_y1 = p1_y_bot;

    wire in_p1 = (pixel_x >= p1_x)  && (pixel_x < p1_x1) &&
                 (pixel_y >= p1_y0) && (pixel_y < p1_y1);
    wire in_p1_outline = in_p1 && (
        (pixel_x < (p1_x  + 10'd2)) || (pixel_x >= (p1_x1 - 10'd2)) ||
        (pixel_y < (p1_y0 + 10'd2)) || (pixel_y >= (p1_y1 - 10'd2))
    );
    wire [9:0] p1_visor_x0 = p1_facing ? (p1_x + 10'd38) : (p1_x + 10'd8);
    wire in_p1_visor = in_p1 &&
        (pixel_x >= p1_visor_x0) && (pixel_x < (p1_visor_x0 + 10'd18)) &&
        (pixel_y >= (p1_y0 + 10'd14)) && (pixel_y < (p1_y0 + 10'd22));

    wire [9:0] p2_x1 = p2_x + FIGHTER_W;
    wire [9:0] p2_y0 = p2_y_bot - {2'd0, p2_h};
    wire [9:0] p2_y1 = p2_y_bot;

    wire in_p2 = (pixel_x >= p2_x)  && (pixel_x < p2_x1) &&
                 (pixel_y >= p2_y0) && (pixel_y < p2_y1);
    wire in_p2_outline = in_p2 && (
        (pixel_x < (p2_x  + 10'd2)) || (pixel_x >= (p2_x1 - 10'd2)) ||
        (pixel_y < (p2_y0 + 10'd2)) || (pixel_y >= (p2_y1 - 10'd2))
    );
    wire [9:0] p2_visor_x0 = p2_facing ? (p2_x + 10'd38) : (p2_x + 10'd8);
    wire in_p2_visor = in_p2 &&
        (pixel_x >= p2_visor_x0) && (pixel_x < (p2_visor_x0 + 10'd18)) &&
        (pixel_y >= (p2_y0 + 10'd14)) && (pixel_y < (p2_y0 + 10'd22));

    // -------------------------------------------------------------------------
    // Layer 3: Stepped Dusk Sky Gradient & Dark Tiled Floor
    // -------------------------------------------------------------------------
    localparam [15:0] SKY_BAND_0  = 16'h0845; // Deep midnight indigo
    localparam [15:0] SKY_BAND_1  = 16'h1867; // Dark twilight blue-violet
    localparam [15:0] SKY_BAND_2  = 16'h28A9; // Twilight violet
    localparam [15:0] SKY_BAND_3  = 16'h40EB; // Dusk purple
    localparam [15:0] SKY_BAND_4  = 16'h612B; // Plum dusk
    localparam [15:0] SKY_BAND_5  = 16'h8969; // Dusty rose
    localparam [15:0] SKY_BAND_6  = 16'hB207; // Burnt dusk coral
    localparam [15:0] SKY_BAND_7  = 16'hD325; // Warm sunset orange
    localparam [15:0] SKY_BAND_8  = 16'hEC64; // Horizon amber glow

    localparam [15:0] COL_FLOOR_LINE   = 16'h5ACB; // Subtle horizon/floor edge
    localparam [15:0] COL_FLOOR_TILE_A = 16'h2125; // Dark slate tile A
    localparam [15:0] COL_FLOOR_TILE_B = 16'h18C3; // Darker slate tile B

    reg [15:0] bg_rgb;

    always @(*) begin
        if (pixel_y < FLOOR_Y) begin
            if      (pixel_y < 10'd48)  bg_rgb = SKY_BAND_0;
            else if (pixel_y < 10'd96)  bg_rgb = SKY_BAND_1;
            else if (pixel_y < 10'd144) bg_rgb = SKY_BAND_2;
            else if (pixel_y < 10'd192) bg_rgb = SKY_BAND_3;
            else if (pixel_y < 10'd240) bg_rgb = SKY_BAND_4;
            else if (pixel_y < 10'd280) bg_rgb = SKY_BAND_5;
            else if (pixel_y < 10'd316) bg_rgb = SKY_BAND_6;
            else if (pixel_y < 10'd350) bg_rgb = SKY_BAND_7;
            else                        bg_rgb = SKY_BAND_8;
        end else if (pixel_y < (FLOOR_Y + 10'd2)) begin
            bg_rgb = COL_FLOOR_LINE;
        end else begin
            if (pixel_x[5] ^ pixel_y[4]) begin
                bg_rgb = COL_FLOOR_TILE_A;
            end else begin
                bg_rgb = COL_FLOOR_TILE_B;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Multi-Layer Priority Compositor
    // -------------------------------------------------------------------------
    reg [15:0] comp_rgb;

    always @(*) begin
        if (hud_active) begin
            comp_rgb = hud_rgb;
        end else if (in_p1) begin
            if (in_p1_outline)      comp_rgb = COL_HURTBOX;
            else if (in_p1_visor)   comp_rgb = COL_VISOR;
            else                    comp_rgb = COL_P1_BODY;
        end else if (in_p2) begin
            if (in_p2_outline)      comp_rgb = COL_HURTBOX;
            else if (in_p2_visor)   comp_rgb = COL_VISOR;
            else                    comp_rgb = COL_P2_BODY;
        end else begin
            comp_rgb = bg_rgb;
        end
    end

    // -------------------------------------------------------------------------
    // Registered VGA Outputs (RGB strictly forced to 0 during blanking)
    // -------------------------------------------------------------------------
    always @(posedge clk_100mhz or negedge rst_n) begin
        if (!rst_n) begin
            vga_r <= 5'd0;
            vga_g <= 6'd0;
            vga_b <= 5'd0;
            hsync <= 1'b1;
            vsync <= 1'b1;
        end else if (pix_ce) begin
            hsync <= hsync_raw;
            vsync <= vsync_raw;
            if (video_active) begin
                vga_r <= comp_rgb[15:11];
                vga_g <= comp_rgb[10:5];
                vga_b <= comp_rgb[4:0];
            end else begin
                vga_r <= 5'd0;
                vga_g <= 6'd0;
                vga_b <= 5'd0;
            end
        end
    end

endmodule
