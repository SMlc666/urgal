#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd "$script_dir/../.." && pwd -P)"
scan_root_input="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
checkout="$(git -C "$repo_root" rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "$repo_root")"
"$script_dir/asset_free_checkout_guard.sh" --after-build "$checkout" "$scan_root_input"
export YOSUGA_GAME_DIR=""

godot_bin="${GODOT_BIN:-godot}"
command -v -- "$godot_bin" >/dev/null || { echo "Godot executable not found: $godot_bin" >&2; exit 2; }
command -v -- xvfb-run >/dev/null || { echo "xvfb-run is required" >&2; exit 2; }
command -v -- timeout >/dev/null || { echo "timeout is required" >&2; exit 2; }
run_parent="$(realpath -e -- "$scan_root_input")"
readonly run_root="$(mktemp -d --tmpdir="$run_parent" yzk-tone-pixel.XXXXXX)"
cleanup() { rm -rf -- "$run_root"; }
trap cleanup EXIT

export LIBGL_ALWAYS_SOFTWARE=1
export GALLIUM_DRIVER=llvmpipe
export GODOT_SILENCE_ROOT_WARNING=1
printf 'pixel lane: Godot=%s renderer=llvmpipe display=Xvfb project=%s\n' "$($godot_bin --version)" "$repo_root/godot_port"

run_pixel_smoke() {
  local run="$1" test_name="$2" marker="$3"
  shift 3
  local run_home="$run_root/$test_name-$run"
  local log status
  mkdir -p "$run_home/home" "$run_home/config" "$run_home/cache" "$run_home/data" "$run_home/state" "$run_home/tmp"
  log="$run_home/output.log"
  set +e
  timeout --signal=TERM --kill-after=10s 120s env \
    HOME="$run_home/home" XDG_CONFIG_HOME="$run_home/config" XDG_CACHE_HOME="$run_home/cache" \
    XDG_DATA_HOME="$run_home/data" XDG_STATE_HOME="$run_home/state" TMPDIR="$run_home/tmp" \
    xvfb-run -a -s "-screen 0 640x480x24 +extension GLX +render -noreset" \
    "$godot_bin" --audio-driver Dummy --rendering-method gl_compatibility \
    --path "$repo_root/godot_port" --script "res://tests/${test_name}_smoke.gd" "$@" >"$log" 2>&1
  status=$?
  set -e
  cat "$log"
  if [[ $status -ne 0 ]]; then
    echo "$test_name pixel smoke run $run exited $status" >&2
    exit "$status"
  fi
  if ! grep -Fxq "$marker" "$log"; then
    echo "$test_name pixel smoke run $run did not emit its PASS marker" >&2
    exit 1
  fi
  if ! grep -Eq 'Using Device: Mesa - llvmpipe([[:space:]]|$)' "$log"; then
    echo "pixel smoke run $run did not confirm the actual Mesa llvmpipe device" >&2
    exit 1
  fi
  echo "PASS $test_name pixel process $run (actual device: Mesa llvmpipe)"
}

for run in 1 2 3; do
  run_pixel_smoke "$run" tone_shader_pixel 'PASS tone shader pixel output'
  run_pixel_smoke "$run" native_render_projection 'PASS native render projection guards and pixels' -- --require-render
  run_pixel_smoke "$run" native_crossing_angle 'PASS CrossingAngle geometry, CPU readback and viewport pointer plus framebuffer' -- --require-render
  run_pixel_smoke "$run" native_group_mask_pixel "PASS transformed group mask affects both visible children and releases"
  run_pixel_smoke "$run" native_font_pixel "PASS native glyph framebuffer and CPU readback"
  run_pixel_smoke "$run" native_glyph_fallback "PASS per-codepoint glyph fallback with fullwidth spacing, private-use marker and CPU readback" -- --require-render
done

"$script_dir/asset_free_checkout_guard.sh" --after-build "$checkout" "$scan_root_input"
