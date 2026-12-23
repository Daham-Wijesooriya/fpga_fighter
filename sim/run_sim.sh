#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$SCRIPT_DIR/vga_sim"

BUILD_ONLY=0
REBUILD=0
FULL_RES=0
PASS_ARGS=()

for arg in "$@"; do
  case "$arg" in
    --build-only) BUILD_ONLY=1 ;;
    --rebuild)    REBUILD=1 ;;
    --full-res)   FULL_RES=1; REBUILD=1 ;;
    *)            PASS_ARGS+=("$arg") ;;
  esac
done

NEED_BUILD=$REBUILD
if [[ ! -x "$BIN" ]]; then
  NEED_BUILD=1
else
  for f in "$ROOT_DIR"/src/*.v "$SCRIPT_DIR/sim_main.cpp"; do
    if [[ "$f" -nt "$BIN" ]]; then
      NEED_BUILD=1
      break
    fi
  done
fi

if [[ "$NEED_BUILD" -eq 1 ]]; then
  if [[ "$FULL_RES" -eq 1 ]]; then
    HALF_FLAG=0
    HALF_CFLAG=""
    echo "Building Verilator simulator (native 640x480)..."
  else
    HALF_FLAG=1
    HALF_CFLAG="-DSIM_HALF_RES=1"
    echo "Building optimized Verilator simulator (320x240 -> 640x480 fast mode)..."
  fi
  rm -rf "$SCRIPT_DIR/obj_dir" "$BIN"
  cd "$SCRIPT_DIR"
  verilator --cc --exe --build -j 0 \
    --O3 --x-assign fast --x-initial fast \
    -Wall -Wno-fatal \
    -GPIX_DIV=1 -GSIM_FAST_BLANK=1 -GSIM_HALF_RES="$HALF_FLAG" \
    --top-module top_fighter \
    -CFLAGS "-O3 -march=native -DNDEBUG -DSIM_FAST_BLANK=1 $HALF_CFLAG $(sdl2-config --cflags)" \
    -LDFLAGS "$(sdl2-config --libs)" \
    --Mdir obj_dir -o ../vga_sim \
    -I../src ../src/top_fighter.v sim_main.cpp
  echo "VERILATOR_OPT_OK"
fi

if [[ "$BUILD_ONLY" -eq 0 ]]; then
  exec "$BIN" "${PASS_ARGS[@]}"
fi
