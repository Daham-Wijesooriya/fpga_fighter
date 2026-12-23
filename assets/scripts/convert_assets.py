#!/usr/bin/env python3
"""
Convert high-resolution PNG/JPG art assets into Xilinx BRAM .mem initialization files:
  1. assets/raw/stage/background.png ->
       assets/mem/bg_stage.mem       (320x240, 6-bit indexed = 76,800 B)
       assets/mem/bg_palette.mem     (64 x 16-bit RGB565)
  2. 4-Character Roster (9 frames x 2 rows each, 5-bit indexed 0..31):
       char0: assets/raw/sprites/sprite_sheet.png (Ryuji)
       char1: assets/raw/sprites/char_cyber.jpg   (Cyber Ninja)
       char2: assets/raw/sprites/char_brawler.jpg (Brawler)
       char3: assets/raw/sprites/char_striker.jpg (Striker)
     Outputs:
       assets/mem/char{0..3}_sprites.mem (9 x 64x128 = 73,728 lines, 00..1f)
       assets/mem/roster_palette.mem     (4 chars x 2 banks x 32 = 256 x RGB565)
  3. Animated Fireballs (assets/raw/fx/projectiles_sheet.jpg):
       assets/mem/projectiles.mem    (8 x 64x32 = 16,384 B, 0..3 cyan, 4..7 pink)
       assets/mem/proj_palette.mem   (256 x 16-bit RGB565)
  4. Exact Select Screen Background (assets/raw/ui/select_screen_ref.jpg):
       assets/mem/select_bg.mem         (320x240, 6-bit indexed = 76,800 B)
       assets/mem/select_bg_palette.mem (64 x 16-bit RGB565)
  5. Unified Pixel-Art UI ROM (32,768 B exact):
       Region A [    0.. 8191]: 2 x 128x32 Combo Badges (COMBO / SUPER)
       Region B [ 8192..10495]: 4 x 24x24 Round Win Gems (empty, cyan, pink, star)
       Region G [10496..11391]: 64x14 P1 Empty Super Meter Trough
       Region H [11392..12287]: 64x14 P2 Empty Super Meter Trough
       Region C [12288..14847]: 10 x 16x16 Golden Italic Digits 0..9 (Timer & Combo)
       Region I [14848..16303]: 4 x 26x14 Super Level Badges (LV.1, LV.2, LV.3, MAX)
       Region D [16384..26751]: 288x36 Top Full-Width HUD Frame
       Region E [26752..29663]: 112x26 P1 Cyan Super Meter
       Region F [29664..32575]: 112x26 P2 Pink Super Meter
     Outputs:
       assets/mem/ui_art.mem         (32,768 x 8-bit)
       assets/mem/ui_palette.mem     (256 x 16-bit RGB565)
  6. Round-End & Intro Banners (8 x 160x48, 6-bit indexed, zero-padded to 65,536):
       IDs 0..3: ko_p1_win, ko_p2_win, draw, time_over
       IDs 4..7: ROUND 1, ROUND 2, ROUND 3, FIGHT! (rounds_and_fight_banner.png)
     Outputs:
       assets/mem/banners.mem        (65,536 x 6-bit)
       assets/mem/banner_palette.mem (64 x 16-bit RGB565)
  7. Melee Attack FX (assets/raw/fx/*.png):
       assets/mem/attack_fx.mem      (3 x 64x64 = 12,288 B)
       assets/mem/fx_palette.mem     (256 x 16-bit RGB565)
"""

import os
import statistics
from collections import deque
from PIL import Image

BG_W, BG_H = 320, 240
SPR_W, SPR_H = 64, 112
NUM_FRAMES = 9
BAN_W, BAN_H = 160, 48
FX_SIZE = 64
PROJ_W, PROJ_H = 64, 32
PORT_SIZE = 64
BADGE_W, BADGE_H = 128, 32
GEM_SIZE = 24
DIG_W, DIG_H = 16, 16
LVL_W, LVL_H = 26, 14
HUD_W, HUD_H = 288, 36
SUP_W, SUP_H = 112, 26


def rgb_to_565(r, g, b):
    return ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3)


