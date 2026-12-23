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

module top_fighter #(
    parameter integer PIX_DIV        = 5, // 5 for 125MHz->25MHz hardware; 1 for fast Verilator sim
    parameter integer SIM_FAST_BLANK = 0, // 0 = VESA 800x525; 1 = compact blanking for Verilator
    parameter integer SIM_HALF_RES   = 0, // 0 = 640x480; 1 = 320x240 stepped-by-2 Verilator fast mode
    parameter START_IN_SELECT        = 1, // 1 = boot to Character/Color Select; 0 = direct fight
    parameter BG_MEM_FILE      = "bg_stage.mem",
    parameter BG_HI_MEM_FILE   = "bg_stage_hi.mem",
    parameter BG_PAL_MEM_FILE  = "bg_palette.mem",
    parameter CHAR0_MEM_FILE   = "char0_sprites.mem",
    parameter CHAR1_MEM_FILE   = "char1_sprites.mem",
    parameter CHAR2_MEM_FILE   = "char2_sprites.mem",
    parameter CHAR3_MEM_FILE   = "char3_sprites.mem",
    parameter ROSTER_PAL_FILE  = "roster_palette.mem",
    parameter PROJ_MEM_FILE    = "projectiles.mem",
    parameter PROJ_PAL_FILE    = "proj_palette.mem",
    parameter UI_MEM_FILE      = "ui_art.mem",
    parameter UI_PAL_FILE      = "ui_palette.mem",
    parameter SEL_BG_MEM_FILE  = "select_bg.mem",
    parameter SEL_BG_HI_FILE   = "select_bg_hi.mem",
    parameter SEL_BG_PAL_FILE  = "select_bg_palette.mem",
    parameter BAN_MEM_FILE     = "banners.mem",
    parameter BAN_PAL_MEM_FILE = "banner_palette.mem",
    parameter FX_MEM_FILE      = "attack_fx.mem",
    parameter FX_PAL_MEM_FILE  = "fx_palette.mem"
) (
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
        end else if ({29'd0, clk_div_cnt} == (PIX_DIV - 1)) begin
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

    vga_sync #(
        .SIM_FAST_BLANK (SIM_FAST_BLANK),
        .SIM_HALF_RES   (SIM_HALF_RES)
    ) u_vga_sync (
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

    wire kb_p1_left, kb_p1_right, kb_p1_jump, kb_p1_crouch, kb_p1_attack, kb_p1_kick, kb_p1_special, kb_p1_super;
    wire kb_p2_left, kb_p2_right, kb_p2_jump, kb_p2_crouch, kb_p2_attack, kb_p2_kick, kb_p2_special, kb_p2_super;
    wire kb_rematch, kb_select_back;

    keyboard_decoder u_kbd (
        .clk         (clk_100mhz),
        .rst_n       (rst_n),
        .rx_done     (ps2_rx_done),
        .rx_data     (ps2_rx_data),
        .p1_left     (kb_p1_left),
        .p1_right    (kb_p1_right),
        .p1_jump     (kb_p1_jump),
        .p1_crouch   (kb_p1_crouch),
        .p1_attack   (kb_p1_attack),
        .p1_kick     (kb_p1_kick),
        .p1_special  (kb_p1_special),
        .p1_super    (kb_p1_super),
        .p2_left     (kb_p2_left),
        .p2_right    (kb_p2_right),
        .p2_jump     (kb_p2_jump),
        .p2_crouch   (kb_p2_crouch),
        .p2_attack   (kb_p2_attack),
        .p2_kick     (kb_p2_kick),
        .p2_special  (kb_p2_special),
        .p2_super    (kb_p2_super),
        .rematch     (kb_rematch),
        .select_back (kb_select_back)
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
    // Phase 3: Fighter Physics, Combat FSMs, Hitboxes & Round Manager
    // -------------------------------------------------------------------------
    localparam [2:0] ST_ATTACK  = 3'd4;
    localparam [2:0] ST_BLOCK   = 3'd5;
    localparam [2:0] ST_HITSTUN = 3'd6;
    localparam [2:0] ST_KO      = 3'd7;

    localparam [9:0] FLOOR_Y    = 10'd380;
    localparam [9:0] FIGHTER_W  = 10'd64;

    // Physics state wires
    wire [9:0] p1_x, p1_y_bot;
    wire [7:0] p1_h;
    wire       p1_on_ground, p1_crouching, p1_facing;

    wire [9:0] p2_x, p2_y_bot;
    wire [7:0] p2_h;
    wire       p2_on_ground, p2_crouching, p2_facing;

    // FSM & Combat wires
    wire [2:0] p1_state, p2_state;
    wire [4:0] p1_state_tmr, p2_state_tmr;
    wire [7:0] p1_hp, p2_hp;
    wire [7:0] p1_super_val, p2_super_val;
    wire       p1_move_lock, p2_move_lock;
    wire       p1_kb_pulse, p1_kb_right, p1_kb_heavy;
    wire       p2_kb_pulse, p2_kb_right, p2_kb_heavy;
    wire       p1_atk_kick,  p2_atk_kick;
    wire       p1_atk_spec,  p2_atk_spec;
    wire       p1_atk_super, p2_atk_super;
    wire       p1_proj_spawn, p2_proj_spawn;
    wire       p1_atk_active, p2_atk_active;
    wire       p1_atk_vis, p2_atk_vis;
    wire [9:0] p1_atk_x0, p1_atk_x1, p1_atk_y0, p1_atk_y1;
    wire [9:0] p2_atk_x0, p2_atk_x1, p2_atk_y0, p2_atk_y1;
    wire [3:0] p1_taken_combo, p2_taken_combo;
    wire       p1_hit_tog, p1_blk_tog, p2_hit_tog, p2_blk_tog;

    // Projectile wires
    wire       p1_proj_on, p2_proj_on;
    wire       p1_proj_dir, p2_proj_dir;
    wire       p1_proj_hit, p2_proj_hit, proj_clash;
    wire [9:0] clash_x, clash_y;
    wire [9:0] p1_proj_x, p1_proj_y, p2_proj_x, p2_proj_y;
    wire       proj_active_unused;
    wire [15:0] proj_rgb_unused;
    wire       proj_rom_active;
    wire [15:0] proj_rom_rgb;

    // Round Manager / Best-of-3 / Select wires
    wire [6:0] timer_sec;
    wire       round_over;
    wire       is_timeout;
    wire [1:0] winner;
    wire       round_reset;
    wire       match_reset;
    wire [2:0] game_mode;
    wire [1:0] round_num;
    wire [1:0] p1_wins, p2_wins;
    wire [1:0] match_winner;
    wire [1:0] p1_char, p2_char;
    wire [1:0] p1_style, p2_style;
    wire       p1_ready, p2_ready;
    wire [6:0] intro_cnt;

    localparam [2:0] GM_SELECT     = 3'd0;
    localparam [2:0] GM_FIGHT      = 3'd2;
    localparam [2:0] GM_ROUND_END  = 3'd3;

    wire combat_frozen = (game_mode != GM_FIGHT);
    wire any_reset     = round_reset || match_reset;

    // Hurtbox bounds (shared by collision & renderer)
    wire [9:0] p1_x1 = p1_x + FIGHTER_W;
    wire [9:0] p1_y0 = p1_y_bot - {2'd0, p1_h};
    wire [9:0] p1_y1 = p1_y_bot;

    wire [9:0] p2_x1 = p2_x + FIGHTER_W;
    wire [9:0] p2_y0 = p2_y_bot - {2'd0, p2_h};
    wire [9:0] p2_y1 = p2_y_bot;

    // Combinational AABB Hitbox vs. Hurtbox Collision
    wire p1_hits_p2 = p1_atk_active &&
                      (p1_atk_x0 < p2_x1) && (p1_atk_x1 > p2_x) &&
                      (p1_atk_y0 < p2_y1) && (p1_atk_y1 > p2_y0);

    wire p2_hits_p1 = p2_atk_active &&
                      (p2_atk_x0 < p1_x1) && (p2_atk_x1 > p1_x) &&
                      (p2_atk_y0 < p1_y1) && (p2_atk_y1 > p1_y0);

    // Hitstop gates physics & FSM updates on impact for chunky arcade feel
    wire        hitstop_active;
    wire signed [3:0] shake_x, shake_y;
    wire        spark_active, dust_active;
    wire [15:0] spark_rgb, dust_rgb;

    wire combat_tick = frame_tick && (!hitstop_active || any_reset);

    wire p1_dashing, p2_dashing;

    fighter_physics #(
        .INIT_X      (10'd140),
        .INIT_FACING (1'b1)
    ) u_p1_phys (
        .clk          (clk_100mhz),
        .rst_n        (rst_n),
        .frame_tick   (combat_tick),
        .round_reset  (any_reset),
        .char_id      (p1_char),
        .move_left    (p1_left),
        .move_right   (p1_right),
        .jump         (p1_jump),
        .crouch       (p1_crouch),
        .move_lock    (p1_move_lock),
        .is_ko        (p1_state == ST_KO),
        .kb_pulse     (p1_kb_pulse),
        .kb_right     (p1_kb_right),
        .kb_heavy     (p1_kb_heavy),
        .opp_x        (p2_x),
        .opp_y_bottom (p2_y_bot),
        .opp_height   (p2_h),
        .x            (p1_x),
        .y_bottom     (p1_y_bot),
        .height       (p1_h),
        .on_ground    (p1_on_ground),
        .is_crouching (p1_crouching),
        .facing_right (p1_facing),
        .is_dashing   (p1_dashing)
    );

    fighter_physics #(
        .INIT_X      (10'd436),
        .INIT_FACING (1'b0)
    ) u_p2_phys (
        .clk          (clk_100mhz),
        .rst_n        (rst_n),
        .frame_tick   (combat_tick),
        .round_reset  (any_reset),
        .char_id      (p2_char),
        .move_left    (kb_p2_left),
        .move_right   (kb_p2_right),
        .jump         (kb_p2_jump),
        .crouch       (kb_p2_crouch),
        .move_lock    (p2_move_lock),
        .is_ko        (p2_state == ST_KO),
        .kb_pulse     (p2_kb_pulse),
        .kb_right     (p2_kb_right),
        .kb_heavy     (p2_kb_heavy),
        .opp_x        (p1_x),
        .opp_y_bottom (p1_y_bot),
        .opp_height   (p1_h),
        .x            (p2_x),
        .y_bottom     (p2_y_bot),
        .height       (p2_h),
        .on_ground    (p2_on_ground),
        .is_crouching (p2_crouching),
        .facing_right (p2_facing),
        .is_dashing   (p2_dashing)
    );

    fighter_fsm u_p1_fsm (
        .clk            (clk_100mhz),
        .rst_n          (rst_n),
        .frame_tick     (combat_tick),
        .round_reset    (round_reset),
        .match_reset    (match_reset),
        .round_over     (combat_frozen),
        .char_id        (p1_char),
        .opp_char_id    (p2_char),
        .move_left      (p1_left),
        .move_right     (p1_right),
        .attack_btn     (kb_p1_attack),
        .kick_btn       (kb_p1_kick),
        .special_btn    (kb_p1_special),
        .super_btn      (kb_p1_super),
        .x              (p1_x),
        .y_bottom       (p1_y_bot),
        .height         (p1_h),
        .on_ground      (p1_on_ground),
        .is_crouching   (p1_crouching),
        .facing_right   (p1_facing),
        .proj_active_in (p1_proj_on),
        .got_hit_proj   (p2_proj_hit),
        .my_proj_hit    (p1_proj_hit),
        .got_hit        (p2_hits_p1),
        .got_hit_kick   (p2_atk_kick),
        .got_hit_super  (p2_atk_super),
        .my_hit_landed  (p1_hits_p2),
        .state          (p1_state),
        .state_timer    (p1_state_tmr),
        .hp             (p1_hp),
        .super_meter    (p1_super_val),
        .move_lock      (p1_move_lock),
        .kb_pulse       (p1_kb_pulse),
        .kb_right       (p1_kb_right),
        .kb_heavy       (p1_kb_heavy),
        .atk_is_kick    (p1_atk_kick),
        .atk_is_special (p1_atk_spec),
        .atk_is_super   (p1_atk_super),
        .proj_spawn     (p1_proj_spawn),
        .atk_active     (p1_atk_active),
        .atk_box_vis    (p1_atk_vis),
        .atk_x0         (p1_atk_x0),
        .atk_x1         (p1_atk_x1),
        .atk_y0         (p1_atk_y0),
        .atk_y1         (p1_atk_y1),
        .combo_disp     (p1_taken_combo),
        .hit_tog        (p1_hit_tog),
        .blk_tog        (p1_blk_tog)
    );

    fighter_fsm u_p2_fsm (
        .clk            (clk_100mhz),
        .rst_n          (rst_n),
        .frame_tick     (combat_tick),
        .round_reset    (round_reset),
        .match_reset    (match_reset),
        .round_over     (combat_frozen),
        .char_id        (p2_char),
        .opp_char_id    (p1_char),
        .move_left      (kb_p2_left),
        .move_right     (kb_p2_right),
        .attack_btn     (kb_p2_attack),
        .kick_btn       (kb_p2_kick),
        .special_btn    (kb_p2_special),
        .super_btn      (kb_p2_super),
        .x              (p2_x),
        .y_bottom       (p2_y_bot),
        .height         (p2_h),
        .on_ground      (p2_on_ground),
        .is_crouching   (p2_crouching),
        .facing_right   (p2_facing),
        .proj_active_in (p2_proj_on),
        .got_hit_proj   (p1_proj_hit),
        .my_proj_hit    (p2_proj_hit),
        .got_hit        (p1_hits_p2),
        .got_hit_kick   (p1_atk_kick),
        .got_hit_super  (p1_atk_super),
        .my_hit_landed  (p2_hits_p1),
        .state          (p2_state),
        .state_timer    (p2_state_tmr),
        .hp             (p2_hp),
        .super_meter    (p2_super_val),
        .move_lock      (p2_move_lock),
        .kb_pulse       (p2_kb_pulse),
        .kb_right       (p2_kb_right),
        .kb_heavy       (p2_kb_heavy),
        .atk_is_kick    (p2_atk_kick),
        .atk_is_special (p2_atk_spec),
        .atk_is_super   (p2_atk_super),
        .proj_spawn     (p2_proj_spawn),
        .atk_active     (p2_atk_active),
        .atk_box_vis    (p2_atk_vis),
        .atk_x0         (p2_atk_x0),
        .atk_x1         (p2_atk_x1),
        .atk_y0         (p2_atk_y0),
        .atk_y1         (p2_atk_y1),
        .combo_disp     (p2_taken_combo),
        .hit_tog        (p2_hit_tog),
        .blk_tog        (p2_blk_tog)
    );

    wire p1_sel_confirm = kb_p1_attack | kb_p1_super;
    wire p2_sel_confirm = kb_p2_attack | kb_p2_super;
    wire p1_sel_color   = kb_p1_kick   | kb_p1_special;
    wire p2_sel_color   = kb_p2_kick   | kb_p2_special;

    round_manager #(
        .START_IN_SELECT (START_IN_SELECT)
    ) u_round_mgr (
        .clk          (clk_100mhz),
        .rst_n        (rst_n),
        .frame_tick   (frame_tick),
        .p1_hp        (p1_hp),
        .p2_hp        (p2_hp),
        .rematch_btn  (kb_rematch),
        .p1_left      (p1_left),
        .p1_right     (p1_right),
        .p1_up        (p1_jump),
        .p1_down      (p1_crouch),
        .p1_color_btn (p1_sel_color),
        .p1_confirm   (p1_sel_confirm),
        .p2_left      (kb_p2_left),
        .p2_right     (kb_p2_right),
        .p2_up        (kb_p2_jump),
        .p2_down      (kb_p2_crouch),
        .p2_color_btn (p2_sel_color),
        .p2_confirm   (p2_sel_confirm),
        .select_back  (kb_select_back),
        .timer_sec    (timer_sec),
        .round_over   (round_over),
        .is_timeout   (is_timeout),
        .winner       (winner),
        .round_reset  (round_reset),
        .game_mode    (game_mode),
        .round_num    (round_num),
        .p1_wins      (p1_wins),
        .p2_wins      (p2_wins),
        .match_winner (match_winner),
        .p1_char      (p1_char),
        .p2_char      (p2_char),
        .p1_style     (p1_style),
        .p2_style     (p2_style),
        .p1_ready     (p1_ready),
        .p2_ready     (p2_ready),
        .intro_cnt    (intro_cnt),
        .match_reset  (match_reset)
    );

    // 60 Hz frame counter, KO/Super drama timers, dash dust & edge trackers
    reg [5:0] flash_cnt;
    reg       p1_gnd_d1,   p2_gnd_d1;
    reg       p1_dash_d1,  p2_dash_d1;
    reg [4:0] p1_ko_anim,  p2_ko_anim;
    reg       p1_htog_d1,  p1_btog_d1, p2_htog_d1, p2_btog_d1;
    reg       sup_d1,      ko_d1;
    reg [3:0] super_dim_tmr;
    reg [2:0] ko_flash_tmr;

    always @(posedge clk_100mhz or negedge rst_n) begin
        if (!rst_n) begin
            flash_cnt     <= 6'd0;
            p1_gnd_d1     <= 1'b1;
            p2_gnd_d1     <= 1'b1;
            p1_dash_d1    <= 1'b0;
            p2_dash_d1    <= 1'b0;
            p1_ko_anim    <= 5'd0;
            p2_ko_anim    <= 5'd0;
            p1_htog_d1    <= 1'b0;
            p1_btog_d1    <= 1'b0;
            p2_htog_d1    <= 1'b0;
            p2_btog_d1    <= 1'b0;
            sup_d1        <= 1'b0;
            ko_d1         <= 1'b0;
            super_dim_tmr <= 4'd0;
            ko_flash_tmr  <= 3'd0;
        end else if (frame_tick) begin
            flash_cnt   <= flash_cnt + 6'd1;
            p1_gnd_d1   <= p1_on_ground;
            p2_gnd_d1   <= p2_on_ground;
            p1_dash_d1  <= p1_dashing;
            p2_dash_d1  <= p2_dashing;
            p1_htog_d1  <= p1_hit_tog;
            p1_btog_d1  <= p1_blk_tog;
            p2_htog_d1  <= p2_hit_tog;
            p2_btog_d1  <= p2_blk_tog;
            sup_d1      <= p1_atk_super || p2_atk_super;
            ko_d1       <= (p1_state == ST_KO) || (p2_state == ST_KO);

            if (any_reset || (p1_state != ST_KO))
                p1_ko_anim <= 5'd0;
            else if (p1_ko_anim < 5'd24)
                p1_ko_anim <= p1_ko_anim + 5'd1;

            if (any_reset || (p2_state != ST_KO))
                p2_ko_anim <= 5'd0;
            else if (p2_ko_anim < 5'd24)
                p2_ko_anim <= p2_ko_anim + 5'd1;

            if (any_reset) begin
                super_dim_tmr <= 4'd0;
                ko_flash_tmr  <= 3'd0;
            end else begin
                if ((p1_atk_super || p2_atk_super) && !sup_d1)
                    super_dim_tmr <= 4'd14;
                else if (super_dim_tmr != 4'd0)
                    super_dim_tmr <= super_dim_tmr - 4'd1;

                if (((p1_state == ST_KO) || (p2_state == ST_KO)) && !ko_d1)
                    ko_flash_tmr <= 3'd5;
                else if (ko_flash_tmr != 3'd0)
                    ko_flash_tmr <= ko_flash_tmr - 3'd1;
            end
        end
    end

    wire hit_flash = flash_cnt[1]; // ~15 Hz hitstun strobe
    wire ui_flash  = flash_cnt[3]; // ~3.75 Hz super-ready / banner pulse

    // Glitch-free combat impact triggers (fires on combo hits, projectiles & clashes!)
    wire p1_just_hit = (p1_hit_tog != p1_htog_d1);
    wire p2_just_hit = (p2_hit_tog != p2_htog_d1);
    wire p1_just_blk = (p1_blk_tog != p1_btog_d1);
    wire p2_just_blk = (p2_blk_tog != p2_btog_d1);

    wire cfx_trig_hit   = p1_just_hit || p2_just_hit || proj_clash;
    wire cfx_trig_block = p1_just_blk || p2_just_blk;
    wire cfx_trig_heavy = proj_clash ||
                          (p2_just_hit && (p1_atk_kick || p1_atk_super)) ||
                          (p1_just_hit && (p2_atk_kick || p2_atk_super));
    wire cfx_trig_super = (p2_just_hit && (p1_atk_super || (p2_state == ST_KO))) ||
                          (p1_just_hit && (p2_atk_super || (p1_state == ST_KO)));

    // Contact point aligned with clash, projectile, or melee hitbox
    wire [10:0] p1_atky_sum = {1'b0, p1_atk_y0} + {1'b0, p1_atk_y1};
    wire [10:0] p2_atky_sum = {1'b0, p2_atk_y0} + {1'b0, p2_atk_y1};
    wire [9:0]  impact_x = proj_clash ? clash_x :
                           (p2_just_hit || p2_just_blk)
                           ? (p1_proj_on ? p1_proj_x : (p1_facing ? (p2_x + 10'd12) : (p2_x + 10'd52)))
                           : (p2_proj_on ? p2_proj_x : (p2_facing ? (p1_x + 10'd12) : (p1_x + 10'd52)));
    wire [9:0]  impact_y = proj_clash ? clash_y :
                           (p2_just_hit || p2_just_blk)
                           ? (p1_proj_on ? p1_proj_y : p1_atky_sum[10:1])
                           : (p2_proj_on ? p2_proj_y : p2_atky_sum[10:1]);

    wire p1_landed    = p1_on_ground && !p1_gnd_d1;
    wire p2_landed    = p2_on_ground && !p2_gnd_d1;
    wire p1_dash_edge = p1_dashing && !p1_dash_d1;
    wire p2_dash_edge = p2_dashing && !p2_dash_d1;
    wire p1_ko_slam   = (p1_state == ST_KO) && (p1_ko_anim == 5'd16);
    wire p2_ko_slam   = (p2_state == ST_KO) && (p2_ko_anim == 5'd16);
    wire cfx_trig_dust = p1_landed || p2_landed || p1_dash_edge || p2_dash_edge || p1_ko_slam || p2_ko_slam;
    wire [9:0] dust_x  = (p1_landed || p1_dash_edge || p1_ko_slam) ? (p1_x + 10'd32) : (p2_x + 10'd32);

    // Apply decaying screen shake to Layer 2 & Layer 3 (keeps HUD rock-steady!)
    wire signed [10:0] sx_raw = $signed({1'b0, pixel_x}) + $signed({{7{shake_x[3]}}, shake_x});
    wire signed [10:0] sy_raw = $signed({1'b0, pixel_y}) + $signed({{7{shake_y[3]}}, shake_y});
    wire [9:0] scene_x = (sx_raw < 11'sd0)   ? 10'd0   :
                         (sx_raw > 11'sd639) ? 10'd639 : sx_raw[9:0];
    wire [9:0] scene_y = (sy_raw < 11'sd0)   ? 10'd0   :
                         (sy_raw > 11'sd479) ? 10'd479 : sy_raw[9:0];

    combat_fx #(
        .ENABLE_HIT_SPARK (0)
    ) u_combat_fx (
        .clk            (clk_100mhz),
        .rst_n          (rst_n),
        .frame_tick     (frame_tick),
        .pixel_x        (scene_x),
        .pixel_y        (scene_y),
        .trig_hit       (cfx_trig_hit),
        .trig_block     (cfx_trig_block),
        .trig_heavy     (cfx_trig_heavy),
        .trig_super     (cfx_trig_super),
        .impact_x       (impact_x),
        .impact_y       (impact_y),
        .trig_dust      (cfx_trig_dust),
        .dust_x         (dust_x),
        .hitstop_active (hitstop_active),
        .shake_x        (shake_x),
        .shake_y        (shake_y),
        .spark_active   (spark_active),
        .spark_rgb      (spark_rgb),
        .dust_active    (dust_active),
        .dust_rgb       (dust_rgb)
    );

    // -------------------------------------------------------------------------
    // Layer 1: Exact Select Screen BRAM, Dynamic Cursors, UI ROM, HUD & Banners
    // -------------------------------------------------------------------------
    wire [15:0] sel_bg_rgb;

    select_bg_rom #(
        .SEL_MEM_FILE    (SEL_BG_MEM_FILE),
        .SEL_HI_MEM_FILE (SEL_BG_HI_FILE),
        .PAL_MEM_FILE    (SEL_BG_PAL_FILE)
    ) u_select_bg_rom (
        .clk        (clk_100mhz),
        .en         (video_active && (game_mode == GM_SELECT)),
        .pixel_x    (pixel_x),
        .pixel_y    (pixel_y),
        .sel_bg_rgb (sel_bg_rgb)
    );

    wire        ui_active;
    wire [15:0] ui_rgb;

    select_screen u_select_ui (
        .pixel_x       (pixel_x),
        .pixel_y       (pixel_y),
        .game_mode     (game_mode),
        .round_num     (round_num),
        .intro_cnt     (intro_cnt),
        .p1_char       (p1_char),
        .p2_char       (p2_char),
        .p1_style      (p1_style),
        .p2_style      (p2_style),
        .p1_ready      (p1_ready),
        .p2_ready      (p2_ready),
        .p1_wins       (p1_wins),
        .p2_wins       (p2_wins),
        .match_winner  (match_winner),
        .flash_bit     (ui_flash),
        .ui_active     (ui_active),
        .ui_rgb        (ui_rgb)
    );

    wire        ui_art_active;
    wire [15:0] ui_art_rgb;

    ui_art_rom #(
        .UI_MEM_FILE  (UI_MEM_FILE),
        .PAL_MEM_FILE (UI_PAL_FILE)
    ) u_ui_art_rom (
        .clk           (clk_100mhz),
        .rst_n         (rst_n),
        .frame_tick    (frame_tick),
        .anim_cnt      (flash_cnt),
        .pixel_x       (pixel_x),
        .pixel_y       (pixel_y),
        .game_mode     (game_mode),
        .timer_sec     (timer_sec),
        .p1_super      (p1_super_val),
        .p2_super      (p2_super_val),
        .p1_wins       (p1_wins),
        .p2_wins       (p2_wins),
        .p1_combo      (p2_taken_combo), // Hits landed BY P1
        .p2_combo      (p1_taken_combo), // Hits landed BY P2
        .flash_bit     (ui_flash),
        .ui_art_active (ui_art_active),
        .ui_art_rgb    (ui_art_rgb)
    );

    wire        hud_active;
    wire [15:0] hud_rgb;

    hud_renderer u_hud_renderer (
        .clk        (clk_100mhz),
        .rst_n      (rst_n),
        .frame_tick (frame_tick),
        .in_select  (game_mode == GM_SELECT),
        .pixel_x    (pixel_x),
        .pixel_y    (pixel_y),
        .p1_hp      (p1_hp),
        .p2_hp      (p2_hp),
        .p1_super   (p1_super_val),
        .p2_super   (p2_super_val),
        .timer_sec  (timer_sec),
        .round_over (1'b0), // Custom BRAM pixel-art banners rendered by u_banner_rom
        .is_timeout (is_timeout),
        .winner     (winner),
        .p1_wins    (p1_wins),
        .p2_wins    (p2_wins),
        .p1_combo   (p2_taken_combo), // Hits landed BY P1
        .p2_combo   (p1_taken_combo), // Hits landed BY P2
        .flash_bit  (ui_flash),
        .hud_active (hud_active),
        .hud_rgb    (hud_rgb)
    );

    wire        banner_active;
    wire [15:0] banner_rgb;

    banner_rom #(
        .BAN_MEM_FILE (BAN_MEM_FILE),
        .PAL_MEM_FILE (BAN_PAL_MEM_FILE)
    ) u_banner_rom (
        .clk           (clk_100mhz),
        .pixel_x       (pixel_x),
        .pixel_y       (pixel_y),
        .game_mode     (game_mode),
        .round_num     (round_num),
        .intro_cnt     (intro_cnt),
        .round_over    (game_mode == GM_ROUND_END),
        .is_timeout    (is_timeout),
        .winner        (winner),
        .banner_active (banner_active),
        .banner_rgb    (banner_rgb)
    );

    // -------------------------------------------------------------------------
    // Layer 2: BRAM Pixel-Art Sprites, Attack Energy FX & Block Shields
    // -------------------------------------------------------------------------
    localparam [15:0] COL_SHIELD_OUT = 16'hFFFF; // White block shield rim
    localparam [15:0] COL_SHIELD_IN  = 16'h07FF; // Cyan block shield core

    wire [15:0] p1_rom_addr,   p2_rom_addr;
    wire [4:0]  p1_rom_idx,    p2_rom_idx;
    wire        p1_rom_opaque, p2_rom_opaque;
    wire [15:0] p1_rom_rgb,    p2_rom_rgb;

    // 4-Character Dual-Port 5-bit BRAM Roster + 256-entry RGB565 Palette ROM
    roster_rom #(
        .CHAR0_MEM_FILE  (CHAR0_MEM_FILE),
        .CHAR1_MEM_FILE  (CHAR1_MEM_FILE),
        .CHAR2_MEM_FILE  (CHAR2_MEM_FILE),
        .CHAR3_MEM_FILE  (CHAR3_MEM_FILE),
        .ROSTER_PAL_FILE (ROSTER_PAL_FILE)
    ) u_roster_rom (
        .clk         (clk_100mhz),
        .p1_char     (p1_char),
        .p1_pal_bank (p1_style == 2'd1),
        .p1_addr     (p1_rom_addr),
        .p1_idx      (p1_rom_idx),
        .p1_opaque   (p1_rom_opaque),
        .p1_rgb      (p1_rom_rgb),
        .p2_char     (p2_char),
        .p2_pal_bank (p2_style == 2'd1),
        .p2_addr     (p2_rom_addr),
        .p2_idx      (p2_rom_idx),
        .p2_opaque   (p2_rom_opaque),
        .p2_rgb      (p2_rom_rgb)
    );

    wire [15:0] p1_swapped_rgb, p2_swapped_rgb;

    palette_swap u_p1_pal (
        .style   (p1_style),
        .rgb_in  (p1_rom_rgb),
        .rgb_out (p1_swapped_rgb)
    );

    palette_swap u_p2_pal (
        .style   (p2_style),
        .rgb_in  (p2_rom_rgb),
        .rgb_out (p2_swapped_rgb)
    );

    // Position giant 2x (128x256) fighters inside P1/P2 preview cards in GM_SELECT
    wire in_sel_mode   = (game_mode == GM_SELECT);
    wire [9:0] p1_rx   = in_sel_mode ? 10'd38  : p1_x;
    wire [9:0] p1_ry   = in_sel_mode ? 10'd404 : p1_y_bot;
    wire       p1_rfac = in_sel_mode ? 1'b1    : p1_facing;

    wire [9:0] p2_rx   = in_sel_mode ? 10'd473 : p2_x;
    wire [9:0] p2_ry   = in_sel_mode ? 10'd404 : p2_y_bot;
    wire       p2_rfac = in_sel_mode ? 1'b0    : p2_facing;

    wire        p1_spr_active, p2_spr_active;
    wire [15:0] p1_spr_rgb,    p2_spr_rgb;

    sprite_renderer u_p1_sprite (
        .pixel_x        (scene_x),
        .pixel_y        (scene_y),
        .fighter_x      (p1_rx),
        .fighter_y_bot  (p1_ry),
        .scale_2x       (in_sel_mode),
        .facing_right   (p1_rfac),
        .state          (p1_state),
        .state_timer    (p1_state_tmr),
        .atk_is_kick    (p1_atk_kick),
        .atk_is_special (p1_atk_spec),
        .atk_is_super   (p1_atk_super),
        .ko_anim_cnt    (p1_ko_anim),
        .anim_cnt       (flash_cnt[4:0]),
        .hit_flash      (hit_flash),
        .is_dashing     (p1_dashing),
        .rom_addr       (p1_rom_addr),
        .rom_opaque     (p1_rom_opaque),
        .rom_rgb        (p1_swapped_rgb),
        .sprite_active  (p1_spr_active),
        .sprite_rgb     (p1_spr_rgb)
    );

    sprite_renderer u_p2_sprite (
        .pixel_x        (scene_x),
        .pixel_y        (scene_y),
        .fighter_x      (p2_rx),
        .fighter_y_bot  (p2_ry),
        .scale_2x       (in_sel_mode),
        .facing_right   (p2_rfac),
        .state          (p2_state),
        .state_timer    (p2_state_tmr),
        .atk_is_kick    (p2_atk_kick),
        .atk_is_special (p2_atk_spec),
        .atk_is_super   (p2_atk_super),
        .ko_anim_cnt    (p2_ko_anim),
        .anim_cnt       (flash_cnt[4:0]),
        .hit_flash      (hit_flash),
        .is_dashing     (p2_dashing),
        .rom_addr       (p2_rom_addr),
        .rom_opaque     (p2_rom_opaque),
        .rom_rgb        (p2_swapped_rgb),
        .sprite_active  (p2_spr_active),
        .sprite_rgb     (p2_spr_rgb)
    );

    // Pure-RTL Special Fireball Physics & Collision + BRAM Pixel-Art Renderer
    projectile #(
        .ENABLE_PROC_RENDER (0)
    ) u_proj (
        .clk         (clk_100mhz),
        .rst_n       (rst_n),
        .frame_tick  (combat_tick),
        .round_reset (any_reset),
        .round_over  (combat_frozen),
        .pixel_x     (scene_x),
        .pixel_y     (scene_y),
        .anim_cnt    (flash_cnt[4:0]),
        .p1_spawn    (p1_proj_spawn),
        .p1_x        (p1_x),
        .p1_y_bot    (p1_y_bot),
        .p1_facing   (p1_facing),
        .p1_h        (p1_h),
        .p1_style    (p1_style),
        .p2_spawn    (p2_proj_spawn),
        .p2_x        (p2_x),
        .p2_y_bot    (p2_y_bot),
        .p2_facing   (p2_facing),
        .p2_h        (p2_h),
        .p2_style    (p2_style),
        .p1_proj_on  (p1_proj_on),
        .p2_proj_on  (p2_proj_on),
        .p1_proj_hit (p1_proj_hit),
        .p2_proj_hit (p2_proj_hit),
        .proj_clash  (proj_clash),
        .clash_x     (clash_x),
        .clash_y     (clash_y),
        .p1_proj_x   (p1_proj_x),
        .p1_proj_y   (p1_proj_y),
        .p1_proj_dir (p1_proj_dir),
        .p2_proj_x   (p2_proj_x),
        .p2_proj_y   (p2_proj_y),
        .p2_proj_dir (p2_proj_dir),
        .proj_active (proj_active_unused),
        .proj_rgb    (proj_rgb_unused)
    );

    proj_rom #(
        .PROJ_MEM_FILE (PROJ_MEM_FILE),
        .PAL_MEM_FILE  (PROJ_PAL_FILE)
    ) u_proj_rom (
        .clk         (clk_100mhz),
        .pixel_x     (scene_x),
        .pixel_y     (scene_y),
        .anim_cnt    (flash_cnt[4:0]),
        .p1_on       (p1_proj_on),
        .p1_x        (p1_proj_x),
        .p1_y        (p1_proj_y),
        .p1_dir      (p1_proj_dir),
        .p1_style    (p1_style),
        .p2_on       (p2_proj_on),
        .p2_x        (p2_proj_x),
        .p2_y        (p2_proj_y),
        .p2_dir      (p2_proj_dir),
        .p2_style    (p2_style),
        .proj_active (proj_rom_active),
        .proj_rgb    (proj_rom_rgb)
    );

    // Custom BRAM Attack Energy FX (Punch plasma, Kick slash, Super nova)
    wire        fx_active;
    wire [15:0] fx_rgb;

    fx_rom #(
        .FX_MEM_FILE  (FX_MEM_FILE),
        .PAL_MEM_FILE (FX_PAL_MEM_FILE)
    ) u_fx_rom (
        .clk         (clk_100mhz),
        .pixel_x     (scene_x),
        .pixel_y     (scene_y),
        .p1_vis      (p1_atk_vis),
        .p1_is_kick  (p1_atk_kick),
        .p1_is_super (p1_atk_super),
        .p1_facing   (p1_facing),
        .p1_atk_x0   (p1_atk_x0),
        .p1_atk_x1   (p1_atk_x1),
        .p1_atk_y0   (p1_atk_y0),
        .p1_atk_y1   (p1_atk_y1),
        .p2_vis      (p2_atk_vis),
        .p2_is_kick  (p2_atk_kick),
        .p2_is_super (p2_atk_super),
        .p2_facing   (p2_facing),
        .p2_atk_x0   (p2_atk_x0),
        .p2_atk_x1   (p2_atk_x1),
        .p2_atk_y0   (p2_atk_y0),
        .p2_atk_y1   (p2_atk_y1),
        .fx_active   (fx_active),
        .fx_rgb      (fx_rgb)
    );

    // Block shield overlays (8 px bar in front of blocking fighter, pulses on hit_flash)
    wire [9:0] p1_sh_x0 = p1_facing ? p1_x1 : ((p1_x >= 10'd8) ? (p1_x - 10'd8) : 10'd0);
    wire in_p1_shield = (p1_state == ST_BLOCK) &&
                        (scene_x >= p1_sh_x0) && (scene_x < (p1_sh_x0 + 10'd8)) &&
                        (scene_y >= p1_y0)    && (scene_y < p1_y1);
    wire in_p1_sh_edge = in_p1_shield && (
        (scene_x < (p1_sh_x0 + 10'd2)) || (scene_x >= (p1_sh_x0 + 10'd6)) ||
        (scene_y < (p1_y0 + 10'd2))    || (scene_y >= (p1_y1 - 10'd2))
    );

    wire [9:0] p2_sh_x0 = p2_facing ? p2_x1 : ((p2_x >= 10'd8) ? (p2_x - 10'd8) : 10'd0);
    wire in_p2_shield = (p2_state == ST_BLOCK) &&
                        (scene_x >= p2_sh_x0) && (scene_x < (p2_sh_x0 + 10'd8)) &&
                        (scene_y >= p2_y0)    && (scene_y < p2_y1);
    wire in_p2_sh_edge = in_p2_shield && (
        (scene_x < (p2_sh_x0 + 10'd2)) || (scene_x >= (p2_sh_x0 + 10'd6)) ||
        (scene_y < (p2_y0 + 10'd2))    || (scene_y >= (p2_y1 - 10'd2))
    );

    // -------------------------------------------------------------------------
    // Layer 3: Phase 5 BRAM Stage Background (with Skyline Parallax) & Stage FX
    // -------------------------------------------------------------------------
    // Compute subtle +/-8 texel horizontal skyline parallax from fighter midpoint
    wire [10:0] mid_sum      = {1'b0, p1_x} + {1'b0, p2_x};
    wire signed [10:0] mid_delta = $signed({1'b0, mid_sum[10:1]}) - 11'sd288;
    wire signed [4:0]  bg_pan_x  = mid_delta[9:5]; // Divide by 32 -> approx -8..+8

    wire [15:0] bg_rgb;

    bg_rom #(
        .BG_MEM_FILE    (BG_MEM_FILE),
        .BG_HI_MEM_FILE (BG_HI_MEM_FILE),
        .PAL_MEM_FILE   (BG_PAL_MEM_FILE)
    ) u_bg_rom (
        .clk        (clk_100mhz),
        .en         (video_active && (game_mode != GM_SELECT)),
        .pixel_x    (scene_x),
        .pixel_y    (scene_y),
        .parallax_x (bg_pan_x),
        .bg_rgb     (bg_rgb)
    );

    wire        shadow_active;
    wire        aura_active;
    wire [15:0] aura_rgb;
    wire        petal_active;
    wire [15:0] petal_rgb;

    stage_fx u_stage_fx (
        .clk           (clk_100mhz),
        .rst_n         (rst_n),
        .frame_tick    (frame_tick),
        .pixel_x       (scene_x),
        .pixel_y       (scene_y),
        .p1_x          (p1_x),
        .p1_y_bot      (p1_y_bot),
        .p2_x          (p2_x),
        .p2_y_bot      (p2_y_bot),
        .p1_super_max  (p1_super_val >= 8'd100),
        .p2_super_max  (p2_super_val >= 8'd100),
        .flash_bit     (ui_flash),
        .shadow_active (shadow_active),
        .aura_active   (aura_active),
        .aura_rgb      (aura_rgb),
        .petal_active  (petal_active),
        .petal_rgb     (petal_rgb)
    );

    // Translucent darkened floor color for fighter drop-shadows & Super stage dim
    wire [15:0] bg_shadow_rgb = {1'b0, bg_rgb[15:12], 1'b0, bg_rgb[10:6], 1'b0, bg_rgb[4:1]};
    wire        ko_flash_on   = (ko_flash_tmr != 3'd0) && ko_flash_tmr[0];
    wire        sup_dim_on    = (super_dim_tmr != 4'd0);
    wire [15:0] bg_final_rgb  = ko_flash_on ? 16'hFFE8 : (sup_dim_on ? bg_shadow_rgb : bg_rgb);

    // -------------------------------------------------------------------------
    // Combinational-layer 2-cycle alignment for PIX_DIV == 1 (matches 2-cycle
    // BRAM ROM pipeline so all layers stay pixel-aligned in fast Verilator sim;
    // bypassed on hardware PIX_DIV == 5 where BRAMs settle before next pix_ce)
    // -------------------------------------------------------------------------
    wire        ui_act_a, hud_act_a, spk_act_a, dst_act_a, ptl_act_a, shd_act_a, aur_act_a;
    wire        sh1_a, sh1e_a, sh2_a, sh2e_a, hsync_a, vsync_a, vact_a;
    wire [15:0] ui_rgb_a, hud_rgb_a, spk_rgb_a, dst_rgb_a, ptl_rgb_a, aur_rgb_a;

    generate
    if (PIX_DIV == 1) begin : gen_sim_align_2c
        reg        ui_a1, ui_a2, hd_a1, hd_a2, sp_a1, sp_a2, du_a1, du_a2;
        reg        pt_a1, pt_a2, sd_a1, sd_a2, au_a1, au_a2, s1_1, s1_2, s1e_1, s1e_2;
        reg        s2_1, s2_2, s2e_1, s2e_2, hs_1, hs_2, vs_1, vs_2, va_1, va_2;
        reg [15:0] ui_r1, ui_r2, hd_r1, hd_r2, sp_r1, sp_r2, du_r1, du_r2, pt_r1, pt_r2, au_r1, au_r2;

        always @(posedge clk_100mhz or negedge rst_n) begin
            if (!rst_n) begin
                ui_a1 <= 1'b0; ui_a2 <= 1'b0; hd_a1 <= 1'b0; hd_a2 <= 1'b0;
                sp_a1 <= 1'b0; sp_a2 <= 1'b0; du_a1 <= 1'b0; du_a2 <= 1'b0;
                pt_a1 <= 1'b0; pt_a2 <= 1'b0; sd_a1 <= 1'b0; sd_a2 <= 1'b0;
                au_a1 <= 1'b0; au_a2 <= 1'b0;
                s1_1  <= 1'b0; s1_2  <= 1'b0; s1e_1 <= 1'b0; s1e_2 <= 1'b0;
                s2_1  <= 1'b0; s2_2  <= 1'b0; s2e_1 <= 1'b0; s2e_2 <= 1'b0;
                hs_1  <= 1'b1; hs_2  <= 1'b1; vs_1  <= 1'b1; vs_2  <= 1'b1;
                va_1  <= 1'b0; va_2  <= 1'b0;
                ui_r1 <= 16'd0; ui_r2 <= 16'd0; hd_r1 <= 16'd0; hd_r2 <= 16'd0;
                sp_r1 <= 16'd0; sp_r2 <= 16'd0; du_r1 <= 16'd0; du_r2 <= 16'd0;
                pt_r1 <= 16'd0; pt_r2 <= 16'd0; au_r1 <= 16'd0; au_r2 <= 16'd0;
            end else begin
                ui_a1 <= ui_active;     ui_a2 <= ui_a1;
                hd_a1 <= hud_active;    hd_a2 <= hd_a1;
                sp_a1 <= spark_active;  sp_a2 <= sp_a1;
                du_a1 <= dust_active;   du_a2 <= du_a1;
                pt_a1 <= petal_active;  pt_a2 <= pt_a1;
                sd_a1 <= shadow_active; sd_a2 <= sd_a1;
                au_a1 <= aura_active;   au_a2 <= au_a1;
                s1_1  <= in_p1_shield;  s1_2  <= s1_1;
                s1e_1 <= in_p1_sh_edge; s1e_2 <= s1e_1;
                s2_1  <= in_p2_shield;  s2_2  <= s2_1;
                s2e_1 <= in_p2_sh_edge; s2e_2 <= s2e_1;
                hs_1  <= hsync_raw;     hs_2  <= hs_1;
                vs_1  <= vsync_raw;     vs_2  <= vs_1;
                va_1  <= video_active;  va_2  <= va_1;
                ui_r1 <= ui_rgb;        ui_r2 <= ui_r1;
                hd_r1 <= hud_rgb;       hd_r2 <= hd_r1;
                sp_r1 <= spark_rgb;     sp_r2 <= sp_r1;
                du_r1 <= dust_rgb;      du_r2 <= du_r1;
                pt_r1 <= petal_rgb;     pt_r2 <= pt_r1;
                au_r1 <= aura_rgb;      au_r2 <= au_r1;
            end
        end

        assign ui_act_a  = ui_a2;  assign ui_rgb_a  = ui_r2;
        assign hud_act_a = hd_a2;  assign hud_rgb_a = hd_r2;
        assign spk_act_a = sp_a2;  assign spk_rgb_a = sp_r2;
        assign dst_act_a = du_a2;  assign dst_rgb_a = du_r2;
        assign ptl_act_a = pt_a2;  assign ptl_rgb_a = pt_r2;
        assign shd_act_a = sd_a2;
        assign aur_act_a = au_a2;  assign aur_rgb_a = au_r2;
        assign sh1_a     = s1_2;   assign sh1e_a    = s1e_2;
        assign sh2_a     = s2_2;   assign sh2e_a    = s2e_2;
        assign hsync_a   = hs_2;   assign vsync_a   = vs_2;   assign vact_a = va_2;
    end else begin : gen_hw_direct
        assign ui_act_a  = ui_active;     assign ui_rgb_a  = ui_rgb;
        assign hud_act_a = hud_active;    assign hud_rgb_a = hud_rgb;
        assign spk_act_a = spark_active;  assign spk_rgb_a = spark_rgb;
        assign dst_act_a = dust_active;   assign dst_rgb_a = dust_rgb;
        assign ptl_act_a = petal_active;  assign ptl_rgb_a = petal_rgb;
        assign shd_act_a = shadow_active;
        assign aur_act_a = aura_active;   assign aur_rgb_a = aura_rgb;
        assign sh1_a     = in_p1_shield;  assign sh1e_a    = in_p1_sh_edge;
        assign sh2_a     = in_p2_shield;  assign sh2e_a    = in_p2_sh_edge;
        assign hsync_a   = hsync_raw;     assign vsync_a   = vsync_raw; assign vact_a = video_active;
    end
    endgenerate

    // -------------------------------------------------------------------------
    // Multi-Layer Priority Compositor
    // -------------------------------------------------------------------------
    reg [15:0] comp_rgb;

    always @(*) begin
        if (in_sel_mode) begin
            if (ui_act_a)
                comp_rgb = ui_rgb_a;
            else if (p1_spr_active)
                comp_rgb = p1_spr_rgb;
            else if (p2_spr_active)
                comp_rgb = p2_spr_rgb;
            else
                comp_rgb = sel_bg_rgb;
        end else if (ui_act_a) begin
            comp_rgb = ui_rgb_a;
        end else if (banner_active) begin
            comp_rgb = banner_rgb;
        end else if (hud_act_a) begin
            comp_rgb = hud_rgb_a;
        end else if (ui_art_active) begin
            comp_rgb = ui_art_rgb;
        end else if (spk_act_a) begin
            comp_rgb = spk_rgb_a;
        end else if (proj_rom_active) begin
            comp_rgb = proj_rom_rgb;
        end else if (fx_active) begin
            comp_rgb = fx_rgb;
        end else if (sh1_a) begin
            comp_rgb = (sh1e_a || hit_flash) ? COL_SHIELD_OUT : COL_SHIELD_IN;
        end else if (sh2_a) begin
            comp_rgb = (sh2e_a || hit_flash) ? COL_SHIELD_OUT : COL_SHIELD_IN;
        end else if (p1_spr_active) begin
            comp_rgb = p1_spr_rgb;
        end else if (p2_spr_active) begin
            comp_rgb = p2_spr_rgb;
        end else if (dst_act_a) begin
            comp_rgb = dst_rgb_a;
        end else if (ptl_act_a) begin
            comp_rgb = ptl_rgb_a;
        end else if (aur_act_a) begin
            comp_rgb = aur_rgb_a;
        end else if (shd_act_a) begin
            comp_rgb = bg_shadow_rgb;
        end else begin
            comp_rgb = bg_final_rgb;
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
            hsync <= hsync_a;
            vsync <= vsync_a;
            if (vact_a) begin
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
