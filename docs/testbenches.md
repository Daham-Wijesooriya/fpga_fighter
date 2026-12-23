# FPGA Fighter — Testbench Verification Summary

This document summarizes all standalone unit testbenches and the full-system VGA frame-capture testbench verified in **Vivado Simulator (`xsim` v2025.2)**. Every testbench is self-checking and completed with **`0` errors**.

---

## Summary Table

| # | Testbench | Module(s) Under Test | Simulation Duration | Key Verification Checks | Status |
| --- | --- | --- | --- | --- | --- |
| 1 | `sim/tb_vga_sync.v` | `vga_sync` | `16.80 ms` (1 full frame) | `800×525` timing, `307,200` active px, `HSYNC=96`, `VSYNC=2` lines, `frame_tick=1` | **PASS** |
| 2 | `sim/tb_ps2_keyboard.v` | `ps2_rx`, `keyboard_decoder` | `140.0 µs` | 11-bit PS/2 frames, P1/P2 make & break, `0xE0` & non-`0xE0` arrows, Numpad `1`/`3`/`0`, bad-parity rejection | **PASS** |
| 3 | `sim/tb_fighter_physics.v` | `fighter_physics` | `3,216 ns` | Walk, wall clamp, pushbox separation, crouch height, jump arc, `move_lock`, knockback, KO height, `round_reset` | **PASS** |
| 4 | `sim/tb_fighter_fsm.v` | `fighter_fsm` | `1,408 ns` | Punch & Kick frame data/hitboxes, single-hit lockout, hold-back block, hitstun, KO & `round_reset` | **PASS** |
| 5 | `sim/tb_round_manager.v` | `round_manager` | `99.47 µs` | `99 → 00` countdown, KO win, early rematch, double-KO draw, 180-frame auto-reset, `TIME OVER` | **PASS** |
| 6 | `sim/tb_sprite_pipeline.v` | `sprite_rom`, `sprite_renderer` | `24.60 µs` | 15-bit BRAM load (`fighter_sprites.mem`), horizontal flip symmetry, dual palettes, hitstun flash, KO rotation | **PASS** |
| 7 | `sim/tb_vga_ppm.v` | `top_fighter` (Full System) | `15.36 ms` | Full `640×480` PPM capture (`307,200` px), strict zero RGB during blanking (`0` violations), `frame_tick=1` | **PASS** |

---

## 1. VGA Timing Generator (`tb_vga_sync`)
- **Module:** `src/vga_sync.v`
- **Testbench:** `sim/tb_vga_sync.v`
- **Verified Results:**
  - Total pixel ticks per frame: `0x668a0` (`420,000` = `800 × 525`)
  - Active visible pixels: `0x4b000` (`307,200` = `640 × 480`)
  - `HSYNC` low width on line 0: `0x60` (`96` pixels)
  - `VSYNC` low width: `0x640` (`1,600` pixels = `2` scanlines)
  - `frame_tick`: `1` single-cycle pulse at `(pixel_x = 0, pixel_y = 480)`
  - `errors = 0`

<p align="center">
  <img src="tb/vga_sync.png" alt="tb_vga_sync Waveform" />
</p>

---

## 2. PS/2 Receiver & Keyboard Decoder (`tb_ps2_keyboard`)
- **Modules:** `src/ps2_rx.v`, `src/keyboard_decoder.v`
- **Testbench:** `sim/tb_ps2_keyboard.v`
- **Verified Results:**
  - Bit-accurate 11-bit PS/2 Set-2 serial frames decoded in sequence: `1c` (`A`), `2b` (`F`), `34` (`G`), `f0 1c` (`A` break), `e0 6b` (`Left` make), `e0 f0 6b` (`Left` break), `75` (`Up` without `E0`), `f0 75` (`Up` break), `33` (`H` kick), `69` (`Numpad 1`), `7a` (`Numpad 3`), `70` (`Numpad 0`), `29` (`Space` rematch)
  - Corrupted odd-parity frame (`0x23` / `D`) cleanly rejected (`p1_right` stays `0`)
  - `errors = 0`

<p align="center">
  <img src="tb/ps2_keyboard.png" alt="tb_ps2_keyboard Waveform" />
</p>

---

## 3. Fighter Physics (`tb_fighter_physics`)
- **Module:** `src/fighter_physics.v`
- **Testbench:** `sim/tb_fighter_physics.v`
- **Verified Results:**
  - Walk left clamped at `STAGE_LEFT = 0x010` (`16`)
  - Walk right clamped against opponent pushbox at `x = 0x174` (`372 = 436 - 64`)
  - Grounded crouch sets `is_crouching = 1` and reduces `height` from `0x80` (`128`) to `0x54` (`84`)
  - Jump arc lifts off floor (`on_ground = 0`), reaches apex `min_y = 0x104` (`260`), and lands at `y_bottom = 0x17c` (`380`)
  - `move_lock` freezes player walking while `kb_pulse` pushes fighter back; `is_ko` sets `height = 0x24` (`36`); `round_reset` restores `(140, 380)`
  - `errors = 0`

