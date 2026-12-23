#!/usr/bin/env bash
# Invocation: from exact source checkout, with GODOT_BIN and built UrgalHyCodec.
# Existing signed Ubuntu 24.04 synthetic dependencies plus openbox x11-utils.
set -euo pipefail
: "${GODOT_BIN:?pinned Godot 4.7 executable required}"
for required in openbox xprop xauth xvfb-run; do
    command -v "$required" >/dev/null || { echo "Missing X11 fixture dependency: $required" >&2; exit 2; }
done
work="$(mktemp -d -- "${RUNNER_TEMP:-/tmp}/owned-hy-x11.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
mkdir -- "$work"/{home,cache,config,data,state,runtime}
chmod 700 -- "$work/runtime"
if ! timeout --kill-after=5s 60s xvfb-run -a -s '-screen 0 1280x960x24 -nolisten tcp' bash -eu -o pipefail -c '
    work="$1"; godot="$2"
    export HOME="$work/home" XDG_CACHE_HOME="$work/cache" XDG_CONFIG_HOME="$work/config"
    export XDG_DATA_HOME="$work/data" XDG_STATE_HOME="$work/state" XDG_RUNTIME_DIR="$work/runtime"
    export LC_ALL=C LIBGL_ALWAYS_SOFTWARE=1
    unset KOGADO_SR_DIR URGAL_SR_DIR YOSUGA_GAME_DIR URGAL_ENTIS_DIR XPROPFORMATS
    openbox --sm-disable >"$work/wm.log" 2>&1 &
    wm=$!
    cleanup_wm() { kill "$wm" 2>/dev/null || true; wait "$wm" 2>/dev/null || true; }
    trap cleanup_wm EXIT
    trap "exit 130" INT
    trap "exit 143" TERM
    ready=0
    for ((i=0; i<100; ++i)); do
        kill -0 "$wm" 2>/dev/null || break
        if xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q "window id # 0x"; then
            ready=1
            break
        fi
        sleep 0.05
    done
    if (( ready != 1 )); then
        echo "Owned EWMH window manager did not initialize" >&2
        exit 1
    fi
    "$godot" --display-driver x11 --rendering-method gl_compatibility --audio-driver Dummy --path . \
        --script res://tests/kogado_hy/test_hy_desktop_mode.gd -- --require-x11
' _ "$work" "$GODOT_BIN" >"$work/probe.log" 2>&1; then
    cat "$work/probe.log" >&2
    if [[ -s "$work/wm.log" ]]; then tail -n 25 "$work/wm.log" >&2; fi
    exit 1
fi
cat "$work/probe.log"
grep -Fqx 'Hy desktop-mode PASS: native X11 WM and geometry' "$work/probe.log"