def remove_background(cell_rgb, bg_color=(0, 255, 0), tol=36):
    """Remove chroma-key green backdrop cleanly (with JPG edge defringe)."""
    w, h = cell_rgb.size
    px = cell_rgb.load()
    is_green_key = (bg_color[1] > 170) and (bg_color[1] > bg_color[0] + 70) and (bg_color[1] > bg_color[2] + 70)

    rgba = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out_px = rgba.load()

    if is_green_key:
        for y in range(h):
            for x in range(w):
                r, g, b = px[x, y]
                if (g > 135) and (g > r + 40) and (g > b + 40):
                    out_px[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 18) and (g > b + 18):
                        g = min(g, max(r, b))
                    out_px[x, y] = (r, g, b, 255)
        return rgba

    mask = [[False] * w for _ in range(h)]
    q = deque()

    def is_bg(r, g, b):
        return (abs(r - bg_color[0]) + abs(g - bg_color[1]) + abs(b - bg_color[2])) <= tol

    for x in range(w):
        for y in (0, h - 1):
            if not mask[y][x] and is_bg(*px[x, y]):
                mask[y][x] = True
                q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            if not mask[y][x] and is_bg(*px[x, y]):
                mask[y][x] = True
                q.append((x, y))

    while q:
        cx, cy = q.popleft()
        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h and not mask[ny][nx]:
                if is_bg(*px[nx, ny]):
                    mask[ny][nx] = True
                    q.append((nx, ny))

    for y in range(h):
        for x in range(w):
            if not mask[y][x]:
                r, g, b = px[x, y]
                out_px[x, y] = (r, g, b, 255)
    return rgba


