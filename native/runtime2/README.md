# Urgal 2.0 native foundation spike (#927 P1)

This independent Rust workspace exercises two native host responsibilities through
a small CLI, without Godot, GDScript, engine forks, or game files. It does not
replace any existing Urgal entry point.

- The owner thread alone steps a session and consumes normalized input edges. The
  test scene checks input after a suspend/resume boundary and excludes paused time.
  Observed key levels (including release while paused) retain their held state;
  pending presses are canceled on transition. An observed held key requires a
  release before another press. Platform adapters must reconcile keys on focus
  changes and discard stale queued events before calling this owner-local API.
- wgpu draws to a retained RGBA8 target in three frames. The oracle checks every
  texel on each frame. Readback is only for this test, **not** the future
  presentation path. The adapter/backend/device type are printed; a software
  driver result is not a physical-GPU result.
- miniaudio opens an actual playback callback, fed via a preallocated lock-free
  SPSC PCM ring (stereo f32 at 48 kHz). The callback checks exactly 1,024 generated
  transport frames, then emits silence. Null and non-null backends are distinct
  explicit choices.

## Run

Use Rust 1.101.0, a C compiler and libclang with standard C headers (miniaudio
generates target bindings). Use a configured wgpu driver for the GPU command.

```sh
cd native/runtime2
cargo +1.101.0 test --locked
cargo +1.101.0 run --locked -- gpu-smoke
cargo +1.101.0 run --locked -- audio-smoke null
```

The explicit `audio-smoke device` variant can send the quiet generated test
signal to a real default device; it rejects miniaudio's null backend. The null
mode is appropriate for CI and does not establish physical output or latency.
For a Linux software-only OpenGL control, run the GPU command with
`WGPU_BACKEND=gl EGL_PLATFORM=surfaceless LIBGL_ALWAYS_SOFTWARE=1` and a Mesa EGL
driver. A Linux software Vulkan control can instead select
`WGPU_BACKEND=vulkan` with a configured Mesa Vulkan ICD.

Still open: real engine adapters, platform window/surface and audio device
integration on supported targets, VFS/save/patch services, Flutter presentation,
and handset acceptance. The next engine integration should give the upstream
renderer its native device/queue/target directly; this fixture adds no common
render IR or cross-language GPU object boundary.

## Mandatory native CI lane

The unified Runtime CI has an independent mandatory native2 job, without a new
workflow trigger. Set `CARGO_TARGET_DIR` to
runner scratch **outside the checkout** so the asset-free index/worktree guard
does not see compiled binaries. Install the pinned Rust toolchain and a trusted
system C compiler/libclang. Run formatting, strict Clippy, and locked unit tests;
build the CLI once, then run it with an explicitly configured Mesa Vulkan ICD
and with surfaceless GL when the lane promises that backend. Check that the
reported backend matches the requested one. A missing required backend is a
failure, not a skip. Run the miniaudio Null witness explicitly and require all
transport frames. These controls do not replace a separate physical-device or
mobile acceptance run. No game assets, legacy CI changes, or private runner
inputs are required.

The hosted Linux lane requires both software backends and the explicit Null
callback. Windows compilation and physical-device/mobile acceptance remain
separate follow-up gates; the Linux result proves neither.
