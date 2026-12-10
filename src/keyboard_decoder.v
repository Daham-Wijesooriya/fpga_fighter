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
    output reg        p1_super,
    // Player 2 live held-key outputs
    output reg        p2_left,
    output reg        p2_right,
    output reg        p2_jump,
    output reg        p2_crouch,
    output wire       p2_attack,
    output wire       p2_super,
    // Round control
    output reg        rematch
);

    // PS/2 Set-2 Prefixes
    localparam [7:0] CODE_BREAK    = 8'hF0;
    localparam [7:0] CODE_EXTENDED = 8'hE0;

    // Player 1 Scancodes (Standard)
    localparam [7:0] KEY_A = 8'h1C;
    localparam [7:0] KEY_D = 8'h23;
    localparam [7:0] KEY_W = 8'h1D;
    localparam [7:0] KEY_S = 8'h1B;
    localparam [7:0] KEY_F = 8'h2B;
    localparam [7:0] KEY_G = 8'h34;

    // Player 2 Scancodes (Arrows + Numpad 1/0 near arrows, plus J/K fallback)
    localparam [7:0] KEY_LEFT  = 8'h6B;
    localparam [7:0] KEY_RIGHT = 8'h74;
    localparam [7:0] KEY_UP    = 8'h75;
    localparam [7:0] KEY_DOWN  = 8'h72;
    localparam [7:0] KEY_KP1   = 8'h69; // Numpad 1 (P2 Attack)
    localparam [7:0] KEY_KP0   = 8'h70; // Numpad 0 (P2 Super)
    localparam [7:0] KEY_J     = 8'h3B; // J fallback (P2 Attack)
    localparam [7:0] KEY_K     = 8'h42; // K fallback (P2 Super)

    // Round Rematch (Space or Enter)
    localparam [7:0] KEY_SPACE = 8'h29;
    localparam [7:0] KEY_ENTER = 8'h5A;

    reg is_break;
    reg is_ext;
    reg p2_atk_kp1, p2_atk_j;
    reg p2_sup_kp0, p2_sup_k;

    assign p2_attack = p2_atk_kp1 | p2_atk_j;
    assign p2_super  = p2_sup_kp0 | p2_sup_k;

    wire key_state = ~is_break; // 1 = pressed (make), 0 = released (break)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            is_break   <= 1'b0;
            is_ext     <= 1'b0;
            p1_left    <= 1'b0;
            p1_right   <= 1'b0;
            p1_jump    <= 1'b0;
            p1_crouch  <= 1'b0;
            p1_attack  <= 1'b0;
            p1_super   <= 1'b0;
            p2_left    <= 1'b0;
            p2_right   <= 1'b0;
            p2_jump    <= 1'b0;
            p2_crouch  <= 1'b0;
            p2_atk_kp1 <= 1'b0;
            p2_atk_j   <= 1'b0;
            p2_sup_kp0 <= 1'b0;
            p2_sup_k   <= 1'b0;
            rematch    <= 1'b0;
        end else if (rx_done) begin
            if (rx_data == CODE_EXTENDED) begin
                is_ext <= 1'b1;
            end else if (rx_data == CODE_BREAK) begin
                is_break <= 1'b1;
            end else begin
                // Match arrow keys (6B/74/75/72) and Numpad 1/0 (69/70)
                // regardless of E0 prefix so they work with NumLock ON or OFF
                // and across USB-HID-to-PS/2 bridges.
                if (is_ext) begin
                    case (rx_data)
                        KEY_LEFT:  p2_left    <= key_state;
                        KEY_RIGHT: p2_right   <= key_state;
                        KEY_UP:    p2_jump    <= key_state;
                        KEY_DOWN:  p2_crouch  <= key_state;
                        KEY_KP1:   p2_atk_kp1 <= key_state;
                        KEY_KP0:   p2_sup_kp0 <= key_state;
                        KEY_ENTER: rematch    <= key_state;
                        default: ;
                    endcase
                end else begin
                    case (rx_data)
                        KEY_A:     p1_left    <= key_state;
                        KEY_D:     p1_right   <= key_state;
                        KEY_W:     p1_jump    <= key_state;
                        KEY_S:     p1_crouch  <= key_state;
                        KEY_F:     p1_attack  <= key_state;
                        KEY_G:     p1_super   <= key_state;
                        KEY_J:     p2_atk_j   <= key_state;
                        KEY_K:     p2_sup_k   <= key_state;
                        KEY_KP1:   p2_atk_kp1 <= key_state;
                        KEY_KP0:   p2_sup_kp0 <= key_state;
                        KEY_LEFT:  p2_left    <= key_state;
                        KEY_RIGHT: p2_right   <= key_state;
                        KEY_UP:    p2_jump    <= key_state;
                        KEY_DOWN:  p2_crouch  <= key_state;
                        KEY_SPACE: rematch    <= key_state;
                        KEY_ENTER: rematch    <= key_state;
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
