# Urgal 2 generated Android native presentation adapter

A separate Rust `cdylib`, importing the existing safe `urgal_native_runtime`
`Session`, `TargetGate`, `Extent`, and `FixtureRenderer`. This narrow first
adapter is only for the generated red/green fixture, not a commercial game,
Flutter rendering parity, or an Android input/audio/VFS engine implementation.
It uses public Android NDK native-window APIs and an explicitly Vulkan wgpu
instance; there is no GLES/CPU/frame-copy fallback. The existing root lock,
desktop presenter and CI are unchanged. The separate adapter lock preserves
all selected dependency identities from that root graph.

## JNI contract

Kotlin package `org.urgal.player.preview.native2`, class
`NativeGeneratedBridge`, instance methods (no overloads), native library
`urgal_android_adapter`:

```kotlin
external fun nativeStart(session: Long): Int
external fun nativeDraw(surface: Surface, session: Long, epoch: Long,
                        width: Int, height: Int, confirm: Boolean): Int
external fun nativeInvalidate(session: Long, epoch: Long, platform: Boolean): Int
external fun nativeRetire(session: Long, epoch: Long): Int
external fun nativeClose(session: Long): Int
```

Start/Draw/Retire/Close run on one dedicated owner worker. `nativeInvalidate`
is the only main-thread operation. The adapter never stores a JNI pointer or
Java object, and calls `ANativeWindow_fromSurface` with the live method
arguments on each draw. The acquired target owns one NDK reference; matching
later acquisitions are released immediately. Pointer/actual native extent
mismatch requires a new epoch. Only the owner creates/configures/acquires/
encodes/submits/presents the real wgpu surface. Its actual format selects the
shared fixture pipeline. Android backend admission is Vulkan only.

| Code | Meaning |
|---|---|
| 0 | Start initialized Vulkan; Draw actually called queue.present and committed the pending edge; Invalidate published retirement (and observed the short barrier if platform=true; not drain); Retire drained/dropped; Close disposed the owner after cleanup |
| 1 | Stale/retired generation or nonmatching session, no new completion acknowledgment |
| 2 | Retry after transient unavailability; no consumed input |
| 3 | Replace the target with a fresh epoch, retiring the old one first; no consumed input |
| -1 | Invalid parameters |
| -2 | GPU/owner operation failed |
| -3 | Quarantined, no cleanup acknowledgment |
| -4 | Incorrect owner thread or active-session conflict |
| -5 | Panic contained at the JNI boundary; sticky quarantine |
| -100..-109 / -200..-209 | True platform barrier deadline / poisoned guard, phase encoded in the final digit; sticky quarantine |

Process-wide session IDs are positive and strictly increasing, even after a
failed start. The host supplies positive monotonically increasing target
epochs, invalidates/retires the old target before resizing or replacing a
producer surface, and never reuses an epoch. Zero extent suspends the host
instead of calling Draw. Draw rejects nonpositive dimensions or dimensions
above 4096 and the owning device dimension limit before acquiring any native
window reference. The host passes a discrete pending confirm once
until Draw returns 0, and discards stale input on lifecycle invalidation.
It may retry 2 with the same input; 3 requires retirement/new epoch. No
per-frame Dart contract or auto-click is implemented. Ordinary initial GPU
failure clears Start reservation; the host allocates its SurfaceProducer
only after successful Start.

Invalidate publishes the retired-through watermark immediately. Ordinary
app-driven retirement does not wait on the UI thread: the old producer
remains unchanged until the worker has drained and released its target.
Actual platform cleanup/detach also observes the bounded 40 ms operation
barrier, because Flutter can close its reader after the callback returns.
A platform cleanup can upgrade an already-published exact app epoch to that
barrier; other duplicate/stale invalidation returns 1, without reopening or
quarantining a newer draw. Invalidation rejects later admission for the
retired epoch, and the platform barrier additionally verifies no guarded
operation remains in flight. Neither establishes GPU completion.
The worker separately calls Retire. It stops the session, takes the live
target away from the gate, waits for the most recent actual device submission
(up to 10 s, sole submission owner), drops the surface **before** its acquired
native window and returns 0 only on success. A drain failure retains that
resource and does not acknowledge cleanup. Stale retire cannot affect a
newer live or retained target. After an invalidate timeout, the owning
worker may still retire the published epoch, but the process remains
quarantined against new sessions; do not terminate the worker, release the
producer as if cleanup succeeded, or reuse its target without actual proof.
Close never retires implicitly. It only disposes an empty, drained owner.

The host retains the actual Flutter producer and callback registrations until
verified worker teardown. It must not manually release the registry's Surface.
The adapter deliberately has no Android platform handle on the shared safe
library or across worker boundaries.

## Verification boundary

With the pinned Rust1.101 toolchain this source is host-type-checked by
`cargo clippy --locked --all-targets -- -D warnings` (no linking to libandroid
on a non-Android system). The independent scalar lifecycle test can execute
without Android:

```sh
rustc +1.101.0 --edition 2024 --test src/lifetime.rs -o /tmp/urgal-android-lifetime
/tmp/urgal-android-lifetime
```

Actual Android build requires the Rust `aarch64-linux-android` or
`x86_64-linux-android` target, official NDK 28.2.13676358 API24 clang/sysroot
including the standard headers for miniaudio bindgen, and a Flutter 3.50.4
Android host. Use that target's JNI-compatible linker and C compiler, preserve
16 KiB ELF segment alignment, and load only the matching `.so`. Host type
checking and scalar tests do not establish Android linking, native window
behavior, rendering, performance or physical-device acceptance. The next
AVD witness must perform real Vulkan queue presents, inspect generated halves,
and exercise resize, cleanup/available, pause/resume and close with no stale
acknowledgment. No Android APK is produced by this source-only candidate.

## Hosted generated Android acceptance

These source-only tools require the exact tracked Flutter Android host overlay
and official pinned Flutter 3.50.4 Linux SDK archive, Dart 3.14.4, JDK 17,
Rust 1.101.0, Android SDK36/NDK28.2.13676358, and a dedicated Linux x86_64
runner with KVM. They intentionally do not fetch or package real games.
Set `ANDROID_HOME`, put the verified Flutter SDK on `PATH`, and set
`FLUTTER_SDK_ARCHIVE` to that SDK's original archive. The installer uses the
official SDK manager with existing accepted SDK licenses. Emulator and system
image revisions are reported; the image is API36 Google APIs x86_64.

```sh
./prepare_android_sdk.sh
./build_generated_apk.sh "$RUNNER_TEMP/urgal-native2-android"
# Use the exact ANDROID_GENERATED_APK_PATH receipt from the preceding build.
./start_generated_avd.sh "$apk" "$RUNNER_TEMP/urgal-native2-avd"
```

Gradle 9.5.0 distribution hashes come from
https://gradle.org/release-checksums/; the stage uses the pinned Flutter
scaffold with AGP 9.3.1 and Kotlin 2.4.20 as selected by the exact Flutter
framework fd84ba6d, JDK 17, explicit SDK/NDK, and retained JNI binary bytes.
The two target builds require the exact JNI symbols, public system library
dependencies, and 16 KiB PT_LOAD segments. APK inspection checks signatures,
zip alignment, package, prohibited storage/media capabilities, two Flutter
release ABI libraries, and exact byte identity of each native adapter.

The APK uses the generated Flutter preview/debug signer; it is not a
production release. The dedicated AVD launcher uses SwiftShader and Vulkan,
not a physical GPU.
For each of twenty bounded Demo cycles, it requires actual native presentation and
independent screenshot color regions before and after a real tap, after
rotation, after Home/relaunch, and clean owner closure. Compact landscape
uses separate viewport/control columns and suspends physical extents below
128×72 rather than allocating a tiny transitional native target. Rotation
must flip the actual screenshot orientation and admit a newer changed extent;
the right-color screenshot is bracketed by the same newest live native
session/epoch/extent. Transient successors are still checked for complete
invalidation/retirement; no earlier or retired target can supply acceptance.
The existing pixel geometry/95% color thresholds and 20 Demo cycles are unchanged.
The combined APK additionally requires exact seven JNI symbols in each ABI, and two
separate generated Ethornell cycles with actual upstream authored 4:3 blue/yellow
pixels, an ordinary input edge and actual store receipt, rotation, Home/relaunch
and clean closure. Actual blue/yellow pixels are not painted by a host overlay.
The input/store receipt is not a visual commit. The generated colored script
emits a distinct upstream title event after its real graph transition and
actual store operation. The owner keeps the input pending through real
monotonic active-clock draws for at least the pinned upstream's default 16ms
scene interval after that marker, without changing the VM/frame scheduler.
Any interrupted generation remains poisoned. Only then can a real queue
present consume the store receipt; the independent external yellow screenshot
is still required. The software GPU regression explicitly reads retained blue
at the early 17ms tick and due yellow at the 33ms tick. This is a generated
fixture qualification, not a general claim about arbitrary authored frame
rates or physical-device scanout.
Each phase starts a fresh owned app process and separate continuously read
PID-scoped logcat stream, with process-wide receipt sequences from one.
Current finite ring snapshots only qualify matching typed suffix fences;
a pruned historical prefix is never used to replace the retained stream.
Gaps, duplicates, malformed/error records, stale fences, EOF, bounds and
unobserved final receipts fail closed in all phases.
Seven hosted Flutter controls include the physical extent, compact layout and direct engine selection
regression. Native receipts are
checked for generation ordering, overlap, stale presents and matched
retirements. It refuses physical devices. Software emulator success is not
handset acceptance, commercial-game compatibility, or a performance claim.
The host-only generated control suite (`python3 -B test_android_infra.py`,
Pillow required) validates the inspectors' positive and negative inputs;
it does not itself build, sign, launch or observe an APK.

