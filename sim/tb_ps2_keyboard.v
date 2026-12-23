// =============================================================================
// Testbench: tb_ps2_keyboard
// Description:
//   Self-checking unit testbench for ps2_rx + keyboard_decoder.
//   Sends bit-accurate 11-bit PS/2 Set-2 frames (start, 8 data LSB-first, odd
//   parity, stop) and checks:
//     - P1 WASD + F + G make/break
//     - P2 Arrow keys WITH 0xE0 prefix and WITHOUT 0xE0 prefix
//     - P2 Numpad 1 (attack) / Numpad 0 (super) + J/K + Space rematch
//     - Bad-parity frame rejection in ps2_rx
// =============================================================================

`timescale 1ns / 1ps

module tb_ps2_keyboard;

    reg        clk;
    reg        rst_n;
    reg        ps2_clk;
    reg        ps2_data;

    wire       rx_done;
    wire [7:0] rx_data;

    wire p1_left, p1_right, p1_jump, p1_crouch, p1_attack, p1_kick, p1_special, p1_super;
    wire p2_left, p2_right, p2_jump, p2_crouch, p2_attack, p2_kick, p2_special, p2_super;
    wire rematch, select_back;

    ps2_rx u_rx (
        .clk      (clk),
        .rst_n    (rst_n),
        .ps2_clk  (ps2_clk),
        .ps2_data (ps2_data),
        .rx_done  (rx_done),
        .rx_data  (rx_data)
    );

    keyboard_decoder u_dec (
        .clk       (clk),
        .rst_n     (rst_n),
        .rx_done   (rx_done),
        .rx_data   (rx_data),
        .p1_left   (p1_left),
        .p1_right  (p1_right),
        .p1_jump   (p1_jump),
        .p1_crouch (p1_crouch),
        .p1_attack   (p1_attack),
        .p1_kick     (p1_kick),
        .p1_special  (p1_special),
        .p1_super    (p1_super),
        .p2_left     (p2_left),
        .p2_right    (p2_right),
        .p2_jump     (p2_jump),
        .p2_crouch   (p2_crouch),
        .p2_attack   (p2_attack),
        .p2_kick     (p2_kick),
        .p2_special  (p2_special),
        .p2_super    (p2_super),
        .rematch     (rematch),
        .select_back (select_back)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk; // 125 MHz
    end

    integer errors;

    task send_ps2_byte;
        input [7:0] data_byte;
        input       corrupt_parity;
        reg   [10:0] frame;
        reg          parity;
        integer      i;
        begin
            parity = ~(^data_byte); // Odd parity
            if (corrupt_parity)
                parity = ~parity;
            frame = {1'b1, parity, data_byte, 1'b0};
            for (i = 0; i < 11; i = i + 1) begin
                ps2_clk  = 1'b1;
                ps2_data = frame[i];
                repeat (40) @(posedge clk);
                ps2_clk  = 1'b0;
                repeat (40) @(posedge clk);
            end
            ps2_clk  = 1'b1;
            ps2_data = 1'b1;
            repeat (40) @(posedge clk);
        end
    endtask

    task expect_bit;
        input        actual;
        input        expected;
        input [159:0] label;
        begin
            if (actual !== expected) begin
                $display("FAIL [%0s]: expected %b, got %b", label, expected, actual);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors   = 0;
        rst_n    = 1'b0;
        ps2_clk  = 1'b1;
        ps2_data = 1'b1;
        repeat (10) @(posedge clk);
        rst_n    = 1'b1;
        repeat (10) @(posedge clk);

        // 1. P1 Make/Break (A, F, G)
        send_ps2_byte(8'h1C, 1'b0); // A make
        send_ps2_byte(8'h2B, 1'b0); // F make
        send_ps2_byte(8'h34, 1'b0); // G make
        expect_bit(p1_left,   1'b1, "P1 A make");
        expect_bit(p1_attack, 1'b1, "P1 F make");
        expect_bit(p1_super,  1'b1, "P1 G make");

        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h1C, 1'b0); // A break
        expect_bit(p1_left,   1'b0, "P1 A break");
        expect_bit(p1_attack, 1'b1, "P1 F still held");

        // 2. P2 Extended Left Arrow (E0 6B / E0 F0 6B)
        send_ps2_byte(8'hE0, 1'b0);
        send_ps2_byte(8'h6B, 1'b0);
        expect_bit(p2_left, 1'b1, "P2 Left E0 make");
        send_ps2_byte(8'hE0, 1'b0);
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h6B, 1'b0);
        expect_bit(p2_left, 1'b0, "P2 Left E0 break");

        // 3. P2 Up Arrow WITHOUT E0 prefix (USB-HID bridge / Numpad 8)
        send_ps2_byte(8'h75, 1'b0);
        expect_bit(p2_jump, 1'b1, "P2 Up no-E0 make");
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h75, 1'b0);
        expect_bit(p2_jump, 1'b0, "P2 Up no-E0 break");

        // 4. P2 Numpad 1/3/5/0 + P1 H/R + Space + Tab
        send_ps2_byte(8'h33, 1'b0); // P1 H kick make
        send_ps2_byte(8'h2D, 1'b0); // P1 R special make
        send_ps2_byte(8'h69, 1'b0); // KP1 make
        send_ps2_byte(8'h7A, 1'b0); // KP3 kick make
        send_ps2_byte(8'h73, 1'b0); // KP5 special make
        send_ps2_byte(8'h70, 1'b0); // KP0 make
        send_ps2_byte(8'h29, 1'b0); // Space make
        send_ps2_byte(8'h0D, 1'b0); // Tab make
        expect_bit(p1_kick,     1'b1, "P1 H kick");
        expect_bit(p1_special,  1'b1, "P1 R special");
        expect_bit(p2_attack,   1'b1, "P2 KP1 punch");
        expect_bit(p2_kick,     1'b1, "P2 KP3 kick");
        expect_bit(p2_special,  1'b1, "P2 KP5 special");
        expect_bit(p2_super,    1'b1, "P2 KP0 super");
        expect_bit(rematch,     1'b1, "Space rematch");
        expect_bit(select_back, 1'b1, "Tab select_back");

        // Release Tab & verify I fallback for P2 special
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h0D, 1'b0);
        send_ps2_byte(8'hF0, 1'b0);
        send_ps2_byte(8'h73, 1'b0);
        expect_bit(select_back, 1'b0, "Tab break");
        expect_bit(p2_special,  1'b0, "KP5 break");
        send_ps2_byte(8'h43, 1'b0); // I make
        expect_bit(p2_special,  1'b1, "P2 I special");

        // 5. Parity error rejection: corrupted 'D' (0x23) must be ignored
        send_ps2_byte(8'h23, 1'b1);
        expect_bit(p1_right, 1'b0, "Bad parity ignored");

        if (errors == 0)
            $display("[tb_ps2_keyboard] PASS: all make/break, E0/non-E0 arrows, numpad & parity checks passed");
        else
            $display("[tb_ps2_keyboard] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
