#!/usr/bin/env python3
"""
Generate Phase 4 BRAM pixel-art sprite ROM (assets/fighter_sprites.mem)
and a visual preview sheet (assets/sprite_sheet_preview.png) for FPGA Fighter.

Sprite format:
  - 8 animation frames x 32 wide x 64 tall = 16,384 texels
  - Each texel is a 4-bit palette index (0 = transparent, 1..15 = color)
  - Rendered at 2x2 integer scale on 640x480 VGA => 64x128 px fighter
  - Address layout: {frame_id[2:0], y[5:0], x[4:0]} (14-bit address)

Frames:
  0: IDLE_0   (fighting guard stance, fists up)
  1: IDLE_1   (breathing bob + headband sway)
  2: WALK_0   (forward martial arts stride)
  3: WALK_1   (rear stride / passing step)
  4: JUMP     (airborne tucked knee / flying kick pose)
  5: CROUCH   (low crouched guard in bottom 42 texels = 84 px)
  6: ATTACK   (lunging straight punch with glowing fist)
  7: HIT_KO   (staggered recoil; rotated 90 deg on floor for KO)
"""

import os
import struct
import zlib

W = 32
H = 64
NUM_FRAMES = 9

# Palette index meanings (mapped to P1 Blue/Cyan & P2 Red/Gold in Verilog):
#  0: Transparent
#  1: Outline (near-black)
#  2: Gi / Primary dark shade
#  3: Gi / Primary main color
#  4: Gi / Primary highlight
#  5: Headband & Belt accent (bright contrasting color)
#  6: Headband shadow
#  7: Skin shadow
#  8: Skin main
#  9: Skin highlight
# 10: Hair dark
# 11: Hair highlight
# 12: Gloves / Wraps main
# 13: Gloves / Wraps highlight
# 14: Boots / Pants dark
# 15: Energy / Visor / Eye glint (pure white/gold)

P1_PALETTE_RGB = [
    (0, 0, 0),        # 0 transparent
    (16, 18, 28),     # 1 outline
    (16, 48, 128),    # 2 gi dark blue
    (32, 96, 224),    # 3 gi arcade blue
    (88, 164, 255),   # 4 gi highlight
    (255, 220, 48),   # 5 gold headband/belt
    (196, 136, 16),   # 6 gold shadow
    (184, 122, 86),   # 7 skin shadow
    (240, 182, 140),  # 8 skin main
    (255, 216, 184),  # 9 skin highlight
    (36, 28, 44),     # 10 hair dark
    (76, 64, 96),     # 11 hair highlight
    (232, 240, 255),  # 12 hand wraps / gloves
    (0, 232, 255),    # 13 cyan energy / trim
    (24, 36, 72),     # 14 pants / boots dark
    (255, 255, 255),  # 15 white glint
]

P2_PALETTE_RGB = [
    (0, 0, 0),        # 0 transparent
    (24, 12, 16),     # 1 outline
    (128, 20, 28),    # 2 gi dark crimson
    (216, 36, 48),    # 3 gi arcade red
    (255, 96, 88),    # 4 gi highlight
    (255, 192, 32),   # 5 gold headband/belt
    (184, 108, 12),   # 6 gold shadow
    (176, 112, 78),   # 7 skin shadow
    (232, 172, 128),  # 8 skin main
    (255, 208, 172),  # 9 skin highlight
    (28, 20, 24),     # 10 hair dark
    (84, 52, 56),     # 11 hair highlight
    (255, 224, 120),  # 12 gold gloves
    (255, 120, 24),   # 13 fiery orange trim
    (48, 20, 28),     # 14 pants / boots dark
    (255, 255, 255),  # 15 white glint
]


def new_grid():
    return [[0 for _ in range(W)] for _ in range(H)]


def put(g, x, y, c):
    if 0 <= x < W and 0 <= y < H:
        g[y][x] = c


def rect(g, x0, y0, x1, y1, c):
    for y in range(y0, y1):
        for x in range(x0, x1):
            put(g, x, y, c)


def line(g, x0, y0, x1, y1, c, thick=1):
    steps = max(abs(x1 - x0), abs(y1 - y0), 1)
    for i in range(steps + 1):
        x = round(x0 + (x1 - x0) * i / steps)
        y = round(y0 + (y1 - y0) * i / steps)
        for dy in range(thick):
            for dx in range(thick):
                put(g, x + dx, y + dy, c)


def add_outline(g):
    out = [row[:] for row in g]
    for y in range(H):
        for x in range(W):
            if g[y][x] == 0:
                for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < W and 0 <= ny < H and g[ny][nx] != 0:
                        out[y][x] = 1
                        break
    return out


