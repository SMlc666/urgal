#!/usr/bin/env bash
# Run only inside an isolated Xvfb desktop, not a user's existing display.
set -euo pipefail
exe="${1:?built urgal-native-runtime executable required}"
backend="${2:?gl or vulkan required}"
case "$backend" in
    gl) expected=Gl ;;
    vulkan) expected=Vulkan ;;
    *) echo "unsupported software backend: $backend" >&2; exit 2 ;;
esac
log=$(mktemp)
pid=
cleanup() {
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
    cat "$log"
    rm -f "$log"
}
trap cleanup EXIT
timeout 28 env WGPU_BACKEND="$backend" LIBGL_ALWAYS_SOFTWARE=1 "$exe" window-smoke >"$log" 2>&1 &
pid=$!
wait_receipt() {
    local pattern="$1" polls="$2" first_line="${3:-1}" i
    for ((i=0; i<polls; i++)); do
        if awk -v first="$first_line" -v pat="$pattern" 'NR >= first && $0 ~ pat { found=1 } END { exit !found }' "$log"; then return 0; fi
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep .02 # Poll only; never resend input or guess the renderer's timing.
    done
    echo "missing observed receipt: $pattern" >&2
    return 1
}
wait_focus() {
    local i
    for ((i=0; i<100; i++)); do
        if awk '/^window (READY present=1|FOCUS) focused=(true|false)$/ { focus=$NF } END { exit focus!="focused=true" }' "$log"; then
            return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep .02
    done
    echo "latest observed focus is not true" >&2
    return 1
}
# The native window can be mapped while the adapter/device is still initializing.
# Never send either action before a real presented frame.
wait_receipt '^window READY present=1 focused=(true|false)$' 600
wid=$(timeout 3 xdotool search --sync --name '^Urgal native window smoke$' | head -n1)
timeout 3 xdotool windowfocus --sync "$wid"
wait_focus
first_new_line() { echo "$(($(wc -l < "$log") + 1))"; }
after=$(first_new_line)
timeout 3 xdotool key Return
wait_receipt '^window CONFIRM edge=1 present=[0-9]+$' 100 "$after"
after=$(first_new_line)
timeout 3 xdotool windowsize "$wid" 480 280
wait_receipt '^window RESIZE count=[0-9]+ width=480 height=280 present=[0-9]+$' 100 "$after"
after=$(first_new_line)
timeout 3 xdotool windowsize "$wid" 360 220
wait_receipt '^window RESIZE count=[0-9]+ width=360 height=220 present=[0-9]+$' 100 "$after"
wait_focus
after=$(first_new_line)
timeout 3 xdotool key Return
wait_receipt '^window CONFIRM edge=2 present=[0-9]+$' 100 "$after"
wait "$pid"
pid=
grep -Eq "^window PASS backend=$expected type=Cpu .*llvmpipe.* presents=120 resizes=([2-9]|[1-9][0-9]+) confirm_edges=2 recoveries=[0-9]+$" "$log"
