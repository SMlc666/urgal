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

Still open: real engine adapters, full platform window/surface and audio device
integration on supported targets, VFS/save/patch services, Flutter presentation,
and handset acceptance. The next engine integration should give the upstream
renderer its native device/queue/target directly; this fixture adds no common
render IR or cross-language GPU object boundary.

## Optional P3 desktop window smoke

The default CLI and offscreen pixel/Null audio witnesses still run without
winit. The optional pinned `desktop-window` feature uses winit 0.30.13
(raw-window-handle 0.6, X11 on Linux) and wgpu 30.0.1 directly.

```sh
cargo +1.101.0 build --locked --features desktop-window
cargo +1.101.0 run --locked --features desktop-window -- window-smoke
```

This is an actual native desktop window with a generated red/green rectangle;
Enter toggles the green half through the owner session input edge. Real
window resize events update the target extent, and zero extent suspends
draw/clock stepping. Focus loss, reported occlusion and key repeat do not
manufacture a confirm edge. The swapchain's real format configures the pipeline;
each frame is acquired, submitted and presented without CPU readback or an
explicit per-frame GPU wait. A suboptimal/outdated surface is reconfigured
only after the acquired frame is consumed/dropped; lost surfaces are retired,
drained and recreated with a new epoch. The final submission is drained on exit.
The smoke fails on device loss (full device recreation is out of scope),
acquisition validation errors or if it cannot complete
120 present calls within the bounded harness (15s scheduling deadline). The
reported resize, confirm and recovery counts are observed events, not
assumed coverage; if no physical input was sent, zero is meaningful.
This is a queue-presentation witness, not a display scanout or frame-time
measurement. It does not claim Flutter, Android, native suspend/resume,
Wayland or physical GPU acceptance.

On Linux with an Xvfb server and Mesa software GL, for example:

```sh
xvfb-run -a env WGPU_BACKEND=gl LIBGL_ALWAYS_SOFTWARE=1 \
  cargo +1.101.0 run --locked --features desktop-window -- window-smoke
```

Use the same command with `WGPU_BACKEND=vulkan` and an explicitly selected
Mesa lavapipe ICD for a second software control. The window operation prints
the actual backend and device type. A stricter hosted X11 control additionally
requires two actual distinct window resize events and two Enter press edges.
It waits for a flushed READY receipt after the first successful present, then
for receipts from each distinct resize/confirmed edge before sending the next
action. Window mapping, fixed delays and successful process exit alone do not
satisfy this contract. With `xdotool`, Xvfb and a configured software driver
installed, after building:

```sh
xvfb-run -a bash spikes/window-smoke-x11.sh "$CARGO_TARGET_DIR/debug/urgal-native-runtime" gl
xvfb-run -a bash spikes/window-smoke-x11.sh "$CARGO_TARGET_DIR/debug/urgal-native-runtime" vulkan
```

Plain presentation success is not proof those events occurred. Run this
control on a dedicated display only; never against the user's active window.

## Generated desktop player process

`cargo +1.101.0 run --locked --features desktop-window -- window-player --session-id 1 --generated`
opens the same native owner, wgpu surface and generated rectangle (not a game).
It keeps presenting until the native close button, an exact stdin line
`URGAL/1 CLOSE 1` followed by LF, or empty EOF. An identifier is a positive
canonical decimal u64. The process accepts one terminal control request and
does not offer a second session or arbitrary commands. Wrong IDs, malformed,
overlong or partial lines fail closed; input bytes are never echoed.

Player stdout contains only bounded protocol receipts:
`URGAL/1 READY 1` after the first actual queue present, and
`URGAL/1 CLOSED 1` only after retiring the surface, draining the final
submission and dropping the owner/window. An early close may produce CLOSED
without READY; it is not evidence of a completed launch. A valid-ID failure
may emit `URGAL/1 ERROR 1 PLAYER_FAILED`, then exits nonzero; diagnostics are
on stderr. The startup scheduling deadline is still 15 seconds and the
explicit GPU drain wait is bounded at 10 seconds. Native driver calls are
not hard real-time; an external launcher must retain its process timeout.

No per-frame control transport, CPU readback, Dart renderer, Flutter
toolchain, mobile window or game assets are involved. The existing
`window-smoke` exact 120-present fixture and its receipts are unchanged.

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

The hosted Linux lane requires both offscreen software backends and the
explicit Null callback, then incrementally builds the optional desktop-window
feature in the same scratch target and requires both Xvfb window controls
with observed physical-size/input receipts. The default feature set still
does not consume winit. Windows compilation, physical-device/mobile and
display-scanout acceptance remain separate follow-up gates; the Linux
software window result establishes none of those.

## P2 prospective clean Siglus embedded host (source-only)