def draw_head(g, cx, top_y, tail_dy=0, hurt=False):
    # Hair spiky crown
    rect(g, cx - 4, top_y, cx + 4, top_y + 4, 10)
    put(g, cx - 5, top_y + 1, 10)
    put(g, cx - 3, top_y - 1, 10)
    put(g, cx, top_y - 1, 11)
    put(g, cx + 2, top_y, 11)
    put(g, cx + 4, top_y + 2, 10)
    # Headband
    rect(g, cx - 4, top_y + 3, cx + 5, top_y + 5, 5)
    # Flowing headband tails behind head (left side, since facing right)
    put(g, cx - 5, top_y + 4 + tail_dy, 5)
    put(g, cx - 6, top_y + 5 + tail_dy, 5)
    put(g, cx - 7, top_y + 6 + tail_dy, 6)
    put(g, cx - 8, top_y + 6 + tail_dy, 6)
    # Face
    rect(g, cx - 3, top_y + 5, cx + 5, top_y + 11, 8)
    rect(g, cx - 3, top_y + 5, cx - 1, top_y + 11, 7)
    put(g, cx + 3, top_y + 6, 9)
    # Eye & determined brow
    if hurt:
        put(g, cx + 2, top_y + 6, 1)
        put(g, cx + 3, top_y + 7, 1)
        put(g, cx + 2, top_y + 8, 1)
        rect(g, cx + 1, top_y + 9, cx + 4, top_y + 10, 1)
    else:
        put(g, cx + 2, top_y + 6, 1)
        put(g, cx + 3, top_y + 6, 1)
        put(g, cx + 3, top_y + 7, 15)
        put(g, cx + 2, top_y + 7, 1)


def draw_torso(g, cx, top_y, crouch=False):
    th = 13 if crouch else 17
    # Main gi jacket
    rect(g, cx - 5, top_y, cx + 6, top_y + th, 3)
    rect(g, cx - 5, top_y, cx - 2, top_y + th, 2)
    rect(g, cx + 3, top_y + 1, cx + 5, top_y + th - 3, 4)
    # V-neck chest skin
    rect(g, cx, top_y, cx + 3, top_y + 4, 8)
    put(g, cx + 1, top_y + 4, 7)
    # Martial arts belt
    belt_y = top_y + th - 3
    rect(g, cx - 5, belt_y, cx + 6, belt_y + 2, 5)
    put(g, cx + 1, belt_y + 2, 6)
    put(g, cx + 2, belt_y + 3, 5)


def draw_leg(g, hip_x, hip_y, foot_x, foot_y):
    # Thigh + shin pants
    line(g, hip_x, hip_y, foot_x, foot_y - 3, 14, thick=4)
    line(g, hip_x + 1, hip_y, foot_x + 1, foot_y - 3, 2, thick=2)
    # Foot / boot with bright wrap
    rect(g, foot_x - 1, foot_y - 3, foot_x + 5, foot_y, 12)
    rect(g, foot_x - 1, foot_y - 1, foot_x + 6, foot_y + 1, 14)


def draw_arm(g, sh_x, sh_y, hand_x, hand_y, glow=False):
    # Sleeve & forearm
    line(g, sh_x, sh_y, hand_x, hand_y, 8, thick=3)
    rect(g, sh_x - 1, sh_y - 1, sh_x + 3, sh_y + 4, 3)
    # Fist / glove
    c_main = 15 if glow else 12
    c_trim = 13 if glow else 5
    rect(g, hand_x - 1, hand_y - 1, hand_x + 4, hand_y + 3, c_main)
    rect(g, hand_x - 2, hand_y, hand_x - 1, hand_y + 2, c_trim)


def make_idle(bob=0):
    g = new_grid()
    # Legs (wide martial arts stance, feet at y=62)
    draw_leg(g, 11, 37 + bob, 7, 62)
    draw_leg(g, 18, 37 + bob, 22, 62)
    # Back arm (guarding near chin)
    draw_arm(g, 11, 22 + bob, 19, 25 + bob)
    # Torso & head
    draw_torso(g, 15, 20 + bob)
    draw_head(g, 15, 8 + bob, tail_dy=bob)
    # Front arm (lead fist raised)
    draw_arm(g, 18, 22 + bob, 24, 21 + bob)
    return add_outline(g)


def make_walk(step=0):
    g = new_grid()
    if step == 0:
        draw_leg(g, 12, 37, 5, 62)
        draw_leg(g, 18, 37, 24, 61)
        draw_arm(g, 11, 22, 18, 26)
        draw_torso(g, 16, 20)
        draw_head(g, 16, 8, tail_dy=1)
        draw_arm(g, 19, 22, 25, 22)
    else:
        draw_leg(g, 13, 36, 11, 62)
        draw_leg(g, 17, 36, 19, 62)
        draw_arm(g, 11, 21, 20, 24)
        draw_torso(g, 15, 19)
        draw_head(g, 15, 7, tail_dy=0)
        draw_arm(g, 18, 21, 23, 20)
    return add_outline(g)


