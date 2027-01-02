# Native runtime migration ledger (#927, P0)

This is a source inventory and migration admission plan, not a claim that
original-game parity is complete. As of Urgal
`d954de0bdce580887a05534ebfe8bad0674a7b2a` (post-#940), `native/runtime2/` and
`apps/urgal2_flutter/` are built and running generated desktop/Android witnesses
in CI; original-game parity, physical Android Perfetto, and #51 checks remain open.
Baseline: Urgal `d908dd0b0d92a4df660a773c86584c6b554e3c20`
(tree `2150a93faf70bd130b07b22e5ba880e79ae89105`). Keep the existing
launch/CI path until the new one passes the same gates independently.
Do not reset, force-push or remove historical fork branches, change old
gitlinks, or discard #51 records for the sake of this migration.

## 1. Source ownership and retirement

Godot remains the compatibility runtime for existing launchers and a source
oracle for migration tests. Production Rust workspaces under `native/runtime2/`
keep their own dependency graphs. The CI layout check rejects Godot bindings
and legacy host cores in their locked dependencies, including those of the
Android, Entis, and Ethornell adapters. Native codec reuse and the separate
Godot regression and packaging workflows continue through their existing entry
points.

| Layer | Existing source | Migration decision |
|---|---|---|
| Stable native seam | `native/include/urgal_core_api.h`, `urgal_vfs_api.h`, `native/cores/host/src/{abi,instance,render,vfs}.rs`, `native/src/urgal_core_loader.cpp` | Keep for legacy/independent plugin clients; versioned ABI, instance lifecycle, typed event/clock, exact borrowed-view releases, VFS ownership and save-writer leases are useful semantics. Do not impose the entire ABI/IR on upstreams that have their own embedded host. |
| Native codecs and storage | `native/codecs/{entis_gls,kogado_hy,mpeg1}`, `native/include/urgal_local_*.hpp`, `urgal_reader.hpp`, `urgal_rgba.hpp`, `urgal_codec_api.h` | Reuse codec kernels and bounded native I/O, audit portability and licenses; no Godot calls required for mathematical codec work. |
| Godot bridge | `native/src/gdext/`, `native/src/urgal_gdext.cpp`, `urgal.gdextension` | Compatibility host only; replace bindings with native owners, not by translating Godot objects one-for-one. |
| Shared presentation and services | `addons/urgal_core/render/` (IR decode, texture provenance, RD affine executor/resident targets, layers, shader/filter chain); `audio/urgal_pcm_generator_sink.gd`; `vfs/urgal_vfs.gd`; `save/save_sandbox.gd`; `input/`; `engine/` | Retain observable semantics and tests. Retire Godot RD nodes, PCM generator and GDScript service interfaces when equivalent native owners pass. Keep access scope, backpressure, texture/source lifetime, patch target identity, transactionality and explicit refusal; avoid a second translation renderer for upstream-native backends. |
| App layer | `core/launcher/`, `engines/builtin_launcher.gd`, `scenes/`, `project.godot`, `addons/urgal_core/platform/android_tree_grant.gd` | Rebuild native session/platform boundary; launcher UI is replaceable, authorized SAF handle persistence, save namespaces and rollback ownership are not. Flutter UI must not drive the engine clock. |
| Hy | `engines/kogado_hy/sr01_vm.gd`, `main_player.gd`, `hy_component_tree.gd`, rhythm/audio/title/profile/weather/form modules; `apps/kogado_hy/` | Actual GDScript VM and presentation, not a thin wrapper. Port module-by-module against authored resources, media and timed state traces; preserve save and menu/rhythm semantics. |
| EntisGLS | `apps/entis/godot_port/scripts/{csx_vm,csx_host,csx_bytecode,adv_player,archive_vfs}.gd`, `engines/entis_gls/` | Actual GDScript VM/UI/media logic: migrate state/event and retained surfaces separately, reuse native codecs and validated saves; do not count adapter startup as implementation. |
| Siglus/Ethornell | `native/cores/{siglus,ethornell}/`, `engines/siglus/`, `engines/ethornell/` | Existing pinned adapters are useful comparison witnesses. Prefer each upstream's own embedded VM, renderer and host input/event/audio APIs in the new runtime, not forced IR reimplementation. Thin common shell exposes title/input/save/storage/presentation capabilities. |

Related existing contracts: [hosted-engine.md](hosted-engine.md),
[core-module-lifetime.md](core-module-lifetime.md),
[engine SDK](../engine_sdk_guide.md), [Siglus rendering](../SIGLUS_RENDER_MATRIX.md),
[Ethornell rendering](../ETHORNELL_RENDER_MATRIX.md). A source inventory at
this baseline finds 660 tracked `.gd` and 30 `.rs` files (including
tests; 685 `.gd` and 109 `.rs` at `d954de0`); counts do not measure
migration completion.

## 2. Fork inventory (remote snapshot, 2027-01-01)

| Repository | Upstream main and fork main (equal) | Downstream integration (behind/ahead) | Active Urgal gitlink |
|---|---|---|---|
| [Siglus](https://github.com/xmoezzz/siglus_rs), [fork](https://github.com/SMlc666/siglus_rs) | `31dde36981d5ba94080603394c7d4df0d159e91e` | `be3b48fe276e03197066b82ff0a9d05df862c61a` (0/78; 38 non-merges + 40 merges) | `a4651c94d20b6597ade698b026007f2365a88667`; one integration merge ahead of this pin |
| [Ethornell](https://github.com/xmoezzz/ethornell-rs), [fork](https://github.com/SMlc666/ethornell-rs) | `1bb067313b1d9b2460221fac26c205f69b6ee948` | `d9bbf5ae2f30385631b0c81e0fdb96c162390787` (0/11; 7 non-merges + 4 merges) | `8f077691321c35e4468845ec1b1453a764de7bd4`; one integration merge ahead |

Historical in-flight Ethornell exact-render branch
`feat/urgal-exact-rgbx-render-20261230` at
`ca53641b902aae15e359e84166cae5b00bc2a9d4` is 0/44 versus upstream,
including the seven integration non-merge commits plus its 33 later
non-merge commits and four merges. Keep this evidence, even if a new
host can use native rendering without its host plan. Fork main equality
does not establish behavioral equivalence of integration changes.

### Direct upstream evidence (not just feature names)

- Siglus at `31dde369`: [EMBEDDING.md](https://github.com/xmoezzz/siglus_rs/blob/31dde36981d5ba94080603394c7d4df0d159e91e/crates/siglus_scene_vm/EMBEDDING.md)
  documents `default-features=false, features=["embedded"]`, caller-owned
  wgpu 30.0.1 attachment/device/queue, non-sRGB native-byte blending,
  `Renderer::for_host`, `SiglusHost::new_with_renderer_sync`,
  `new_with_resources` with a provider and separate save root,
  normal input/IME/host UI, `step(delta_ms)`, `render_host_pcm` (owner thread,
  stereo 48k), target replacement, exit save and retained idle texture.
  The crate includes `examples/embedded.rs` and `tests/embedded.rs`;
  Cargo has `embedded=["engine","host-storage"]`, with device-audio,
  desktop and FFI separately selectable. Engine still links wgpu by design.
  Source `src/host.rs` exposes those methods; `src/render_plan/mod.rs`
  exposes internal planner types privately to that crate, so we need not
  force its planner public for a renderer replacement.
- Ethornell at `1bb06731`: [Cargo.toml](https://github.com/xmoezzz/ethornell-rs/blob/1bb067313b1d9b2460221fac26c205f69b6ee948/crates/ethornell-vm/Cargo.toml)
  has `embedded` independent of its desktop/device-audio runtime
  features; embedded itself includes wgpu 30.0.1, media and native PCM
  dependencies. [host_runtime.rs](https://github.com/xmoezzz/ethornell-rs/blob/1bb067313b1d9b2460221fac26c205f69b6ee948/crates/ethornell-vm/src/runtime/host_runtime.rs)
  implements HostConfig, create_embedded/create_with_storage, attach_graphics,
  render_to, attach_renderer, set_surface/resize/detach, step(now), input,
  take_pcm, pause/clear_input, poll_event and complete_dialog/request.
  [examples/embedded.rs](https://github.com/xmoezzz/ethornell-rs/blob/1bb067313b1d9b2460221fac26c205f69b6ee948/crates/ethornell-vm/examples/embedded.rs)
  drives its caller clock with distinct game/save directories and no window
  or speaker; `tests/embedded.rs` exists. This is source proof of the entry
  point, not proof that GPU rendering, SAF, exact audio or every game works.

### Downstream disposition (commit-level triage, no deletions)

For #927 P0.4, the four Ethornell integration merges in `1bb0673..ca53641`
(`fa6ee962`, `df611c3d`, `f84ced05`, `d9bbf5ae`) each have the same
tree as their second parent. Comparing the tree IDs with `git rev-parse`
establishes that the incoming commits contain the full integrated changes.


Codes: **R** genuine reusable semantic/performance correction or evidence
to upstream/reapply if still missing; **U** upstream has an overlapping
mechanism that is the preferred replacement candidate (run equivalent
tests before dropping any fork change; not patch-equivalence); **G** only
the Godot/foreign presentation bridge is planned for retirement once
native equivalent tests pass; **?** mixed/unresolved, inspect source and
measure. Merge commits are preservation/ancestry, not independent fixes:
retain all and inspect conflict-resolution deltas if extracting a fix.
No commit is certified safe to drop solely from subject or API availability.

| Siglus non-merge commits (all 38) | Triage |
|---|---|
| `d9454dc eb4ffdb 9a4cc57` | U/? Embedded VFS, pull audio and desktop/controller feature split. Upstream embedded + host storage + host PCM are directly evidenced above; compare provider scope, UK2 refusal, PCM exact output, standalone feature contract before substituting. |
| `541716e ca83d76 13eb0d2 f64b6cc f024120 90080a6 6d89a4c` | R/? Native resource decoding, typed VFS, sidecar save, owned stream/movie/Vorbis. VFS or asset formats are not Godot-specific: preserve provider denial, seek, overlay and save semantics. Upstream has host storage, not demonstrated equivalent. |
| `eeeac56 909a58e 277e9aa ac073df 14ea355 7ae841f` | R/U? Clipping, G00/LZSS/caches/font; upstream `5a66aba` has src_clip propagation and `2e83bbb` font cache fast-path. Neither proves identical reconstruction, invalidation or exact raster reuse. |
| `e62de8e 13abfcd 1b38352 875f302 cc8d926 480f1c3` | R/? Native decision/selector/message/group/MWND observation: preserve #51 exact typed identities and actual consumption; upstream ordinary host input does not prove equivalent observation tails. |
| `cd0dfe6 8abe19f 892a078 6692fcd` | G/R? External planner seam can retire if native renderer is used; retain genuine E-mote scissor/alpha/backdrop correction and matrix coverage. Upstream has internal `render_plan/emote.rs`, not demonstrated equivalent. |
| `214d3e1 7e9ff05 dcbd16b` | R/U? Audio stop/retirement, mixer lifecycle and prepared silence; upstream `e7759bd`, `8a0903c` cover related cleanup, no claim identical tail semantics. |
| `51fba96 bfe0a6f` | R/? Explicit configured-only resources and per-VM clock isolation preserve resource authority and deterministic independent sessions. Upstream virtual clock feature is runtime-gated; do not infer owner-local production behavior. |
| `b92b55f a0a374b 0184c12 8968455 fa22c01` | G/R/U? Public external wipe/geometry/cache handoff may retire; preserve pixel-center, quake and type215 semantics. Upstream `202c4e6 3f6146a` have native wipe changes requiring strict matrix comparison. |
| `df32f40 e459320` | G: CI trigger-only commits, history retained, no runtime change to migrate. |

| Ethornell integration non-merge commits (all 7) | Triage |
|---|---|
| `0a83ca0` | R. Retain the GPU-free `embedded-core` feature for the legacy CPU host, which selects it in `native/cores/ethornell/Cargo.toml`. The fork adds WGPU through `gpu-wgpu`. At upstream `1bb0673`, `embedded` includes WGPU and the CPU-only feature is absent. The native adapter selects upstream `embedded` for its direct GPU route. Any future GPU-free native route needs the feature split or an independently verified upstream equivalent. |
| `23685df` | R. Retain tests for proportional and fixed-width metrics against the selected font face. |
| `bfaac88` | R. Keep the immutable CPU frame lease for the legacy host (`native/cores/ethornell/src/lib.rs`, `take_frame_lease`). Its embedded test retains pixels across session destruction. Upstream `1bb0673` copies the changed CPU framebuffer into an Arc. The native GPU adapter rejects CPU frames in `step` and calls `render_to` on the caller’s target, so this route requires no lease port. |
| `18d309d` | G. Retain the external packet compiler and texture sink for the legacy host until direct rendering passes the corresponding matrix. The native GPU adapter uses upstream `render_to`. |
| `18d309d` | R. Preserve the shared text layout, texture lifetime and blend behavior in equivalence tests. The host plan flags unrecovered selectors while standalone WGPU falls back to alpha. Check both outcomes before retiring the bridge. |
| `7e64437` | R. Keep the two generated plan tests as migration evidence. The compiler prefix is byte-identical and the extracted tests match the original after whitespace normalization. |
| `b0608e9` | U for scissor arithmetic. The fork and upstream `1bb0673` share an identical `game_clip_to_scissor_in` implementation. Running the extracted helper with the fork fixture's horizontal and vertical inputs at unit scale gives an exclusive endpoint of 2 on each axis, while the widened f64 negative control rounds up to 3. A local offscreen Vulkan replay on Mesa llvmpipe matched all 4,096 RGBA pixels in each generated solid-texture case, including the original endpoint of 2 and a wider control at 3 on both axes. The replay used `GALLIVM_PERF=nopt` and `LP_NUM_THREADS=1` after the default driver settings produced an illegal instruction. Retain the fork’s textured plan comparison for sampling and host routing coverage. |
| `8f07769` | R. Retain the independent timed Vulkan fixture. The direct adapter at the unmodified upstream `1bb0673` pin replays the same generated 262-byte raw-128 ARC20 (SHA-256 `accd004b88ae2838505c5c8feb81e8287459676ef8dbcd47ea9602d324c1e620`). Local wgpu GL and Vulkan (Mesa software) each matched all 5,760,000 RGBA pixels across 12 complete 800×600 frames, visual changes at ticks 1, 3–10 and 12, holds at 2 and 11, and quit on step 13, with no CPU frame lease. The native Ethornell CI gate requires the same direct-adapter replay on software Vulkan. This qualifies only the portable raw-128 profile, not native F0, cached RGBX transition rounding, physical GPU or real-title acceptance. |

Ethornell in-flight #5 render branch, additional 33 non-merges grouped by
intent: **G/R?** host-plan routing plus exact source semantics
(`624a9e5 3b24a6d e42a7c0 4b05d0b 35c4163 9f3174d ee57e4b 9b03f9f
288b689 8a8d3cf 6842ca9 c6e5ba7 d216f6c ca8e150 326702c 424389b aa82558
c185c5f 09915e5 9d83963 71b3022 be146f3 a645ce6 d3b3651 ea2fefa ca53641`);
- `028b6ff` — U for the plain integer RGBX bitmap kernels exercised by
  the fork’s clipped pair and tail test. The fork and upstream `1bb0673`
  bitmap modules are byte-identical after removing that test. The extracted
  upstream module passed the unmodified fork test on Linux arm64 with a
  minimal decoded image type. The same harness also passed the pinned
  upstream two-source integer bitmap test for truncation and transparency.
  The upstream bitmap operation calls that kernel. For mode 1 graph
  presentation, upstream materializes a blended image, while the fork’s
  host plan can carry two source textures to the compositor. A one-pixel
  CPU comparison using the pinned bitmap kernels produced `[110, 2, 2, 0]`
  for cached format-2 interpolation followed by mode 1 over RGBX, versus
  `[111, 2, 2, 0]` for the fused operation. Preserve the two-source contract
  and use this rounding difference when qualifying the direct renderer.
  On the unmodified upstream pin, a generated BP replay expands each
  witness to a 5×5 tile (2×2 host pixels at 320×240), exercises Graph90:58
  cached presentation and the independent fused 7F bitmap control. Local
  wgpu GL and Vulkan (Mesa llvmpipe software) each matched all 76,800
  output RGBA pixels:
  cached `[112, 3, 3, 255]`, fused `[111, 2, 2, 255]`, with the unchanged
  background `[10, 10, 10, 255]` elsewhere. The GPU cached result differs
  from the CPU cached result above; the output attachment is opaque.
  The native CI gate now requires this witness on software Vulkan as well.
  This is a measured discrepancy, not fork equivalence or a claim of
  physical GPU/real-title acceptance.
- `51d0a85` — R. Preserve straight Window backing and format provenance
  for clipped bitmap copies. The fork’s regression checks exact RGBA for
  cropped and padded destinations and verifies that the source is preserved.
  Pinned upstream `1bb0673` lacks the fork’s own-buffer format bookkeeping.
  Replay the crop and pad cases through the direct renderer before claiming
  equivalent pixels.
- `96d8f44` — R. Retain message kind, default choice and caption metadata.
  The legacy core reads `message_prompt` for acknowledgements, Yes/No and
  OK/Cancel. The fork tests valid B0 message variants and rejects malformed
  argument shapes. At the pinned upstream revision, the existing host-routing
  test passes on Linux arm64 and asserts message text and response arity for
  B0:80–82. It submits the same two-argument input for all three opcodes.
  The upstream handler takes the first string and chooses arity from the
  opcode, leaving kind, caption and default choice unavailable to the
  native adapter. Exact argument validation and metadata remain gaps.

- `28d7e9f` — R. Keep the source-form AMD EPYC 9V45 reciprocal calibration
  with the fork’s perspective path. All 4,096 little-endian table words and
  reconstructed texture words match the binary predecessor. The pinned
  upstream uses exact f32 division in place of the CPU-specific estimate.
  Perspective pixel equivalence remains open.
- `52d6b7c` — R. Keep the test-only rejection of binary ARGB gating in the
  floating-point host-plan oracle. This change adds the variant to the
  existing branch that requires a separate integer reference.
- `7519dee` — R. Keep the explicit z-order keys for the fork’s ripple and
  feedback variants in the console renderer. The pinned upstream console
  renderer lacks those variants. This source check establishes the ordering
  dispatch coverage. Console execution remains unverified.

- `326dcb0` — R. Preserve the portable `libm` sine and cosine for the
  fork’s fixed16 raster math. Its 11 bit-pattern cases pass on Linux arm64
  with `libm 0.2.16` and default features disabled. Pinned upstream
  `1bb0673` lacks the fork’s `NativeMode2Raster` path and uses
  `sin_cos` in its mode 5 bounds calculation. Closing the rendering gap
  requires checking destination coordinates and sampled pixels through the
  native renderer.
Preserve every exact native operation case and negative assertion in
[Ethornell rendering matrix](../ETHORNELL_RENDER_MATRIX.md); map them
onto direct upstream renderer before deciding whether to upstream a
missing correction or retire an adapter-only projection. This is a
triage ledger, not a verified patch-by-patch equivalence proof.

## 3. Phased exit gates

1. **P0 inventory/policy**: preserve all branches and pins above; branch
   new native runtime independently. Reuse existing engine contracts and
   native codecs; isolate upstream checkouts by exact revision and lockfile,
   keep real engine-origin evidence distinct.
2. **P1 direct host smoke**: exercise upstream embedded examples/host APIs
   with source-generated/authorized fixtures, a real stepping clock,
   host-owned GPU attachment (test actual output, not merely boot),
   ordinary input/host requests and PCM. Desktop first. Native ABI test
   clients can coexist; no Godot dependency in new executable.
3. **P2 semantics comparison**: use existing native bridge tests
   (`native/tests/test_{siglus_rust_core_bridge,ethornell_core_bridge,vfs_api,
   owned_read,render_texture_provenance,core_loader}.cpp`), independent
   WGPU/Vulkan/source-generated matrices and `tools/run_ethornell_native_ci.py`
   as separate comparisons, not simplistic code reuse. Keep exact pixel
   outputs, accepted input, owned read/save identity, modal negatives,
   audio timing, session ownership and failure gates. Add real-title
   acceptance through authorized #51 routes; generated results never
   count as original parity.
4. **P3 native app/platform spike**: real desktop window and Android
   presentation, independent save and storage handles, font/text and
   lifecycle. See below.
5. **P4 Hy and Entis migration**: keep old app path until VM/save,
   authored UI, audio, effects and transitions, source-led traversal and
   Android real device match. Port each semantic component and replay its
   old fixtures independently. Retire Godot runtime, bindings, scene and
   GDScript services only when no required supported engine path uses them.
   Preserve tests/research even if the old implementation is archived.

### Native presentation spike (unvalidated hardware contract)

On Android consider Flutter
[TextureRegistry.SurfaceProducer](https://api.flutter.dev/javadoc/io/flutter/view/TextureRegistry.SurfaceProducer.html)
→ Java Surface → NDK
[ANativeWindow_fromSurface](https://developer.android.com/ndk/reference/group/native-activity#anativewindow_fromsurface)
→ [wgpu::Surface](https://docs.rs/wgpu/30.0.1/wgpu/enum.SurfaceTargetUnsafe.html).
Compare exactly the same Rust renderer with an independent native SurfaceView
baseline; neither transfers CPU pixels, but driver zero-copy is not assumed.
Flutter supplies epoch/extent/native_target; Rust owns device/queue/surface,
pacing and session. Revoke epoch before cleanup/release, stop on zero size,
no stale submit or Dart-driven frame pacing. A desktop native Rust window is
first; Flutter texture import later is backend-specific (Win D3D11/DXGI,
Linux GL, macOS CVPixelBuffer), not a portable zero-copy promise.
[Android platform-view tradeoffs](https://docs.flutter.dev/platform-integration/android/platform-views)
are another baseline, not the chosen production path yet.
Use generated color+frame-number+click, 60s rendering and 20 lifecycle
cycles with [Perfetto frame timeline](https://perfetto.dev/docs/data-sources/frametimeline)
p50/p95/p99 on physical hardware, verify no stale submits, zero CPU reads,
SAF ownership and private saves. This validates presentation before
migrating UI or engines; no hardware proof exists here.

Since the P0 inventory baseline, upstream embedded build/linking and generated
desktop/Android witnesses now run in CI; exact patch equivalence, physical
Android Perfetto, and real-title #51 parity still need qualification. Ordinary
public CI and all original/manual reference gates remain active throughout.
