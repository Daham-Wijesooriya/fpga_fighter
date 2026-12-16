# FPGA Fighter — Pure RTL 2-Player Arcade Fighting Game

A 2-player 2D arcade fighting game implemented in **100% pure synthesizable Verilog-2001 HDL** — no ARM processor, no MicroBlaze, and no framebuffers. All graphics compositing, VGA timing, PS/2 keyboard decoding, combat physics, hitboxes, round management, and BRAM pixel-art sprite rendering run directly in FPGA fabric.

- **Target Board:** NI / Digilent DSDB rev. C
- **FPGA Device:** Xilinx Zynq-7020 (`xc7z020clg484-1`)
- **Display Output:** 640×480 @ 60 Hz VGA, 16-bit RGB565 (`vga_r[4:0]`, `vga_g[5:0]`, `vga_b[4:0]`, `hsync`, `vsync`)
- **Current Status:** **Phases 1–5 Complete** (VGA sync & HUD, 125 MHz → 25 MHz clocking, PS/2 2-player controls, physics, 8-state combat FSM with Punch/Kick/Super/Block/KO, native 64×128 255-color BRAM sprites, and 16-bit RGB565 parallax stage art with dynamic shadows & drifting sakura petals)

<p align="center">
  <img src="sim/vga_frame.png" alt="FPGA Fighter 640x480 VGA Output" width="640" />
</p>

---

## Project Structure

```text
fpga_fighter/
├── src/
│   ├── vga_sync.v          # 640x480 @ 60Hz VGA timing generator + 60Hz frame_tick
│   ├── ps2_rx.v            # 125 MHz PS/2 serial receiver (2-FF sync, 16-sample glitch filter, parity & watchdog)
│   ├── keyboard_decoder.v  # PS/2 Set-2 2-player decoder (WASD+F/G, Arrows+Num1/Num0 or J/K, Space/Enter)
│   ├── fighter_physics.v   # 60 Hz walking, jumping, gravity, crouching, wall/pushbox collision & knockback
│   ├── fighter_fsm.v       # 8-state combat FSM (idle/walk/jump/crouch/attack/block/hitstun/KO) + HP & super
│   ├── round_manager.v     # 99->00 countdown timer, KO/TIME OVER detection, winner banner & auto-rematch
│   ├── bg_rom.v            # 320x240 RGB565 BRAM stage background with skyline parallax pan
│   ├── stage_fx.v          # 60 Hz drifting sakura petals & altitude-scaled fighter drop-shadows
│   ├── sprite_rom.v        # Native 64x128 x 9-frame 8-bit BRAM sprite + 256-color RGB565 palette ROM
│   ├── sprite_renderer.v   # Animation selector, horizontal flip, KO floor lay-down & hitstun flash
│   ├── hud_renderer.v      # Combinational HUD (HP bars, live super meters, 7-seg timer, 5x7 KO/WIN banner)
│   └── top_fighter.v       # Top-level 125->25 MHz clock enable, AABB collision & 3-layer VGA compositor
├── assets/
│   ├── convert_assets.py   # Converts PNG art into Xilinx BRAM .mem ROMs (stage + P1/P2 sprites)
│   ├── background.png      # Twilight arcade & shrine rooftop stage artwork
│   ├── sprite_sheet_preview_new.png # High-res 9-frame P1 & P2 fighter sprite sheet
│   ├── bg_stage.mem        # 320x240 16-bit RGB565 stage BRAM ROM
│   └── p1/p2_sprites.mem   # Native 64x128 8-bit indexed fighter BRAM ROMs + 256-color palettes
├── docs/
│   ├── testbenches.md      # Verification summary & Vivado waveforms for all 7 testbenches
│   └── tb/                 # Captured Vivado xsim waveform screenshots
├── sim/
│   ├── sim_main.cpp        # Real-time Verilator + SDL2 640x480 interactive 2-player VGA simulator
│   ├── tb_vga_ppm.v        # Full-system 1-frame testbench (exports P3 PPM + blanking check)
│   ├── tb_vga_sync.v       # Unit testbench for VGA 640x480 @ 60Hz timing & frame_tick
│   ├── tb_ps2_keyboard.v   # Unit testbench for PS/2 receiver & 2-player scancode decoder
│   ├── tb_fighter_physics.v# Unit testbench for movement, jump arc, pushbox, knockback & reset
│   ├── tb_fighter_fsm.v    # Unit testbench for Punch/Kick/Super, block, hitstun & KO FSM
│   ├── tb_round_manager.v  # Unit testbench for timer, KO/TIME OVER, rematch & auto-reset
│   ├── tb_sprite_pipeline.v# Unit testbench for BRAM sprite ROM, flip symmetry & KO rotation
│   ├── ppm_to_png.py       # Converts vga_frame.ppm -> sim/vga_frame.png
│   └── vga_frame.png       # Latest verified captured 640x480 frame
├── constraints/
│   └── DSDB_Master.xdc     # Official NI DSDB rev. C master constraints (active pins enabled)
└── README.md
```

