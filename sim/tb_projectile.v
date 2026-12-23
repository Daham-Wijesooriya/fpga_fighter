// =============================================================================
// Testbench: tb_projectile
// Description:
//   Self-checking unit testbench for Phase 7 projectile engine.
//   Verifies spawn & travel speed (7 px/f), stage-boundary despawn,
//   P1->P2 and P2->P1 hurtbox hit detection, fireball-vs-fireball clash
//   cancellation, and style-tinted RGB565 rendering.
// =============================================================================

`timescale 1ns / 1ps

module tb_projectile;

    reg        clk, rst_n, frame_tick, round_reset, round_over;
    reg  [9:0] pixel_x, pixel_y;
    reg  [4:0] anim_cnt;
    reg        p1_spawn, p1_facing;
    reg  [9:0] p1_x, p1_y_bot;
    reg  [7:0] p1_h;
    reg  [1:0] p1_style;
    reg        p2_spawn, p2_facing;
    reg  [9:0] p2_x, p2_y_bot;
    reg  [7:0] p2_h;
    reg  [1:0] p2_style;

    wire       p1_proj_on, p2_proj_on, p1_proj_hit, p2_proj_hit, proj_clash;
    wire [9:0] clash_x, clash_y, p1_proj_x, p1_proj_y, p2_proj_x, p2_proj_y;
    wire       proj_active;
    wire [15:0] proj_rgb;

    projectile dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .frame_tick  (frame_tick),
        .round_reset (round_reset),
        .round_over  (round_over),
        .pixel_x     (pixel_x),
        .pixel_y     (pixel_y),
        .anim_cnt    (anim_cnt),
        .p1_spawn    (p1_spawn),
        .p1_x        (p1_x),
        .p1_y_bot    (p1_y_bot),
        .p1_facing   (p1_facing),
        .p1_h        (p1_h),
        .p1_style    (p1_style),
        .p2_spawn    (p2_spawn),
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
        .p1_proj_dir (),
        .p2_proj_x   (p2_proj_x),
        .p2_proj_y   (p2_proj_y),
        .p2_proj_dir (),
        .proj_active (proj_active),
        .proj_rgb    (proj_rgb)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors, k, hit_seen, clash_seen;
    reg [9:0] prev_x;

    task step_frames;
        input integer n;
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin
                @(negedge clk);
                frame_tick = 1'b1;
                @(posedge clk);
                @(negedge clk);
                frame_tick = 1'b0;
            end
        end
    endtask

    initial begin
        errors      = 0;
        rst_n       = 1'b0;
        frame_tick  = 1'b0;
        round_reset = 1'b0;
        round_over  = 1'b0;
        pixel_x     = 10'd0;
        pixel_y     = 10'd0;
        anim_cnt    = 5'd0;
        p1_spawn    = 1'b0;
        p1_x        = 10'd120;
        p1_y_bot    = 10'd380;
        p1_facing   = 1'b1;
        p1_h        = 8'd128;
        p1_style    = 2'd0;
        p2_spawn    = 1'b0;
        p2_x        = 10'd460;
        p2_y_bot    = 10'd380;
        p2_facing   = 1'b0;
        p2_h        = 8'd128;
        p2_style    = 2'd0;

        #20 rst_n = 1'b1;

        // 1. Spawn P1 fireball, verify +7 px/frame speed & bright core RGB
        p1_spawn = 1'b1;
        step_frames(1);
        p1_spawn = 1'b0;
        if (!p1_proj_on) begin
            $display("FAIL: P1 projectile failed to spawn");
            errors = errors + 1;
        end
        prev_x = p1_proj_x;
        step_frames(1);
        if (p1_proj_x != (prev_x + 10'd7)) begin
            $display("FAIL: P1 speed expected +7, got %0d -> %0d", prev_x, p1_proj_x);
            errors = errors + 1;
        end
        pixel_x = p1_proj_x;
        pixel_y = p1_proj_y;
        #1;
        if (!proj_active || (proj_rgb !== 16'hFFFF)) begin
            $display("FAIL: P1 core render expected active FFFF, got act=%b rgb=%h", proj_active, proj_rgb);
            errors = errors + 1;
        end

        // Check aura tint across styles 0..3
        for (k = 0; k < 4; k = k + 1) begin
            p1_style = k[1:0];
            pixel_x  = p1_proj_x + 10'd12;
            pixel_y  = p1_proj_y;
            #1;
            if (!proj_active || (proj_rgb == 16'h0000)) begin
                $display("FAIL: P1 style %0d halo missing/black", k);
                errors = errors + 1;
            end
        end
        p1_style = 2'd0;

        // 2. Travel into P2 hurtbox -> p1_proj_hit asserts & despawns projectile
        hit_seen = 0;
        for (k = 0; k < 60; k = k + 1) begin
            #1;
            if (p1_proj_hit) hit_seen = 1;
            step_frames(1);
        end
        if (!hit_seen || p1_proj_on) begin
            $display("FAIL: P1->P2 hit/despawn failed (hit=%0d, on=%b)", hit_seen, p1_proj_on);
            errors = errors + 1;
        end

        // 3. P2 fireball hits P1 hurtbox
        p2_spawn = 1'b1;
        step_frames(1);
        p2_spawn = 1'b0;
        hit_seen = 0;
        for (k = 0; k < 60; k = k + 1) begin
            #1;
            if (p2_proj_hit) hit_seen = 1;
            step_frames(1);
        end
        if (!hit_seen || p2_proj_on) begin
            $display("FAIL: P2->P1 hit/despawn failed (hit=%0d, on=%b)", hit_seen, p2_proj_on);
            errors = errors + 1;
        end

        // 4. Fireball-vs-Fireball clash cancels both cleanly
        p1_spawn = 1'b1;
        p2_spawn = 1'b1;
        step_frames(1);
        p1_spawn = 1'b0;
        p2_spawn = 1'b0;
        clash_seen = 0;
        for (k = 0; k < 40; k = k + 1) begin
            #1;
            if (proj_clash) clash_seen = 1;
            step_frames(1);
        end
        if (!clash_seen || p1_proj_on || p2_proj_on) begin
            $display("FAIL: fireball clash failed (clash=%0d, p1_on=%b, p2_on=%b)",
                     clash_seen, p1_proj_on, p2_proj_on);
            errors = errors + 1;
        end

        // 5. Boundary despawn when P1 shoots right with P2 jumped high out of way
        p2_y_bot = 10'd180;
        p1_spawn = 1'b1;
        step_frames(1);
        p1_spawn = 1'b0;
        step_frames(80);
        if (p1_proj_on) begin
            $display("FAIL: P1 projectile did not despawn at right stage boundary");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_projectile] PASS: spawn, speed, style tint, P1/P2 hits, clash & boundary despawn");
        else
            $display("[tb_projectile] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
