// =============================================================================
// Testbench: tb_combat_fx
// Description:
//   Self-checking unit testbench for Phase 6 combat_fx.
//   Verifies hitstop duration, screen shake activation & decay, starburst
//   hit-spark and cyan block-spark rendering, and landing dust puffs.
// =============================================================================

`timescale 1ns / 1ps

module tb_combat_fx;

    reg        clk, rst_n, frame_tick;
    reg  [9:0] pixel_x, pixel_y;
    reg        trig_hit, trig_block, trig_heavy, trig_super;
    reg  [9:0] impact_x, impact_y;
    reg        trig_dust;
    reg  [9:0] dust_x;

    wire       hitstop_active;
    wire signed [3:0] shake_x, shake_y;
    wire       spark_active, dust_active;
    wire [15:0] spark_rgb, dust_rgb;

    combat_fx dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .frame_tick     (frame_tick),
        .pixel_x        (pixel_x),
        .pixel_y        (pixel_y),
        .trig_hit       (trig_hit),
        .trig_block     (trig_block),
        .trig_heavy     (trig_heavy),
        .trig_super     (trig_super),
        .impact_x       (impact_x),
        .impact_y       (impact_y),
        .trig_dust      (trig_dust),
        .dust_x         (dust_x),
        .hitstop_active (hitstop_active),
        .shake_x        (shake_x),
        .shake_y        (shake_y),
        .spark_active   (spark_active),
        .spark_rgb      (spark_rgb),
        .dust_active    (dust_active),
        .dust_rgb       (dust_rgb)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors;

    task step_frames;
        input integer n;
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) begin
                @(negedge clk);
                frame_tick = 1'b1;
                @(posedge clk);
                @(negedge clk);
                frame_tick = 1'b0;
            end
        end
    endtask

    initial begin
        errors     = 0;
        rst_n      = 1'b0;
        frame_tick = 1'b0;
        pixel_x    = 10'd320;
        pixel_y    = 10'd300;
        trig_hit   = 1'b0;
        trig_block = 1'b0;
        trig_heavy = 1'b0;
        trig_super = 1'b0;
        impact_x   = 10'd320;
        impact_y   = 10'd300;
        trig_dust  = 1'b0;
        dust_x     = 10'd200;

        #20 rst_n = 1'b1;

        // 1. Trigger heavy hit -> hitstop=4f, shake active, white core spark at (320,300)
        trig_hit   = 1'b1;
        trig_heavy = 1'b1;
        step_frames(1);
        trig_hit   = 1'b0;
        trig_heavy = 1'b0;
        #1;
        if (!hitstop_active || (shake_x == 4'sd0) || !spark_active || (spark_rgb !== 16'hFFFF)) begin
            $display("FAIL: heavy hit check failed (stop=%b, shx=%0d, sp=%b, rgb=%h)",
                     hitstop_active, shake_x, spark_active, spark_rgb);
            errors = errors + 1;
        end

        // 2. After 4 more frames hitstop ends; after 10 more frames shake & spark end
        step_frames(4);
        #1;
        if (hitstop_active) begin
            $display("FAIL: hitstop did not clear after 4 frames");
            errors = errors + 1;
        end
        step_frames(10);
        #1;
        if ((shake_x != 4'sd0) || spark_active) begin
            $display("FAIL: shake/spark did not finish (shx=%0d, sp=%b)", shake_x, spark_active);
            errors = errors + 1;
        end

        // 3. Trigger block spark -> cyan ring visible on outer edge
        trig_block = 1'b1;
        step_frames(1);
        trig_block = 1'b0;
        step_frames(2);
        pixel_x = 10'd338; // 18 px right of 320 (outer_r = 20 -> inside ring)
        pixel_y = 10'd300;
        #1;
        if (!spark_active) begin
            $display("FAIL: block spark ring not active at (338,300)");
            errors = errors + 1;
        end
        step_frames(10);

        // 4. Trigger landing dust puff at x=200 -> visible at (210, 376)
        trig_dust = 1'b1;
        step_frames(1);
        trig_dust = 1'b0;
        pixel_x = 10'd210;
        pixel_y = 10'd376;
        #1;
        if (!dust_active) begin
            $display("FAIL: landing dust puff not active at (210,376)");
            errors = errors + 1;
        end
        step_frames(11);
        #1;
        if (dust_active) begin
            $display("FAIL: landing dust puff did not dissipate");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_combat_fx] PASS: hitstop, screen shake, hit/block sparks & landing dust");
        else
            $display("[tb_combat_fx] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