---

## Controls (Hardware USB-HID PS/2 & Live Simulator)

| Action | Player 1 | Player 2 |
| --- | --- | --- |
| Move Left / Right | `A` / `D` *(or `btn[0]` / `btn[1]`)* | `←` / `→` *(or Numpad `4` / `6`)* |
| Jump / Crouch | `W` / `S` *(or `btn[2]` / `btn[3]`)* | `↑` / `↓` *(or Numpad `8` / `2`)* |
| Block | Hold away from opponent (grounded) | Hold away from opponent (grounded) |
| Punch (fast, 10 dmg) | `F` | `Numpad 1` *(or `J`)* |
| Kick (long reach, 15 dmg) | `H` | `Numpad 3` / `Numpad .` *(or `L`)* |
| Super Attack (100% meter, 25 dmg) | `G` | `Numpad 0` *(or `K`)* |
| Instant Rematch (after KO) | `Space` / `Enter` | `Space` / `Enter` / `Numpad Enter` |

---

## Architecture Overview (Phase 4)

### RTL Modules
| Module | File | Description |
| --- | --- | --- |
| `vga_sync` | `src/vga_sync.v` | Generates VESA 640×480 @ 60 Hz timing (`800×525` total counts) using a synchronous 25 MHz `pix_ce` from the 125 MHz board clock, outputting active-low `hsync`/`vsync`, `video_active`, `pixel_x/y`, and a 1-cycle 60 Hz `frame_tick`. |
| `ps2_rx` | `src/ps2_rx.v` | 125 MHz PS/2 receiver with 2-FF synchronizers, 16-sample (128 ns) `ps2_clk` glitch filter, odd-parity/start/stop validation, and a 2 ms frame watchdog. |
| `keyboard_decoder` | `src/keyboard_decoder.v` | Multi-key rollover PS/2 Set-2 decoder supporting Make/Break (`0xF0`) and Extended (`0xE0`) prefixes for both players, including USB-HID-to-PS/2 bridge compatibility for arrow and numpad keys. |
| `fighter_physics` | `src/fighter_physics.v` | 60 Hz movement, jumping with signed gravity, crouching, auto-facing, stage wall clamping, grounded pushbox separation, combat movement lock, decaying knockback, and round reset. |
| `fighter_fsm` | `src/fighter_fsm.v` | 8-state combat FSM (`IDLE`, `WALK`, `JUMP`, `CROUCH`, `ATTACK`, `BLOCK`, `HITSTUN`, `KO`) with startup/active/recovery frame data, single-hit tracking, hold-back blocking (non-lethal chip), and 0–100 HP & super meters. |
| `round_manager` | `src/round_manager.v` | 60 Hz → 1 Hz countdown timer (`99 → 00`), KO and TIME OVER detection, winner latching (`P1 WINS` / `P2 WINS` / `DRAW`), 3-second banner hold, and automatic or button-triggered round reset. |
| `sprite_rom` | `src/sprite_rom.v` | Shared dual-port synchronous Block RAM (`(* rom_style = "block" *)`, ~3× RAMB36E1) storing 9 frames of 32×64 4-bit indexed pixel art (`assets/fighter_sprites.mem`), serving P1 and P2 simultaneously with zero pixel-offset latency. |
| `sprite_renderer` | `src/sprite_renderer.v` | Maps fighter FSM state & animation timer to sprite frames, scales 32×64 → 64×128, handles hardware horizontal flipping (`facing_right`), 90° floor lay-down on KO, hitstun strobe, and dual 16-color RGB565 palettes (P1 Cobalt/Cyan vs. P2 Crimson/Gold). |
| `hud_renderer` | `src/hud_renderer.v` | Pure combinational RGB565 arcade HUD drawing P1 & P2 health bars, live segmented super meters (pulsing gold at 100%), 2-digit 7-segment timer, and a 5×7 pixel-art center KO / TIME / Winner banner. |
| `top_fighter` | `src/top_fighter.v` | Divide-by-5 synchronous `pix_ce` (125 MHz → 25.000 MHz), AABB hitbox-vs-hurtbox collision, 3-layer priority compositor (HUD → Attack Effects / Block Shields / BRAM Sprites → Dusk Sky & Tiled Floor), and registered blanked VGA outputs. |

---

## PC Visual Verification (No FPGA Required)

### Option 1: Real-Time Interactive VGA Window (Verilator + SDL2 on WSL Ubuntu)
Run inside WSL (`Ubuntu`) from the `sim/` directory:

