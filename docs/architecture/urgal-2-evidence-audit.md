# Urgal 2.0 migration evidence audit

[5545457c](https://github.com/SMlc666/urgal/commit/5545457c068e6a98287d235c45db732ae9f8a4a2) is the audited main revision after [#858](https://github.com/SMlc666/urgal/pull/858). The [roadmap](https://github.com/SMlc666/urgal/issues/927) contains 25 items. **10/25 satisfied**, 11 partial and 4 unmet, including P1.4 at 37da439f and P0.1 at 5a76a1fe. Each verdict covers the full item. Generated fixtures, Mesa software rendering, Null audio and Android AVD runs establish only the behavior observed in those environments. Real titles, physical devices and original-led comparisons require their own evidence.

The [first CI attempt](https://github.com/SMlc666/urgal/actions/runs/53265101692/attempts/1) passed the native lanes cited below. The Windows WGC canary failed on a future timestamp. The [failed-job rerun](https://github.com/SMlc666/urgal/actions/runs/53265101692/attempts/2) passed on the same PR head, 4892c995. The audit uses tracked source and existing results.

## P0 — Freeze and inventory the legacy architecture

### P0.1 · SATISFIED

Stabilize and preserve the existing Godot-based runtime as a legacy reference. Stop expanding Godot-specific intermediate APIs for the new architecture.

The Godot launchers, regression tests and packaging workflows preserve the compatibility runtime. The migration ledger defines the boundary for new architecture work. The CI layout validator checks locked Rust package names for Godot bindings and legacy host cores across the native runtime and the Android, Entis and Ethornell adapters. The regression exercises allowed packages, forbidden packages and a missing lockfile. Godot supplies independent test oracles. [Boundary and regression](https://github.com/SMlc666/urgal/pull/948) · [Hosted foundation](https://github.com/SMlc666/urgal/actions/runs/53281198114/job/165004181867) · [Successful retry](https://github.com/SMlc666/urgal/actions/runs/53281198114/attempts/2)

### P0.2 · SATISFIED

Inventory current GDScript production modules, native C/C++/Rust services, tests, reverse-engineering documents and engine-specific fork changes. Distinguish reusable semantics from host-specific plumbing.

Inventory production GDScript, native services, regression evidence, research, and downstream work. The ledger §§1–3 names production layer and engine ownership, stable ABI/VFS and codec seams, Godot presentation and service plumbing, native and GDScript test families, design contracts, engine render matrices and #51 evidence. It records which semantics/ownership contracts to preserve versus host implementation to replace, then inventories downstream forks. The source research remains in tracked docs such as `docs/REVERSE_ENGINEERING.md` and the engine evidence/matrix documents. [Inventory commit](https://github.com/SMlc666/urgal/commit/5cb88da5) [Inventory and classification](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/architecture/native-runtime-migration-ledger.md)

### P0.3 · SATISFIED

Record and pin a reproducible upstream baseline for both RS projects; preserve existing integration branches, pins and historical work. Do not force-push or destructively roll back those branches.

Pin reproducible upstream baselines while retaining downstream history. Ledger §2 records upstream commits and downstream refs/pins. `native/runtime2/Cargo.toml` and `native/runtime2/ethornell-adapter/Cargo.toml` pin public Siglus `31dde36981d5ba94080603394c7d4df0d159e91e` and Ethornell `1bb067313b1d9b2460221fac26c205f69b6ee948`, with tracked locks and passing selected embedded jobs in #858 CI. The audited tree retains separate legacy gitlinks Siglus `a4651c94d20b6597ade698b026007f2365a88667` and Ethornell `ca53641b902aae15e359e84166cae5b00bc2a9d4`; the ledger records the earlier Ethornell `8f077691` pin and identifies `ca53641b` as the historical exact-render branch tip adopted by #858. The tracked gitlinks establish the historical pins. [Siglus CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708966) [Ethornell CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708859)

### P0.4 · PARTIAL

Classify fork commits into (a) Godot-only adaptations to retire, (b) genuine engine fixes to carry forward/upstream, and (c) functionality now covered by upstream embedding.

Classify fork changes. Ledger §2 covers all 38 Siglus integration non-merges, all seven Ethornell integration non-merges, and the 33 additional exact-render non-merges, and preserves merge ancestry. It marks genuine fixes, upstream overlap, adapter-only candidates, and mixed cases. Many are grouped as `G/R?` or `R/U?` with no verified per-change disposition, including exact-render deltas and merge conflict-resolution changes. Review mixed deltas and record keep/retire/covered results, with focused equivalence checks where upstream overlap is claimed.

## P1 — Native runtime foundation

### P1.1 · SATISFIED

Establish an independent Rust workspace/host that builds and runs **without Godot or GDScript**.

`native/runtime2/Cargo.toml`, its lock, and `src/main.rs` define an independent Rust workspace and CLI. #858 CI exercised the locked CLI through real Mesa GL/Vulkan offscreen and X11 window jobs and the miniaudio Null callback, alongside a separate Godot reference regression. The same CI also invokes Godot as an external source oracle for certain generated semantic comparisons, which is separate from the native CLI's build/runtime dependency graph. [Foundation CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708938)

### P1.2 · PARTIAL

Implement engine/session ownership, monotonic timing, normalized input, miniaudio host audio, safe VFS/read/write authority, patch/save identities and resource lifetimes. Reuse the existing native codecs and proven contracts rather than recreate them.

Implement shared services. `src/session.rs` owns monotonic step, pause and confirm edges; `src/target_gate.rs` owns epoch admission and resource lifetimes; `src/audio.rs` drives a bounded PCM ring through an actual miniaudio callback. Generated direct adapters exercise scoped resources and separate save roots, and `src/hy_system_save.rs` tests stale owners and opaque state retention. Production cross-engine normalized input, device/mixer integration, broadly exercised VFS read/write and patch/save identities, and integration of the existing native codec services are still incomplete. The Entis VM storage implementation is distinct from platform file authority, and the legacy SAF/codec facilities do not establish runtime2 usage.

### P1.3 · SATISFIED

Add a wgpu host renderer/surface lifecycle and a deterministic headless fixture host. Establish a narrow Flutter-facing FFI with explicit thread and lifetime rules.

Establish native rendering and shell boundaries. `src/gpu.rs`, `src/fixture_renderer.rs`, `src/target_gate.rs`, and `src/window.rs` implement deterministic pixel fixtures and an owner-local wgpu target/surface lifecycle. Android's narrow MethodChannel/JNI path documents owner-thread, epoch invalidation, handoff and drain rules in `native/runtime2/android-adapter/README.md`. The Flutter desktop shell uses the bounded process protocol in `src/player_protocol.rs` and `apps/urgal2_flutter/lib/session.dart`. The generated Vulkan AVD and desktop X11 gates passed, establishing these foundation interfaces and fixture execution. [Android CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708785) [Desktop X11](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708866)

### P1.4 · SATISFIED

Validate crash/restart, pause/resume, resize, focus, save atomicity, audio transport and cleanup using actual native tests.

Rust session tests verify pause and resume timing, stale-input rejection, and resource cleanup. The hosted native foundation job exercised resize and focus recovery through X11, orderly player close, and 1,024 PCM frames through the miniaudio Null callback. The same job killed the generated Hy player before and after first publication of `SRSys.sav`, checked exact bytes and pending-file cleanup, and reopened the same profile in a fresh player. Local Xvfb and llvmpipe runs also covered both interruption boundaries for an existing SR10 save and for the UHR1 read ledger. Those runs verified complete old or new bytes, successful retry, and fresh admission. [Process-owned save locks](https://github.com/SMlc666/urgal/pull/945) · [Merged recovery gate](https://github.com/SMlc666/urgal/pull/946) · [Hosted native foundation](https://github.com/SMlc666/urgal/actions/runs/53275357367/job/164985484920)

## P2 — Reconnect Siglus RS and Ethornell RS from upstream

### P2.1 · SATISFIED

Integrate the clean upstream embedded APIs using independent thin adapters, keeping the upstream VM and native wgpu renderer:

The native2 root uses public Siglus `31dde36981d5ba94080603394c7d4df0d159e91e` and the standalone Ethornell adapter uses public Ethornell `1bb067313b1d9b2460221fac26c205f69b6ee948`, both locked with default features disabled and `embedded` enabled. `SiglusSession` uses upstream `Renderer::for_host` and `SiglusHost::new_with_resources`; `EthornellSession` owns upstream `HostRuntime` and attaches its graphics API. The public CI contract calls for each pinned upstream's own generated tests and independent downstream generated native owner/X11 tests. The integrated desktop Flutter shell launches both generated owners. [Siglus manifest](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/Cargo.toml#L29) · [Siglus adapter](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/src/siglus.rs#L31) · [Ethornell manifest](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/ethornell-adapter/Cargo.toml#L21) · [Ethornell adapter](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/ethornell-adapter/src/lib.rs#L40) · [CI contract](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/CI.md#L658) [Siglus CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708966) [Ethornell CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708859)

### P2.2 · SATISFIED

Share a compatible GPU device/queue where supported; preserve per-engine render target, format, synchronization, resource ownership and resize semantics.

Both use wgpu 30.0.1 and take the host device and queue directly in Rust. Siglus validates and paints a persistent single-sample RGBA8Unorm target; the desktop compositor samples it on the same queue and rebuilds the blit for a surface format change while retaining the fixed-size generated game target. Ethornell encodes to the host view, with resize and format-change reattachment; the generated owner exercises matching size/format replacements and waits for actual submission completion. Android's generated Ethornell path ties work to a target epoch and drains before releasing the target. A physical device run and a general in-session Siglus logical-target recreation test are outside the demonstrated evidence. [Siglus target/compositor](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/src/siglus_window.rs#L112) · [Siglus surface format](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/src/siglus_window.rs#L189) · [Ethornell target API](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/ethornell-adapter/src/lib.rs#L90) · [Ethornell owner test](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/src/ethornell_window.rs#L107) · [Android target lifetime](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/android-adapter/README.md#L64) [Siglus CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708966) [Ethornell CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708859)

### P2.3 · SATISFIED

Use each engine's upstream renderer directly. Remove the need for the old Godot-specific raster/IR/texture adaptation in the new runtime.

The Siglus window owner invokes the upstream VM/renderer into the persistent texture and presents by GPU sampling it. The initial pixel readback is a bounded generated test witness. Ethornell's generated player delegates to the upstream render-to-view path and the adapter rejects unexpected CPU frames. These native2 engine paths bypass the old Godot raster, render IR and texture translation. At this revision the ordinary Android SAF preview added by #858 is a separate legacy Godot route. [Siglus window owner](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/src/siglus_window.rs#L112) · [Siglus frame path](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/src/siglus_window.rs#L189) · [Ethornell render-to-view](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/ethornell-adapter/src/lib.rs#L90) · [Ordinary SAF preview](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/android-host.md#L113) [Siglus CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708966) [Ethornell CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708859)

### P2.4 · PARTIAL

Reconcile genuine downstream VM/render/audio fixes individually with upstream. Do not recreate the divergent host integration branches in the new path.

Clean dependency pins avoid carrying the old host integration branches into native2. The migration ledger inventories all 38 Siglus and seven Ethornell integration non-merge commits plus 33 related Ethornell render-branch non-merges, with candidate retire, reapply/upstream and overlap dispositions. It explicitly leaves equivalence open. Missing evidence includes verified dispositions and regressions on the pinned adapters for Siglus VFS/sidecar saves, E-mote scissor/alpha, wipe geometry, typed #51 observations and audio retirement, as well as Ethornell proportional/monospace metrics, exact geometry and timed renderer operations, and the additional native backing/message/fixed16 work. Per-fix equivalence or a reviewed carry-forward/upstream change is still needed before retirement. [Commit ledger](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/architecture/native-runtime-migration-ledger.md#L77) · [Outstanding gates](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/architecture/native-runtime-migration-ledger.md#L175)

### P2.5 · UNMET

Validate the existing render matrices, actual GPU pixels, input/audio/save behavior, ordinary startup and original-led comparison on authorized test data. Generated fixtures are not a substitute for real-title acceptance.

The existing #808 Siglus and #807 Ethornell render matrices retain substantial legacy/pinned-reference and generated evidence. Native2 also has generated direct owner evidence for actual wgpu output, input, PCM and save/storage, desktop X11 via Mesa software Vulkan, and a generated Android Ethornell AVD witness. These do not establish full render-matrix coverage on the native2 direct path, actual commercial-title startup or gameplay, physical GPU or handset evidence, real audio/input/save acceptance, or authorized original-led #51 comparison (#667/#668). #858 adds an ordinary SAF device-verification preview on the legacy route, and its own instructions still call for actual boot, first image, tap, audio and save/reopen checks. Closure needs ordinary native2 title launch for both engines, authorized installations/originals, actual hardware runs and receipts matching the existing matrices and original-led differential. [Siglus matrix](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/SIGLUS_RENDER_MATRIX.md#L223) · [Ethornell matrix](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/ETHORNELL_RENDER_MATRIX.md#L1832) · [Generated CI scope](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/CI.md#L658) · [Android AVD witness](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/native/runtime2/android-adapter/README.md#L138) · [SAF preview status](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/android-host.md#L140) · [Outstanding gates](https://github.com/SMlc666/urgal/blob/5545457c068e6a98287d235c45db732ae9f8a4a2/docs/architecture/native-runtime-migration-ledger.md#L175) **Blocked on input** for physical acceptance. Run both authorized titles on physical hardware, collect ordinary startup, GPU, input, audio and save traces, and compare them with matching Windows originals.

## P3 — Flutter desktop and Android shell

### P3.1 · PARTIAL

Create the Flutter game library / launcher / settings / patch management shell, with native Rust game presentation and a narrow event/state boundary.

Linux exposes Demo, Siglus, Ethornell and Hy generated choices with per-choice history. Its Flutter process supervisor launches the bundled Rust player and exchanges bounded session control and state receipts. Android exposes Demo and Ethornell generated choices and composes a Flutter texture backed by a Rust-owned surface through a bounded Kotlin/JNI API. P3 still needs the ordinary game library and launch flow, user settings and patch management in the Flutter shell. [Linux choices](https://github.com/SMlc666/urgal/blob/5545457c/apps/urgal2_flutter/lib/library.dart#L4) · [Linux session](https://github.com/SMlc666/urgal/blob/5545457c/apps/urgal2_flutter/lib/session.dart#L33) · [Android entry point](https://github.com/SMlc666/urgal/blob/5545457c/apps/urgal2_flutter/lib/android_generated.dart#L8) · [Android texture producer](https://github.com/SMlc666/urgal/blob/5545457c/apps/urgal2_flutter/android_host/app/src/main/kotlin/org/urgal/player/preview/native2/GeneratedNativePlugin.kt#L265)

### P3.2 · PARTIAL

Implement and verify Android SAF directory grants, durable game identities, lifecycle, touch/key/focus routing, font selection, save/patch storage, and desktop equivalents.

Native2 Android exercises tap/Return, focus and surface epoch handling, rotation, Home/relaunch, and clean close; its generated Ethornell fixture witnesses an upstream store operation. Linux has generated input and durable shell history. The ordinary #858 Ethornell/BGI preview has a persisted seekable read-only SAF path and private saves and patch overlays in the existing Godot host. The Flutter Native2 app still needs to verify the corresponding real import, relaunch via durable game identity, fonts, actual game saves/patches, and desktop equivalents through its own ordinary entry points. [Native2 Android input](https://github.com/SMlc666/urgal/blob/5545457c/apps/urgal2_flutter/lib/android_generated.dart#L395) · [Native2 Android hosted check](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708785) · [#858 preview scope](https://github.com/SMlc666/urgal/blob/5545457c/docs/android-host.md#L122)

### P3.3 · PARTIAL

Verify native GPU composition paths, frame pacing, input-to-frame latency, memory and audio stability. Avoid CPU round-trips in normal rendering; test actual hardware and low-end constraints.

The Linux job draws and samples native X11 windows with Mesa software Vulkan/GL. The Android Rust Vulkan path obtains an NDK window from the Java Surface and presents to it directly. The SwiftShader API 36 x86_64 AVD job observes generated composition, with 20 Demo and two direct Ethornell lifecycle cycles. These paths support GPU-surface ownership without a Dart framebuffer round-trip on the covered fixtures. Physical GPU behavior and low-end frame pacing, input-to-frame latency, memory and audio stability on ordinary gameplay remain unverified. The AVD starts with audio disabled. [Linux check](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708866) · [Android native present](https://github.com/SMlc666/urgal/blob/5545457c/native/runtime2/android-adapter/src/lib.rs#L379) · [AVD setup](https://github.com/SMlc666/urgal/blob/5545457c/native/runtime2/android-adapter/start_generated_avd.sh#L23) · [AVD acceptance conditions](https://github.com/SMlc666/urgal/blob/5545457c/.github/workflows/asset-free-runtime.yml#L921) **Blocked on input** for physical acceptance. Measure pacing, latency, memory and audio on supported physical desktop and low-end Android devices.

### P3.4 · PARTIAL

Ship a standalone native desktop build and Android APK with no Godot runtime dependency, and conduct real handset acceptance.

The hosted Linux lane builds and launches the Godot-free generated Flutter/Rust bundle from the pinned SDK and lock. The Android lane builds and uploads the separate `Urgal-Native2-Generated-Preview.apk` with a checksum after the AVD gate, with ARM64 and x86_64 artifacts inspected and a preview signer. The Linux workflow builds/tests a bundle and has no desktop release upload in that job. Production desktop and Android shipment and physical handset acceptance remain open. The independently packaged #858 Godot preview is available for device verification. [Linux packaging](https://github.com/SMlc666/urgal/blob/5545457c/apps/urgal2_flutter/build_linux.sh#L53) · [Linux CI job](https://github.com/SMlc666/urgal/blob/5545457c/.github/workflows/asset-free-runtime.yml#L770) · [Android artifact upload](https://github.com/SMlc666/urgal/blob/5545457c/.github/workflows/asset-free-runtime.yml#L925) · [Android package inspection](https://github.com/SMlc666/urgal/blob/5545457c/native/runtime2/android-adapter/check_generated_apk.py#L51) **Blocked on input** for physical acceptance. Install the shipped APK on a supported handset and verify the ordinary game lifecycle.

## P4 — Native Hy and Entis cores

### P4.1 · PARTIAL

Port Hy VM, original UI/control tree, rendering, rhythm timing/animation, codecs and audio semantics to Rust in behavior-verified slices.

`native/runtime2/hy/{vm,session,avg,view,stage,scene,audio,generated}.rs` implement native source-qualified SR01 execution, text/waits, typed state and commands for stage/actor/weather/audio/media, and the generated story/choice owner. The generated kernel uses actual wgpu/X11 input and presentation through `src/window.rs` and `src/fixture_renderer.rs`. `src/{hy_system_save,hy_read_ledger}.rs` test bounded SYS and read-ledger compatibility, preservation of opaque state and stale-owner refusal. `hy/README.md:623–651,789–838,885–968` distinguishes generated command/state verification from original media and pixels. Missing: the ordinary title's full controls/tree, fonts, scene/effect/actor animation on real content, media and authored rhythm chart/clock/player, comprehensive codec and archive integration, actual audio transport/output and save/patch round trips under its native owner. [Hosted generated tests](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708938)

### P4.2 · PARTIAL

Port Entis VM, forms/controls, sprites, rendering, media and save semantics to Rust in behavior-verified slices.

`native/runtime2/entis-adapter/src/{image,container,storage,pure_vm,host_scene}.rs` implements bounded CSX image/admission, runtime global/data initialization, host-free VM execution and generated scene ownership. `entis-adapter/README.md:132–376,498–583,634–650` qualifies authored VM semantics, window/redraw and clipped or opacity-qualified sprite/bitmap operations; unsupported calls and domains remain explicit. Generated source-differential receipts and `tests/entis_blank_gpu.rs` compare independent expectations and GPU pixels on Mesa Vulkan and GL. Missing: full ordinary CSX host/member dispatch and forms/modal/input ownership, authored scene/media including ERI/MEI/MIO/LOT playback, full dialog/sprites/effects renderer wired into the product, and title slot/thumbnail/read-state persistence and patch behavior. VM global/data storage does not verify game save compatibility. [Hosted generated tests](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708938)

### P4.3 · SATISFIED

Preserve existing tests and reverse-engineering documents alongside the repository; use original behavior and independent fixtures as evidence. Do not mechanically translate GDScript or introduce a new generic engine that obscures the original semantics.

`tools/runtime_compare/{README.md,HY_RHYTHM_WIRE.md,ENTIS_NATIVE_CONTROL_ABI.md}`, legacy tests and `apps/entis/godot_port/tests/codec_golden/` remain tracked. New Rust cores preserve engine-specific behavior and explicit unsupported boundaries. `hy/source_oracle/`, `entis-adapter/tests/{oracle,container_oracle}/` and the independent generated fixture expectations exercise legacy/source behaviors using pinned external test-only Godot. Legacy Windows originals and original-derived records remain distinct evidence; new Rust original-led execution is still open under P4.5 and P5.3. [Native Hy and Entis integration](https://github.com/SMlc666/urgal/pull/940) [Source comparisons and persistence](https://github.com/SMlc666/urgal/pull/943) [Foundation CI](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708938)

### P4.4 · PARTIAL

Run the native paths in the same host and Flutter shell, with all engine-specific features and cross-engine services verified.

Linux Flutter's `lib/library.dart` lists the generated Hy story player as a library option, with `lib/session.dart` supervising the bounded process and `native/runtime2/src/window.rs` owning rendering/input. Generated Hy history/SYS diagnostics and retirement are wired for the generated path. Entis now has a generated shared-runtime owner and fixed `--generated-entis` native player CLI; the Linux Flutter shelf source adds the fifth typed choice with isolated generated history. The hosted bundle test extends the existing owned X11 driver with two Entis sessions and six full generated-stage images; this entry-point addition requires its own successful hosted acceptance before any new claim. The generated Android shell/adapter source adds a distinct typed Entis choice using the shared generated native ownership and renderer; its Kotlin/JNI/Rust/Flutter build and AVD lifecycle/pixel receipts still require successful hosted acceptance. The generated Android shell has no native Hy choice. Missing: launch both ordinary titles through the shared shell on each supported platform and verify each engine's features, fonts, device mixer, lifecycle/input, VFS, durable identity, saves and patches through those entry points. [Linux Flutter generated check](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708866) [Generated Android AVD check](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708785)

### P4.5 · UNMET

Complete physical GPU, actual game startup, audio, UI, save/patch, Android and original-led differential acceptance for both engines.

The native CI witnesses are generated, Linux software GPU/Null audio, or an Android AVD, and do not establish physical-device or ordinary-title acceptance for either engine. The shared comparison harness preserves authored Hy/Symphonic Rain and Entis/Yosuga checkpoints and Windows historical evidence (`tools/runtime_compare/README.md:1056–1209`), with existing port-side routes using legacy Godot. Complete the remaining native entry points and obtain authorized exact game assets, matching Windows originals and capture/runner access, and supported physical desktop GPU/audio and Android handset access. Capture both titles' ordinary startup, authored UI and rendering, input and timings, real audio, save/patch behavior, lifecycle and independent original-vs-runtime2 traces and pixels. **Blocked on input** for physical acceptance. The required inputs are authorized titles, matching Windows runtimes and physical GPU, audio and handset access.

## P5 — Retire the legacy runtime

### P5.1 · UNMET

When each engine and its supported platform passes its migration gates, retire the corresponding legacy Godot path.

The migration ledger (`docs/architecture/native-runtime-migration-ledger.md:146–151`) holds existing paths until their replacement gates pass. Root `README.md:19–23` still lists the unified Godot, Hy player and Entis Godot entry points. #858 extends the existing Godot-facing Ethornell Android preview through GDScript, GDExtension and old core APIs. #943's generated owner/process retirement diagnostics prove closing generated instances. Missing: a recorded gate pass and production entry-point cutover for each engine on each supported platform before retiring its predecessor. Acceptance requires a verified cutover and retirement of each corresponding legacy entry point after the platform gates pass.

### P5.2 · UNMET

Remove production Godot, GDScript, GDExtension-specific adaptation and unused duplicate rendering code only after complete four-engine acceptance. Preserve historical source and reproducible regression evidence.

The audited tree retains `project.godot`, `urgal.gdextension`, `native/src/gdext/`, legacy projections, the Entis Godot app and enabled Godot APK paths (`.github/workflows/urgal-android-apk.yml:340,448–522`). The same hosted run passed both new generated native/Flutter lanes and old runtime/Godot packaging lanes. Missing: full four-engine product acceptance, then remove the production build/export/launcher dependencies and unused duplicate rendering while preserving retrievable historical source, pinned runners, fixtures and reproducible regression automation.

### P5.3 · PARTIAL

Simplify the build/CI around the native runtime and Flutter application; retain strict tests, exact dependency pins, independent real-engine acceptance and useful original-led automation.

`.github/workflows/asset-free-runtime.yml:123–950,995,1317` routes native foundation, pinned upstream Siglus/Ethornell, Linux Flutter and Android into independently gated jobs, with locked builds, strict exact outputs, generated old-source differentials and an aggregate result. Native foundation, both clean upstream jobs, Flutter and Android passed on the saved #858 run. Legacy production builds and regression remain active. The #51-derived comparator and Windows runs survive in `tools/runtime_compare/` and the original/private workflows, while the Hy/Entis port adapters still use the Godot host. Missing: independently gated ordinary-title runtime2 sessions, including using runtime2 as a comparison endpoint for the original-led #667/#668 coverage, and release/CI cutover after four-engine/platform acceptance. Keep public generated/source checks runnable without private credentials and retain opt-in authorized original runs with explicit unresolved coverage. [Required CI aggregate](https://github.com/SMlc666/urgal/actions/runs/53265101692/job/164952708859)

## Remaining work in order of proximity to closure

The first four items can advance through source review and hosted tests. Ordinary workflows require authorized game data for title-level acceptance. Physical performance, handset and original-led gates are blocked on input. Retirement depends on the corresponding product gates.

1. P0.4 — Resolve mixed fork changes and merge deltas into individually evidenced dispositions.
2. P2.4 — Prove equivalence or carry forward each genuine fix on the pinned upstream adapters.
3. P3.1 — Add ordinary library, settings and patch management through Flutter and verify the launch boundary.
4. P1.2 — Integrate the existing codecs, VFS authority, input, audio and patch/save identities across engines.
5. P3.2 — Verify ordinary SAF grant persistence, game identity, fonts, input and save/patch operations across Android and desktop.
6. P4.1 and P4.2 — Complete the engine-specific Hy and Entis behavior gaps listed above with independent source evidence.
7. P4.4 — Connect both engines to the shared host and Flutter, including hosted acceptance of the generated Entis desktop shelf and Android choice and the missing ordinary-title entry points and engine-specific services.
8. P3.3 and P3.4 — Measure physical performance and verify release artifacts on a handset.
9. P2.5 and P4.5 — Run authorized titles against Windows originals on physical hardware.
10. P5.1, P5.2 and P5.3 — Verify per-platform cutovers, complete four-engine acceptance, retire the legacy production paths and simplify CI with original-led coverage.

Each follow-up must identify its roadmap item, the behavior it advances and the evidence required to close it.
