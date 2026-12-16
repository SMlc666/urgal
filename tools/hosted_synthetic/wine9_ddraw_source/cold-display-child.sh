#!/bin/sh
# Child of Noble xvfb-run. Redirect fixture stdout HERE: xvfb-run merges
# the child's stderr into its stdout at the wrapper boundary.
set -eu
[ "$#" = 2 ]
mode="$1"
work="$2"
case "$mode" in
preflight)
    test -r "$XAUTHORITY"
    xdpyinfo > "$work/display"
    grep -Eq 'dimensions:[[:space:]]+640x480 pixels' "$work/display"
    grep -Eq 'depth of root window:[[:space:]]+16 planes' "$work/display"
    if XAUTHORITY=/dev/null xdpyinfo >/dev/null 2>&1; then exit 1; fi
    /bin/sh -c 'echo generated_stderr_noise >&2; echo COLD_PREFLIGHT_STREAM_OK' > "$work/receipt"
    ;;
wine)
    echo COLD_DISPLAY_CHILD_ENTERED > "$work/entered"
    # Keep TMPDIR private for Xvfb/xauth, but do not pass it to Noble Wine.
    exec env -u TMPDIR /usr/lib/wine/wine "$work/cold-wine.exe" > "$work/receipt"
    ;;
*) exit 2;;
esac