```bash
verilator --cc --exe --build -j 0 \
  --O3 --x-assign fast --x-initial fast \
  --top-module top_fighter \
  -GPIX_DIV=1 \
  -GBG_MEM_FILE='"../assets/bg_stage.mem"' \
  -GP1_SPR_MEM_FILE='"../assets/p1_sprites.mem"' \
  -GP1_PAL_MEM_FILE='"../assets/p1_palette.mem"' \
  -GP2_SPR_MEM_FILE='"../assets/p2_sprites.mem"' \
  -GP2_PAL_MEM_FILE='"../assets/p2_palette.mem"' \
  -GBAN_MEM_FILE='"../assets/banners.mem"' \
  -GBAN_PAL_MEM_FILE='"../assets/banner_palette.mem"' \
  -GFX_MEM_FILE='"../assets/attack_fx.mem"' \
  -GFX_PAL_MEM_FILE='"../assets/fx_palette.mem"' \
  -I../src ../src/top_fighter.v sim_main.cpp \
  -CFLAGS "-O3 -march=native $(sdl2-config --cflags)" \
  -LDFLAGS "$(sdl2-config --libs)" \
  -o ../vga_sim

./vga_sim
```
Press `Esc` or close the window to exit.

### Option 2: Single-Frame PNG via Vivado Simulator (`xsim`)
1. Open `vivado_proj/vivado_proj.xpr` (all RTL sources and `assets/fighter_sprites.mem` are already added).
2. Run **Behavioral Simulation**, then run `run -all` in the Vivado Tcl Console (1 full frame takes ~15.4 ms).
3. Convert the captured PPM to PNG from the project root:
   ```powershell
   python sim/ppm_to_png.py
   ```
4. Open `sim/vga_frame.png` to inspect the rendered frame.

### Option 3: Standalone Module Unit Testbenches (`sim/tb_*.v`)
All 6 unit testbenches (`tb_vga_sync`, `tb_ps2_keyboard`, `tb_fighter_physics`, `tb_fighter_fsm`, `tb_round_manager`, `tb_sprite_pipeline`) and `tb_vga_ppm` are verified passing in Vivado `xsim` with `0` errors. See [Docs/testbenches.md](Docs/testbenches.md) for the full verification summary and captured waveforms.

---

## FPGA Hardware Bring-Up (Vivado)

Use `constraints/DSDB_Master.xdc` with `top_fighter` as the top module:

| Signal | DSDB Pin(s) | Notes |
| --- | --- | --- |
| `clk_100mhz` | `L18` | NI DSDB rev. C 125 MHz oscillator (`sysclk_125mhz`), divided by 5 via synchronous `pix_ce` for an exact 25.000 MHz VGA pixel clock. |
| `rst_n` | `T6` (`sw[0]`) | Active-low reset: switch **UP** = run, **DOWN** = reset. |
| `ps2_clk`, `ps2_data` | `Y11`, `R7` | USB-HID PS/2 keyboard channel 0 (`LVCMOS33`). |
| `btn[3:0]` | `U12, V12, U7, Y6` | Onboard pushbuttons fallback for P1 (Left, Right, Jump, Crouch). |
| `vga_r[4:0]` | `B15, A17, A19, A22, D22` | 5-bit Red (`LVCMOS33`). |
| `vga_g[5:0]` | `C15, A16, B17, A21, B22, F21` | 6-bit Green (`LVCMOS33`). |
| `vga_b[4:0]` | `B16, A18, B21, C22, F22` | 5-bit Blue (`LVCMOS33`). |
| `hsync`, `vsync` | `G22`, `H22` | Active-low VGA sync (`LVCMOS33`). |

---

## Roadmap

- [x] **Phase 1:** VGA 640×480 @ 60 Hz sync, arcade HUD, placeholder fighters, dusk sky/floor compositor, and PC verification (Vivado `xsim` PPM + Verilator/SDL2 live window)
- [x] **Phase 2:** 125 MHz → 25 MHz synchronous `pix_ce` hardware clocking, 2-player input (PS/2 keyboard + onboard buttons), movement, jumping, gravity, crouching, stage boundaries, and live 60 Hz round timer on `frame_tick`
- [x] **Phase 3:** Fighter FSM (idle, walk, jump, crouch, attack, hitstun, block, KO), active hitboxes vs. hurtboxes, HP & super-meter logic, round timer, and KO/victory states
- [x] **Phase 4:** BRAM pixel-art sprite ROMs (`.mem`), horizontal flipping, and animation frames (including Kick move)
- [x] **Phase 5:** Enhanced graphics & stage art — native 64×128 255-color fighter sprites, 16-bit RGB565 twilight arcade/shrine BRAM stage with skyline parallax, dynamic altitude-scaled drop-shadows, and drifting sakura petals
- [ ] **Phase 6:** Smoother multi-frame animations — multi-frame startup/follow-through cycles for punch, kick, super, jump, block, hit-sparks, and KO fall animations
- [ ] **Phase 7:** Expanded combat & game modes — special moves/projectiles, combo counter HUD, Best-of-3 round win markers, and character/color select screen

---

## License

This project is licensed under the **MIT License** — see [LICENSE](LICENSE) for details.
