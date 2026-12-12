#!/usr/bin/env bash
# Launch the standalone Kogado Hy player from Urgal's single Godot project.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
game_dir="${1:-${KOGADO_SR_DIR:-${URGAL_SR_DIR:-}}}"
godot_bin="${GODOT_BIN:-godot}"
if [[ ! -d "$game_dir" ]]; then
    echo "Usage: ./play.sh /path/to/SR  (or set KOGADO_SR_DIR)" >&2
    exit 2
fi
# Resolve input relative to the caller before Godot sets its project root.
game_dir="$(cd -- "$game_dir" && pwd -P)"
if [[ ! -f "$root/.godot/global_script_class_cache.cfg" ]]; then
    "$godot_bin" --headless --audio-driver Dummy --editor --path "$root" --quit
fi
if [[ ! -f "$root/native/bin/linux/liburgal_native.so" ]]; then
    bash "$root/native/build_linux.sh"
fi
exec "$godot_bin" --path "$root" --resolution 1280x960 --scene res://scenes/main.tscn -- --game-dir="$game_dir"