def make_jump():
    g = new_grid()
    # Back leg bent down, front knee tucked high
    draw_leg(g, 11, 34, 6, 52)
    draw_leg(g, 18, 33, 24, 45)
    draw_arm(g, 10, 19, 17, 23)
    draw_torso(g, 15, 17)
    draw_head(g, 16, 5, tail_dy=-1)
    draw_arm(g, 19, 18, 25, 14)
    return add_outline(g)


def make_crouch():
    # Fits cleanly inside bottom 42 texels (y = 22..63 => 84 px on screen!)
    g = new_grid()
    draw_leg(g, 11, 49, 6, 62)
    draw_leg(g, 18, 49, 23, 62)
    draw_arm(g, 11, 37, 19, 41)
    draw_torso(g, 15, 36, crouch=True)
    draw_head(g, 16, 24, tail_dy=1)
    draw_arm(g, 19, 37, 24, 37)
    return add_outline(g)


def make_attack():
    g = new_grid()
    # Deep lunging punch leaning right
    draw_leg(g, 10, 38, 4, 62)
    draw_leg(g, 19, 38, 24, 62)
    draw_arm(g, 11, 23, 10, 29)
    draw_torso(g, 16, 20)
    draw_head(g, 18, 8, tail_dy=1)
    # Extended glowing strike arm all the way to right edge
    draw_arm(g, 19, 22, 27, 22, glow=True)
    # Speed streaks around punch
    rect(g, 25, 20, 30, 21, 13)
    rect(g, 25, 25, 30, 26, 13)
    return add_outline(g)


def make_hit_ko():
    g = new_grid()
    # Leaning back in hitstun / recoil
    draw_leg(g, 13, 38, 9, 62)
    draw_leg(g, 19, 38, 23, 62)
    draw_arm(g, 10, 22, 5, 26)
    draw_torso(g, 14, 21)
    draw_head(g, 11, 9, tail_dy=2, hurt=True)
    draw_arm(g, 17, 22, 21, 17)
    return add_outline(g)


def make_kick():
    g = new_grid()
    # Planted back standing leg
    draw_leg(g, 11, 38, 9, 62)
    # Guard arms tucked for balance
    draw_arm(g, 10, 22, 6, 26)
    draw_torso(g, 13, 20)
    draw_head(g, 12, 8, tail_dy=1)
    draw_arm(g, 16, 22, 19, 25)
    # Extended side-kick leg thrusting all the way to the right edge
    line(g, 16, 39, 27, 36, 14, thick=4)
    line(g, 17, 39, 27, 36, 2, thick=2)
    # Glowing foot / boot impact at tip of kick
    rect(g, 26, 34, 31, 39, 15)
    rect(g, 25, 35, 27, 38, 13)
    # Speed lines above & below kicking leg
    rect(g, 22, 32, 30, 33, 13)
    rect(g, 22, 40, 30, 41, 13)
    return add_outline(g)


def write_png(path, width, height, rgb_bytes):
    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data +
                struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)
        raw.extend(rgb_bytes[y * stride:(y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw), 9)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", ihdr))
        f.write(chunk(b"IDAT", idat))
        f.write(chunk(b"IEND", b""))


def main():
    out_dir = os.path.dirname(os.path.abspath(__file__))
    frames = [
        make_idle(0),   # 0: IDLE_0
        make_idle(1),   # 1: IDLE_1
        make_walk(0),   # 2: WALK_0
        make_walk(1),   # 3: WALK_1
        make_jump(),    # 4: JUMP
        make_crouch(),  # 5: CROUCH
        make_attack(),  # 6: ATTACK (punch)
        make_hit_ko(),  # 7: HIT_KO
        make_kick(),    # 8: KICK
    ]

    mem_path = os.path.join(out_dir, "fighter_sprites.mem")
    with open(mem_path, "w", encoding="ascii") as f:
        for fr in frames:
            for y in range(H):
                for x in range(W):
                    f.write(f"{fr[y][x]:x}\n")

    # Export a 2x scaled preview PNG showing P1 (top row) and P2 (bottom row)
    scale = 2
    pw = NUM_FRAMES * W * scale
    ph = 2 * H * scale
    rgb = bytearray(pw * ph * 3)
    for row_idx, pal in enumerate((P1_PALETTE_RGB, P2_PALETTE_RGB)):
        for f_idx, fr in enumerate(frames):
            for y in range(H):
                for x in range(W):
                    idx = fr[y][x]
                    r, g_c, b = (32, 24, 48) if idx == 0 else pal[idx]
                    for sy in range(scale):
                        for sx in range(scale):
                            px = (f_idx * W + x) * scale + sx
                            py = (row_idx * H + y) * scale + sy
                            off = (py * pw + px) * 3
                            rgb[off] = r
                            rgb[off + 1] = g_c
                            rgb[off + 2] = b

    png_path = os.path.join(out_dir, "sprite_sheet_preview.png")
    write_png(png_path, pw, ph, rgb)
    print(f"Generated {mem_path} ({NUM_FRAMES * W * H} entries) and {png_path}")


if __name__ == "__main__":
    main()
