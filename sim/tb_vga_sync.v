// =============================================================================
// Testbench: tb_vga_sync
// Description:
//   Self-checking unit testbench for vga_sync (640x480 @ 60 Hz with 25 MHz
//   pix_ce on 125 MHz clock). Verifies HSYNC/VSYNC polarity & widths, exact
//   307,200 active pixels per frame, and single-cycle frame_tick timing.
// =============================================================================

`timescale 1ns / 1ps

module tb_vga_sync;

    reg        clk;
    reg        rst_n;
    reg  [2:0] div_cnt;
    reg        pix_ce;

    wire       hsync;
    wire       vsync;
    wire       video_active;
    wire [9:0] pixel_x;
    wire [9:0] pixel_y;
    wire       frame_tick;

    vga_sync dut (
        .clk          (clk),
        .pix_ce       (pix_ce),
        .rst_n        (rst_n),
        .hsync        (hsync),
        .vsync        (vsync),
        .video_active (video_active),
        .pixel_x      (pixel_x),
        .pixel_y      (pixel_y),
        .frame_tick   (frame_tick)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk; // 125 MHz
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_cnt <= 3'd0;
            pix_ce  <= 1'b0;
        end else if (div_cnt == 3'd4) begin
            div_cnt <= 3'd0;
            pix_ce  <= 1'b1;
        end else begin
            div_cnt <= div_cnt + 3'd1;
            pix_ce  <= 1'b0;
        end
    end

    integer active_px;
    integer hsync_low_line0;
    integer vsync_low_px;
    integer frame_ticks;
    integer errors;
    integer total_px;

    initial begin
        rst_n           = 1'b0;
        active_px       = 0;
        hsync_low_line0 = 0;
        vsync_low_px    = 0;
        frame_ticks     = 0;
        errors          = 0;
        total_px        = 0;

        #32;
        rst_n = 1'b1;

        // Run for 1 complete frame = 800 * 525 = 420,000 pixel ticks
        while (total_px < 420000) begin
            @(posedge clk);
            if (pix_ce) begin
                if (video_active)
                    active_px = active_px + 1;
                if ((pixel_y == 10'd0) && !hsync)
                    hsync_low_line0 = hsync_low_line0 + 1;
                if (!vsync)
                    vsync_low_px = vsync_low_px + 1;
                if (frame_tick) begin
                    frame_ticks = frame_ticks + 1;
                    if ((pixel_x != 10'd0) || (pixel_y != 10'd480)) begin
                        $display("FAIL: frame_tick at wrong coords (%0d, %0d)", pixel_x, pixel_y);
                        errors = errors + 1;
                    end
                end
                total_px = total_px + 1;
            end
        end

        if (active_px != 307200) begin
            $display("FAIL: expected 307200 active pixels, got %0d", active_px);
            errors = errors + 1;
        end
        if (hsync_low_line0 != 96) begin
            $display("FAIL: expected HSYNC width 96 px on line 0, got %0d", hsync_low_line0);
            errors = errors + 1;
        end
        if (vsync_low_px != (2 * 800)) begin
            $display("FAIL: expected VSYNC width 1600 px (2 lines), got %0d", vsync_low_px);
            errors = errors + 1;
        end
        if (frame_ticks != 1) begin
            $display("FAIL: expected 1 frame_tick per frame, got %0d", frame_ticks);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_vga_sync] PASS: 800x525 timing, 307200 active px, HSYNC=96, VSYNC=2 lines, frame_tick=1");
        else
            $display("[tb_vga_sync] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
