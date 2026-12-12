# Native runtime kernel: scheduling and input

## Scope

The compatibility target is the original script's observable behavior, not the
shape of the original engine's classes. This first migration replaces the two
scene-owned VM execution loops with one scheduler. It is infrastructure for
later compatibility work, not a declaration of Windows-engine parity.

| Responsibility | Current authority |
| --- | --- |
| VM instruction state, suspended calls and code position | CSX VM |
| Command content, scoped queue, authored Flush/GetCommand, input filters | Host |
| Execution slices, semantic input entry, clock used during a slice | NativeRuntimeKernel |
| OS events, sprite projection, audio, media and platform resource presentation | AdvPlayer / Godot |

AdvPlayer samples monotonic time and calls `run_runtime_frame(delta, now_usec)`.
Tests can substitute the two frame inputs. Title and Story share a slice
scheduler but keep their existing different input blocking policies. Title's
entry handoff is explicit; an idle Story poll is not treated as a script error.
Dispatch and reveal settling never synthesize an input press. Headless replay
drives the actual player scene, while synthetic regressions exercise the core
without constructing the player scene.

## Reproduce

Asset-free tests:
```bash
GODOT_BIN=/path/to/pinned-godot bash godot_port/tests/run_asset_free_ci_smoke.sh --extension-free
```

With a locally built native codec and a legally available original installation:
```bash
GODOT_BIN=/path/to/pinned-godot Y2K_RUN_PARENT=/path/to/disk-backed-test-parent \
  bash godot_port/tests/run_native_real_resource_smokes.sh --ui-matrix /path/to/readonly-game
GODOT_BIN=/path/to/pinned-godot Y2K_RUN_PARENT=/path/to/disk-backed-test-parent \
  bash godot_port/tests/run_story_save_cross_process_smoke.sh /path/to/readonly-game
```

The UI matrix includes a recorded-tick replay: open real Story Config, open
Voice Details, dismiss both through the input adapter and advance. The first
boot records logical ticks at the checkpoints; the second fresh boot receives
the exact same sequence. Both semantic traces must agree, including VM PCs,
instruction counts, stop reasons, and command/cancel/advance observations. An
omitted event or missing expected command fails the test. Trace collection is
bounded and off by default. Replay excludes raw text, game images, saves, and
host object IDs. Do not distribute raw game test logs, which may contain an
original script's text.

## Not covered

This is port-versus-port replay; it is not a recorded trace of the original
Windows executable. The harness does not establish physical-device timing,
cross-platform fonts, native save interoperability, sound/video clock parity,
or pixel parity. Scene presentation, real-time services outside a slice, and
other unmodeled inputs are not generally deterministic. Later migration should
model those services at their boundaries rather than claiming they already
follow the slice clock.