<p align="center">
  <img src="tb/fighter_physics.png" alt="tb_fighter_physics Waveform" />
</p>

---

## 4. Combat Finite State Machine (`tb_fighter_fsm`)
- **Module:** `src/fighter_fsm.v`
- **Testbench:** `sim/tb_fighter_fsm.v`
- **Verified Results:**
  - **Punch:** 4-frame startup → active hitbox `[0x0cc..0x0f8]` (`[204..248]`, 44 px reach) → single-hit lockout on `my_hit_landed`, `super_meter` increases to `0x12` (`18`)
  - **Kick:** 6-frame startup (`atk_is_kick = 1`) → active hitbox `[0x0cc..0x108]` (`[204..264]`, 60 px reach) → `super_meter` increases to `0x28` (`40`)
  - **Block:** Hold-back (`move_left`) + `got_hit` enters `ST_BLOCK (5)`, takes 2 chip damage (`hp: 0x64 → 0x62`), light knockback (`kb_heavy = 0`)
  - **Hitstun & KO:** Unblocked normal hit enters `ST_HITSTUN (6)` (`hp: 0x62 → 0x58`, `kb_heavy = 1`); 4 super hits drain `hp` (`0x3f → 0x26 → 0x0d → 0x00`) into `ST_KO (7)`; `round_reset` restores `hp = 0x64` (`100`) and `ST_IDLE (0)`
  - `errors = 0`

<p align="center">
  <img src="tb/fighter_fsm_1.png" alt="tb_fighter_fsm Waveform (Controls & States)" />
</p>
<p align="center">
  <img src="tb/fighter_fsm_2.png" alt="tb_fighter_fsm Waveform (Hitboxes & Flags)" />
</p>

---

## 5. Round Manager & Timer (`tb_round_manager`)
- **Module:** `src/round_manager.v`
- **Testbench:** `sim/tb_round_manager.v`
- **Verified Results:**
  - 60 `frame_tick`s decrement `timer_sec` from `0x63` (`99`) to `0x62` (`98`)
  - `p2_hp = 0` asserts `round_over = 1`, `is_timeout = 0`, `winner = 1` (P1 Wins)
  - `rematch_btn` after 30-frame guard pulses `round_reset` and resets `timer_sec = 99`
  - Double KO (`p1_hp = 0, p2_hp = 0`) latches `winner = 0` (Draw) and auto-resets after 180 frames
  - Full 99-second countdown to `timer_sec = 0` asserts `is_timeout = 1` and awards `winner = 2` (P2 Wins by higher HP: `80 > 40`)
  - `errors = 0`

<p align="center">
  <img src="tb/round_manager.png" alt="tb_round_manager Waveform" />
</p>

---

## 6. BRAM Sprite ROM & Renderer (`tb_sprite_pipeline`)
- **Modules:** `src/sprite_rom.v`, `src/sprite_renderer.v`
- **Testbench:** `sim/tb_sprite_pipeline.v`
- **Verified Results:**
  - Loads 9-frame `assets/fighter_sprites.mem` via 15-bit dual-port BRAM (`addr_p1[14:0]`, `addr_p2[14:0]`)
  - Standing scan confirms opaque (`0x30e` = `782`) and transparent (`0x4f2` = `1,266`) texels with distinct P1 vs. P2 RGB565 palettes (`diff_pal_cnt = 0x30d`)
  - Horizontal flip symmetry verified (`left_pix = 2 == flip_pix = 2`)
  - `ST_HITSTUN (6)` + `hit_flash` outputs `16'hFFE0`; `ST_KO (7)` rotates sprite 90° onto the floor (`ko_opaque_cnt = 0x191` = `401`)
  - `errors = 0`

<p align="center">
  <img src="tb/sprite_pipeline.png" alt="tb_sprite_pipeline Waveform" />
</p>

---

## 7. Full-System VGA Frame Capture (`tb_vga_ppm`)
- **Module:** `src/top_fighter.v` (full design)
- **Testbench:** `sim/tb_vga_ppm.v`
- **Verified Results:**
  - Captured exact `0x4b000` (`307,200`) active pixels (`640×480`) in `15.36008 ms` (confirming exact `25.000 MHz` pixel enable from the `125 MHz` clock)
  - `blank_violations = 0` (strictly zero RGB during horizontal and vertical blanking)
  - `frame_tick_count = 1`
  - Stepped RGB565 dusk sky bands and HUD/sprite output verified visually via `sim/vga_frame.png`

<p align="center">
  <img src="tb/vga_ppm.png" alt="tb_vga_ppm Waveform" />
</p>
