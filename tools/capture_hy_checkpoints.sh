#!/usr/bin/env bash
# Run on Linux after normal Urgal import/build. Never used by public CI.
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")/.." && pwd -P)"
if [[ $# != 2 || ! -d "$1" || ! -d "$2" ]]; then
    echo 'Usage: capture_hy_checkpoints.sh /path/to/SR /existing/private/output-parent' >&2
    exit 2
fi
game="$(cd -- "$1" && pwd -P)"
parent="$(cd -- "$2" && pwd -P)"
if [[ "$parent/" == "$root/"* || "$parent/" == "$game/"* ]]; then
    echo 'Destination must be outside both the checkout and the game directory.' >&2
    exit 2
fi
godot="$(command -v -- "${GODOT_BIN:-godot}")"
run="$(mktemp -d -- "$parent/hy-checkpoints.XXXXXXXX")"
printf 'Private capture: %s\n' "$run"
unset KOGADO_SR_DIR
export URGAL_SR_DIR="$game"
for entry in launcher standalone; do
    export HY_CAPTURE_ENTRY="$entry" HY_CAPTURE_OUT="$run/$entry"
    export HOME="$run/$entry/home" XDG_DATA_HOME="$run/$entry/data"
    export XDG_CACHE_HOME="$run/$entry/cache" XDG_CONFIG_HOME="$run/$entry/config"
    mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
    timeout --kill-after=5s 90s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tools/capture_hy_checkpoints.gd > "$run/$entry.log" 2>&1
    test -s "$run/$entry/manifest.json"
done
python3 "$root/tools/compare_checkpoints.py" "$run/standalone/manifest.json" \
    "$run/launcher/manifest.json" > "$run/port-vs-port.json"
printf 'Standalone/launcher match. This is not an original-game reference.\n'
