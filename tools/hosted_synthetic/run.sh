#!/usr/bin/env bash
# This run is intentionally asset-free. Execute on a disposable Noble runner.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
cd "$root"
tool="$root/tools/hosted_synthetic"
win32_order="${2-normal-first}"
case "$win32_order" in
  normal-first|omit-first) ;;
  *) echo "Expected normal-first or omit-first for the synthetic Win32 role order." >&2; exit 2;;
esac
server_lifecycle="${3-reuse}"
case "$server_lifecycle" in
  reuse) display_budget=240 ;;
  restart-between) display_budget=260 ;;
  *) echo "Expected reuse or restart-between for the synthetic Win32 server lifecycle." >&2; exit 2;;
esac
godot="$(realpath -- "${1:?expected the approved Godot 4.7 executable}")"
test -x "$godot"
[[ "$("$godot" --version)" == 4.7.stable.official* ]]
base="$(realpath -- "${RUNNER_TEMP:-${TMPDIR:-/tmp}}")"
case "$base/" in "$root/"*) echo "Test output must stay outside the checkout." >&2; exit 2;; esac
umask 077
run="$(mktemp -d -- "$base/urgal-win32-godot.XXXXXXXX")"
trap 'rm -rf -- "$run"' EXIT
export TMPDIR="$run" HOME="$run/home" XDG_CACHE_HOME="$run/cache" XDG_CONFIG_HOME="$run/config"
export XDG_DATA_HOME="$run/data" XDG_STATE_HOME="$run/state"
export URGAL_SR_DIR='' KOGADO_SR_DIR='' YOSUGA_GAME_DIR=''
export LIBGL_ALWAYS_SOFTWARE=1 WINEARCH=win32 WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml='
export LC_ALL=C.UTF-8
unset DISPLAY XAUTHORITY WAYLAND_DISPLAY
mkdir -p -- "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME"

i686-w64-mingw32-gcc -std=c11 -Wall -Wextra -Werror -O2 -mwindows \
  -o "$run/witness.exe" "$tool/win32_fixture.c" -luser32 -lgdi32
file "$run/witness.exe" | grep -Eq 'PE32 executable .*Intel 80386'
cc -std=c11 -Wall -Wextra -Werror -O2 -o "$run/x11-pixels" "$tool/x11_pixels.c" -lX11

python3 -B tools/prepare_entis_player.py
timeout --kill-after=5s 120s "$godot" --headless --audio-driver Dummy --editor --quit \
  >"$run/import.log" 2>&1 || { tail -60 "$run/import.log"; exit 1; }
if grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script' "$run/import.log"; then
  tail -60 "$run/import.log"
  exit 1
fi

bash native/build_linux.sh
python3 -B -m unittest discover -s tools/hosted_synthetic -p test_observe.py

# Per depth: 10s start + 4s unauth + 47s boot/stop + 37s private registry
# readiness/waiter stop + 86s observation plus one bounded probe.
# + at most 8s active fixture-group cleanup + 2×10s Wine cleanup
# + 7s owned Xvfb wait, 4s Xauth, and command overhead.
# The hard watchdog leaves room to finish the in-process finally on TERM.
for depth in 16 24; do
  timeout --foreground --kill-after=50s "${display_budget}s" python3 -B "$tool/observe.py" "$run/results$depth" "$depth" \
    "$godot" "$run/x11-pixels" "$run/witness.exe" "$win32_order" "$server_lifecycle"
  cat -- "$run/results$depth"
done
printf '%s\n' 'NATIVE_SYNTHETIC_RUN: PE32, authenticated Xvfb depth16/24, Godot24, omitted-wipe red' \
  'PROPRIETARY_ORIGINAL_PAIRED: NOT_RUN (not supplied to this public job)'