### Generated direct Ethornell source preparation (not an Android UI/build gate)

The separate optional `ethornell-generated` adapter feature reuses the native
safe shared `GeneratedEthornell` owner and exact public upstream embedded
fixture from the desktop player. It passes the actual Android surface view
to upstream `render_to`; no translated render IR or CPU fallback. The default
feature/build script and current five-method Kotlin Demo keep their existing
behavior. The optional feature exports an additional explicit
`nativeStartEthornell(session)` symbol; **do not build/enable it in the current
host** until Kotlin, Dart, APK and emulator acceptance recognize the extended
contract.

The first upstream step only establishes the real clock origin. The
generated script emits an actual host title event after configuring its native
close mode; READY requires both that event and a real surface present, not
merely the initial rendered frame. Bootstrap may request up to eight actual
owner follow-ups before READY. The script receives one ordinary Return
press/release (the host's tap/Enter edge), advances the same owner monotonic
clock and acknowledges its
actual in-memory upstream store only with a real surface frame receipt. The
owner must schedule any requested follow-up draw at actual monotonic time, with
`confirm=false` and a still-admitted epoch, not replay the gesture or run Dart
frame callbacks. At most eight follow-up frames are admitted. Native code
refuses input before a first actual presentation or another pending edge.
The optional direct visual fixture uses the upstream native 800×600 (4:3)
canvas, real Graph90:11/13 bitmap creation/fill, 4C activation, 40 BackN
binding and 00 redraw: exact blue before input, yellow after ordinary Enter
and actual upstream storage. Desktop's generated black fixture is unchanged.
This is generated-only and intentionally contains no commercial title/audio/game saves.

An irreversible upstream step/encoding cannot be rolled back. Before mutation,
surface acquisition timeout/replace is the old unconsumed-input return. Once
mutation starts, failure or epoch invalidation before admitted queue.present
poisons the direct session; no retry or replay in a replacement epoch. The
existing admission guard linearizes actual present at its final check and must
exit before the cleanup barrier acknowledges. The transaction's Drop retains
quarantine unless actual present and stored receipt dispatch both succeed.
Retiring with a partially completed input also poisons play; actual queue drain
and platform resource cleanup still proceed.

The future opt-in host must handle native statuses in addition to the original
Demo contract:

- Draw 4: actual frame presented, bootstrap pending actual authored readiness
  or input pending actual upstream store; request a bounded owner follow-up
  without resending input. Resolve bootstrap only on Draw 0; input only on
  Draw 8 after a real store and present, never on ordinary Draw 0.
- Retire 5: actual surface/NDK reference drained and dropped, but direct play
  is poisoned. Do not reattach; continue owner close.
- Close 6: actual direct upstream close and native owner drop, previously
  poisoned play; release producer/stop owner, never report play success.
- Close 7: native owner/retired resources dropped, upstream close not verified;
  release producer/stop owner and report failure, never play success.
- Draw 8: actual upstream store observed and its real frame presented; the
  host must have the original pending confirm. Only this receipt can log the
  accepted direct input/store. An overtaken/cancelled host completion cannot
  replay the one-shot input into a new epoch.

An actual surface/owner drain failure never reports these cleanup statuses.
Device/AVD/Vulkan/Android UI acceptance is not established by the source or
Linux software-GPU controls. The opt-in build still requires exact JNI symbol,
ABI, lock, APK and native surface lifecycle gates before an Android choice can
be enabled.

### Generated Entis native surface owner

The combined-generated profile enables both the existing Ethornell feature
and `entis-generated`. It requires the seventh exact JNI entry
`nativeStartEntis(session)`. The generated neutral Entis CSX fixture runs in
the shared `GeneratedEntis` VM and its GPU-only `WindowRenderer` (the same
SceneEncoder and retained logical target used by desktop). The Android owner
alone submits/presents; status 9/10/11 records actual presented stage 0/1/2
only after both renderer and game commit. The paired stage and revision
receipt proves two authored advances, never an upstream save. A retained
non-input draw cannot advance the stage. The owner retains the VM and logical
texture through valid surface epochs and drains before final close; abandoned
mutations quarantine the existing owner rather than replaying input.

The existing Demo 20-cycle and Ethornell two-cycle AVD tests remain required.
Two additional Entis cycles must independently observe exact RGB across all
48 logical cell interiors (including the black rim) from the tracked source
oracle, stage 1 by tap, retained stage 1 across rotation, stage 2 by Return,
third-edge refusal, Home retirement/resume with retained stage 2, and clean
close. This replaces neither native offscreen GPU pixel tests nor actual
handset/commercial acceptance. Source review and host-only checks do not
establish an Android build or device result.
