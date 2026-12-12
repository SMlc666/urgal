# Render and UI qualification

These are distinct evidence lanes. Do not count an asset-free CI result, the
older Android codec playback result, or the historical Wine reference as visual
qualification of a new commit. Record the exact Git commit, Godot version,
game-file hashes, renderer name, driver, viewport size and observed evidence.

## Desktop UI lifecycle and cadence

Run the production native Story scene with a healthy graphics display. The test
opens Config, enters and cancels Voice Details, cancels Config, then opens and
cancels History, Save and Load. It checks the parent's slider is inert in Voice
Details and returns to editable afterward. No real user profile is needed.

```bash
test_root=$(mktemp -d)
mkdir -p "$test_root"/{home,config,cache,data}
env HOME="$test_root/home" XDG_CONFIG_HOME="$test_root/config" \
  XDG_CACHE_HOME="$test_root/cache" XDG_DATA_HOME="$test_root/data" \
  Y2K_RENDER_UI_REQUIRE_STEADY=1 Y2K_RENDER_UI_ROUNDS=100 timeout --signal=TERM --kill-after=5s 1200s \
  "${GODOT_BIN:-godot}" --audio-driver Dummy --rendering-method gl_compatibility \
  --resolution 800x600 --path godot_port --script res://tests/native_render_ui_stress.gd -- "$READONLY_GAME"
```

Root, projection, object and texture counts are **diagnostics**, not a leak
verdict by themselves. Compare warmed rounds and shutdown drain separately.
Intervals between `RenderingServer.frame_post_draw` callbacks are draw cadence,
limited by CPU, renderer and pacing. They are not GPU work time. A headless
PASS exercises real modal ownership, not a framebuffer. Run max rounds only
under a resource budget; use `Y2K_RENDER_UI_ROUNDS=1` for a short check.

The exploratory baseline at `a66e6525b94f0e1ea39e995919c3abbd628f290a`
(Godot 4.7 stable, X11 Mesa llvmpipe) passed two rounds and returned to one scene
node and zero orphans at teardown. Its 718 draw intervals had p50 10.083 ms,
p95 16.530 ms, p99 55.314 ms. But there were 43 observed rounds of steadily
rising render state before the test environment disconnected: 183 nodes and
32,424,943 texture bytes after round 1 vs 687 nodes and 205,552,807 texture
bytes after round 43. Each round added two roots; do not report a completed
100-round run or infer that this was a process OOM. The UI behavior in this
section refers only to the original game script running in the port.

## Route CPU workload

Set `Y2K_RENDER_ROUTE_PROFILE=1` for the existing guarded
`run_story_save_cross_process_smoke.sh --release-route` invocation and retain
its per-process logs per the runner's instructions. Read all
`ROUTE_FRAME_PROFILE` lines only if both children complete, the route reaches
the terminal title and the before/after asset manifest checks out. The
profiling clock measures time **inside** the production runtime frame function
with the original route's scripted time advancement; it excludes graphical
presentation and does not model real speaker timing. To use this as a
regression gate, use the same route choices, checkpoints, codec and asset
files, engine version and CPU affinity, and interleave multiple complete
baseline and candidate runs. Report movie and non-movie distributions
separately.

## Matched Windows and Android screenshots

Run `native_render_key_scene_capture.gd` on a graphical 800×600 port client with
a new private user-data root. The capture manifest emitted in the log
identifies Sky, Train, the two intermediate fades, Config and Voice Details
by cue, scenario, wait cursor and transparency. Compare against the original
Windows executable at those same script cues and fade phases, not the same
external stopwatch time. Use known client coordinates, keep the original
capture bytes, and manually choose whether exact RGB or a small predeclared
tolerance is justified. Record the original executable hash; the historical
real resource capture listed in `native-bitmap-compositor.md` compared 640×309
sky and train endpoints only.

Use Python with Pillow for `python -B godot_port/tools/compare_render_pixels.py MANIFEST.json`.
A manifest is `{"schema":1,"cases":[...]}`. Each case contains `cue`,
`size:[width,height]`, `max_channel_error`, `allowed_bad_pixels`, and both
`original` and `candidate` objects containing `png`, `xy:[left,top]` and
`sha256`. A case reports exact pixels, count beyond threshold, nearest-rank
p95 maximum channel delta and worst channel delta. No resampling, color
adjustment, alignment search or automatic exclusion is applied. Keep source
screens, user saves, and raw logs outside Git.

For Android, use the candidate APK for this commit, private read-only game
resources, and capture on physical hardware with known device and GPU driver.
Record the actual touch actions: drag Config slider, cancel while dragging,
switch to Voice Details, confirm a parent control remains inert, return to
Story, background/restore and verify no stuck interaction. Compare native
regions only where scale and display transforms can be registered without
resampling. Report the device/GPU evidence separately from Linux llvmpipe or
Android ABI build coverage. Do not publish a pass without the actual device
captures and matching candidate build identity.
