// =============================================================================
// Module: ps2_rx
// Description:
//   Synthesizable PS/2 serial receiver (Verilog-2001) operating on the 125 MHz
//   system clock domain.
//   - 2-FF metastability synchronizer + 4-sample glitch filter on ps2_clk
//   - Captures 11-bit PS/2 frames on falling edge of ps2_clk:
//       [0] start(0), [8:1] data(LSB first), [9] odd parity, [10] stop(1)
//   - Validates start, stop, and odd parity before pulsing rx_done for 1 cycle
//   - Watchdog timeout (~2 ms) resets bit counter if a frame is interrupted
// Target: NI/Digilent DSDB (Xilinx Zynq-7020, xc7z020clg484-1)
// Standard: Synthesizable Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module ps2_rx (
    input  wire       clk,       // 125 MHz system clock
    input  wire       rst_n,     // Active-low async reset
    input  wire       ps2_clk,   // PS/2 clock line (idle HIGH)
    input  wire       ps2_data,  // PS/2 data line
    output reg        rx_done,   // 1-clock pulse when valid byte received
    output reg  [7:0] rx_data    // Received scancode byte
);

    // ~2 ms watchdog timeout at 125 MHz (250,000 cycles)
    localparam [17:0] TIMEOUT_MAX = 18'd250000;

    // -------------------------------------------------------------------------
    // 2-FF Synchronizers for asynchronous PS/2 inputs
    // -------------------------------------------------------------------------
    reg [1:0] clk_sync;
    reg [1:0] data_sync;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_sync  <= 2'b11;
            data_sync <= 2'b11;
        end else begin
            clk_sync  <= {clk_sync[0],  ps2_clk};
            data_sync <= {data_sync[0], ps2_data};
        end
    end

    // -------------------------------------------------------------------------
    // Glitch filter on ps2_clk (requires 16 consecutive identical samples =
    // 128 ns at 125 MHz to reject open-drain ringing on hardware PS/2 lines)
    // -------------------------------------------------------------------------
    reg [15:0] clk_filter;
    reg        clk_clean;
    reg        clk_clean_d1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_filter   <= 16'hFFFF;
            clk_clean    <= 1'b1;
            clk_clean_d1 <= 1'b1;
        end else begin
            clk_filter   <= {clk_filter[14:0], clk_sync[1]};
            clk_clean_d1 <= clk_clean;
            if (clk_filter == 16'hFFFF) begin
                clk_clean <= 1'b1;
            end else if (clk_filter == 16'h0000) begin
                clk_clean <= 1'b0;
            end
        end
    end

    wire ps2_clk_fall = clk_clean_d1 & ~clk_clean;

    // -------------------------------------------------------------------------
    // 11-bit Shift Register & Frame Validator
    // -------------------------------------------------------------------------
    reg [3:0]  bit_cnt;
    reg [10:0] shift_reg;
    reg [17:0] timeout_cnt;

    wire [10:0] next_shift = {data_sync[1], shift_reg[10:1]};
    wire        start_ok   = (next_shift[0] == 1'b0);
    wire        stop_ok    = (next_shift[10] == 1'b1);
    // PS/2 uses odd parity over the 8 data bits + 1 parity bit
    wire        parity_ok  = (^next_shift[9:1]) == 1'b1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bit_cnt     <= 4'd0;
            shift_reg   <= 11'h7FF;
            timeout_cnt <= 18'd0;
            rx_done     <= 1'b0;
            rx_data     <= 8'h00;
        end else begin
            rx_done <= 1'b0;

            if (ps2_clk_fall) begin
                timeout_cnt <= 18'd0;
                shift_reg   <= next_shift;

                if (bit_cnt == 4'd10) begin
                    bit_cnt <= 4'd0;
                    if (start_ok && stop_ok && parity_ok) begin
                        rx_data <= next_shift[8:1];
                        rx_done <= 1'b1;
                    end
                end else begin
                    bit_cnt <= bit_cnt + 4'd1;
                end
            end else if (bit_cnt != 4'd0) begin
                if (timeout_cnt == TIMEOUT_MAX) begin
                    bit_cnt     <= 4'd0;
                    timeout_cnt <= 18'd0;
                end else begin
                    timeout_cnt <= timeout_cnt + 18'd1;
                end
            end
        end
    end

endmodule
