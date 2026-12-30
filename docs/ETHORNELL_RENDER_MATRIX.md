# Ethornell rendering matrix and verification contract

Part of [#807](https://github.com/SMlc666/urgal/issues/807) and the shared renderer work
in [#808](https://github.com/SMlc666/urgal/issues/808). This matrix records the
actual BGI/Ethornell integration separately from the [Siglus matrix](SIGLUS_RENDER_MATRIX.md).
The reviewed production reference runtime is public fork pin
**`b0608e94e209527c06e0de4dbff1039f4eb1ddbf`**; the test-only reference pin
**`8f077691321c35e4468845ec1b1453a764de7bd4`**
([fork #4](https://github.com/SMlc666/ethornell-rs/pull/4)) keeps runtime source
unchanged. Accepted Urgal baseline **`b527e1ef41b8b6b42faaaf1e3f40ac5246df539a`**.
Neither a recovered operation nor a generated fixture is commercial-title or
original-runtime parity.

## 1. Ownership and rendering architecture

- The ordinary builtin launcher starts the native `urgal_ethornell_core`
  against an ARC20/PackFile bootstrap; it does not start a second desktop
  runtime, a separate window or a WGPU device inside the core.
- The Rust `embedded-core` path owns the VM, graph, resource decode, native
  PCM and save lifecycle. Ordinary CPU compatibility returns an immutable
  complete framebuffer; ordinary hardware mode receives native affine IR
  version 2 (`urgal.render.affine.v1`) instead and does not produce a
  complete CPU frame.
- Native plan lowering is `native/cores/ethornell/src/render_plan.rs`,
  consuming the fork's `runtime/host_render_plan.rs` texture revisions,
  stream and sequence. Host-side validation and lowering is
  `addons/urgal_core/render/urgal_affine_draw_plan.gd`; the renderer uses
  `urgal_affine_rd_renderer.gd` and shared sampled texture cache/command
  batch/resident session. Order and exact native frame generation are part
  of the contract. Do not draw missing named textures or infer blends.
- The normal renderer uses Godot's existing main RenderingDevice, selected
  from actual availability. The same owner provides the resident
  Texture2DRD sampled by the normal canvas; the CPU mode remains a separate
  legitimate compatibility path. A failed strict hardware operation is
  not permission to silently replay the VM with a different backend.
- The existing hosted gate verifies one ordered raster draw list for
  ordinary affine plans. Exact destination-dependent bitmap operations use
  ordered compute dispatches on the SAME resident RGBA8 color/storage
  attachment, with raster segments closed around dispatches. Neither route
  may add redundant copies, submissions, syncs or ordinary readbacks. Explicit observer readback is separate and tied
  to the exact displayed generation. This is not an Android FPS result.

## 2. Recovered operations and evidence

The fork's `core/mod.rs::classify_native_blend` and
`render/shared.rs::native_plan_blend` remain the generic affine selector
boundary. `runtime/mod.rs` now separately qualifies original plain RGBX
bitmap operations and direct two-source transitions using the native object
class, concrete source formats and authoritative integer transparency. The
compatibility CPU/WGPU compositors may approximate unrecovered selectors
as source-over; **the strict Urgal affinity plan rejects an unrecovered
selector**. No source-over approximation is original evidence.

| Family | Supported source contract | Verified generated evidence | Remaining qualification |
|---|---|---|---|
| Clear, ordered affine bitmap draws | Exactly one initial clear, ordered texture draws; finite bounds and exact owner packet | Independent WGPU `ordered-composite`; ordinary real VM opaque background and mutation | Arbitrary multi-pass/filter history, native scene coverage |
| Native selector 128 | Opaque full-opacity can replace; otherwise source-over, source alpha retained unless explicitly ignored | `replace-nearest-crop`, `source-over-linear-rotation`; real VM red/blue → green | Native animation and more actual VM layered placements |
| Native selectors 2 / 3 | Recovered additive and subtractive paths | `additive-affine`, `subtractive-rotation` | Actual VM-authored effect sequences and original behavior |
| Native selector 0xF0 | Shared constant interpolation; source note describes 1/256 transparency | `constant-interpolation` on independent WGPU and Godot | Full-range per-channel native original formula not established from static fixture |
| Plain main-display 0/1/0x20 | Direct mode-0 Sprite and directly attached Window own buffer: format1 or format2 → RGBX, native integer transparency, exact clip/crop, signed Q7 RGB and parameter-zero ARGB pair/tail behavior; preserve presentation alpha | Actual native generated six selector/format combinations, immutable IR and unknown-mode refusal; integer-plan mutation controls | Hosted exact GPU six-case matrix and ordinary Vulkan launcher gate required on this revision; other contexts still not admitted |
| Direct mode-1 Sprite 0/1/0x20 | Original unmasked/unfiltered direct two-format2-source → RGBX branch; both native source revisions, mix and native integer parameter; premultiply → signed integer mix → RGBX destination; **not** cache-then-alpha | Real authored clock-driven native direct mode1 and production plan admission; independent full RGBA cases in hosted gate | Confirm hosted actual GPU and user handset; filtered/cached branch, mismatched formats and projected sprites remain separate |
| Other native selectors | Unrecovered unless explicitly admitted by the above producer or existing generic affine boundary; strict IR fails with actual selector/draw ordinal, no automatic answer/replay | Unknown mode4 authored native sprite refuses with last immutable lease retained; plan selector/geometry/second-source negatives | Recover actual selector contexts listed below, distinguish CPU and WGPU approximation from native semantics |
| Geometry and sampling | Normalized UV crop, nearest/linear, rect, explicit quad, rotation, scissor; f32 endpoint arithmetic before floor/ceil | `replace-nearest-crop`, `source-over-linear-rotation`, `additive-affine`, `fractional-f32-scissor-edge` (both axes) | Dynamic clipping, scaling and overlapping animated layers through real VM |
| Text | Native styled text and glow lowered to owned glyph bitmap, then same texture operation | `native-styled-text-glow`, `ordered-composite` | Dialogue reveal, font differences, IME, script-native text timings with actual titles |
| Texture and frame lifetime | Exact stream/sequence/native generation, immutable retained views, same-source binding, bounded commands, released owners | Real native stale/wrong/foreign lease negatives, ordinary CPU vs IR exact bitmap; resident acceptance and retirement; accepted #853 negotiated allocation proof avoids re-copy/comparison where immutable identity genuinely matches | Broaden direct resident typed transfer and measure device cost; no unconditional hash-only cache identity assumptions |
| Timing and transitions | VM native time advances via host ticks; graphics completion owner matches accepted generation | Two ordinary authored input transitions; local exact 128ms native graph fade and release over 13 real VM steps, CPU and independent WGPU full RGBA equal; duration and reference-byte mutation first divergence at tick 3 | Hosted ordinary main-device Vulkan comparison of the same timed program; normal nonzero-delta pacing, sustained device frame-time and touch→visible-frame latency |
| Audio and input | Common host PCM and native input/resize/quit event path, no second device mixer | Authored synthetic PCM equality and ordinary mixer; keyboard wait → visible mutation → isolated save → quit | Commercial voice/BGM/SE/movie playback, A/V sync, physical Android touch |
| Device and original-side verification | ARM64 cross-build/export is distinct from actual launcher/device execution | Hosted platform compilation/link and generated Linux/Windows paths; separate #858 audited real ARM64 ordinary SAF preview APK | Actual Android selected tree/JNI/FD/touch/audio/save acceptance, real title boot/config/route; independent original profile for #51 |

The upstream static proof generates **eight** 64×64 cases in
`crates/ethornell-vm/src/runtime/host_render_plan/tests.rs` from the actual
independent WGPU backend and its source texture plans. Native styled text,
clipping and all five admitted logical blends are covered. It is not eight
stock scenes or eight fully scripted runtime sequences. The downstream
`tests/ethornell/affine_vulkan_oracle.gd` then requires exact full resident
readback (stage 2) and displayed canvas bytes against its reference
presentation (stage 3), including negative admission controls. The ordinary
`normal_native_gpu_launch.gd` independently starts a real authored ARC20/BP
VM through the builtin launcher and verifies 800×600 full GPU RGBA, no CPU
submission, native PCM/input/save/quit, for disabled and selected patch
conditions. The ordinary CPU witness and C++ bridge cover the same generated
archive through the real native core; this does not prove every operation
in the matrix is byte-equal across CPU and GPU.

## 3. Exact accepted hosted evidence

| Change | Exact reviewed source | Official engine gate |
|---|---|---|
| [#835](https://github.com/SMlc666/urgal/pull/835), native plan + actual Godot resident owner | `8263da0b334e3d8dcf16a8325d46eb8b45af4549` → merge `a7c475ca6...` | [Ethornell Rust Core CI #52334638618](https://github.com/SMlc666/urgal/actions/runs/52334638618), all six workflows success |
| [#841](https://github.com/SMlc666/urgal/pull/841), common-device owner and shared affine raster | `5346795bfd489573ecd5ae5582ee7d3b8ac66221` → merge `5289617756...` | [Ethornell Rust Core CI #52498372913](https://github.com/SMlc666/urgal/actions/runs/52498372913), all five workflows success |

The later [#853](https://github.com/SMlc666/urgal/pull/853) immutable native
texture provenance merged after all six official engine/runtime/platform gates;
its exact reviewed head `7c9f6ea7f22ae87cbdc20e1ca773714498809326` preserves
legacy V1 and tests owner/generation isolation. [#858](https://github.com/SMlc666/urgal/pull/858)
built a separate ordinary debug preview at head
`5b8c56757569060d0fa5e3dd38014d120fd73fc8`; [Android preview job 162492094840](https://github.com/SMlc666/urgal/actions/runs/52521499317/job/162492094840)
linked ARM64 Ethornell, exported/audited/signed the asset-free APK. This is a
preview package, not original game/device acceptance, and unrelated hosted
test-integration corrections remain distinct from its exact artifact.

### Actual authored timed-runtime reference (local)

The real generated ARC20/BP uses the native Graph90 bitmap/background,
sprite setup, duration command and explicit release. Its exact 262-byte
archive is generated by the native bridge; SHA-256
`accd004b88ae2838505c5c8feb81e8287459676ef8dbcd47ea9602d324c1e620`.
The test-only upstream WGPU entry is
`crates/ethornell-vm/tests/embedded.rs::authored_runtime_wgpu_timed_fixture`;
no production VM/runtime change is part of that upstream test pin.

- Actual native CPU and IR source lifecycle: 13 fixed 16ms steps, ten dirty
  frames (ticks 1, 3–10, 12), quiet ticks 2 and 11, explicit release and quit.
- The independent upstream `HostRuntime.render_to` on a real Vulkan software
  adapter renders all twelve pre-quit ticks, including holds, and verifies
  every full pixel analytically. It exports only the ten dirty RGBA frames.
- The ordinary builtin Godot CPU launcher compares the same original VM
  submission and all 19,200,000 dirty-frame bytes to that independent Vulkan
  reference. Actual local exact parity passed; intentionally changing the
  authored native duration from 128 to 160ms or one reference byte at tick 3
  both correctly identify tick 3 as the first divergence.
- The existing Linux `--gpu-normal` path now requires the same reference
  and actual resident main-device readback. That hosted timed Godot Vulkan
  gate is **not yet run** on this candidate, and no FPS or stock animation
  result follows from the current local reference.

Reproduce the existing native and graphical gates from a clean source-only
checkout using `tools/checkout_engine_ci_source.sh ethornell` and
`tools/run_ethornell_native_ci.py --godot <Godot 4.7> --scratch <fresh dir>`.
The actual hosted Vulkan normal path is `--gpu-normal` under the existing
Linux CI device environment. The independent oracle is the distinct
upstream WGPU reference and downstream exact comparison. A headless
renderer refusal cannot substitute for graphical acceptance.

## 4. Native bitmap mutation versus main-display presentation

These are distinct contracts. `runtime/bitmap_blend.rs::blit_mode` and
`bitmap_kernels.rs` execute script-visible bitmap operations inside the VM,
materializing native bitmap revisions. Their integer algorithms are not
interchangeable with arbitrary GPU blend factors. Format 1 is RGBX (the
fourth byte is not alpha); format 2 is straight ARGB. Format 3 is a coverage
plane; format 0 is legacy colour-keyed RGB555 and is not generally
materialized by this portable host. Target format, parameters, unsupported
format pairs and no-op endpoints are part of the semantics.

| Raw bitmap mode / alias | Native source bitmap kernel in the VM (sf → df) | Final Godot presentation status |
|---|---|---|
| 0, 1, 0x20 | 1/2 → 1/2, different RGBX Q7, opaque copy, straight-alpha normalization, SSE pairs and odd tail; mode0/parameter0 and parameter256 have distinct behavior | Exact qualified 1/2 → RGBX plain display operation and 2+2 → RGBX direct mode1 branch; other destination formats/objects not covered |
| 0x80 | Same-format copy; 1→2 forces opacity; 2→1 copies premultiplied RGB by seven-bit alpha | Existing generic replace/source-over logical path tested against WGPU, not yet exhaustive native copy format rules |
| 2 / 0x21 | Add 1/2 → 1/2; alias inverts p; source2 uses native coverage table; FD 0x01220000 special ARGB→ARGB pair mode | Existing generic additive WGPU comparison; native integer and FD/format coverage not established |
| 3 / 0x22 | Subtract only 2→1, native coverage table; alias parameter inversion | Existing generic subtractive WGPU comparison; native integer and unsupported-pair no-op not fully established |
| 4 / 0x23 | Multiply 1→1/2, 2→1, 3→3 exceptional byte arithmetic | Not admitted as a final raw presentation mode yet |
| 5 / 0xC0 | Fade source; format1→1, 2→1/2; p=0 copy, p=256 may clear, distinct straight-alpha branch | BackB / BackF black sentinel, format2 path still requires recovery and exact final tests |
| 0xC1 | Native white fade 1→1, separate format restrictions | BackB/BackF white sentinel; format1 generated bake can use 0x80, format2 raw C1 not admitted |
| 6 / 0x24 | Screen 1→1, 2→1, integer saturation | Not admitted |
| 7 / 0x25 | Cut-out source2→1/2, parameter and destination alpha semantics | Not admitted |
| 8 / 0x26, 9 / 0x27 | Overlay and hard light 1→1 or 2→1, distinct mask selection and signed multiply | Not admitted |
| 0x40, 0x41 | Source-format-dependent mask-clear or covered-region clear | Script bitmap mutation only; final target context not admitted |
| 0xF0 | Bitmap interpolation has native Q7 parameter arithmetic and copy endpoint | Existing separate WGPU/Godot constant-interpolation logical path; do not claim all native per-channel/fmt endpoints |
| 0xFF | Channel extraction/opaque output, p≥4 delegates mode0; formats1/2 | Not admitted |

For the owner-authorized title used to reproduce the Android selector
failure, technical inspection established that the original **plain**
Sprite and Window draw methods call the same bitmap format/selector
router: RTTI Sprite vtable Draw slot 0x42ab40, mode0 → 0x40b6b0;
Window Draw 0x42ff80 also uses 0x40b6b0 after quantized global×own alpha.
The raw 0x01 / 0x20 entries in that router reach the same kernel and raw
0x00 has its own entry. Native Sprite mode1 with no filter/mask and raw
0/1/0x20 instead directly calls the two-ARGB-source → RGBX routine 0x40ce20;
its premultiplication and signed mix truncate independently before the
background blend. **Do not replace it with a rounded crossfade cache.**
No proprietary binaries, textures, script text, recordings or original
screenshots are included in this evidence.

Remaining final-presentation matrix work is not “one missing selector”.
Keep source-qualified modes distinct across:

- Mode-0 plain, mode-1 direct/cached source transition, scaled/rotated mode2,
  masked mode3, vector mode4, mode5/6 projected quad and native clip/sampling;
  direct and cache conditions, integer effective parameters and source formats.
- BackB secondary-first transitions, C0/C1 sentinels, BackF matched format1
  pair versus mixed/ARGB pair, baked mask/coverage and generated effect data.
- Parent/child/window valid-region clipping, controls, text planes, priority
  sort and source revision changes; destination identity and generation for
  offscreen bitmap/snapshot/capture/read-modify-write paths; exact format2
  destination straight-alpha and non-display formats are not RGBX.
- Native scale/rotation interpolation (including quantized bilinear),
  tone/filter/deformation, rain/particles, masks, effect and movie source
  planes, dynamic source regeneration and frame/time ownership. Source decode,
  glyph generation and script-visible bitmap mutation are legitimate CPU work;
  heavy dynamic effect raster/cache generation and scene history remain
  migration/performance debt even when final `CPU_SUBMISSIONS=0`.

**Actual local title startup:** earlier strict run stopped at VM step214,
selector1 draw1. The exact plain Sprite and own-window-buffer operations
accepted that 15-command frame; mode1 direct two-source semantics then
closed the next step224 boundary. Corrected native strict run accepted
500/500 steps (21 real draw commands stable from step252 through500).
The actual Godot4.7 production affine plan compiled 300/300 frames with
300 plain RGBX operations and 10 direct two-source operations from real
immutable native texture packets. These are owner-authorized local
native/plan results only, not actual GPU pixels, proof of a full menu or
handset playability. No approximate retry option was added. A runtime
render failure now retains the precise engine error on an authorized
bookshelf instead of reporting a verified SAF grant as revoked.

The first hosted correction run proved all eight prior WGPU cases and all
six new RGBX integer cases exactly on the actual shared Godot Vulkan device
(Stage 2 and Stage 3 had zero unequal bytes). Its ordinary generated native
launcher exposed a **different real source materialization defect at tick 3**:
Graph90:86 retained ARGB as `[0,0,157,200]` instead of the authored
`[0,0,200,200]` when the same source was cropped into the Window. The
source helper performed generic alpha-over on a transparent canvas only
when dimensions differed. The original Window method clears its format-2
backing and invokes native bitmap copy selector 0x80 at (0,0), which copies
format2 straight RGBA (including hidden RGB) or converts format1 to opaque
RGBA. The corrected producer now uses that exact native copy with crop/pad;
unqualified conversions do not gain strict provenance. Ten actual Graph90:86
format/dimension controls and the real native IR texture proof now pass with
the independent analytic full-frame expectation **unchanged**. The actual
ordinary Vulkan 13-frame rerun remains required on the corrected pin.

The independent generated official Vulkan gate now requires all six
integer RGBX cases (format1/2, alias, clipping, parameter extremes,
pair/tail, ordered mixed raster/compute, direct two-source crop/mix),
plus existing eight WGPU cases. The ordinary authored BGI Vulkan launcher
requires 16 actual VM steps, 13 dirty resident RGBA frames and zero CPU
frame submissions with both exact kernels. At local preparation these
actual hosted GPU results are **pending**; headless plan compilation
cannot replace them.

## 5. Completion conditions

The next gap is not another diagnostic wrapper: close the hosted normal
Godot Vulkan gate for the same real authored timed archive, using the exact
independent reference and negative mutations already passing locally in CPU
mode. Then broaden actual layered/clipped graph coverage and measure ordinary
nonzero-delta pacing without changing the VM clock to hide missing frames.
Retain genuine device and original-runtime unknowns rather than treating
source-plan coverage as stock parity.

For #51, accept only an independent original-side Ethornell profile
and actual semantic discovery/actions with the shared original-led
comparison interface. The public embedded VM oracle is useful but is not a
Windows original executable. For Android, an ARM64 export/audit and generated
device witness must be followed by an actual handset normal launch including
persisted document provider, native input, visible presentation and isolated
save/quit. No stock compatibility, missing animation, original audio or
handset performance passes are implied by this matrix.
