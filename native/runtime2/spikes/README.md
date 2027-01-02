# Presentation target epoch spike (#927 P3 preparation)

`../src/target_gate.rs` tests owner-local lease admission and retirement.
This isn't a Flutter integration, Android surface implementation, GPU-drain
implementation, or a renderer. It is compiled into the CLI and Cargo unit tests, without adding dependencies.
The existing three-frame GPU smoke retires and replaces an offscreen texture,
rejects stale epoch operations and suspended draw, and keeps exact pixel
validation. This is not external surface or GPU-drain acceptance.

Epochs must be generated once per new native target, with no wrap/reuse. A
cleanup event raises a watermark even before a matching attach arrives. Attach
does not replace a live target implicitly; ownership remains with the caller
if it is refused. Resize/draw must match the active epoch; draw also requires
the exact current nonzero extent. On retire, the owner takes the target and must
stop submission, drain outstanding target work and destroy it before sending
cleanup acknowledgment to the platform. No acknowledgment is implied by the
gate itself. The gate cannot enforce contracts on GPU aliases or external
submission threads.

Run without any external crates:

```sh
source_file=native/runtime2/src/target_gate.rs
rustfmt +1.101.0 --edition 2024 --check "$source_file"
rustc +1.101.0 --edition 2024 --test "$source_file" -o "$RUNNER_TEMP/target-gate-tests"
"$RUNNER_TEMP/target-gate-tests"
rustdoc +1.101.0 --edition 2024 --test --crate-name target_gate "$source_file"
```

The tests cover reordering/stale events, rejected resource ownership, exact
extent/zero-size suspension, epoch exhaustion, and drop counts. The compile-fail
doctest checks that the gate cannot be sent across threads.

## Generated Hy actual native X11 acceptance

The generated Hy fixture is self-authored neutral SR01, not a commercial
title. Keep the existing native2 foundation/desktop gate and all eleven
strict group outcomes; this is an additive witness in that same foundation
lane, not a replacement for either backend window-smoke or either player
protocol test. The two new driver paths are exact foundation-only allowlist
entries: `native/runtime2/spikes/hy-window-player-x11.py` and
`native/runtime2/spikes/test_hy_window_player_x11.py`. Its imported Siglus
ownership helper remains a shared direct-desktop dependency. The shared Rust
window/renderer/owner source remains conservatively routed; unclassified
paths must not fall back to a narrow lane.

In the existing signed dependency install add `x11-apps` (xwd) and
`x11-utils` (xwininfo); keep pinned actual Rust, Mesa and Xvfb. After locked
desktop-window lint/build, run these independent generated controls and real
witnesses, requiring the exact pass lines; no retries that bypass a failure:

```sh
# From native/runtime2, existing hosted lane (set -euo pipefail).
python3 -B -m unittest discover -s spikes -p test_hy_window_player_x11.py
# Existing foundation receipt already checks the identical locked binary.
bin="$CARGO_TARGET_DIR/debug/urgal-native-runtime"
shopt -s nullglob
icds=(/usr/share/vulkan/icd.d/lvp_icd*.json)
[[ ${#icds[@]} == 1 && -s "${icds[0]}" ]]
export XDG_RUNTIME_DIR="$(mktemp -d -- "$RUNNER_TEMP/native2-hy-xdg.XXXXXXXX")"
URGAL2_GENERATED_XVFB=1 WGPU_BACKEND=vulkan EGL_PLATFORM=x11 \
  VK_DRIVER_FILES="${icds[0]}" VK_ICD_FILENAMES="${icds[0]}" \
  timeout --kill-after=5s 60s xvfb-run -a --server-args='-screen 0 800x600x24 -nolisten tcp' \
  python3 -B spikes/hy-window-player-x11.py "$bin" vulkan | tee "$RUNNER_TEMP/native2-hy-window-vulkan.txt"
grep -Fx 'native2 generated Hy player PASS backend=vulkan full_frames=3 pixels_checked=268800 reads=2 clicks=2 focus_resume=1 resize=1 stale_input=0 closed=1' "$RUNNER_TEMP/native2-hy-window-vulkan.txt"
URGAL2_GENERATED_XVFB=1 WGPU_BACKEND=gl EGL_PLATFORM=x11 LIBGL_ALWAYS_SOFTWARE=1 \
  timeout --kill-after=5s 60s xvfb-run -a --server-args='-screen 0 800x600x24 -nolisten tcp' \
  python3 -B spikes/hy-window-player-x11.py "$bin" gl | tee "$RUNNER_TEMP/native2-hy-window-gl.txt"
grep -Fx 'native2 generated Hy player PASS backend=gl full_frames=3 pixels_checked=268800 reads=2 clicks=2 focus_resume=1 resize=1 stale_input=0 closed=1' "$RUNNER_TEMP/native2-hy-window-gl.txt"
```

The observer verifies the exact executable PID/window on a private,
same-user Xvfb; it does not interact with another desktop. It accepts the
first READY only after the native read/presentation and exact software
adapter receipts. It externally reads **every RGB pixel** of the authored
blue HELLO frame, its letterboxed resize, and the authored red NEXT frame
with the actor rectangle. Actual input to the isolated root during observed
focus loss, including Ctrl held across focus return and then released, must
not consume a click. Two fresh ordinary Enter presses must yield exactly two
click receipts and two committed read keys, then one clean CLOSE/CLOSED/EOF
and exit zero. An XWD parser/mask/geometry/extra receipt discrepancy fails
the test; no fabricated stdout, fake target, or grant based on the CLI flag.
This is generated software GPU acceptance only, not physical-device,
commercial title, game-renderer, or original comparison evidence.
