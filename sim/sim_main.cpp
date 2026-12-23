#include "Vtop_fighter.h"
#include "verilated.h"
#include <SDL.h>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <limits.h>
#include <queue>
#include <string>
#include <unistd.h>

static constexpr int H_RES = 640;
static constexpr int V_RES = 480;
#ifdef SIM_HALF_RES
static constexpr int TEX_W = 320;
static constexpr int TEX_H = 240;
static constexpr int H_BACK_PORCH = 2; // 4 px / step 2
static constexpr int V_BACK_PORCH = 1; // 2 lines / step 2
static constexpr int SAFETY_LIMIT = 120000;
#elif defined(SIM_FAST_BLANK)
static constexpr int TEX_W = 640;
static constexpr int TEX_H = 480;
static constexpr int H_BACK_PORCH = 2;
static constexpr int V_BACK_PORCH = 1;
static constexpr int SAFETY_LIMIT = 400000;
#else
static constexpr int TEX_W = 640;
static constexpr int TEX_H = 480;
static constexpr int H_BACK_PORCH = 48;
static constexpr int V_BACK_PORCH = 33;
static constexpr int SAFETY_LIMIT = 600000;
#endif

static bool file_exists(const std::string &path) {
  return access(path.c_str(), R_OK) == 0;
}

// Auto-locate assets/mem before constructing Vtop_fighter so $readmemh always
// succeeds regardless of the user's current working directory.
static void chdir_to_mem_dir() {
  char exe_path[PATH_MAX];
  ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
  std::string exe_dir = ".";
  if (len > 0) {
    exe_path[len] = '\0';
    std::string full(exe_path);
    size_t pos = full.find_last_of('/');
    if (pos != std::string::npos)
      exe_dir = full.substr(0, pos);
  }

  const std::string candidates[] = {
      exe_dir + "/../assets/mem",
      exe_dir + "/assets/mem",
      "./assets/mem",
      "../assets/mem",
  };
  for (const auto &dir : candidates) {
    if (file_exists(dir + "/bg_stage.mem")) {
      if (chdir(dir.c_str()) == 0) {
        return;
      }
    }
  }
  std::cerr << "WARNING: Could not locate assets/mem/bg_stage.mem\n";
}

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
        int ones = 0;
        for (int i = 0; i < 8; ++i)
          ones += (b >> i) & 1;
        uint16_t parity = (ones & 1) ? 0u : 1u;
        frame = (1u << 10) | (parity << 9) | (static_cast<uint16_t>(b) << 1);
        bit_idx = 0;
        phase_cnt = 0;
        active = true;
      }
      return;
    }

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
  // Player 1: WASD + F (punch) + H (kick) + R (special) + G (super)
  case SDLK_a: code = 0x1C; return true;
  case SDLK_d: code = 0x23; return true;
  case SDLK_w: code = 0x1D; return true;
  case SDLK_s: code = 0x1B; return true;
  case SDLK_f: code = 0x2B; return true;
  case SDLK_h: code = 0x33; return true;
  case SDLK_r: code = 0x2D; return true;
  case SDLK_g: code = 0x34; return true;
  // Player 2: Arrow keys + Numpad 1/3/./5/9/0 (or J/L/I/K fallback)
  case SDLK_LEFT:      code = 0x6B; extended = true; return true;
  case SDLK_RIGHT:     code = 0x74; extended = true; return true;
  case SDLK_UP:        code = 0x75; extended = true; return true;
  case SDLK_DOWN:      code = 0x72; extended = true; return true;
  case SDLK_KP_1:      code = 0x69; return true;
  case SDLK_KP_3:      code = 0x7A; return true;
  case SDLK_KP_PERIOD: code = 0x71; return true;
  case SDLK_KP_5:      code = 0x73; return true;
  case SDLK_KP_9:      code = 0x7D; return true;
  case SDLK_KP_0:      code = 0x70; return true;
  case SDLK_j:         code = 0x3B; return true;
  case SDLK_l:         code = 0x4B; return true;
  case SDLK_i:         code = 0x43; return true;
  case SDLK_k:         code = 0x42; return true;
  // Rematch / Character Select Return: Space / Enter / Tab / Backspace
  case SDLK_SPACE:     code = 0x29; return true;
  case SDLK_RETURN:    code = 0x5A; return true;
  case SDLK_KP_ENTER:  code = 0x5A; extended = true; return true;
  case SDLK_TAB:       code = 0x0D; return true;
  case SDLK_BACKSPACE: code = 0x66; return true;
  default: return false;
  }
}