Pinned public upstream `xmoezzz/siglus_rs` commit
`31dde36981d5ba94080603394c7d4df0d159e91e`; use its
`siglus_scene_vm` crate with defaults disabled and only `embedded`.
Its official `crates/siglus_scene_vm/examples/embedded.rs` describes the
local host texture flow. The generated test
`crates/siglus_scene_vm/tests/embedded.rs::sessions_share_a_gpu_and_keep_separate_mixers`
creates its own synthetic Scene.pck and Gameexe.dat through
`tests/support/scene_fixture.rs`. Run that upstream test first, using a
reviewed source checkout and the upstream lockfile:

```sh
cargo test --locked -p siglus_scene_vm --no-default-features --features embedded \
  --test embedded sessions_share_a_gpu_and_keep_separate_mixers
```

This verifies upstream's actual shared GPU and separate output textures,
remote-storage provider, silent and synthetic non-musical PCM isolation,
separate save directory and reopening. It does not compare game visuals or
validate this downstream adapter. The adapter uses the same upstream
`Renderer::for_host` and `SiglusHost::new_with_resources` APIs with the P1 device,
queue and retained offscreen target. No new drawing code, CPU presentation,
Godot, fork IR or FFI.

Owner ticks derive whole elapsed milliseconds from P1 Session (preserving
sub-ms remainder and excluding pause); upstream's embedded host scopes its
own elapsed monotonic clock to step/input/save. Calendar time still comes from
the OS upstream. Forward real input edges and host font/UI callbacks directly;
the P1 confirm-only witness is not yet a complete input interface. The audio
producer calls host PCM at 48 kHz and submits it to the common ring; device
callbacks only drain the ring. Storage requires the existing upstream typed
`RemoteStorage` provider with metadata/list/read/seek and separate user root.
A production provider still needs platform path/case policy, permitted roots
and real random-access/atomic save tests. Target recreation and logical
viewport mapping require independent actual validation.

**Dependency closure validated, adapter not compiled:** Cargo 1.101.0 resolved
the optional dependency into the tracked lockfile. Offline locked Linux
x86-64 metadata and feature tree passed: all 142 previous package identities
and checksums retained, 148 added; the embedded graph selects 209 packages,
exactly one crates.io wgpu 30.0.1 and Siglus 1.1.0 at the above Git revision
with embedded/engine/g00/host-storage only. Standalone runtime/default/desktop/
device-audio/ffi/virtual-clock and cpal/winit/gilrs/egui are absent in this
resolved native Linux graph. The default P1 graph still does not select Siglus.
Do not publish it as a passing integration until dedicated native CI checks
the same feature closure on the shipped targets, compiles the adapter, runs the official
upstream generated test, then exercises this adapter with an actual generated
fixture and host GPU/PCM/storage/input/lifecycle. Upstream's own wgpu dependency
uses default features; same exact version unifies types but may broaden the
platform backend closure compared with P1's explicit features. Validate this
per platform rather than claiming a lean shipping build.

The source-only CI proposal retains the mandatory native2 foundation job and
its exact tests. Two independent selected jobs run the Siglus and Ethornell
embedded gates concurrently on their own runners. Exact Siglus files select
Siglus; the isolated Ethornell adapter subtree selects Ethornell; shared
foundation, unknown-history/full public routes, and the owner full public pilot
select both. Known legacy-only edits keep the existing foundation gate without
requiring either expensive engine compile. The typed result rejects missing,
failed, cancelled or unexpected skipped selected engine jobs.

The Siglus gate verifies the exact locked dependency source, embedded feature
closure and unique wgpu identity, compiles all downstream adapter targets with
`cargo check --locked --features siglus-upstream --all-targets`, then runs exactly
the named official generated test using the dependency's clean pinned checkout
and upstream lockfile. The engine job reuses its own scratch target directory.
The separate Ethornell gate preserves its isolated lock and runs two official
upstream generated fixtures plus its downstream real software Vulkan adapter
fixture. No original-data lane, renderer, workflow trigger, secret or new
cross-run binary cache is introduced. The #932 hosted gates passed these bounded checks. The upstream Siglus fixture
alone cannot establish downstream Siglus adapter execution.

### Direct generated downstream test (follow-up to #932)

The selected Siglus gate retains the unchanged official upstream test and
then executes the actual native2 adapter test with the optional
`siglus-upstream-fixture` feature. It imports the original public
`tests/support/scene_fixture.rs` unchanged from the exact Git dependency's
Cargo checkout using a one-line Rust module path wrapper in runner scratch.
For local invocation, set `SIGLUS_FIXTURE_MODULE` to that wrapper's
absolute filename before running:

```sh
cargo test --locked --features siglus-upstream-fixture --bin urgal-native-runtime \
  siglus::direct::native2_direct_generated_sessions -- --exact --test-threads=1
```

The test calls the actual `SiglusSession::open/step/render_pcm/save_before_exit`
methods, checks the selected Mesa Vulkan software device, seeds and reads
two separate host-owned output targets on one device/queue, verifies each
engine actually modifies only its own target, refuses incompatible target
format before mounting resources or creating saves, and checks direct mouse input,
owner pause/fractional clock delivery, nonmusical synthetic transport and
mixer isolation, explicitly separated local save roots and reopening.
Generated Scene.pck/Gameexe.dat are built in memory solely by upstream's
public fixture; no real game data/audio or additional renderer.
The follow-up downstream test still requires hosted execution. It does not
assert exact game pixels or original parity.


