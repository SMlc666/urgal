#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd "$script_dir/../.." && pwd -P)"
temp_parent="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
checkout="$(git -C "$repo_root" rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "$repo_root")"
"$script_dir/asset_free_checkout_guard.sh" --after-build "$checkout" "$temp_parent"
run_root="$(mktemp -d --tmpdir="$temp_parent" yzk-touch-lifecycle.XXXXXX)"
trap 'rm -rf -- "$run_root"' EXIT
mkdir -p "$run_root"/{home,data,config,cache,state,tmp}
export HOME="$run_root/home" XDG_DATA_HOME="$run_root/data" XDG_CONFIG_HOME="$run_root/config"
export XDG_CACHE_HOME="$run_root/cache" XDG_STATE_HOME="$run_root/state" TMPDIR="$run_root/tmp"
export LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe YOSUGA_GAME_DIR='' GODOT_SILENCE_ROOT_WARNING=1
timeout --signal=TERM --kill-after=10s 60s \
  xvfb-run -a -s "-screen 0 1280x800x24 +extension GLX +render -noreset" \
  "${GODOT_BIN:-godot}" --audio-driver Dummy --rendering-method gl_compatibility \
  --path "$repo_root/godot_port" --script res://tests/native_touch_lifecycle_smoke.gd \
  2>&1 | tee "$run_root/output.log"
grep -Fxq 'PASS native touch selection, cancellation and application lifecycle' "$run_root/output.log"
"$script_dir/asset_free_checkout_guard.sh" --after-build "$checkout" "$temp_parent"
