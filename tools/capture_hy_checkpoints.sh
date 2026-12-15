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
capture_pair() {
    local scenario="$1" dest="$2" entry limit=90s
    if [[ "$scenario" == opening-trace ]]; then limit=300s; fi
    export HY_CAPTURE_SCENARIO="$scenario"
    for entry in launcher standalone; do
        export HY_CAPTURE_ENTRY="$entry" HY_CAPTURE_OUT="$dest/$entry"
        export HOME="$dest/$entry/home" XDG_DATA_HOME="$dest/$entry/data"
        export XDG_CACHE_HOME="$dest/$entry/cache" XDG_CONFIG_HOME="$dest/$entry/config"
        mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
        timeout --kill-after=5s "$limit" "$godot" --headless --audio-driver Dummy --path "$root" \
            --script res://tools/capture_hy_checkpoints.gd > "$dest/$entry.log" 2>&1
        test -s "$dest/$entry/manifest.json"
    done
    python3 "$root/tools/compare_checkpoints.py" "$dest/standalone/manifest.json" \
        "$dest/launcher/manifest.json" > "$dest/port-vs-port.json"
}
capture_pair fresh "$run"
capture_pair side-profile "$run/side-profile"
if [[ "${HY_CAPTURE_OPENING_TRACE:-0}" == 1 ]]; then
    capture_pair opening-trace "$run/opening-trace"
    python3 "$root/tools/check_hy_opening_stages.py" "$run/opening-trace" > "$run/opening-trace/stages.json"
fi
printf 'Standalone/launcher match. This is not an original-game reference.\n'