## Reusable safe generated presentation core

`urgal_native_runtime` now exposes `Session`, `Step`, `TargetGate`, `Extent`
and `FixtureRenderer` as a safe Rust library. The existing offscreen and
native window/player commands use the same shader, pipeline and encoder;
there is no duplicate platform shader or render IR. A future platform adapter
imports these types without running the CLI. `FixtureRenderer::encode` only
records the generated draw into a caller-proven view/extent. It does not own
or acquire a platform surface, submit a queue, perform a readback, present, or
acknowledge target cleanup. Session and target gate remain owner-thread-only.
The platform owns the device/queue/target, exact epoch, submission and drain;
its presenter must establish valid texture format and extent before encoding.
No Android JNI/NDK surface integration, APK or device acceptance is claimed
by this library extraction. Existing software GPU/desktop contracts remain
unchanged, including odd and single-pixel window scissor geometry.

### Generated direct Siglus desktop player

The explicit `desktop-window,siglus-upstream-fixture` feature adds only the
native `window-player --session-id N --generated-siglus` witness. Build it with
the exact unchanged upstream generated fixture module provided by the existing
independent Siglus gate (`SIGLUS_FIXTURE_MODULE`). Upstream's public embedded
host owns the engine and paints a persistent RGBA8 target using the same wgpu
instance, adapter, device and queue as the desktop presentation owner. The
first generated frame verifies a sentinel overwrite; subsequent presents use
only a GPU sample of that target, without CPU readback or pixel upload.
Ordinary X11 pointer motion maps through the same stretched target geometry to
upstream logical coordinates. Motion is staged until a valid acquired target
and owner step; focus/resize/target retirement clears pending motion. Only
actual input state followed by present
emits the separate diagnostic receipt. The owner drains and explicitly saves
upstream before closing; the existing finite `URGAL/1` protocol is unchanged.

For actual hosted Vulkan software validation, use the locked build and official
fixture module, then run `spikes/siglus-window-player-x11.py` under Xvfb, with
`URGAL2_GENERATED_XVFB=1 WGPU_BACKEND=vulkan` and the signed Mesa lavapipe ICD.
The driver requires this runner's TCP-disabled Xvfb and the exact owned
process/window PID before sending any input. It requires an actual
CPU Vulkan adapter receipt, the generated empty scene target and black window
pixel samples, ordinary X11 pointer delivery, and actual saved/closed receipts.
This is not commercial game, complete input/audio, physical GPU or Flutter
integration acceptance; the old synthetic native player remains independent.

### Generated direct Ethornell desktop player

The independent clean Ethornell adapter keeps its own locked workspace. The
root's optional `ethornell-upstream` feature admits that path dependency
explicitly; the default root, Android adapter lock and independent Ethornell
lock are unchanged in behavior. The root lock adds exactly 50 package tuples
(364 to 414), retaining every existing tuple and dependency edge. Upstream
remains pinned at `1bb067313b1d9b2460221fac26c205f69b6ee948` and provides its own
wgpu rendering, VM, audio mixer and host event semantics. The generated player
invokes `render_to` on the platform owner's actual acquired attachment and
encoder, not a translated render IR or intermediate CPU image.

The separate generated `interactive_player` test requires the explicit
`generated-player` feature. Its authored BP scene waits for the actual Enter
class accumulator, saves `BGI.gdb` only after real upstream input, then yields
until an explicit upstream close request. The script itself chooses native
close mode 1. The host never fabricates a modal response or success. The
native player stages ordered ordinary Enter down/up until a valid draw step,
clears pending events on pause/target loss, drains PCM/events and uses absolute
owner time, and reports the actual storage receipt only after queue present.
The owner drains GPU work and observes real `is_closed`/closed event before the
unchanged `URGAL/1 CLOSED` acknowledgment.

```sh
cargo +1.101.0 test --locked --manifest-path ethornell-adapter/Cargo.toml \
  --features generated-player --test interactive_player
cargo +1.101.0 build --locked --features desktop-window,ethornell-upstream
# Explicitly isolated, TCP-disabled Xvfb, signed Mesa software Vulkan ICD:
URGAL2_GENERATED_XVFB=1 WGPU_BACKEND=vulkan \
  xvfb-run -a --server-args='-screen 0 800x600x24 -nolisten tcp' \
  python3 -B spikes/ethornell-window-player-x11.py target/debug/urgal-native-runtime
```

Use the same generated-only isolation and exact process/window PID admission
as Siglus; no personal desktop is targeted. Offscreen independent tests prove
actual engine pixels, storage and closure; a real X11 surface acceptance is a
separate hosted witness. There is no commercial-game, full input/audio
playback, physical GPU, handset or Flutter integration claim.
