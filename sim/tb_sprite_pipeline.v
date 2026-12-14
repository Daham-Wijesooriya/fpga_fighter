// =============================================================================
// Testbench: tb_sprite_pipeline
// Description:
//   Self-checking unit testbench for native 64x128 8-bit indexed sprite_rom
//   and sprite_renderer (P1 & P2).
//   Verifies:
//     - p1_sprites.mem / p2_sprites.mem + palettes load into BRAM cleanly
//     - Horizontal flipping mirrors texels symmetrically across x=63..0
//     - P1 and P2 palettes produce distinct RGB565 colors
//     - ST_HITSTUN flash outputs 16'hFFE0
//     - ST_KO rotates bounding box to 128x64 on the floor
// =============================================================================

`timescale 1ns / 1ps

module tb_sprite_pipeline;

    reg        clk;
    reg  [9:0] pixel_x, pixel_y;
    reg  [9:0] fighter_x, fighter_y_bot;
    reg        facing_right;
    reg  [2:0] state;
    reg  [4:0] anim_cnt;
    reg        hit_flash;

    wire [16:0] addr_p1, addr_p2;
    wire [7:0]  idx_p1,  idx_p2;
    wire        opq_p1,  opq_p2;
    wire [15:0] prgb_p1, prgb_p2;
    wire        act_p1,  act_p2;
    wire [15:0] rgb_p1,  rgb_p2;

    sprite_rom #(
        .SPR_MEM_FILE ("p1_sprites.mem"),
        .PAL_MEM_FILE ("p1_palette.mem")
    ) u_rom_p1 (
        .clk        (clk),
        .addr       (addr_p1),
        .pix_idx    (idx_p1),
        .pix_opaque (opq_p1),
        .pix_rgb    (prgb_p1)
    );

    sprite_rom #(
        .SPR_MEM_FILE ("p2_sprites.mem"),
        .PAL_MEM_FILE ("p2_palette.mem")
    ) u_rom_p2 (
        .clk        (clk),
        .addr       (addr_p2),
        .pix_idx    (idx_p2),
        .pix_opaque (opq_p2),
        .pix_rgb    (prgb_p2)
    );

    sprite_renderer u_p1 (
        .pixel_x       (pixel_x),
        .pixel_y       (pixel_y),
        .fighter_x     (fighter_x),
        .fighter_y_bot (fighter_y_bot),
        .facing_right  (facing_right),
        .state         (state),
        .atk_is_kick   (1'b0),
        .anim_cnt      (anim_cnt),
        .hit_flash     (hit_flash),
        .rom_addr      (addr_p1),
        .rom_opaque    (opq_p1),
        .rom_rgb       (prgb_p1),
        .sprite_active (act_p1),
        .sprite_rgb    (rgb_p1)
    );

    sprite_renderer u_p2 (
        .pixel_x       (pixel_x),
        .pixel_y       (pixel_y),
        .fighter_x     (fighter_x),
        .fighter_y_bot (fighter_y_bot),
        .facing_right  (facing_right),
        .state         (state),
        .atk_is_kick   (1'b0),
        .anim_cnt      (anim_cnt),
        .hit_flash     (hit_flash),
        .rom_addr      (addr_p2),
        .rom_opaque    (opq_p2),
        .rom_rgb       (prgb_p2),
        .sprite_active (act_p2),
        .sprite_rgb    (rgb_p2)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors, opaque_cnt, transp_cnt, diff_pal_cnt, ko_opaque_cnt;
    integer ix, iy;
    reg [7:0] left_pix, flip_pix;

    initial begin
        errors        = 0;
        opaque_cnt    = 0;
        transp_cnt    = 0;
        diff_pal_cnt  = 0;
        ko_opaque_cnt = 0;

        fighter_x     = 10'd100;
        fighter_y_bot = 10'd380;
        facing_right  = 1'b1;
        state         = 3'd0; // ST_IDLE
        anim_cnt      = 5'd0;
        hit_flash     = 1'b0;
        pixel_x       = 10'd0;
        pixel_y       = 10'd0;

        // 1. Scan 64x128 standing box (step by 2 for fast sim)
        for (iy = 252; iy < 380; iy = iy + 2) begin
            for (ix = 100; ix < 164; ix = ix + 2) begin
                pixel_x = ix[9:0];
                pixel_y = iy[9:0];
                @(posedge clk);
                @(posedge clk);
                #1;
                if (act_p1) begin
                    opaque_cnt = opaque_cnt + 1;
                    if (rgb_p1 != rgb_p2) diff_pal_cnt = diff_pal_cnt + 1;
                end else begin
                    transp_cnt = transp_cnt + 1;
                end
            end
        end

        if ((opaque_cnt < 200) || (transp_cnt < 200)) begin
            $display("FAIL: unexpected sprite fill (opaque=%0d, transp=%0d)", opaque_cnt, transp_cnt);
            errors = errors + 1;
        end
        if (diff_pal_cnt == 0) begin
            $display("FAIL: P1 and P2 palettes produced identical colors everywhere");
            errors = errors + 1;
        end

        // 2. Horizontal flip symmetry check at center torso row (y = 300)
        pixel_y      = 10'd300;
        facing_right = 1'b1;
        pixel_x      = 10'd100 + 10'd20; // local_x = 20 -> spr_x = 20
        @(posedge clk); @(posedge clk); #1;
        left_pix     = idx_p1;

        facing_right = 1'b0;
        pixel_x      = 10'd100 + 10'd43; // local_x = 43 -> 63 - 43 = 20
        @(posedge clk); @(posedge clk); #1;
        flip_pix     = idx_p1;

        if (left_pix !== flip_pix) begin
            $display("FAIL: horizontal flip mismatch (orig=%h, flip=%h)", left_pix, flip_pix);
            errors = errors + 1;
        end

        // 3. Hitstun flash outputs 16'hFFE0 on opaque pixel
        facing_right = 1'b1;
        state        = 3'd6; // ST_HITSTUN
        hit_flash    = 1'b1;
        pixel_x      = 10'd130;
        pixel_y      = 10'd300;
        @(posedge clk); @(posedge clk); #1;
        if (act_p1 && (rgb_p1 !== 16'hFFE0)) begin
            $display("FAIL: hitstun flash expected FFE0, got %h", rgb_p1);
            errors = errors + 1;
        end

        // 4. KO state renders rotated 128x64 sprite on floor
        state     = 3'd7; // ST_KO
        hit_flash = 1'b0;
        for (iy = 316; iy < 380; iy = iy + 2) begin
            for (ix = 68; ix < 196; ix = ix + 4) begin
                pixel_x = ix[9:0];
                pixel_y = iy[9:0];
                @(posedge clk); @(posedge clk); #1;
                if (act_p1) ko_opaque_cnt = ko_opaque_cnt + 1;
            end
        end
        if (ko_opaque_cnt < 100) begin
            $display("FAIL: KO rotated sprite had too few opaque pixels (%0d)", ko_opaque_cnt);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_sprite_pipeline] PASS: 64x128 BRAM load, flip symmetry, dual palettes, hitstun flash & KO lay-down");
        else
            $display("[tb_sprite_pipeline] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
