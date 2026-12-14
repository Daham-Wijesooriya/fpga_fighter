#!/usr/bin/env python3
"""
Convert high-resolution PNG art assets into Xilinx BRAM .mem initialization files:
  1. assets/background.png -> assets/bg_stage.mem (320x240, 16-bit RGB565)
  2. assets/sprite_sheet_preview_new.png ->
       assets/p1_sprites.mem (9 x 64x128, 8-bit palette index, 0 = transparent)
       assets/p1_palette.mem (256 x 16-bit RGB565)
       assets/p2_sprites.mem (9 x 64x128, 8-bit palette index, 0 = transparent)
       assets/p2_palette.mem (256 x 16-bit RGB565)
"""

import os
from collections import deque
from PIL import Image

BG_W, BG_H = 320, 240
SPR_W, SPR_H = 64, 128
NUM_FRAMES = 9
BAN_W, BAN_H = 160, 64
FX_SIZE = 64


def rgb_to_565(r, g, b):
    return ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3)


def convert_background(assets_dir):
    src_path = os.path.join(assets_dir, "background.png")
    im = Image.open(src_path).convert("RGB")
    im_small = im.resize((BG_W, BG_H), Image.Resampling.LANCZOS)
    px = im_small.load()

    mem_path = os.path.join(assets_dir, "bg_stage.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for y in range(BG_H):
            for x in range(BG_W):
                r, g, b = px[x, y]
                f.write(f"{rgb_to_565(r, g, b):04x}\n")

    print(f"Generated {mem_path} ({BG_W * BG_H} x 16-bit RGB565)")


def remove_background(cell_rgb, bg_color=(0, 255, 0), tol=36):
    """
    Remove sprite backdrop cleanly:
      - If backdrop is chroma-key green (G >> R, B), remove all green-key
        pixels everywhere (including enclosed gaps between limbs/headband)
        and de-fringe edge pixels so zero green halo appears after resize.
      - Otherwise fall back to border flood-fill.
    """
    w, h = cell_rgb.size
    px = cell_rgb.load()
    is_green_key = (bg_color[1] > 180) and (bg_color[1] > bg_color[0] + 80) and (bg_color[1] > bg_color[2] + 80)

    rgba = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out_px = rgba.load()

    if is_green_key:
        for y in range(h):
            for x in range(w):
                r, g, b = px[x, y]
                if (g > 140) and (g > r + 45) and (g > b + 45):
                    out_px[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 20) and (g > b + 20):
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


def convert_fighter_row(sheet, row_idx, out_spr_path, out_pal_path):
    cell_w = sheet.width // NUM_FRAMES
    cell_h = sheet.height // 2
    bg_color = sheet.getpixel((0, 0))

    frames_rgba = []
    for f_idx in range(NUM_FRAMES):
        x0 = f_idx * cell_w
        y0 = row_idx * cell_h
        cell = sheet.crop((x0, y0, x0 + cell_w, y0 + cell_h))
        rgba = remove_background(cell, bg_color=bg_color, tol=36)
        resized = rgba.resize((SPR_W, SPR_H), Image.Resampling.BILINEAR)
        rpx = resized.load()
        for y in range(SPR_H):
            for x in range(SPR_W):
                r, g, b, a = rpx[x, y]
                if a < 160:
                    rpx[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 25) and (g > b + 25):
                        g = max(r, b)
                    rpx[x, y] = (r, g, b, 255)
        frames_rgba.append(resized)

    strip = Image.new("RGB", (SPR_W * NUM_FRAMES, SPR_H), (0, 0, 0))
    for i, fr in enumerate(frames_rgba):
        strip.paste(fr.convert("RGB"), (i * SPR_W, 0))

    quant = strip.quantize(colors=255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:255 * 3]

    pal_565 = [0]
    for i in range(255):
        r, g, b = raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]
        pal_565.append(rgb_to_565(r, g, b))

    with open(out_pal_path, "w", encoding="ascii") as f:
        for c in pal_565:
            f.write(f"{c:04x}\n")

    qpx = quant.load()
    with open(out_spr_path, "w", encoding="ascii") as f:
        for i, fr in enumerate(frames_rgba):
            apx = fr.load()
            for y in range(SPR_H):
                for x in range(SPR_W):
                    if apx[x, y][3] == 0:
                        f.write("00\n")
                    else:
                        idx = qpx[i * SPR_W + x, y] + 1
                        f.write(f"{idx:02x}\n")

    print(f"Generated {out_spr_path} ({NUM_FRAMES * SPR_W * SPR_H} x 8-bit) and {out_pal_path}")


