// =============================================================================
// Module: keyboard_decoder
// Description:
//   PS/2 Set-2 Make/Break scancode decoder for 2-player fighting game controls.
//   Supports simultaneous key presses (multi-key rollover), break prefix (0xF0),
//   and extended prefix (0xE0) for arrow keys.
//
//   Key Map:
//     Player 1: A (left), D (right), W (jump), S (crouch), F (attack)
//     Player 2: Left Arrow, Right Arrow, Up Arrow, Down Arrow, J (attack)
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module keyboard_decoder (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx_done,
    input  wire [7:0] rx_data,
    // Player 1 live held-key outputs
    output reg        p1_left,
    output reg        p1_right,
    output reg        p1_jump,
    output reg        p1_crouch,
    output reg        p1_attack,
    output reg        p1_kick,
    output reg        p1_special,
    output reg        p1_super,
    // Player 2 live held-key outputs
    output reg        p2_left,
    output reg        p2_right,
    output reg        p2_jump,
    output reg        p2_crouch,
    output wire       p2_attack,
    output wire       p2_kick,
    output wire       p2_special,
    output wire       p2_super,
    // Round & mode control
    output reg        rematch,
    output wire       select_back
);

    // PS/2 Set-2 Prefixes
    localparam [7:0] CODE_BREAK    = 8'hF0;
    localparam [7:0] CODE_EXTENDED = 8'hE0;

    // Player 1 Scancodes (Standard)
    localparam [7:0] KEY_A = 8'h1C;
    localparam [7:0] KEY_D = 8'h23;
    localparam [7:0] KEY_W = 8'h1D;
    localparam [7:0] KEY_S = 8'h1B;
    localparam [7:0] KEY_F = 8'h2B; // P1 Punch
    localparam [7:0] KEY_H = 8'h33; // P1 Kick
    localparam [7:0] KEY_R = 8'h2D; // P1 Special (Fireball)
    localparam [7:0] KEY_G = 8'h34; // P1 Super

    // Player 2 Scancodes (Arrows + Numpad 1/3/./5/9/0 near arrows, plus J/L/I/K fallback)
    localparam [7:0] KEY_LEFT  = 8'h6B;
    localparam [7:0] KEY_RIGHT = 8'h74;
    localparam [7:0] KEY_UP    = 8'h75;
    localparam [7:0] KEY_DOWN  = 8'h72;
    localparam [7:0] KEY_KP1   = 8'h69; // Numpad 1 (P2 Punch)
    localparam [7:0] KEY_KP3   = 8'h7A; // Numpad 3 (P2 Kick)
    localparam [7:0] KEY_KPDOT = 8'h71; // Numpad . (P2 Kick)
    localparam [7:0] KEY_KP5   = 8'h73; // Numpad 5 (P2 Special / Fireball)
    localparam [7:0] KEY_KP9   = 8'h7D; // Numpad 9 (P2 Special / Fireball)
    localparam [7:0] KEY_KP0   = 8'h70; // Numpad 0 (P2 Super)
    localparam [7:0] KEY_J     = 8'h3B; // J fallback (P2 Punch)
    localparam [7:0] KEY_L     = 8'h4B; // L fallback (P2 Kick)
    localparam [7:0] KEY_I     = 8'h43; // I fallback (P2 Special / Fireball)
    localparam [7:0] KEY_K     = 8'h42; // K fallback (P2 Super)

    // Round Rematch / Character Select Return
    localparam [7:0] KEY_SPACE = 8'h29;
    localparam [7:0] KEY_ENTER = 8'h5A;
    localparam [7:0] KEY_TAB   = 8'h0D;
    localparam [7:0] KEY_BS    = 8'h66;

    reg is_break;
    reg is_ext;
    reg p2_atk_kp1, p2_atk_j;
    reg p2_kick_kp3, p2_kick_dot, p2_kick_l;
    reg p2_spec_kp5, p2_spec_kp9, p2_spec_i;
    reg p2_sup_kp0, p2_sup_k;
    reg sb_tab, sb_bs;

    assign p2_attack   = p2_atk_kp1  | p2_atk_j;
    assign p2_kick     = p2_kick_kp3 | p2_kick_dot | p2_kick_l;
    assign p2_special  = p2_spec_kp5 | p2_spec_kp9 | p2_spec_i;
    assign p2_super    = p2_sup_kp0  | p2_sup_k;
    assign select_back = sb_tab      | sb_bs;

    wire key_state = ~is_break; // 1 = pressed (make), 0 = released (break)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            is_break    <= 1'b0;
            is_ext      <= 1'b0;
            p1_left     <= 1'b0;
            p1_right    <= 1'b0;
            p1_jump     <= 1'b0;
            p1_crouch   <= 1'b0;
            p1_attack   <= 1'b0;
            p1_kick     <= 1'b0;
            p1_special  <= 1'b0;
            p1_super    <= 1'b0;
            p2_left     <= 1'b0;
            p2_right    <= 1'b0;
            p2_jump     <= 1'b0;
            p2_crouch   <= 1'b0;
            p2_atk_kp1  <= 1'b0;
            p2_atk_j    <= 1'b0;
            p2_kick_kp3 <= 1'b0;
            p2_kick_dot <= 1'b0;
            p2_kick_l   <= 1'b0;
            p2_spec_kp5 <= 1'b0;
            p2_spec_kp9 <= 1'b0;
            p2_spec_i   <= 1'b0;
            p2_sup_kp0  <= 1'b0;
            p2_sup_k    <= 1'b0;
            rematch     <= 1'b0;
            sb_tab      <= 1'b0;
            sb_bs       <= 1'b0;
        end else if (rx_done) begin
            if (rx_data == CODE_EXTENDED) begin
                is_ext <= 1'b1;
            end else if (rx_data == CODE_BREAK) begin
                is_break <= 1'b1;
            end else begin
                // Match arrow keys and Numpad combat keys regardless of E0
                // prefix so they work with NumLock ON or OFF.
                if (is_ext) begin
                    case (rx_data)
                        KEY_LEFT:  p2_left     <= key_state;
                        KEY_RIGHT: p2_right    <= key_state;
                        KEY_UP:    p2_jump     <= key_state;
                        KEY_DOWN:  p2_crouch   <= key_state;
                        KEY_KP1:   p2_atk_kp1  <= key_state;
                        KEY_KP3:   p2_kick_kp3 <= key_state;
                        KEY_KPDOT: p2_kick_dot <= key_state;
                        KEY_KP5:   p2_spec_kp5 <= key_state;
                        KEY_KP9:   p2_spec_kp9 <= key_state;
                        KEY_KP0:   p2_sup_kp0  <= key_state;
                        KEY_ENTER: rematch     <= key_state;
                        default: ;
                    endcase
                end else begin
                    case (rx_data)
                        KEY_A:     p1_left     <= key_state;
                        KEY_D:     p1_right    <= key_state;
                        KEY_W:     p1_jump     <= key_state;
                        KEY_S:     p1_crouch   <= key_state;
                        KEY_F:     p1_attack   <= key_state;
                        KEY_H:     p1_kick     <= key_state;
                        KEY_R:     p1_special  <= key_state;
                        KEY_G:     p1_super    <= key_state;
                        KEY_J:     p2_atk_j    <= key_state;
                        KEY_L:     p2_kick_l   <= key_state;
                        KEY_I:     p2_spec_i   <= key_state;
                        KEY_K:     p2_sup_k    <= key_state;
                        KEY_KP1:   p2_atk_kp1  <= key_state;
                        KEY_KP3:   p2_kick_kp3 <= key_state;
                        KEY_KPDOT: p2_kick_dot <= key_state;
                        KEY_KP5:   p2_spec_kp5 <= key_state;
                        KEY_KP9:   p2_spec_kp9 <= key_state;
                        KEY_KP0:   p2_sup_kp0  <= key_state;
                        KEY_LEFT:  p2_left     <= key_state;
                        KEY_RIGHT: p2_right    <= key_state;
                        KEY_UP:    p2_jump     <= key_state;
                        KEY_DOWN:  p2_crouch   <= key_state;
                        KEY_SPACE: rematch     <= key_state;
                        KEY_ENTER: rematch     <= key_state;
                        KEY_TAB:   sb_tab      <= key_state;
                        KEY_BS:    sb_bs       <= key_state;
                        default: ;
                    endcase
                end
                // Clear prefixes after processing the scancode
                is_break <= 1'b0;
                is_ext   <= 1'b0;
            end
        end
    end

endmodule
