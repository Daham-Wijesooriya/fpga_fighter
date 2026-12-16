#include "Vtop_fighter.h"
#include "verilated.h"
#include <SDL.h>
#include <cstdint>
#include <iostream>
#include <queue>

static constexpr int H_RES = 640;
static constexpr int V_RES = 480;
static constexpr int H_BACK_PORCH = 48;
static constexpr int V_BACK_PORCH = 33;
static constexpr int CLK_PER_PIXEL = 1; // Matches -GPIX_DIV=1 for fastest Verilator sim

// Bit-accurate PS/2 Set-2 serial transmitter for testing ps2_rx + keyboard_decoder
struct Ps2Tx {
  static constexpr int HALF_PERIOD = 32; // > 16-sample ps2_rx glitch filter
  std::queue<uint8_t> bytes;
  bool active = false;
  uint16_t frame = 0x7FF;
  int bit_idx = 0;
  int phase_cnt = 0;
  bool clk_level = true;
  bool data_level = true;

  void push_byte(uint8_t b) { bytes.push(b); }

  void push_key(uint8_t scancode, bool extended, bool pressed) {
    if (extended)
      push_byte(0xE0);
    if (!pressed)
      push_byte(0xF0);
    push_byte(scancode);
  }

  void step() {
    if (!active) {
      clk_level = true;
      data_level = true;
      if (!bytes.empty()) {
        uint8_t b = bytes.front();
        bytes.pop();
        // Odd parity over 8 data bits
        int ones = 0;
        for (int i = 0; i < 8; ++i)
          ones += (b >> i) & 1;
        uint16_t parity = (ones & 1) ? 0u : 1u;
        // 11-bit frame: [0]=start(0), [8:1]=data, [9]=parity, [10]=stop(1)
        frame = (1u << 10) | (parity << 9) | (static_cast<uint16_t>(b) << 1);
        bit_idx = 0;
        phase_cnt = 0;
        active = true;
      }
      return;
    }

    // Set data while clock is HIGH, then pull clock LOW for ps2_rx falling-edge sample
    if (phase_cnt == 0) {
      clk_level = true;
      data_level = (frame >> bit_idx) & 1u;
    } else if (phase_cnt == HALF_PERIOD) {
      clk_level = false;
    }

    phase_cnt++;
    if (phase_cnt >= HALF_PERIOD * 2) {
      phase_cnt = 0;
      bit_idx++;
      if (bit_idx >= 11) {
        active = false;
        clk_level = true;
        data_level = true;
      }
    }
  }
};