def fit_rgba(rgba, tw, th, alpha_thresh=145, tight=True):
    """Tight-crop opaque pixels and fit centered preserving aspect ratio."""
    if tight:
        bbox = rgba.getbbox()
        if bbox:
            rgba = rgba.crop(bbox)
    bw, bh = rgba.size
    scale = min(tw / bw, th / bh)
    nw = max(1, int(round(bw * scale)))
    nh = max(1, int(round(bh * scale)))
    resized = rgba.resize((nw, nh), Image.Resampling.BILINEAR)
    canvas = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
    canvas.paste(resized, ((tw - nw) // 2, (th - nh) // 2))
    cpx = canvas.load()
    for y in range(th):
        for x in range(tw):
            r, g, b, a = cpx[x, y]
            if a < alpha_thresh:
                cpx[x, y] = (0, 0, 0, 0)
            else:
                if (g > r + 22) and (g > b + 22):
                    g = max(r, b)
                cpx[x, y] = (r, g, b, 255)
    return canvas


def convert_background(raw_dir, mem_dir):
    src_path = os.path.join(raw_dir, "stage", "background.png")
    im = Image.open(src_path).convert("RGB")
    im_small = im.resize((BG_W, BG_H), Image.Resampling.LANCZOS)

    quant = im_small.quantize(colors=64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:64 * 3]

    pal_path = os.path.join(mem_dir, "bg_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        for i in range(64):
            r, g, b = raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]
            f.write(f"{rgb_to_565(r, g, b):04x}\n")

    qpx = quant.load()
    flat = [qpx[x, y] for y in range(BG_H) for x in range(BG_W)]
    mem_lo_path = os.path.join(mem_dir, "bg_stage.mem")
    with open(mem_lo_path, "w", encoding="ascii") as f:
        for v in flat[:65536]:
            f.write(f"{v:02x}\n")
    mem_hi_path = os.path.join(mem_dir, "bg_stage_hi.mem")
    with open(mem_hi_path, "w", encoding="ascii") as f:
        for v in flat[65536:]:
            f.write(f"{v:02x}\n")
        for _ in range(16384 - (len(flat) - 65536)):
            f.write("00\n")

    print(f"Generated {mem_lo_path} (65536) + {mem_hi_path} (16384) x 6-bit and {pal_path} (64 entries)")


def process_row_frames(sheet, row_idx):
    cell_w = sheet.width / NUM_FRAMES
    cell_h = sheet.height / 2
    bg_color = sheet.getpixel((0, 0))
    frames = []
    for f_idx in range(NUM_FRAMES):
        x0 = int(round(f_idx * cell_w))
        x1 = int(round((f_idx + 1) * cell_w))
        y0 = int(round(row_idx * cell_h))
        y1 = int(round((row_idx + 1) * cell_h))
        cell = sheet.crop((x0, y0, x1, y1))
        rgba = remove_background(cell, bg_color=bg_color, tol=36)
        resized = rgba.resize((SPR_W, SPR_H), Image.Resampling.BILINEAR)
        rpx = resized.load()
        for y in range(SPR_H):
            for x in range(SPR_W):
                r, g, b, a = rpx[x, y]
                if a < 150:
                    rpx[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 24) and (g > b + 24):
                        g = max(r, b)
                    rpx[x, y] = (r, g, b, 255)
        frames.append(resized)
    return frames


def convert_roster(raw_dir, mem_dir):
    sources = [
        ("char0", os.path.join(raw_dir, "sprites", "sprite_sheet.png")),
        ("char1", os.path.join(raw_dir, "sprites", "char_cyber.jpg")),
        ("char2", os.path.join(raw_dir, "sprites", "char_brawler.jpg")),
        ("char3", os.path.join(raw_dir, "sprites", "char_striker.jpg")),
    ]

    full_pal = []  # 4 * 2 * 32 = 256 RGB565 entries
    for name, src_path in sources:
        sheet = Image.open(src_path).convert("RGB")
        r0_frames = process_row_frames(sheet, 0)
        r1_frames = process_row_frames(sheet, 1)

        strip = Image.new("RGB", (SPR_W * NUM_FRAMES, SPR_H), (0, 0, 0))
        for i, fr in enumerate(r0_frames):
            strip.paste(fr.convert("RGB"), (i * SPR_W, 0))

        # Quantize Row 0 into 31 colors (index 0 reserved for transparent)
        quant = strip.quantize(colors=31, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
        raw_pal = quant.getpalette()[:31 * 3]
        bank0 = [0]
        for i in range(31):
            bank0.append(rgb_to_565(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]))

        # Build index map & collect Row 1 RGB samples at corresponding pixels
        qpx = quant.load()
        r1_samples = [[] for _ in range(32)]
        out_spr_path = os.path.join(mem_dir, f"{name}_sprites.mem")
        written = 0
        with open(out_spr_path, "w", encoding="ascii") as f:
            for i in range(NUM_FRAMES):
                p0 = r0_frames[i].load()
                p1 = r1_frames[i].load()
                for y in range(SPR_H):
                    for x in range(SPR_W):
                        if p0[x, y][3] == 0:
                            f.write("00\n")
                        else:
                            idx = qpx[i * SPR_W + x, y] + 1
                            f.write(f"{idx:02x}\n")
                            if p1[x, y][3] != 0:
                                r1_samples[idx].append(p1[x, y][:3])
                        written += 1
            while written < 65536:
                f.write("00\n")
                written += 1

        # Compute P2 native palette bank (median RGB per index; fallback to bank0)
        bank1 = [0]
        for idx in range(1, 32):
            samp = r1_samples[idx]
            if len(samp) >= 3:
                mr = int(statistics.median(c[0] for c in samp))
                mg = int(statistics.median(c[1] for c in samp))
                mb = int(statistics.median(c[2] for c in samp))
                bank1.append(rgb_to_565(mr, mg, mb))
            else:
                bank1.append(bank0[idx])

        full_pal.extend(bank0)
        full_pal.extend(bank1)
        print(f"Generated {out_spr_path} ({written} x 5-bit, {NUM_FRAMES}x{SPR_W}x{SPR_H} padded to 65536)")

    pal_path = os.path.join(mem_dir, "roster_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        for c in full_pal:
            f.write(f"{c:04x}\n")
    print(f"Generated {pal_path} ({len(full_pal)} x 16-bit RGB565)")


def convert_projectiles(raw_dir, mem_dir):
    src_path = os.path.join(raw_dir, "fx", "projectiles_sheet.jpg")
    im = Image.open(src_path).convert("RGB")
    bg = im.getpixel((0, 0))

    x_slices = [(28, 294), (334, 626), (688, 962), (1000, 1306)]
    # 4 Cyan frames (8,192 x 6-bit) + 128-entry dual-bank palette (Bank 0 Cyan, Bank 1 Pink/Fire)
    y_rows = [(54, 228)]

    frames = []
    for y0, y1 in y_rows:
        for x0, x1 in x_slices:
            cell = im.crop((x0, y0, x1, y1))
            rgba = remove_background(cell, bg_color=bg, tol=36)
            frames.append(fit_rgba(rgba, PROJ_W, PROJ_H, alpha_thresh=135, tight=True))

    strip = Image.new("RGB", (PROJ_W * len(frames), PROJ_H), (0, 0, 0))
    for i, fr in enumerate(frames):
        strip.paste(fr.convert("RGB"), (i * PROJ_W, 0))

    quant = strip.quantize(colors=63, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:63 * 3]

    def cyan_to_fire(r, g, b):
        lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
        t = max(0.0, min(1.0, (lum - 0.10) / 0.88))
        if t < 0.25:
            u = t / 0.25
            return (int(70 + 120 * u), int(12 + 20 * u), int(60 + 55 * u))
        elif t < 0.55:
            u = (t - 0.25) / 0.30
            return (int(190 + 62 * u), int(32 + 60 * u), int(115 + 15 * u))
        elif t < 0.80:
            u = (t - 0.55) / 0.25
            return (int(252 + 3 * u), int(92 + 93 * u), int(130 - 5 * u))
        else:
            u = (t - 0.80) / 0.20
            return (255, int(185 + 67 * u), int(125 + 110 * u))

    pal_path = os.path.join(mem_dir, "proj_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        # Bank 0: Cyan plasma (0..63)
        f.write("0000\n")
        for i in range(63):
            f.write(f"{rgb_to_565(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]):04x}\n")
        # Bank 1: Pink/Orange fiery plasma (64..127)
        f.write("0000\n")
        for i in range(63):
            fr, fg, fb = cyan_to_fire(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2])
            f.write(f"{rgb_to_565(fr, fg, fb):04x}\n")

    qpx = quant.load()
    mem_path = os.path.join(mem_dir, "projectiles.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for i, fr in enumerate(frames):
            apx = fr.load()
            for y in range(PROJ_H):
                for x in range(PROJ_W):
                    if apx[x, y][3] == 0:
                        f.write("00\n")
                    else:
                        f.write(f"{(qpx[i * PROJ_W + x, y] + 1):02x}\n")

    print(f"Generated {mem_path} ({len(frames) * PROJ_W * PROJ_H} x 6-bit) and {pal_path} (128 entries, 2 banks)")


def convert_select_bg(raw_dir, mem_dir):
    """
    Prepare the user's exact Select Screen mockup (1152x864) -> 320x240 6-bit BRAM:
      - Smoothly erase static P1/P2 fighters while preserving vertical card gradients
      - Normalize TL & BR portrait frames to neutral brass (copied from TR Cyber)
        so dynamic RTL Cyan/Pink cursors highlight any selected portrait cleanly
      - Sync P1 & P2 swatch fills to our 4 live fighter colors (Blue/Crimson/Jade/Solar)
    """
    src_path = os.path.join(raw_dir, "ui", "select_screen_ref.jpg")
    im = Image.open(src_path).convert("RGB")
    px = im.load()

    # 1. Erase static P1 Ryuji inside card interior with glass-smooth navy-teal gradient
    p1_top = (34, 48, 86)
    p1_bot = (34, 88, 118)
    for y in range(272, 725):
        t = (y - 272) / (725 - 272)
        col = (
            int(p1_top[0] + t * (p1_bot[0] - p1_top[0])),
            int(p1_top[1] + t * (p1_bot[1] - p1_top[1])),
            int(p1_top[2] + t * (p1_bot[2] - p1_top[2])),
        )
        for x in range(70, 300):
            px[x, y] = col

    # 2. Erase static P2 Cyber inside card interior with glass-smooth plum gradient
    p2_top = (76, 44, 88)
    p2_bot = (118, 52, 98)
    for y in range(272, 725):
        t = (y - 272) / (725 - 272)
        col = (
            int(p2_top[0] + t * (p2_bot[0] - p2_top[0])),
            int(p2_top[1] + t * (p2_bot[1] - p2_top[1])),
            int(p2_top[2] + t * (p2_bot[2] - p2_top[2])),
        )
        for x in range(854, 1084):
            px[x, y] = col

    # 3. Copy clean neutral brass outer frame ring from TR Cyber onto TL & BR
    src_x0, src_y0, fw, fh, ring = 592, 239, 192, 232, 15
    brass_ring = im.crop((src_x0, src_y0, src_x0 + fw, src_y0 + fh))
    for dst_x0, dst_y0 in ((369, 239), (592, 496)):
        inner_saved = im.crop((dst_x0 + ring, dst_y0 + ring, dst_x0 + fw - ring, dst_y0 + fh - ring))
        im.paste(brass_ring, (dst_x0, dst_y0))
        im.paste(inner_saved, (dst_x0 + ring, dst_y0 + ring))

    # 4. Sync both players' 4 color swatch interiors to Blue / Crimson / Jade / Solar
    sw_colors = [
        (36, 136, 255),   # 0: Blue
        (230, 56, 86),    # 1: Crimson
        (28, 210, 96),    # 2: Jade
        (252, 184, 24),   # 3: Solar Amber-Gold
    ]
    px = im.load()
    p1_sws = [(81, 116), (140, 172), (198, 230), (256, 288)]
    p2_sws = [(864, 899), (922, 954), (980, 1012), (1038, 1070)]
    for sws in (p1_sws, p2_sws):
        for i, (sx0, sx1) in enumerate(sws):
            cr, cg, cb = sw_colors[i]
            for y in range(778, 816):
                # Subtle top gloss band matching mockup style
                if y < 794:
                    c = (min(255, cr + 38), min(255, cg + 38), min(255, cb + 38))
                else:
                    c = (cr, cg, cb)
                for x in range(sx0, sx1):
                    px[x, y] = c

    # 5. Resize to 320x240 and quantize to 64 colors (6-bit indexed)
    im_small = im.resize((BG_W, BG_H), Image.Resampling.LANCZOS)
    quant = im_small.quantize(colors=64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:64 * 3]

    pal_path = os.path.join(mem_dir, "select_bg_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        for i in range(64):
            f.write(f"{rgb_to_565(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]):04x}\n")

    qpx = quant.load()
    flat = [qpx[x, y] for y in range(BG_H) for x in range(BG_W)]
    mem_lo_path = os.path.join(mem_dir, "select_bg.mem")
    with open(mem_lo_path, "w", encoding="ascii") as f:
        for v in flat[:65536]:
            f.write(f"{v:02x}\n")
    mem_hi_path = os.path.join(mem_dir, "select_bg_hi.mem")
    with open(mem_hi_path, "w", encoding="ascii") as f:
        for v in flat[65536:]:
            f.write(f"{v:02x}\n")
        for _ in range(16384 - (len(flat) - 65536)):
            f.write("00\n")

    print(f"Generated {mem_lo_path} (65536) + {mem_hi_path} (16384) x 6-bit and {pal_path}")


def convert_ui_art(raw_dir, mem_dir):
    # Unified 32 KB atlas:
    #   A [    0.. 8191]: 2 x 128x32 Combo Badges
    #   B [ 8192..10495]: 4 x 24x24  Round Win Gems
    #   C [12288..14847]: 10 x 16x16 Golden Italic Digits 0..9
    #   I [14848..16303]: 4 x 26x14  Super Level Badges (LV.1, LV.2, LV.3, MAX)
    #   D [16384..26751]: 288x36     Top Full-Width HUD Frame
    #   E [26752..29663]: 112x26     P1 Cyan Super Meter
    #   F [29664..32575]: 112x26     P2 Pink Super Meter
    cmb_im = Image.open(os.path.join(raw_dir, "ui", "combo_hud.jpg")).convert("RGB")
    cmb_bg = cmb_im.getpixel((0, 0))
    badge_boxes = [
        (22, 452, 662, 656),   # 0: Cyan "HITS! COMBO"
        (680, 452, 1322, 656), # 1: Pink "HITS! SUPER"
    ]
    badges = []
    for box in badge_boxes:
        rgba = remove_background(cmb_im.crop(box), bg_color=cmb_bg, tol=36)
        badges.append(fit_rgba(rgba, BADGE_W, BADGE_H, alpha_thresh=140, tight=True))

    gem_im = Image.open(os.path.join(raw_dir, "ui", "round_gems.jpg")).convert("RGB")
    gem_bg = gem_im.getpixel((0, 0))
    gem_boxes = [
        (100, 100, 340, 340),  # 0: Empty socket
        (400, 100, 640, 340),  # 1: Cyan gem
        (702, 100, 942, 340),  # 2: Pink gem
        (1004, 100, 1244, 340),# 3: Gold star
    ]
    gems = []
    for box in gem_boxes:
        rgba = remove_background(gem_im.crop(box), bg_color=gem_bg, tol=36)
        gems.append(fit_rgba(rgba, GEM_SIZE, GEM_SIZE, alpha_thresh=140, tight=True))

    digit_boxes = [
        (46, 180, 154, 306),   # 0
        (196, 180, 260, 306),  # 1
        (298, 180, 406, 306),  # 2
        (428, 180, 534, 306),  # 3
        (554, 180, 656, 306),  # 4
        (684, 180, 788, 306),  # 5
        (810, 180, 916, 306),  # 6
        (946, 180, 1042, 306), # 7
        (1064, 180, 1170, 306),# 8
        (1192, 180, 1298, 306),# 9
    ]
    digits = []
    for box in digit_boxes:
        rgba = remove_background(cmb_im.crop(box), bg_color=cmb_bg, tol=36)
        bbox = rgba.getbbox()
        if bbox:
            rgba = rgba.crop(bbox)
        bw, bh = rgba.size
        sc = min(DIG_W / max(1, bw), 16.0 / max(1, bh))
        nw = max(1, int(round(bw * sc)))
        nh = max(1, int(round(bh * sc)))
        res = rgba.resize((nw, nh), Image.Resampling.BILINEAR)
        can = Image.new("RGBA", (DIG_W, DIG_H), (0, 0, 0, 0))
        can.paste(res, ((DIG_W - nw) // 2, (DIG_H - nh) // 2))
        cpx = can.load()
        for y in range(DIG_H):
            for x in range(DIG_W):
                r, g, b, a = cpx[x, y]
                if a < 140:
                    cpx[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 22) and (g > b + 22):
                        g = max(r, b)
                    cpx[x, y] = (r, g, b, 255)
        digits.append(can)

    # New pixel-art HUD frame & Super meters (2688x1512 chroma-key green)
    hud_im = Image.open(os.path.join(raw_dir, "ui", "hud_and_supermeter.png")).convert("RGB")
    hud_bg = hud_im.getpixel((0, 0))

    # Region D: Top Full-Width HUD Frame (288x36)
    top_rgba = remove_background(hud_im.crop((372, 548, 2316, 820)), bg_color=hud_bg, tol=36)
    top_hud = top_rgba.resize((HUD_W, HUD_H), Image.Resampling.BILINEAR)
    tpx = top_hud.load()
    for y in range(HUD_H):
        for x in range(HUD_W):
            r, g, b, a = tpx[x, y]
            if a < 140:
                tpx[x, y] = (0, 0, 0, 0)
            else:
                if (g > r + 22) and (g > b + 22):
                    g = max(r, b)
                tpx[x, y] = (r, g, b, 255)

    # Clean faint red damage-stub pixels inside P1/P2 inner HP troughs to dark navy
    for ty in range(14, 22):
        for tx in list(range(7, 105)) + list(range(183, 281)):
            tpx[tx, ty] = (28, 36, 64, 255)

    tr, tg, tb, _ = tpx[144, 18]
    print(f"Top HUD timer interior center (144,18) RGB=({tr},{tg},{tb}) RGB565=0x{rgb_to_565(tr, tg, tb):04x}")

    # Verify HP bar bottom bezel height in 288x36 (at tx=50)
    hp_bot_ty = max((y for y in range(HUD_H) if tpx[50, y][3] != 0), default=0)
    print(f"Top HUD P1 bezel vertical span at tx=50: bottom ty={hp_bot_ty} (vga_y={10 + 2 * hp_bot_ty + 1})")

    # Regions E & F: P1 Cyan & P2 Pink Super Meters (112x26, clean below Row 3)
    p1_sup_rgba = remove_background(hud_im.crop((76, 1244, 864, 1445)), bg_color=hud_bg, tol=36)
    p1_sup = fit_rgba(p1_sup_rgba, SUP_W, SUP_H, alpha_thresh=135, tight=True)
    p2_sup_rgba = remove_background(hud_im.crop((1824, 1244, 2612, 1445)), bg_color=hud_bg, tol=36)
    p2_sup = fit_rgba(p2_sup_rgba, SUP_W, SUP_H, alpha_thresh=135, tight=True)

    # Regions G & H: 64x14 Empty Super Meter Troughs (0 extra BRAM, fits [10496..12287]!)
    # Replace ONLY glowing cell interiors inside the high-res trough with Row 3's dark
    # navy/plum gradients, preserving all 6 slanted dividers & inner neon bevels.
    def make_empty_super(src_rgba, is_p1):
        emp = src_rgba.copy()
        ep = emp.load()
        ew, eh = emp.size
        for y in range(eh):
            t = max(0.0, min(1.0, (y - 36) / 92.0))
            if is_p1:
                ec = (int(20 + 21 * t), int(30 + 35 * t), int(54 + 45 * t), 255)
            else:
                ec = (int(42 + 44 * t), int(24 + 20 * t), int(52 + 30 * t), 255)
            for x in range(ew):
                r, g, b, a = ep[x, y]
                if a == 0:
                    continue
                if is_p1:
                    in_tr = (38 <= y <= 126 and 92 <= x <= 232) or (74 <= y <= 126 and 232 <= x <= 574)
                    is_gl = (g > 130 and b > 140)
                else:
                    in_tr = (38 <= y <= 126 and 556 <= x <= 696) or (74 <= y <= 126 and 214 <= x <= 556)
                    is_gl = (r > 160 and b > 110)
                if in_tr and is_gl:
                    ep[x, y] = ec
        return fit_rgba(emp, SUP_W, SUP_H, alpha_thresh=135, tight=True)

    p1_sup_emp_full = make_empty_super(p1_sup_rgba, True)
    p2_sup_emp_full = make_empty_super(p2_sup_rgba, False)
    p1_sup_emp = p1_sup_emp_full.crop((15, 4, 79, 18))  # 64x14 exact
    p2_sup_emp = p2_sup_emp_full.crop((33, 4, 97, 18))  # 64x14 exact

    # Region I: 4 x 26x14 Super Level Badges (LV.1, LV.2, LV.3, MAX)
    lvl_boxes = [
        (932, 1313, 1116, 1408),   # 0: LV.1
        (1145, 1313, 1329, 1408),  # 1: LV.2
        (1359, 1313, 1543, 1408),  # 2: LV.3
        (1572, 1313, 1757, 1408),  # 3: MAX
    ]
    lvl_badges = []
    for box in lvl_boxes:
        rgba = remove_background(hud_im.crop(box), bg_color=hud_bg, tol=36)
        lvl_badges.append(fit_rgba(rgba, LVL_W, LVL_H, alpha_thresh=135, tight=True))

    all_imgs = badges + gems + digits + [top_hud, p1_sup, p2_sup, p1_sup_emp, p2_sup_emp] + lvl_badges
    atlas_w = sum(im.width for im in all_imgs)
    atlas_h = max(im.height for im in all_imgs)
    atlas = Image.new("RGB", (atlas_w, atlas_h), (0, 0, 0))
    offsets = []
    cx = 0
    for im in all_imgs:
        atlas.paste(im.convert("RGB"), (cx, 0))
        offsets.append(cx)
        cx += im.width

    quant = atlas.quantize(colors=255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:255 * 3]
    pal_path = os.path.join(mem_dir, "ui_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        f.write("0000\n")
        for i in range(255):
            f.write(f"{rgb_to_565(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]):04x}\n")

    qpx = quant.load()
    buf = [0] * 32768

    def blit(img, ox, base_addr):
        apx = img.load()
        w, h = img.size
        for y in range(h):
            for x in range(w):
                if apx[x, y][3] == 0:
                    buf[base_addr + y * w + x] = 0
                else:
                    buf[base_addr + y * w + x] = qpx[ox + x, y] + 1

    # Region A: 0..8191 (2 x 128x32 combo badges)
    for i in range(2):
        blit(badges[i], offsets[i], i * 4096)
    # Region B: 8192..10495 (4 x 24x24 round win gems = 576 each)
    for i in range(4):
        blit(gems[i], offsets[2 + i], 8192 + i * 576)
    # Region G: 10496..11391 (64x14 P1 empty super trough = 896 B)
    blit(p1_sup_emp, offsets[19], 10496)
    # Region H: 11392..12287 (64x14 P2 empty super trough = 896 B)
    blit(p2_sup_emp, offsets[20], 11392)
    # Region C: 12288..14847 (10 x 16x16 golden italic digits = 256 each)
    for i in range(10):
        blit(digits[i], offsets[6 + i], 12288 + i * 256)
    # Region I: 14848..16303 (4 x 26x14 super level badges = 364 each)
    for i in range(4):
        blit(lvl_badges[i], offsets[21 + i], 14848 + i * 364)
    # Region D: 16384..26751 (288x36 top HUD frame = 10,368 B)
    blit(top_hud, offsets[16], 16384)
    # Region E: 26752..29663 (112x26 P1 cyan super meter = 2,912 B)
    blit(p1_sup, offsets[17], 26752)
    # Region F: 29664..32575 (112x26 P2 pink super meter = 2,912 B)
    blit(p2_sup, offsets[18], 29664)

    mem_path = os.path.join(mem_dir, "ui_art.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for b in buf:
            f.write(f"{b:02x}\n")

    print(f"Generated {mem_path} ({len(buf)} x 8-bit) and {pal_path} (256 entries)")


def convert_banners(raw_dir, mem_dir):
    # IDs 0..3: existing round-end PNGs
    names = ["ko_p1_win.png", "ko_p2_win.png", "draw.png", "time_over.png"]
    banners_rgba = []
    for name in names:
        im = Image.open(os.path.join(raw_dir, "banners", name)).convert("RGB")
        rgba = remove_background(im, bg_color=im.getpixel((0, 0)), tol=36)
        banners_rgba.append(fit_rgba(rgba, BAN_W, BAN_H, alpha_thresh=145, tight=True))

    # IDs 4..7: ROUND 1, ROUND 2, ROUND 3, FIGHT! from rounds_and_fight_banner.png
    rf_im = Image.open(os.path.join(raw_dir, "banners", "rounds_and_fight_banner.png")).convert("RGB")
    rf_bg = rf_im.getpixel((0, 0))
    rf_boxes = [
        (424, 68, 2260, 380),    # ID 4: ROUND 1
        (424, 424, 2260, 736),   # ID 5: ROUND 2
        (424, 780, 2260, 1092),  # ID 6: ROUND 3
        (308, 1128, 2380, 1452), # ID 7: FIGHT!
    ]
    for box in rf_boxes:
        rgba = remove_background(rf_im.crop(box), bg_color=rf_bg, tol=36)
        banners_rgba.append(fit_rgba(rgba, BAN_W, BAN_H, alpha_thresh=145, tight=True))

    strip = Image.new("RGB", (BAN_W * len(banners_rgba), BAN_H), (0, 0, 0))
    for i, bn in enumerate(banners_rgba):
        strip.paste(bn.convert("RGB"), (i * BAN_W, 0))

    # Quantize all 8 banners to 31 colors (+ index 0 transparent = 5-bit indexed)
    quant = strip.quantize(colors=31, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:31 * 3]

    pal_path = os.path.join(mem_dir, "banner_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        f.write("0000\n")
        for i in range(31):
            f.write(f"{rgb_to_565(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]):04x}\n")

    qpx = quant.load()
    written = 0
    mem_path = os.path.join(mem_dir, "banners.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for i, bn in enumerate(banners_rgba):
            apx = bn.load()
            for y in range(BAN_H):
                for x in range(BAN_W):
                    if apx[x, y][3] == 0:
                        f.write("00\n")
                    else:
                        f.write(f"{(qpx[i * BAN_W + x, y] + 1):02x}\n")
                    written += 1
        while written < 65536:
            f.write("00\n")
            written += 1

    print(f"Generated {mem_path} ({written} x 5-bit, {len(banners_rgba)} banners) and {pal_path} (32 entries)")


def convert_attack_fx(raw_dir, mem_dir):
    names = ["punch_fx.png", "kick_fx.png", "super_fx.png"]
    fx_rgba = []
    for name in names:
        im = Image.open(os.path.join(raw_dir, "fx", name)).convert("RGB")
        rgba = remove_background(im, bg_color=im.getpixel((0, 0)), tol=36)
        fx_rgba.append(fit_rgba(rgba, FX_SIZE, FX_SIZE, alpha_thresh=140, tight=True))

    strip = Image.new("RGB", (FX_SIZE * len(names), FX_SIZE), (0, 0, 0))
    for i, fx in enumerate(fx_rgba):
        strip.paste(fx.convert("RGB"), (i * FX_SIZE, 0))

    # Quantize 3 FX frames to 63 colors (+ index 0 transparent = 6-bit indexed, padded to 16,384)
    quant = strip.quantize(colors=63, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:63 * 3]

    pal_path = os.path.join(mem_dir, "fx_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        f.write("0000\n")
        for i in range(63):
            f.write(f"{rgb_to_565(raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]):04x}\n")

    qpx = quant.load()
    written = 0
    mem_path = os.path.join(mem_dir, "attack_fx.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for i, fx in enumerate(fx_rgba):
            apx = fx.load()
            for y in range(FX_SIZE):
                for x in range(FX_SIZE):
                    if apx[x, y][3] == 0:
                        f.write("00\n")
                    else:
                        f.write(f"{(qpx[i * FX_SIZE + x, y] + 1):02x}\n")
                    written += 1
        while written < 16384:
            f.write("00\n")
            written += 1

    print(f"Generated {mem_path} ({written} x 6-bit) and {pal_path} (64 entries)")


def main():
    assets_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    raw_dir = os.path.join(assets_dir, "raw")
    mem_dir = os.path.join(assets_dir, "mem")
    os.makedirs(mem_dir, exist_ok=True)

    convert_background(raw_dir, mem_dir)
    convert_roster(raw_dir, mem_dir)
    convert_projectiles(raw_dir, mem_dir)
    convert_select_bg(raw_dir, mem_dir)
    convert_ui_art(raw_dir, mem_dir)
    convert_banners(raw_dir, mem_dir)
    convert_attack_fx(raw_dir, mem_dir)

    # Remove obsolete pre-roster P1/P2 ROMs if present
    for old in ("p1_sprites.mem", "p1_palette.mem", "p2_sprites.mem", "p2_palette.mem"):
        p = os.path.join(mem_dir, old)
        if os.path.exists(p):
            os.remove(p)
            print(f"Removed obsolete {p}")


if __name__ == "__main__":
    main()