def convert_banners(assets_dir):
    """
    Convert 4 chroma-key green banner PNGs into a single 8-bit indexed BRAM ROM
    (4 x 160x64 = 40,960 bytes) + shared 256-entry RGB565 palette.
      ID 0: ko_p1_win.png
      ID 1: ko_p2_win.png
      ID 2: draw.png
      ID 3: time_over.png
    """
    names = ["ko_p1_win.png", "ko_p2_win.png", "draw.png", "time_over.png"]
    banners_rgba = []

    for name in names:
        p = os.path.join(assets_dir, name)
        im = Image.open(p).convert("RGB")
        rgba = remove_background(im, bg_color=im.getpixel((0, 0)), tol=36)
        # Auto-crop transparent margins with small padding so banner fills 160x64 cleanly
        bbox = rgba.getbbox()
        if bbox:
            rgba = rgba.crop(bbox)
        # Fit preserving aspect ratio inside 160x64 centered
        bw, bh = rgba.size
        scale = min(BAN_W / bw, BAN_H / bh)
        nw = max(1, int(round(bw * scale)))
        nh = max(1, int(round(bh * scale)))
        resized = rgba.resize((nw, nh), Image.Resampling.BILINEAR)
        canvas = Image.new("RGBA", (BAN_W, BAN_H), (0, 0, 0, 0))
        canvas.paste(resized, ((BAN_W - nw) // 2, (BAN_H - nh) // 2))
        cpx = canvas.load()
        for y in range(BAN_H):
            for x in range(BAN_W):
                r, g, b, a = cpx[x, y]
                if a < 150:
                    cpx[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 25) and (g > b + 25):
                        g = max(r, b)
                    cpx[x, y] = (r, g, b, 255)
        banners_rgba.append(canvas)

    strip = Image.new("RGB", (BAN_W * len(names), BAN_H), (0, 0, 0))
    for i, bn in enumerate(banners_rgba):
        strip.paste(bn.convert("RGB"), (i * BAN_W, 0))

    quant = strip.quantize(colors=255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:255 * 3]

    pal_path = os.path.join(assets_dir, "banner_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        f.write("0000\n")
        for i in range(255):
            r, g, b = raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]
            f.write(f"{rgb_to_565(r, g, b):04x}\n")

    qpx = quant.load()
    mem_path = os.path.join(assets_dir, "banners.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for i, bn in enumerate(banners_rgba):
            apx = bn.load()
            for y in range(BAN_H):
                for x in range(BAN_W):
                    if apx[x, y][3] == 0:
                        f.write("00\n")
                    else:
                        idx = qpx[i * BAN_W + x, y] + 1
                        f.write(f"{idx:02x}\n")

    print(f"Generated {mem_path} ({len(names) * BAN_W * BAN_H} x 8-bit) and {pal_path}")


def convert_attack_fx(assets_dir):
    """
    Convert 3 chroma-key green attack FX PNGs into a single 8-bit indexed BRAM
    ROM (3 x 64x64 = 12,288 bytes, ~4 RAMB36E1) + shared 256-entry RGB565 palette.
      ID 0: punch_fx.png (electric blue plasma burst)
      ID 1: kick_fx.png  (fiery magenta-gold crescent slash)
      ID 2: super_fx.png (massive cyan-magenta-gold energy nova)
    """
    names = ["punch_fx.png", "kick_fx.png", "super_fx.png"]
    fx_rgba = []

    for name in names:
        p = os.path.join(assets_dir, name)
        im = Image.open(p).convert("RGB")
        rgba = remove_background(im, bg_color=im.getpixel((0, 0)), tol=36)
        bbox = rgba.getbbox()
        if bbox:
            rgba = rgba.crop(bbox)
        bw, bh = rgba.size
        scale = min(FX_SIZE / bw, FX_SIZE / bh)
        nw = max(1, int(round(bw * scale)))
        nh = max(1, int(round(bh * scale)))
        resized = rgba.resize((nw, nh), Image.Resampling.BILINEAR)
        canvas = Image.new("RGBA", (FX_SIZE, FX_SIZE), (0, 0, 0, 0))
        canvas.paste(resized, ((FX_SIZE - nw) // 2, (FX_SIZE - nh) // 2))
        cpx = canvas.load()
        for y in range(FX_SIZE):
            for x in range(FX_SIZE):
                r, g, b, a = cpx[x, y]
                if a < 140:
                    cpx[x, y] = (0, 0, 0, 0)
                else:
                    if (g > r + 25) and (g > b + 25):
                        g = max(r, b)
                    cpx[x, y] = (r, g, b, 255)
        fx_rgba.append(canvas)

    strip = Image.new("RGB", (FX_SIZE * len(names), FX_SIZE), (0, 0, 0))
    for i, fx in enumerate(fx_rgba):
        strip.paste(fx.convert("RGB"), (i * FX_SIZE, 0))

    quant = strip.quantize(colors=255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    raw_pal = quant.getpalette()[:255 * 3]

    pal_path = os.path.join(assets_dir, "fx_palette.mem")
    with open(pal_path, "w", encoding="ascii") as f:
        f.write("0000\n")
        for i in range(255):
            r, g, b = raw_pal[i * 3], raw_pal[i * 3 + 1], raw_pal[i * 3 + 2]
            f.write(f"{rgb_to_565(r, g, b):04x}\n")

    qpx = quant.load()
    mem_path = os.path.join(assets_dir, "attack_fx.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for i, fx in enumerate(fx_rgba):
            apx = fx.load()
            for y in range(FX_SIZE):
                for x in range(FX_SIZE):
                    if apx[x, y][3] == 0:
                        f.write("00\n")
                    else:
                        idx = qpx[i * FX_SIZE + x, y] + 1
                        f.write(f"{idx:02x}\n")

    print(f"Generated {mem_path} ({len(names) * FX_SIZE * FX_SIZE} x 8-bit) and {pal_path}")


def main():
    assets_dir = os.path.dirname(os.path.abspath(__file__))
    convert_background(assets_dir)

    sheet_path = os.path.join(assets_dir, "sprite_sheet_preview_new.png")
    sheet = Image.open(sheet_path).convert("RGB")
    convert_fighter_row(
        sheet, 0,
        os.path.join(assets_dir, "p1_sprites.mem"),
        os.path.join(assets_dir, "p1_palette.mem"),
    )
    convert_fighter_row(
        sheet, 1,
        os.path.join(assets_dir, "p2_sprites.mem"),
        os.path.join(assets_dir, "p2_palette.mem"),
    )
    convert_banners(assets_dir)
    convert_attack_fx(assets_dir)


if __name__ == "__main__":
    main()