static void write_ppm(const std::string &path, const uint32_t *fb) {
  std::ofstream out(path, std::ios::binary);
  if (!out) {
    std::cerr << "ERROR: Could not open " << path << " for writing\n";
    return;
  }
  out << "P6\n" << TEX_W << " " << TEX_H << "\n255\n";
  uint8_t row[TEX_W * 3];
  for (int y = 0; y < TEX_H; ++y) {
    for (int x = 0; x < TEX_W; ++x) {
      uint32_t c = fb[y * TEX_W + x];
      row[x * 3 + 0] = static_cast<uint8_t>((c >> 16) & 0xFFu);
      row[x * 3 + 1] = static_cast<uint8_t>((c >> 8) & 0xFFu);
      row[x * 3 + 2] = static_cast<uint8_t>(c & 0xFFu);
    }
    out.write(reinterpret_cast<const char *>(row), sizeof(row));
  }
  std::cout << "Dumped " << path << " (" << TEX_W << "x" << TEX_H << ")\n";
}

int main(int argc, char **argv) {
  int bench_frames = 0;
  std::string dump_ppm;
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--bench") == 0 && i + 1 < argc) {
      bench_frames = std::atoi(argv[++i]);
    } else if (std::strcmp(argv[i], "--dump-ppm") == 0 && i + 1 < argc) {
      dump_ppm = argv[++i];
    }
  }

  // Save caller cwd so relative --dump-ppm paths resolve from caller dir
  char orig_cwd[PATH_MAX];
  if (!getcwd(orig_cwd, sizeof(orig_cwd)))
    orig_cwd[0] = '\0';
  if (!dump_ppm.empty() && dump_ppm[0] != '/' && orig_cwd[0] != '\0') {
    dump_ppm = std::string(orig_cwd) + "/" + dump_ppm;
  }

  // Must happen BEFORE new Vtop_fighter so $readmemh finds all .mem files
  chdir_to_mem_dir();

  Verilated::commandArgs(argc, argv);

  SDL_Window *window = nullptr;
  SDL_Renderer *renderer = nullptr;
  SDL_Texture *texture = nullptr;
  const bool headless = (bench_frames > 0);

  if (!headless) {
    if (SDL_Init(SDL_INIT_VIDEO) < 0) {
      std::cerr << "SDL_Init failed: " << SDL_GetError() << "\n";
      return 1;
    }

    window = SDL_CreateWindow(
        "FPGA Fighter | P1: WASD+F/H/R/G | P2: Arrows+Num1/3/5/0 | Tab: Select",
        SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, H_RES, V_RES,
        SDL_WINDOW_SHOWN | SDL_WINDOW_RESIZABLE);
    renderer = SDL_CreateRenderer(window, -1, SDL_RENDERER_ACCELERATED);
    if (!renderer) {
      renderer = SDL_CreateRenderer(window, -1, SDL_RENDERER_SOFTWARE);
    }
    if (!renderer) {
      renderer = SDL_CreateRenderer(window, -1, 0);
    }
    SDL_SetHint(SDL_HINT_RENDER_SCALE_QUALITY, "0");
    SDL_RenderSetLogicalSize(renderer, H_RES, V_RES);
    texture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_ARGB8888,
                                SDL_TEXTUREACCESS_STREAMING, TEX_W, TEX_H);

    // Present immediately so WSLg maps the window before frame 1 finishes
    SDL_SetRenderDrawColor(renderer, 16, 12, 32, 255);
    SDL_RenderClear(renderer);
    SDL_RenderPresent(renderer);
  }

  static uint32_t framebuffer[TEX_W * TEX_H];
  std::memset(framebuffer, 0, sizeof(framebuffer));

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
  int frames_done = 0;
  int fps_frames = 0;
  auto fps_t0 = std::chrono::steady_clock::now();
  auto bench_t0 = fps_t0;

  while (!quit) {
    auto frame_t0 = std::chrono::steady_clock::now();

    if (!headless) {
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
    }

    // Run simulation until one complete frame finishes (or safety limit hits)
    bool frame_done = false;
    int safety_ticks = 0;
    while (!frame_done && safety_ticks < SAFETY_LIMIT) {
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

      // Falling edge of VSYNC = frame complete
      if (prev_vsync && !vsync) {
        frame_done = true;
      }

      // Sample RGB565 once per pixel during active region (PIX_DIV=1)
      int px = h_ticks - H_BACK_PORCH;
      int py = v_lines - V_BACK_PORCH;
      if (static_cast<unsigned>(px) < static_cast<unsigned>(TEX_W) &&
          static_cast<unsigned>(py) < static_cast<unsigned>(TEX_H)) {
        uint32_t r = (static_cast<uint32_t>(top->vga_r) << 3) | (top->vga_r >> 2);
        uint32_t g = (static_cast<uint32_t>(top->vga_g) << 2) | (top->vga_g >> 4);
        uint32_t b = (static_cast<uint32_t>(top->vga_b) << 3) | (top->vga_b >> 2);
        framebuffer[py * TEX_W + px] =
            0xFF000000u | (r << 16) | (g << 8) | b;
      }

      prev_hsync = hsync;
      prev_vsync = vsync;
    }

    frames_done++;
    fps_frames++;

    if (!headless) {
      SDL_UpdateTexture(texture, nullptr, framebuffer, TEX_W * sizeof(uint32_t));
      SDL_RenderCopy(renderer, texture, nullptr, nullptr);
      SDL_RenderPresent(renderer);

      auto now = std::chrono::steady_clock::now();
      double elapsed_fps =
          std::chrono::duration<double>(now - fps_t0).count();
      if (elapsed_fps >= 1.0) {
        char title[160];
        std::snprintf(title, sizeof(title),
                      "FPGA Fighter [%.1f FPS] | P1: WASD+F/H/R/G | P2: "
                      "Arrows+Num1/3/5/0 | Tab: Select",
                      fps_frames / elapsed_fps);
        SDL_SetWindowTitle(window, title);
        fps_frames = 0;
        fps_t0 = now;
      }

      // Cap interactive playback to ~60 FPS
      double frame_ms =
          std::chrono::duration<double, std::milli>(now - frame_t0).count();
      if (frame_ms < 16.6) {
        SDL_Delay(static_cast<Uint32>(16.6 - frame_ms));
      }
    } else if (frames_done >= bench_frames) {
      quit = true;
    }
  }

  if (headless) {
    auto bench_t1 = std::chrono::steady_clock::now();
    double secs = std::chrono::duration<double>(bench_t1 - bench_t0).count();
    int non_black = 0;
    for (int i = 0; i < TEX_W * TEX_H; ++i) {
      if ((framebuffer[i] & 0x00FFFFFFu) != 0u)
        non_black++;
    }
    std::cout << "BENCH_DONE: frames=" << frames_done
              << " elapsed=" << secs << "s"
              << " fps=" << (frames_done / secs)
              << " non_black=" << non_black << "/" << (TEX_W * TEX_H) << "\n";
  }

  if (!dump_ppm.empty()) {
    write_ppm(dump_ppm, framebuffer);
  }

  delete top;
  if (!headless) {
    SDL_DestroyTexture(texture);
    SDL_DestroyRenderer(renderer);
    SDL_DestroyWindow(window);
    SDL_Quit();
  }
  return 0;
}