static bool map_sdl_key(SDL_Keycode sym, uint8_t &code, bool &extended) {
  extended = false;
  switch (sym) {
  // Player 1: WASD + F (punch) + H (kick) + G (super)
  case SDLK_a: code = 0x1C; return true;
  case SDLK_d: code = 0x23; return true;
  case SDLK_w: code = 0x1D; return true;
  case SDLK_s: code = 0x1B; return true;
  case SDLK_f: code = 0x2B; return true;
  case SDLK_h: code = 0x33; return true;
  case SDLK_g: code = 0x34; return true;
  // Player 2: Arrow keys + Numpad 1/3/./0 (or J/L/K fallback)
  case SDLK_LEFT:      code = 0x6B; extended = true; return true;
  case SDLK_RIGHT:     code = 0x74; extended = true; return true;
  case SDLK_UP:        code = 0x75; extended = true; return true;
  case SDLK_DOWN:      code = 0x72; extended = true; return true;
  case SDLK_KP_1:      code = 0x69; return true;
  case SDLK_KP_3:      code = 0x7A; return true;
  case SDLK_KP_PERIOD: code = 0x71; return true;
  case SDLK_KP_0:      code = 0x70; return true;
  case SDLK_j:         code = 0x3B; return true;
  case SDLK_l:         code = 0x4B; return true;
  case SDLK_k:         code = 0x42; return true;
  // Rematch: Space / Enter
  case SDLK_SPACE:    code = 0x29; return true;
  case SDLK_RETURN:   code = 0x5A; return true;
  case SDLK_KP_ENTER: code = 0x5A; extended = true; return true;
  default: return false;
  }
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);

  if (SDL_Init(SDL_INIT_VIDEO) < 0) {
    std::cerr << "SDL_Init failed: " << SDL_GetError() << "\n";
    return 1;
  }

  SDL_Window *window = SDL_CreateWindow(
      "NI DSDB FPGA Fighter - P1: WASD+F/H/G | P2: Arrows+Num1/Num3/Num0",
      SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, H_RES, V_RES,
      SDL_WINDOW_SHOWN);
  SDL_Renderer *renderer =
      SDL_CreateRenderer(window, -1, SDL_RENDERER_SOFTWARE);
  if (!renderer) {
    renderer = SDL_CreateRenderer(window, -1, 0);
  }
  SDL_Texture *texture =
      SDL_CreateTexture(renderer, SDL_PIXELFORMAT_ARGB8888,
                        SDL_TEXTUREACCESS_STREAMING, H_RES, V_RES);

  // Present immediately so WSLg maps the window on-screen before frame 1 finishes
  SDL_SetRenderDrawColor(renderer, 16, 12, 32, 255);
  SDL_RenderClear(renderer);
  SDL_RenderPresent(renderer);

  uint32_t framebuffer[H_RES * V_RES] = {0};
  Vtop_fighter *top = new Vtop_fighter;
  Ps2Tx ps2;

  top->ps2_clk = 1;
  top->ps2_data = 1;
  top->btn = 0;

  auto tick = [&]() {
    if (ps2.active || !ps2.bytes.empty()) {
      ps2.step();
      top->ps2_clk = ps2.clk_level ? 1 : 0;
      top->ps2_data = ps2.data_level ? 1 : 0;
    }
    top->clk_100mhz = 0;
    top->eval();
    top->clk_100mhz = 1;
    top->eval();
  };

  // Hold active-low reset for 10 cycles
  top->rst_n = 0;
  for (int i = 0; i < 10; ++i)
    tick();
  top->rst_n = 1;

  bool quit = false;
  bool prev_hsync = 1;
  bool prev_vsync = 1;
  int h_ticks = 0;
  int v_lines = 0;

  while (!quit) {
    SDL_Event e;
    while (SDL_PollEvent(&e)) {
      if (e.type == SDL_QUIT)
        quit = true;
      if (e.type == SDL_KEYDOWN && e.key.keysym.sym == SDLK_ESCAPE)
        quit = true;
      if ((e.type == SDL_KEYDOWN && e.key.repeat == 0) ||
          e.type == SDL_KEYUP) {
        uint8_t code = 0;
        bool ext = false;
        if (map_sdl_key(e.key.keysym.sym, code, ext)) {
          ps2.push_key(code, ext, e.type == SDL_KEYDOWN);
        }
      }
    }

    // Run simulation until one complete frame finishes (or safety limit hits)
    bool frame_done = false;
    int safety_ticks = 0;
    while (!frame_done && safety_ticks < 2500000) {
      tick();
      safety_ticks++;

      bool hsync = top->hsync;
      bool vsync = top->vsync;

      // Rising edge of HSYNC = start of Horizontal Back Porch
      if (!prev_hsync && hsync) {
        h_ticks = 0;
        v_lines++;
      } else {
        h_ticks++;
      }

      // Rising edge of VSYNC = start of Vertical Back Porch
      if (!prev_vsync && vsync) {
        v_lines = 0;
      }

      // Falling edge of VSYNC = frame complete, update SDL window
      if (prev_vsync && !vsync) {
        frame_done = true;
      }

      // Sample RGB565 once per 25 MHz pixel during active region
      if (h_ticks % CLK_PER_PIXEL == 0) {
        int px = (h_ticks / CLK_PER_PIXEL) - H_BACK_PORCH;
        int py = v_lines - V_BACK_PORCH;
        if (px >= 0 && px < H_RES && py >= 0 && py < V_RES) {
          uint8_t r = (top->vga_r << 3) | (top->vga_r >> 2);
          uint8_t g = (top->vga_g << 2) | (top->vga_g >> 4);
          uint8_t b = (top->vga_b << 3) | (top->vga_b >> 2);
          framebuffer[py * H_RES + px] =
              (0xFFu << 24) | (r << 16) | (g << 8) | b;
        }
      }

      prev_hsync = hsync;
      prev_vsync = vsync;
    }

    SDL_UpdateTexture(texture, nullptr, framebuffer, H_RES * sizeof(uint32_t));
    SDL_RenderClear(renderer);
    SDL_RenderCopy(renderer, texture, nullptr, nullptr);
    SDL_RenderPresent(renderer);
  }

  delete top;
  SDL_DestroyTexture(texture);
  SDL_DestroyRenderer(renderer);
  SDL_DestroyWindow(window);
  SDL_Quit();
  return 0;
}
