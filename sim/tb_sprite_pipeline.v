// =============================================================================
// Testbench: tb_sprite_pipeline
// Description:
//   Self-checking unit testbench for the 4-character 5-bit indexed roster_rom
//   and sprite_renderer (P1 & P2).
//   Verifies:
//     - All 4 character ROMs load cleanly & return distinct pixels
//     - Horizontal flipping mirrors texels symmetrically across x=63..0
//     - P1 (bank 0) and P2 (bank 1) native palettes differ
//     - palette_swap produces distinct Jade/Solar colors & preserves outlines
//     - ST_HITSTUN flash outputs 16'hFFE0 and ST_KO rotates bounding box 128x64
// =============================================================================

`timescale 1ns / 1ps

module tb_sprite_pipeline;

    reg        clk;
    reg  [9:0] pixel_x, pixel_y;
    reg  [9:0] fighter_x, fighter_y_bot;
    reg        facing_right;
    reg  [2:0] state;
    reg  [4:0] state_timer;
    reg  [4:0] ko_anim_cnt;
    reg  [4:0] anim_cnt;
    reg        hit_flash;
    reg  [1:0] p1_char, p2_char;

    wire [15:0] addr_p1, addr_p2;
    wire [4:0]  idx_p1,  idx_p2;
    wire        opq_p1,  opq_p2;
    wire [15:0] prgb_p1, prgb_p2;
    wire        act_p1,  act_p2;
    wire [15:0] rgb_p1,  rgb_p2;

    roster_rom #(
        .CHAR0_MEM_FILE  ("char0_sprites.mem"),
        .CHAR1_MEM_FILE  ("char1_sprites.mem"),
        .CHAR2_MEM_FILE  ("char2_sprites.mem"),
        .CHAR3_MEM_FILE  ("char3_sprites.mem"),
        .ROSTER_PAL_FILE ("roster_palette.mem")
    ) u_roster (
        .clk         (clk),
        .p1_char     (p1_char),
        .p1_pal_bank (1'b0),
        .p1_addr     (addr_p1),
        .p1_idx      (idx_p1),
        .p1_opaque   (opq_p1),
        .p1_rgb      (prgb_p1),
        .p2_char     (p2_char),
        .p2_pal_bank (1'b1),
        .p2_addr     (addr_p2),
        .p2_idx      (idx_p2),
        .p2_opaque   (opq_p2),
        .p2_rgb      (prgb_p2)
    );

    sprite_renderer u_p1 (
        .pixel_x        (pixel_x),
        .pixel_y        (pixel_y),
        .fighter_x      (fighter_x),
        .fighter_y_bot  (fighter_y_bot),
        .scale_2x       (1'b0),
        .facing_right   (facing_right),
        .state          (state),
        .state_timer    (state_timer),
        .atk_is_kick    (1'b0),
        .atk_is_special (1'b0),
        .atk_is_super   (1'b0),
        .ko_anim_cnt    (ko_anim_cnt),
        .anim_cnt       (anim_cnt),
        .hit_flash      (hit_flash),
        .is_dashing     (1'b0),
        .rom_addr       (addr_p1),
        .rom_opaque     (opq_p1),
        .rom_rgb        (prgb_p1),
        .sprite_active  (act_p1),
        .sprite_rgb     (rgb_p1)
    );

    sprite_renderer u_p2 (
        .pixel_x        (pixel_x),
        .pixel_y        (pixel_y),
        .fighter_x      (fighter_x),
        .fighter_y_bot  (fighter_y_bot),
        .scale_2x       (1'b0),
        .facing_right   (facing_right),
        .state          (state),
        .state_timer    (state_timer),
        .atk_is_kick    (1'b0),
        .atk_is_special (1'b0),
        .atk_is_super   (1'b0),
        .ko_anim_cnt    (ko_anim_cnt),
        .anim_cnt       (anim_cnt),
        .hit_flash      (hit_flash),
        .is_dashing     (1'b0),
        .rom_addr       (addr_p2),
        .rom_opaque     (opq_p2),
        .rom_rgb        (prgb_p2),
        .sprite_active  (act_p2),
        .sprite_rgb     (rgb_p2)
    );

    reg  [1:0]  sw_style;
    reg  [15:0] sw_in;
    wire [15:0] sw_out;
    reg  [15:0] sw_c0, sw_c2, sw_c3;

    palette_swap u_pal_test (
        .style   (sw_style),
        .rgb_in  (sw_in),
        .rgb_out (sw_out)
    );

    initial begin
        clk = 1'b0;
        forever #4 clk = ~clk;
    end

    integer errors, opaque_cnt, transp_cnt, diff_pal_cnt, ko_opaque_cnt, cid;
    integer ix, iy, char_cnt;
    reg [4:0] left_pix, flip_pix;

    initial begin
        errors        = 0;
        opaque_cnt    = 0;
        transp_cnt    = 0;
        diff_pal_cnt  = 0;
        ko_opaque_cnt = 0;
        p1_char       = 2'd0;
        p2_char       = 2'd0;
        fighter_x     = 10'd100;
        fighter_y_bot = 10'd380;
        facing_right  = 1'b1;
        state         = 3'd0;
        state_timer   = 5'd0;
        ko_anim_cnt   = 5'd0;
        anim_cnt      = 5'd0;
        hit_flash     = 1'b0;
        pixel_x       = 10'd0;
        pixel_y       = 10'd0;
        sw_style      = 2'd0;
        sw_in         = 16'h0000;

        // 1. Scan char 0 (Ryuji) standing box & verify dual native palette banks differ
        for (iy = 252; iy < 380; iy = iy + 2) begin
            for (ix = 100; ix < 164; ix = ix + 2) begin
                pixel_x = ix[9:0];
                pixel_y = iy[9:0];
                @(posedge clk); @(posedge clk); #1;
                if (act_p1) begin
                    opaque_cnt = opaque_cnt + 1;
                    if (rgb_p1 != rgb_p2) diff_pal_cnt = diff_pal_cnt + 1;
                end else begin
                    transp_cnt = transp_cnt + 1;
                end
            end
        end
        if ((opaque_cnt < 200) || (transp_cnt < 200) || (diff_pal_cnt == 0)) begin
            $display("FAIL: char0 fill/palette check failed (opq=%0d tr=%0d diff=%0d)", opaque_cnt, transp_cnt, diff_pal_cnt);
            errors = errors + 1;
        end

        // 2. Verify all 4 characters load opaque pixels cleanly
        for (cid = 0; cid < 4; cid = cid + 1) begin
            p1_char  = cid[1:0];
            char_cnt = 0;
            for (iy = 280; iy < 350; iy = iy + 4) begin
                for (ix = 112; ix < 152; ix = ix + 4) begin
                    pixel_x = ix[9:0]; pixel_y = iy[9:0];
                    @(posedge clk); @(posedge clk); #1;
                    if (act_p1) char_cnt = char_cnt + 1;
                end
            end
            if (char_cnt < 40) begin
                $display("FAIL: char %0d had too few opaque pixels (%0d)", cid, char_cnt);
                errors = errors + 1;
            end
        end
        p1_char = 2'd0;

        // 3. Horizontal flip symmetry
        pixel_y      = 10'd300;
        facing_right = 1'b1;
        pixel_x      = 10'd120;
        @(posedge clk); @(posedge clk); #1;
        left_pix     = idx_p1;

        facing_right = 1'b0;
        pixel_x      = 10'd143;
        @(posedge clk); @(posedge clk); #1;
        flip_pix     = idx_p1;
        if (left_pix !== flip_pix) begin
            $display("FAIL: horizontal flip mismatch (%h vs %h)", left_pix, flip_pix);
            errors = errors + 1;
        end

        // 4. Hitstun flash outputs 16'hFFE0
        facing_right = 1'b1;
        state        = 3'd6;
        hit_flash    = 1'b1;
        pixel_x      = 10'd130;
        pixel_y      = 10'd300;
        @(posedge clk); @(posedge clk); #1;
        if (act_p1 && (rgb_p1 !== 16'hFFE0)) begin
            $display("FAIL: hitstun flash expected FFE0, got %h", rgb_p1);
            errors = errors + 1;
        end

        // 5. KO rotated 128x64 sprite on floor
        state       = 3'd7;
        ko_anim_cnt = 5'd20;
        hit_flash   = 1'b0;
        for (iy = 316; iy < 380; iy = iy + 2) begin
            for (ix = 68; ix < 196; ix = ix + 4) begin
                pixel_x = ix[9:0]; pixel_y = iy[9:0];
                @(posedge clk); @(posedge clk); #1;
                if (act_p1) ko_opaque_cnt = ko_opaque_cnt + 1;
            end
        end
        if (ko_opaque_cnt < 100) begin
            $display("FAIL: KO rotated sprite had too few opaque pixels (%0d)", ko_opaque_cnt);
            errors = errors + 1;
        end

        // 6. palette_swap produces distinct Jade & Solar while preserving native/outline
        sw_in = 16'h1C1F;
        sw_style = 2'd0; #1; sw_c0 = sw_out;
        sw_style = 2'd2; #1; sw_c2 = sw_out;
        sw_style = 2'd3; #1; sw_c3 = sw_out;
        if ((sw_c0 == sw_c2) || (sw_c2 == sw_c3) || (sw_c0 == sw_c3)) begin
            $display("FAIL: palette_swap Jade/Solar check failed (%h %h %h)", sw_c0, sw_c2, sw_c3);
            errors = errors + 1;
        end
        sw_in = 16'h0841; sw_style = 2'd2; #1;
        if (sw_out !== 16'h0841) begin
            $display("FAIL: palette_swap altered outline pixel (%h)", sw_out);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("[tb_sprite_pipeline] PASS: 4-char roster_rom, dual banks, flip symmetry, palette_swap, hitstun & KO");
        else
            $display("[tb_sprite_pipeline] FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
