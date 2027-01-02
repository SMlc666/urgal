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
| Native selectors 2 / 3 | Existing generic affine and transformed paths plus source-qualified unscaled plain RGBX integer arithmetic | `additive-affine`, `subtractive-rotation`; real 56 native Sprite selector/format/endpoint cases | Transformed/additional destination semantics not covered |
| Native selector 0xF0 | Shared constant interpolation; source note describes 1/256 transparency | `constant-interpolation` on independent WGPU and Godot | Full-range per-channel native original formula not established from static fixture |
| Plain main-display 0/1/0x20 | Direct mode-0 Sprite and directly attached Window own buffer: format1 or format2 → RGBX, native integer transparency, exact clip/crop, signed Q7 RGB and parameter-zero ARGB pair/tail behavior; preserve presentation alpha | Actual native generated six selector/format combinations, immutable IR and unknown-mode refusal; integer-plan mutation controls | Hosted exact GPU six-case matrix and ordinary Vulkan launcher gate required on this revision; other contexts still not admitted |
| Plain mode-0 Sprite arithmetic 2–4,6–9 and 0x21–0x27 | Native authoritative raw parameter; exact additive, subtractive, multiply, screen, cutout, overlay, hard-light; aliases invert p, source1+2→RGBX qualified, unsupported format1 subtraction/cutout are exact no-ops. Positive p256 is **full intensity**, not transparent. | 168 actual Graph90 raw selector/format/parameter and geometry/admission controls, 56 genuine authored BP native IR cases, 14 independently generated native bitmap reference frames and strict Godot packet/plan controls; GLSL SPIR-V compilation passed. | Actual shared Vulkan byte comparison of all14 cases, plus ordinary title context and transformed/masked/window/offscreen variants still needed. |
| Direct mode-1 Sprite 0/1/0x20 | Original unmasked/unfiltered direct two-format2-source → RGBX branch; both native source revisions, mix and native integer parameter; premultiply → signed integer mix → RGBX destination; **not** cache-then-alpha | Real authored clock-driven native direct mode1 and production plan admission; independent full RGBA cases in hosted gate | Confirm hosted actual GPU and user handset; filtered/cached branch, mismatched formats and projected sprites remain separate |
| Other native selectors | Unrecovered unless explicitly admitted by the above producer or existing generic affine boundary; strict IR fails with actual selector/draw ordinal, no automatic answer/replay | Unknown mode4 authored native sprite refuses with last immutable lease retained; plan selector/geometry/second-source negatives | Recover actual selector contexts listed below, distinguish CPU and WGPU approximation from native semantics |
| Geometry and sampling | Normalized UV crop, nearest/linear, rect, explicit quad, rotation, scissor; f32 endpoint arithmetic before floor/ceil | `replace-nearest-crop`, `source-over-linear-rotation`, `additive-affine`, `fractional-f32-scissor-edge` (both axes) | Dynamic clipping, scaling and overlapping animated layers through real VM |
| Text | Native styled text and glow lowered to owned glyph bitmap, then same texture operation | `native-styled-text-glow`, `ordered-composite` | Dialogue reveal, font differences, IME, script-native text timings with actual titles |
| Texture and frame lifetime | Exact stream/sequence/native generation, immutable retained views, same-source binding, bounded commands, released owners | Real native stale/wrong/foreign lease negatives, ordinary CPU vs IR exact bitmap; resident acceptance and retirement; accepted #853 negotiated allocation proof avoids re-copy/comparison where immutable identity genuinely matches | Broaden direct resident typed transfer and measure device cost; no unconditional hash-only cache identity assumptions |
| Timing and transitions | VM native time advances via host ticks; graphics completion owner matches accepted generation | Two ordinary authored input transitions; exact 128ms native graph fade and release over 13 real VM steps, CPU, independent WGPU and actual ordinary hosted Godot Vulkan full RGBA equal; duration and reference-byte mutation first divergence at tick 3 | Nonzero-delta resident receipt pacing, sustained real-device frame-time and touch→visible-frame latency |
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
| [#861](https://github.com/SMlc666/urgal/pull/861), actual authored timed CPU/WGPU/Godot matrix | `acafcf24688345e6e460b6b9f118c97a47b94c81` → merge `dfbf31b9930440c4f5640ec1892b4dfb0f51d85a` | [Ethornell Rust Core CI #52526574465](https://github.com/SMlc666/urgal/actions/runs/52526574465), all five workflows success |

The later [#853](https://github.com/SMlc666/urgal/pull/853) immutable native
texture provenance merged after all six official engine/runtime/platform gates;
its exact reviewed head `7c9f6ea7f22ae87cbdc20e1ca773714498809326` preserves
legacy V1 and tests owner/generation isolation. [#858](https://github.com/SMlc666/urgal/pull/858)
built a separate ordinary debug preview at head
`5b8c56757569060d0fa5e3dd38014d120fd73fc8`; [Android preview job 162492094840](https://github.com/SMlc666/urgal/actions/runs/52521499317/job/162492094840)
linked ARM64 Ethornell, exported/audited/signed the asset-free APK. This is a
preview package, not original game/device acceptance, and unrelated hosted
test-integration corrections remain distinct from its exact artifact.

### Previously accepted portable authored timed-runtime reference

The real generated ARC20/BP uses the native Graph90 bitmap/background,
sprite setup, duration command and explicit release. Its exact 262-byte
archive is generated by the native bridge; SHA-256
`accd004b88ae2838505c5c8feb81e8287459676ef8dbcd47ea9602d324c1e620`.
The original generated program deliberately selected raw128, so this
portable fade checks the ordinary authored clock and logical WGPU/CPU
composition, not the original native plain Sprite copy formula.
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
- Exact #861 [Linux actual native launcher job 162509067321](https://github.com/SMlc666/urgal/actions/runs/52526574465/job/162509067321)
  passed the actual resident Godot 4.7 Forward Mobile Vulkan 1.4.318
  (llvmpipe LLVM20.1.2) path: ten complete reference frames exact,
  `CPU_SUBMISSIONS=0 WGPU_REFERENCE=PASS`. Both deliberate mutations first
  diverged at tick 3. This is hosted generated Vulkan, not handset FPS or
  original-runtime animation proof.

### Nonzero-delta ordinary pacing control

The same authored timed game now has a distinct pacing control using an
ordinary launcher callback on every real scene frame, with alternating
15.75/16.25ms inputs. The local CPU control has 13 callbacks/13 native steps,
207.75ms supplied → 207ms native integer clock (fraction retained). The paced
CPU gate requires one ordinary canvas submission per dirty step and none on
quiet steps. The fixed 16ms pixel gate independently requires all ten dirty
frames. The actual hosted Vulkan case must also exercise
nonzero pending and receipt callbacks, require each dirty native generation to
be accepted exactly once by its displayed Texture2DRD owner before a new VM
step, consume every prior callback delta, and never submit CPU pixels. It
allows fewer intermediate animation steps if longer actual in-flight chains
consume more supplied time, but never drops elapsed time or a submitted owner.
This controlled time-conservation test is not a wall-time/FPS benchmark or a
scheduler defect claim; its hosted resident result is pending.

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
| 0x80 | Same-format copy; 1→2 forces opacity; 2→1 copies premultiplied RGB by seven-bit alpha | Held exact plain Sprite 1/2→RGBX copy, ignoring p including p256; portable/other contexts distinct; Window/offscreen semantics still require qualification |
| 2 / 0x21 | Add 1/2 → 1/2; alias inverts p; source2 uses native coverage table; FD 0x01220000 special ARGB→ARGB pair mode | Exact qualified plain Sprite 1/2→RGBX arithmetic and alias endpoints; generic transformed additive WGPU path separate; FD/other destination coverage pending |
| 3 / 0x22 | Subtract only 2→1, native coverage table; alias parameter inversion | Exact qualified 2→RGBX and format1 no-op; generic transformed subtractive WGPU path separate |
| 4 / 0x23 | Multiply 1→1/2, 2→1, 3→3 exceptional byte arithmetic | Exact qualified plain Sprite 1/2→RGBX; format3/offscreen and transformed modes not admitted |
| 5 / 0xC0 | Fade source; format1→1, 2→1/2; p=0 copy, p=256 may clear, distinct straight-alpha branch | Held exact qualified raw C0 plain Sprite 1/2→RGBX; p0 copy, RGB source fades toward black, ARGB source first fades then Q7 alpha-composites. BackB actual direct sentinel now separately source-qualified; BackF remains separate. |
| 0xC1 | Older recovered mutation reference white fade 1→1; separate format/version restrictions | Held exact qualified plain display 1→RGBX combined-sum white fade; 2→RGBX mismatched formats are no-op at every p. BackB actual direct sentinel now separately source-qualified; BackF and same-format ARGB offscreen remain separate. |
| 6 / 0x24 | Screen 1→1, 2→1, integer saturation | Exact qualified plain Sprite 1/2→RGBX |
| 7 / 0x25 | Cut-out source2→1/2, parameter and destination alpha semantics | Exact qualified plain Sprite 2→RGBX, format1 is native no-op; format2 destination not admitted |
| 8 / 0x26, 9 / 0x27 | Overlay and hard light 1→1 or 2→1, distinct mask selection and signed multiply | Exact qualified plain Sprite 1/2→RGBX, other contexts not admitted |
| 0x40, 0x41 | Source-format-dependent mask-clear or covered-region clear | Held exact plain Sprite 1/2→RGBX mask/covered-region clear, separate raw p and known geometry. Other contexts not admitted. |
| 0xF0 | Bitmap interpolation: p0 copy, p1..255 signed Q7 raw-channel interpolation, p256 no-op | Held exact plain Sprite 1/2→RGBX with those endpoints; separate logical WGPU Q8 control; other destinations/objects remain unqualified |
| 0xFF | Channel extraction/opaque output, p≥4 delegates mode0; formats1/2 | Held exact plain 1/2→RGBX p0–2 and p≥4, p3 only format2. Format1 unused-byte provenance is unproven, explicitly refused. |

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

The next arithmetic source slice retains the original drawable predicate
(enabled, draw-enabled, not suppressed, mask below256, multiplier nonzero).
The original GetMaskAlpha dispatches positive intensity and inverted selector
families separately; a positive p256 must not be discarded by the portable
float-opacity shortcut. The strict typed source qualification is limited to
unscaled, unrotated mode-0 main-display Sprite, actual bound source bitmap
format1/2, no filter/mask/child ownership or extra opacity factor. The same
shared color/storage executor consumes integer raw p and selector instead of
reconstructing intensity from normalized opacity. Source-authored references
use the VM's existing recovered `bitmap_blend` operations independently of
the Godot shader: one nonuniform 64×64 RGBX destination, mixed-alpha 7×3
bitmaps, p=0/1/27/128/255/256, inverted aliases, clipped left edge,
overlapping draws and independent opaque presentation alpha. All14 reference
cases exercise 13 real dispatches with one authored initial raster and zero
ordinary CPU frame/copy/sync/readback. Actual Vulkan gate still required.
### Held exact copy/interpolation source correction

The same actual plain Sprite router, raw0x80 → 0x40b8ee → 0x40bd20,
explicitly passes zero instead of the object's parameter. RGBX1→RGBX1
copies raw RGB; ARGB2→RGBX1 copies `(channel * (alpha >> 1)) >> 7`,
not source-over. A still-drawable Sprite with p256 copies normally;
native mask/full disable remains an independent visibility predicate.
Raw0xF0 → 0x40b936 → 0x40ccd0 delegates p0 to the same copy, p256
to a no-op, and p1..255 on source1/2 to pair/odd-tail routine0x40c530:
`source + ((destination - source) * (p >> 1) >> 7)` with signed floor.
The presentation target is RGBX; its unused fourth byte is not opacity.
These proofs qualify the same plain, unscaled/unrotated, source-bound
mode-0 Sprite only. Window, BackB/BackF, filtered, transformed and
offscreen destinations do not inherit this qualification.

The previous raw128 timed authored ARC is retained **unchanged** as
the independent portable-WGPU control (SHA-256
`accd004b88ae2838505c5c8feb81e8287459676ef8dbcd47ea9602d324c1e620`).
The real native timed fade now uses F0 (SHA-256
`7a6a7973d259ad489a25646c68627ec165458961c11828cc9e1b7acb008d49cc`).
Its even p steps 224..0 yield the same 25-channel increments in Q7 and
in the independent portable WGPU Q8 reference. Both actual offscreen
Vulkan WGPU profiles pass 13 VM steps/ten full exact dirty frames on
the source-only local build; the real ordinary Godot CPU F0 fixture
matches the independent reference. The native duration mutation still
first differs at tick3. Different odd p values and ARGB hidden RGB
are explicitly covered by the independent native integer oracle, not
inferred from this even-p control. The ordinary strict Vulkan F0
fixture and two new native copy/interpolation full-RGBA cases (13 and
11 dispatches) still require hosted Godot acceptance. The initial
raw128 ARGB prefix of the existing ordinary RGBX fixture now expects
the source-proven blue156 copy instead of the former portable
source-over value; dispatch counts reflect the actual qualified copy.
No tolerance changes or CPU fallback.

### Held exact C0/C1 plain-display fade

Actual plain-router C0 → 0x40e9b0 delegates p0 to raw native copy.
For RGBX source and p1..256, output RGB is
`(source*(256-p)) >> 8`. ARGB source first fades its RGB at that
precision, then mixes by alpha>>1 with signed Q7 destination interpolation.
The pair and odd tail at 0x40eb20 independently use the same integer
floor; p256 is still the black-fade endpoint, not generic invisibility.
The actual C1 dispatch passes literal white colour (not p) to 0x411a60;
format mismatch returns without mutation, including at p0. Same-format
pair and tail, 0x411bb0, sum both weighted RGB values before shifting:
`(source*(256-p)+255*p)>>8`. The older script-mutable bitmap reference
has a separate-floor formula, so it is not the C1 presentation oracle.
We leave that mutation contract and all other destinations untouched.
The generated native renderer cases cover source1/2, p0/1/27/128/255/256,
mixed alpha, negative clip, odd tail and overlap. The independent C0/C1
matrix must compare all resident/display RGB plus opaque presentation
alpha, with 13 and 6 ordered compute dispatches respectively (C1
format2 is a proven no-op). Actual hosted Godot gate pending.

### Held exact 0x40/0x41 mask and 0xFF channel operation

Actual plain router 0x40 → 0x40edd0 accepts format1/2 into RGBX.
Native format1 tests RGB sum, ignoring its unused fourth byte; format2
tests a==255 at p0, otherwise a!=0. Covered pixel becomes black. 0x41
→ 0x40b620 clears the intersecting covered rectangle independent of p.
The display's presentation alpha remains opaque. Neither is source-over.
Actual 0xFF → 0x412180 uses p0/1/2 to retain only B/G/R (p2 retains the
unused RGBX fourth byte too), p3 to replicate raw fourth byte, and p>=4
to invoke native unparameterized mode0 at 0x40bf20. The source-qualified
renderer reuses its exact native mode0 pair/tail path in the last case.
For ARGB2 p3 the alpha byte is proven; RGBX1 decoders may synthesize
the unused byte, so format1 p3 fails closed until original byte
provenance is recovered. Preserve actual drawable/mask predicate,
raw integral native p (not generic opacity) and exact clip/crop.
The independent matrix includes black RGB with nonzero spare/alpha,
nonzero RGB with zero alpha, ARGB 1/254/255, negative clip and overlap,
and a strict rejected format1 p3 native fixture. All 3 cases require
exact ordered compute (13/13/18 dispatches), full resident and
display bytes on shared main RD. Hosted gate pending.

### Held exact BackB dual-source display ordering and format ownership

Actual BackB RTTI vtable Draw at 0x421500 dispatches virtual method
0x421800. Literal normal secondary bitmap is copied raw128 p0, then
primary rawF0 with original GetMaskAlpha result; sentinel 0x7000/0x7001
selects rawC0/C1, invoking the same exact bitmap router. The previous
ordinary display-tree sync demonstrably sorted rawF0 **before** the
secondary copy. It also treated the independently bound secondary as
the primary's bitmap format. Carry the actual producer subpass role
through filtering and stable source owner chain order instead of
guessing from texture key (which may be identical across both passes).
Resolve each actual bound resource generation and native format; qualify
only current direct main-display geometry, no transform or synthetic
resource. BackF's existing secondary ordering now uses the same actual
role receipt, but its specialized composition remains separately tracked.

An authored eight-phase ARC20/BP with RGBX1 and ARGB2 sources exercises
both mixed directions, black/white sentinels, C1 mismatched-format no-op,
p256 endpoints and p0 copy. All 17 real VM steps, including quiet ticks
and explicit quit, produce exactly 8 dirty native leases. The native
test validates source textures' actual full RGB/ARGB bytes and ordered
selector/format/parameter receipts. Source-level Graph90 controls also
test both same-key roles, neighboring different owners and stale generation.
The ordinary Godot native packet handoff compiles the actual generated
plan. The Linux normal shared Vulkan gate must compare all eight full
800×600 resident RGBA frames against independently calculated analytic
bytes, with dispatch counts 2/2/1/1/0/1/1/2 and zero CPU submissions,
ordinary copies/syncs/readbacks. No stock or device rendering claim is
implied. Prior-frame target-history semantics beyond the current display
plan remain a separate original-side requirement.

### Held exact unmasked BackF normal bitmap pair

Actual BackF RTTI virtual Draw 0x422770, unmasked normal pair branch
0x4228db, calls clipped wrapper 0x40b0f0 → the same bitmap router for
the secondary raw128 p0 and primary **raw1** at GetMaskAlpha. The old
port treated the secondary's format as the primary's and remapped
format1/format1 to portable F0. It also materialized a full opaque
CPU duplicate for format1 sources with non-opaque spare bytes. The
direct route now preserves the actual bound source key and source
bytes/format for each pass; format1's unused byte is not opacity.
The primary raw1 uses the existing exact shared integer RGBX kernel.
Retain the existing native source-role sort, per-source positions,
integral clip/crop, generation and owner checks. Unmasked normal pair
removes both redundant opaque-view copies; masked/sentinel paths
remain separate and native bitmap capture provenance is not proven by
the final-display operation.

Actual authored eight-phase BP exercises four source-format pairings,
same-key alias roles, native p0/1/27/128/256, independently clipped
negative x/y source placements and explicit quit: fixed 17 VM
steps and eight dirty exact native source leases. Full source pixel
bytes and ordered actual selector/format/p are tested. The current
ordinary Godot native packet compiles the actual mixed-format plan.
The shared main-device Vulkan regression reuses the existing background
fixture harness with independent full 800×600 analytic rectangle
intersection reference and dispatches 2/2/2/2/1/1/2/2. No per-frame
ordinary CPU copy, submission or sync is allowed. Actual hosted GPU
comparison pending; no stock/Android claim.

### Held current BackB and unmasked BackF raw role profile

Current1.656.2 BackB421800 and unmasked BackF4228DB/40B0F0
invoke existing 40B6B0 raw router option1 independently per real bound
source role. The older portable alpha table is not exact when an ARGB
secondary raw80 or primary F0/p0, C0, or raw1/p0 contains mixed 254/255
alpha and neighboring fractional pixels. Only exact current integral
role/generation/clip and unmasked Back pair source2 receives the existing
current raw profile. The source1 ordinary typed plan remains unchanged.

The explicit port Graph91 RGBX snapshot also used the portable ordinary
alpha/F0 recipe for source1 primary. It now shares the already qualified
native raw source1 or source2 clipping and integer operation for these
current unmasked Back roles. No additional CPU presentation is introduced;
only explicit script capture uses this path, preserving original spare-byte
boundary and the separate older/unknown/masked/private target domains.

Actual versioned 800×600 authored BP switches between BackB and BackF in
13 states, using small odd 5×3 mixed-alpha sources, same-key alias roles,
independent clips, p0/27/128/256 and conditional sentinel fills. All actual
strict native and common plan receipts match independently evaluated
original full RGBX pixels; 18 exact physical compute dispatches, old
profile 11 failing states/142 bytes to zero, two sentinel fill raster source
receipts retained (actual main RD ordinary gate required). The capture
source1 old-red case and all 13 new explicit port captures are exact.
Independent expected frame hashes are locked before Godot comparison.
Masked BackF's specialized primary is separate. Its actual secondary
profile is subsequently qualified below without changing this primary.

### Held exact unmasked BackF sentinel and on-demand RGB capture

Original BackF Draw 0x422943 checks global display coverage; when
primary position is nonnegative and its remaining width/height cover
the global screen, an unmasked 0x7000/7001 sentinel does **not** fill.
Otherwise the original fills the actual destination descriptor before
the clipped primary rawC0/C1 operation. Sentinel -1/0x7fff has no solid
fill and chooses raw128 at p0 or C0 at positive p. C1 uses the actual
literal-white combined-sum shift, source-format mismatch is a no-op
even when source alpha is present. Its equal-format ARGB branch retains
the source alpha lane (native constant weight256); offscreen ARGB
composition remains separately unqualified by the strict display gate.

The prior port always allocated a full-screen sentinel image and
pre-baked format1 faded pixels on CPU. The actual fully-covered
format2/C1 case demonstrably returned an incorrect white base. The
new direct producer retains the original source bitmap, exposes
exact raw C0/C1/128, and conditionally emits one immutable **1×1**
solid texture scaled to current screen. Same sentinel reuse does not
create a new texture revision. Masked draw is a different specialized operation described below.
Graph91:05 explicitly requires RGBX destination; its existing CPU
capture materializes the exact source operation only when invoked,
including larger actual destination descriptor fill, crop and source
format no-op. It preserves the host's established opaque RGBX capture
byte convention; the original unused high-byte provenance remains
unqualified. No ordinary strict GPU frame is pre-baked or copied.
The standalone portable raster is not evidence for original integer
sentinel composition.

Actual authored eight-phase native BP tests fully covered and partial
white/black, format1/2, C1 mismatched no-op, raw p0/p256, no-base
-1/0x7fff and exact conditional fill texture size/source order.
Real 17 VM steps and eight dirty source leases, actual native packet
admission and Graph91 capture tests locally pass. The ordinary
existing main-device Vulkan gate independently compares all eight
full resident frames with ordered dispatches 1/0/0/1/1/1/1/1 and
zero CPU submission/copy/sync. Actual hosted GPU gate still pending.

### Held exact masked BackF native display

The specialized original Draw branch 0x4186E0 checks the real mask
format3 descriptor, current resources, and intersects destination,
primary and destination-anchored mask geometry. Its distinct 0x418890
and 0x418C10 native source-format dispatchers operate on equal-format
RGBX1 only for the main display; format2→RGBX is an exact no-op after
its normal secondary copy or sentinel fill. The native format3 byte
is the decoded **R** lane (archive grayscale and Graph90:13 low byte),
not the portable RGBA alpha lane. The old baked mask was not exact.

The four original kernel branches (0x4188E0, 0x418A00, 0x418C80,
0x418E50) use signed interpolation with Q7/Q8/Q12 coefficients. The
current native double triangular LUT truncates intermediate results:
q1/index86 gives 253 (not the exact-rational 254), and enabled control
uses Q12 rather than rounded 8-bit alpha. The strict host retains the
actual bitmap and mask textures and a single immutable **256×1, 1 KiB**
coefficient operand generated from native p/parameter/control. The
shared main-device mixed compute dispatch applies the exact coefficient
to destination RGB, retains presentation alpha, uses source generations
and real clip, and never creates a CPU-combined full-size mask texture.
Only the existing non-strict standalone renderer still owns its older
portable bake; it is not strict Urgal acceptance or a fallback.

Actual eight-phase authored BP Graph90:43/38 (17 VM steps, eight dirty
leases) verifies raw 5×3 format3 bytes, every one of 256 LUT entries in
each admitted phase, clipped source binding, positive/negative positions,
normal copy and white/black sentinel, control on/off and format2 no-op.
Actual Graph91:05 captures exact on-demand RGBX bytes into the real larger
script destination, rejects stale mask generations, preserves source
pixels and never reads the resident display or manufactures a CPU frame.
Ordinary native GDExt packet compilation and strict malformed mask/table
negatives pass locally. Four independent generated 64×64 full-RGBA
oracles cover every mask value, all four coefficient branches, overlap,
signed channel deltas and clipped second draw; existing shared actual
Vulkan Stage2/Stage3 and normal eight-phase native GPU gates are required
before hardware acceptance. GLSL SPIR-V compile passed; this is not
stock game verification or proof of other mask, filter or ARGB target paths.

### Held current masked BackF exact secondary routing

Current 1.656.2 Draw calls secondary raw80/p0 through the same clipped
40B0F0 wrapper at 42287A (unmasked 422903), before specialized 4186E0.
The wrapper passes native option1; complete-row raw80 worker partitions
were previously proven pixel-identical to option0. The native masked
primary instead uses its own source-format guard, destination-anchored
format3 descriptor and Q7/Q8/Q12 coefficient table. A mismatched format2
primary remains a true no-op after the secondary or mandatory sentinel
fill. Current ARGB2 secondary now carries the existing exact saturated
raw-profile, not the older Q7 table. Same-key or mixed-format binding does
not alter source order. No new shader, prebaked source image or CPU
ordinary frame is introduced.

Independent bounded current original 4186E0 calculations cover 1,680
full generated source/destination/mask descriptors including 585 empty
intersections, random nonuniform masks, both source formats, all four
coefficient branches and p/control endpoints; normalized RGB agrees
exactly. Actual versioned ordinary Graph90:43/38 authored 12 phases
(25 VM steps) retain separate format3 + coefficient textures, both
secondary formats and mixed source alpha, same-image alias, positive
and negative clipping, both solid sentinels, no-base, mismatch and
empty bounds. Fresh Godot strict plan compilation and actual local
Vulkan compute on the production dispatch constants match all 12 complete
800×600 independent original-derived normalized RGBA frames, 16 compute
dispatches, old seven failing frames with 75 divergent bytes now zero.
Solid raster payloads are independently validated; hosted actual main-RD
resident lifecycle remains required. Actual Graph91 captures use the same
qualified typed secondary and specialized primary; stale mask generation
refuses both roles before output. Not raw unused-fourth-byte parity, not
private ARGB targets, not stock handset acceptance.

### Held exact BackN and direct Window own-buffer display

Actual BackN subclass Draw (0x423CE0) calls the native clipped RGBX router
with literal 0x80/p0/option1, independently of stored selector/p. It checks
the source generation: format1 is opaque replace; format2 is Q7
premultiplied copy (not alpha-over); known formats0/3–6 are no-ops.
The native base draw clears the whole display black when this subclass
is inactive or a stale/missing source fails. Draw-disabled is different:
it leaves other ordered display objects intact. The strict producer emits
an immutable one-pixel black fill for actual failure only; no source
reconstruction or full-screen CPU allocation. Eight real authored VM
phases compare the lower neighboring sprite, source1/2, source3 no-op,
stale-replaced generation, rebind, inactive clear, draw-disabled and
reactivation. Actual C++ and owning GDExt plan checks are green; the
ordinary full resident 800×600 pixels are a required hosted gate.

The current BGI1.656.2 BackN version-qualified source2 route also uses the
same saturated global raw80/p0 native profile, not the older portable Q7
copy table. 423CE0 checks handle/generation and passes option1; the exact
row-partition callback preserves descriptor width/pitch and raw selector.
Only the current active, genuine selected format2 bitmap is qualified.
Source1 still uses the already exact opaque copy, known format3 no-op and
stale/inactive one-pixel black fill remain unchanged. A separately authored
current 800×600 fixture retains a small 5×3 odd-width mixed-alpha source,
mutates/replaces its selected generation and tests independent rebind; the
correct profile copies alpha254/255 RGB at full intensity even in mixed
pairs. Actual eight ordinary phase packets and two changed full physical
frames match independent native raw80 and unchanged lower-priority green
source. Six adjacent raster/clear/no-op phases retain their exact existing
source/owner semantics; actual ordinary main-RD regression remains required.
Three port Graph91 RGBX captures verify same current source, stale clear and
new generation; unused RGBX fourth byte and private target not inferred.

The direct root CDspObjWindow::Draw (0x42FF80) own-buffer branch uses the
actual retained format2 bitmap and native router source2→RGBX, quantized
p_eff = 256 - (((256-global)*(256-own)) >> 8). The native drawable
predicate is independent of p_eff; p256 can be full intensity or an
ignored parameter, not an unconditional skip. Mask256/multiplier0 and
global disabled suppress the draw. Raw5 and C0 share router arithmetic
but **do not share GetMaskAlpha parameter rules**; raw5 stores raw p,
C0 multiplies p by the mask/multiplier. Graph90:86's real source1→own
format2 copy gives alpha255, whereas source2 keeps all four original bytes.

85 actual authored normal VM phases exercise all 25 qualified raw
selectors (0–9, 20–27, 40,41,80,C0,C1,F0,FF in hex), integral odd left/right
clipping, p0/85/256, channel endpoints, actual global/mask/multiplier,
raw5-vs-C0, disabled/masked controls, source1→owned format2 and final
raw80 p256. All 85 native IR releases and actual Godot plan compilations
pass locally; wrong transformed Sprite mode2 remains explicitly unsupported
and preserves the prior immutable lease. The independent native bitmap
router generates all 85 exact full RGBA frames for existing ordinary
Godot Vulkan CI; no resident readback is used as its oracle.
Actual hosted hardware acceptance for this held revision remains pending.
Child Window/Virtual render targets, controls, text, rotation/transforms,
effects and non-display destinations are not implied by these two
qualified branches.

The separate current BGI 1.656.2 Window own-buffer branch now selects the
version-qualified ARGB→RGBX raw profile (global Q7 LUT top saturation and
exact screen/overlay/hardlight intensity product), rather than the older
portable raw alpha table. No texture or executor variant is added. Actual
42FF80 passes option1; the 41EBE0/41E980 dispatcher advances only by complete
rows, keeping width and pitch; 41EEC0 re-dispatches 40B6B0 with option0.
910 generated native no-worker option0/1 and 3458 arbitrary row-stripe
comparisons preserve all bytes including row padding. This differs from
transformed float recurrence where a partition can change coefficients.

A separate authored version resource and literal 33×21 Window owns a 5×3
mixed-alpha source (0/1/127/254/255 and retained zero padding), exercises all
25 raw selectors at three exact parameters, odd source/presentation clipping,
channel extraction, raw5/C0 mask and multiplier, disabled and source1→format2
priming. All 85 strict ordinary source/parameter receipts compile on the
existing common resident GPU path; 75 explicit port Graph91 RGBX captures
match the same source-defined raw operation, without asserting that this
newer portable capture opcode existed in original1.656.2. The independent
native full reference hashes are checked for all 85 frames before ordinary
Vulkan comparison. Raw RGBX spare bytes, child/private target composition and
unqualified versions retain their separate boundaries.

### Held native Sprite mode2 identity and fixed16 raster sampling

Actual Sprite RTTI Draw slot+0x18 → 0x42AB40, dispatch 0x42AC07:
rotation0/X=Y=65536 uses the **plain bitmap router**, retaining the
VM's mode2 and primary descriptor generation. Composite position subtracts
the raster origin even for identity (nonzero source pivot). Six separately
authored plain-vs-identity VMs use an equal *actual raster position* and
compare exact command/source bytes. Stale generation is a genuine no-draw;
Graph90:57 can rebind it.

For native source1/2, default unfiltered/unmasked mode2, 42E290/42E2D0
produce an inclusive bottom-up raster (Q16-aware X floor/Y ceil, not
generic floating geometry); 419A10 independently truncates the inverse
start at the actual clipped destination, then the X/Y fixed16 increments.
Positive fractional stretches and positive/negative rotation/pivots use
those typed integral inputs, not a normalized GPU quad. A bounded local
evaluation of the two original arithmetic routines on 1,000 synthetic
parameter sets matched the independently derived formula exactly.
No executable bytes or game data are in the tests.

Native source2 41C410/41BDF0 nearest or two signed-floor Q4 bilinear
lerps sample straight ARGB (zero outside). Source1 always allocates
a format2 intermediate (42B42D → 41CD20/41C660), forces alpha255
on each in-bounds source texel *before* sampling, and uses transparent
zero outside. It never enters the direct ARGB alpha LUT. Both source
format kernels matched 28 synthetic original sampling cases exactly. The shared resident
executor fuses that intermediate into the existing ordered RGBX bitmap
operation, with source bounds, exact clipped destination and signed
overflow validation; no CPU-combined transformed texture. Only source2
raw0/1/20 use the distinct direct 419BF0 → 41AE80/41A790, consuming p
even for raw0 and mapping alpha254/255 to Q7 weight128 before multiplying
(256−p), independent of neighbors. Raw FF's native mode0 delegation
retains the ordinary sampled pair/tail rule, not the direct alpha LUT.
Graph91 explicit capture recomputes the inverse start for its own
clipped target and samples only the requested bitmap.

91 actual authored normal phases cover asymmetric source stripes, axis
nearest and Q4, fractional scale, nonzero pivot, ±rotation with cardinal
residuals, clipped starts, source-byte preservation, direct alpha
and independent bitmap arithmetic. 29 source1 phases cover all qualified
selectors, including raw0/p256 visible, ordinary alpha pair/tail, promoted
alpha-channel extraction and native no-op endpoints. Explicit Graph91
capture preserves the independently established 25 generated RGBX pixels.
The 15 additional mode2 dynamic states exercise the genuine applied
transform (42E6F0) separately from pending properties: 0x40/80/81/82/8F
only store, 0x41/42 and the fixed progress setter rebuild (42E880).
A native invalid 1x1 rebuild retains the prior effective transform;
position-only moves and descriptor reconfiguration preserve the original
offset/coupling rules. 1,000 generated effective transforms and 32,000
curve weights matched the bounded original arithmetic under standard
SSE/x87 state. 87 actual native dirty frames and four genuine quiet
retained states are asserted; the 15 current strict Graph91 captures
match the independently evaluated full image bytes. The earlier
exploratory CPU discrepancy was not reproducible on these current
strict captures; standalone CPU parity is not established.

All native/GDExt plans and the shared shader compile are locally verified
(76 earlier reference frames unchanged). Unqualified raw transformed
draws refuse with typed unsupported status and retain the previous lease;
no normalized fallback. Actual full resident RGBA and ordinary Vulkan
gate remain required before hardware acceptance. Aux/filters, projected
mode5/6, source cache/mips and non-display targets are separate branches.

### Held native Sprite mode5 raw level-zero projected sampling

The original 42E2D0 projected inclusive bounds and 42B767/419A10
inverse sampling now share the typed fixed16 packet with mode2, but their
geometry and owner checks remain distinct. Graph90:5C retains the actual
primary bitmap generation; reconfiguration explicitly binds the new
generation, while a progress write cannot revive a replaced descriptor.
The constructor consumes the vector already rounded by the native
fixed-position virtual setter. The resolved projected low words are
sample origin offsets, separately from the scaled low words that round
the bounds. Native 42EAF0 suppresses fractional sampling only when the
0x8000 rounding gate is enabled and resolved Z is zero or its secondary
rounding mode is one; 42B83D..42B905 adjusts only the inverse pivot at
sub-unit source stretch, not the raster extent.

The held source-only ordinary generated fixture now runs fifteen actual
BURIKO projected VM phases, including twelve independently verified
source-equivalent mode2 samples plus three genuine fractional projected
coordinates, signed clipping and rotated coverage. All fifteen emit the
same source1/2 typed packet and native parameters as the independent
reference, retain raw texture bytes without a pre-baked raster, and
compile through the ordinary Godot plan. The raw level-zero 0.8 downscale
also has an actual VM control and independent original inverse receipt.
The complete generated CPU-native suite and actual C++ bridge pass
locally; the new ordinary Vulkan full RGBA comparison is wired but not
yet run on a hosted hardware gate. The existing mode2 91-state ordinary
hardware result is distinct.

Only raw level-zero primary format1/2 without deformation, width-adjust,
secondary cache, auxiliary filters/masks or non-display target is
qualified here. Mip selection and exact cached source ownership,
secondary crossfade, width-adjust/deformed projection and mode6 still
need their own producer semantics and GPU evidence. No CPU display
fallback or claim of all projected/effect branches is introduced.

### Separate held raw mode5 mip source

The actual mode5 selected-level routine 42F8A0 uses the inclusive 0x8000
threshold and successive halves, bounded to the native descriptor chain
that exists. The 42F580 allocation increments dimensions before shifting,
so odd edges round upward. Original 41DD40/41DD60 uses two PAVGB byte
stages (vertical then horizontal), not a floor average of four lanes.
216 independent original mathematical bitmap controls, including both
source formats, odd/extreme dimensions and mixed alpha, matched all
rounded-model bytes; the previous sum>>2 differed at 60,218 byte
positions. The unchanged odd-tail single-row/column semantics are verified.

The mode5 raw single-primary mip producer now retains the selected mip
bitmap as the same host-owned source texture, publishing only for actual
level selection, cache rebind or explicit Graph90:53 rectangle refresh.
Bitmap mutation/progress without refresh retains the previous source and
its revision. Owner release evicts the mip, and a replaced source
generation refuses the stale handle until explicit configure. The native
42B8C6 inverse uses the selected level's shifted pivot and scale, without
changing the original projected raster bounds. Exact original 33x35
RGB/ARGB four-level source-byte digests and both end pixels are exercised
through actual Graph90 VM reconfiguration and owner release/rebind.

The separate generated BP ordinary C ABI fixture executes eight actual
odd-source projected phases across all four levels, both source formats,
clipped/rotated/nearest/Q4 samples and native integer final operators.
Every source byte and exact typed inverse coordinates agree with
independent original-derived receipts, and the ordinary Godot plan
compiles all eight; no pre-baked transformed frame. The eight independent
full RGBA images are generated and the actual ordinary Vulkan gate is
wired, but **hosted mip GPU not yet run**. This does not turn existing
deformed/secondary cache, mode6 or arbitrary effector CPU paths into
GPU cases. Those remain separate source-qualified work.

### Held projected mode5 virtual row deformation

Original 42E15D expands the raw source width to the next even delta
while retaining its height/format; 41D3D0 computes an independent signed
Q16 row offset from the native wavelength, phase and amplitude, and
interpolates two transparent-bounded source taps with signed Q4 floor.
Original 42E2D0 continues to use the independent fractional adjusted width
for the display bounds, not that rounded virtual allocation. 1,000
independent varied adjusted-bound cases and 72 generated original row
pixel comparisons (odd/even dimensions, both formats, clipped negative
and positive subpixel offsets) match the admitted mathematical domain.
The source1 virtual DIB becomes opaque only for its in-bounds texels when
the subsequent native affine sampler reads it, not for out-of-bounds raw
or virtual taps.

The host retains the raw/mip source texture and a 1-by-source-height
signed Q16 coefficient texture, not a transformed/deformed image. Its
immutable texture revision changes only on actual row parameter change;
publication is tied to a successful projected rebuild (0x60 is pending,
0x41 applies it). The existing shared fixed16 sampler evaluates the two
row taps, then its usual nearest/Q4 inverse transform, in the same
main-device ordered RGBX operation; no second device, full CPU raster,
or fallback. The explicit Graph91 bitmap capture reconstructs the same
virtual source as required by script-visible capture semantics.

Twelve generated native VM phases (both RGB/ARGB, width7/11 expansion,
nearest and two-stage bilinear, positive/negative rotation, pivot, clip,
alpha/copy/arithmetic/channel/fade) match independent originally evaluated
41D3D0 virtual byte digests and 42E2D0/419A10 coordinate receipts.
Four of those phases exercise actual selected mip levels 1 and 2 with
odd original 9x7 and 17x13 source allocation, both source formats, native
PAVGB source bytes and shifted wavelength/phase, pivot and sampler scale.
Actual C ABI and ordinary Godot packet compile all twelve; strict
malformed, foreign or out-of-bounds coefficient plans are rejected.
Eight generated actual Graph91 captures compare independently materialized
full images. Full embedded and strict wrapper qualification pass locally.
The existing ordinary Vulkan reference gate is wired but **hosted row
GPU not yet run**. Unknown/wrapped allocation, zero reduced wavelength,
negative amplitude, secondary cache, arbitrary effect and mode6 semantics
are not admitted by this slice. The newly qualified row producer reports
unqualified native coefficients or raster explicitly instead of accepting
a missing output as a successful presentation.

### Held transformed mode5 RGB1 dual source cache

The original 42AB9B routes an identity mode5 with a second bitmap to the
separate plain mode1 branch. A genuine transformed mode5 consumes the
retained cache descriptor at 42B8B6 (and at 42E130 before row deformation),
whose two source generations are checked during configuration/rebuild.
42DF40 forces initial configuration; normal transformed moves retain
the stored cache level and source snapshot while mix is unchanged, and
a changed mix chooses the currently selected mip and rebuilds with
40D1D0. Its RGB1 40D2C0 mixes straight byte lanes using signed Q8 floor,
not mode1's direct premultiplied-to-destination operation. Mix endpoints
are still actual cached source values when transformed.

The native strict host retains two same-format whole source snapshots
at their selected level. On mix-only updates, exact raw revision/region
or retained mip epoch proves unchanged source bytes, avoiding full
source clones/scans, and the existing shared fixed16 shader mixes raw
source texels before optional virtual row interpolation and the original
nearest/Q4 inverse. The native source1-to-ARGB promotion occurs after
these source stages. No blended or transformed CPU raster. Source
replacement refuses the outdated numeric handle; explicit rebind and
owner release retain the native lifetime.

Eight generated BP phases (mix0/1/27/128/255/256 plus two real mixed-row
phases, rotated/nearest/Q4 and clipped raw/mip RGB sources) match
independently evaluated actual original whole-byte 40D2C0 cache digests,
41D3D0 mixed-row digests and native fixed16 receipts. Actual C ABI checks
both ordered retained source IDs and bytes, the ordinary Godot packet
compiles all eight, and shared plan malformed/format/alias controls pass.
Actual native lifecycle exercises source mutation without mix change,
retained selected level across scale change, changed mix/new mip,
same-level unchanged source revisions, stale secondary generation and
explicit rebind/release. The independent full RGBA oracle and ordinary
Vulkan gate are wired but **hosted dual GPU not yet run**.

Do not conflate this with ARGB2's 40D4A0. The actual original uses packed
SSE RCPPS and truncates the Q7 coefficient, not the portable rational
or equal-alpha shortcut; hidden RGB may survive even zero total alpha.
450 generated actual original controls found 60 differences against
the old ARGB cache approximation; 655,360 alpha/mix samples show the
emulated original and a physical AMD reciprocal diverge on some
coefficients while alpha is exact. The transformed ARGB cache is
therefore explicitly unqualified in strict host rendering, not silently
reinterpreted or advertised as cross-CPU exact. A source-native named
reciprocal reference and actual Windows original-profile verification
remain required. The identity mode1 route, arbitrary auxiliary/filter,
mode6 and other effect/target families remain distinct.

### Held native Sprite mode3 retained masking

The original mode3 dispatch 42B54E keeps two distinct branches. Raw
0/1/0x20 without a further effect uses 419090 (RGB1 419110, ARGB2 419300):
signed wrapped DWORD coverage with shift masked to five bits, clamp
0..256, source1 coverage/2 or source2 alpha-times-coverage/512, followed
by the authoritative native transparency and signed Q12 RGBX composite.
For other source-qualified selectors it samples the 419500 format2
intermediate: shift clamped to six, clamp coverage to 255, multiply
source2 alpha by coverage / 256. Threshold zero clears all four bytes;
positive thresholds retain hidden RGB even when the resulting alpha is
zero. At threshold 256 the actual dispatcher enters the plain bitmap
route, not the masked intermediate.

600 independently evaluated original intermediate cases and 3,000
direct cases agreed exactly on generated RGB1/ARGB2, threshold/shift
boundaries, odd widths, per-pixel alpha and native transparency. No
commercial source textures or captures are included. Graph90:5A
retains a detached format3 mask descriptor at configuration, with its
own normal texture generation. The raw primary stays bound to its
actual resource generation and exact source rectangle. Mask mutation
after configuration does not affect the retained descriptor; primary
allocation replacement invalidates the binding. Progress changes
publish typed mask parameters, not a newly CPU-rasterized faded image.
The one shared RGBX GPU executor directly samples either the precise
Q12 composite or virtual format2 intermediate before the final
source-qualified bitmap operation; ordinary CPU display fallback is
not used. Explicit script-visible Graph91 capture uses the corresponding
integer operation on demand.

Twenty-two genuine authored BP frames (including direct wrapped shifts,
clipping, threshold zero hidden-RGB clear vs positive retain via channel
extraction, alpha extraction, threshold-256 plain routing and native
parameter-256 additive endpoint) pass native C ABI source-packet and
Graph91 full byte checks. All 22 actual
VM plans compile through the shared Godot renderer, with strict
descriptor and invalid-source controls. Local full embedded library
1256 tests plus 3 host integration tests passed. **Actual ordinary
Vulkan comparison of all twenty-two full frames remains an official hosted
gate**, not local GPU or phone evidence. Combined auxiliary/filter
mode3, child-surface destination semantics and other unqualified
sources remain explicitly unsupported.

### Held native Sprite mode4 vector sampling

Source dispatch 42B65B -> 414900 flag1 -> 414970 uses a same-format
RGB1/ARGB2 intermediate, then the original raw1 RGBX blitter with an
independent native mask/multiplier parameter. It is **not** a nearest
modulo-wrap raster. The native vector input is signed XY/unsigned phase;
multiply each axis by its signed wave sample, signed shift for the
integer source position, low-word Q4 for each bilinear stage. When
native flag zero is active, valid flat-allocation neighboring addresses
may cross a row but addresses outside the complete original allocation
are zero. Flag one instead clips each X/Y tap. The full and clipped
source descriptors have distinct roles. Generated original arithmetic
controls verified 400 complete allocations and 480 varied clipped
descriptors, odd/extreme sizes, both source formats and both flags.

The mode4 strict host route retains the actual raw primary source plus
an owned packed XY/phase texture and the separately owned wave descriptor.
A genuine vector mutation changes only the map receipt. The original
Sprite owns its wave allocation (42C960); actual configure and SetAlpha/
wave-window refill (42D4A2) update it. A global wave-table redefinition
alone does not change the private descriptor. Wave-only changes retain
the exact same map revision; source allocation generation must remain
current. Input data is not a CPU-deformed image. Source mutation/flag
changes before explicit Graph91 capture are resolved in the same VM
step. The existing shared RGBX GPU executor samples the original Q4
virtual intermediate in-place before the final raw1 destination blend.
An explicit script-visible Graph91 capture may materialize requested
integer pixels; no ordinary display-frame CPU fallback is introduced.

Twelve genuine authored VM phases pass exact Graph91 RGBA and C ABI
source/map/wave bytes, Godot typed packet/plan compilation and malformed
owner/extent/parameter negatives. The local full embedded library 1255
plus 3 host integration tests, wrapper Clippy and native bridge passed.
**Actual ordinary Vulkan full comparison of all 12 generated frames
remains an official required gate, not local hardware or phone proof.**
Arbitrary auxiliary effects, private destination surface
compositing and unsupported source/phase contexts remain separate.

### Held native Sprite mode1 direct and retained RGB1 cache

Original dispatch 42AEF9 selects 40CE20 for an unfiltered direct main
RGBX draw with raw 0/1/0x20. That wrapper accepts two format2 sources;
format1 or mixed-format inputs return without changing the destination.
Raw zero supplies parameter zero even if the object parameter is 256.
The accepted two-ARGB route premultiplies both native sources, mixes
their premultiplied bytes and alpha using signed integer arithmetic,
then composes directly against RGBX. It is not a generic crossfade.
120 independently evaluated original cases matched exact synthetic
display RGB bytes, including the format-refusal no-op.

Other qualified raw operations select the 40D1D0 RGB1 cache route:
A+((B-A)*mix)>>8 per channel for equal format1 inputs. 140 original
synthetic controls agreed on every byte, including odd widths and both
mix endpoints. The source1 cache is virtual in the existing shared GPU
executor before exact integer final composition, not CPU prebaked.
The actual configure operation retains both resource generations;
source mutations refresh the respective receipt, while reallocation
invalidates a stale binding. Ordinary and explicit Graph91 capture keep
owner and hit identity distinct even when two Sprites share the same
primary source and use different secondaries/mix values.

Sixteen genuine authored VM phases pass Graph91 full bytes, native ABI
packet validation (including the real direct-format no-op), and typed
Godot plan compilation. Controls include native parameter endpoints,
RGB1 cache with raw F0, additive, C1 and FF, transparent intermediate
and same-primary independent owners. The final local embedded test
suite passed 1256 library plus 3 host integration tests, strict wrapper
Clippy and actual native bridge. **Actual full ordinary Vulkan
comparison of all 16 remains required.** The separate ARGB2 cache
reciprocal kernel is hardware-profile dependent; mixed non-direct
formats, auxiliary/filter variants and unknown source geometry remain
explicitly unqualified. No ordinary CPU fallback is introduced.

### Held native BackRPL direct vector target

BackRPL's draw 424210 -> 414900 passes the original full source, a
twice-clipped source descriptor, and the destination-clipped format6
map. The initial source rectangle is translated by the native source
position; 409C00 leaves its descriptor unchanged on an empty clip.
A later clip uses the actual destination coordinate against that
descriptor. The raw full source remains the boundary for every tap.
The map may exceed the screen extent. Caller property 255 only selects
nearest or Q4; native nearest rounds via high16 plus bit15 in **both**
flat-address and XY-bound modes. This is a direct same-format write,
not the Sprite mode4 intermediate plus raw1 alpha blend.

800 independently generated original descriptor/kernel cases agreed on
all bytes: both flags, nearest/Q4, odd/extreme dimensions, shifted
source, clipped vector and destination, and the mismatched-format
low-level no-op. That no-op is not an admitted main-display
configuration: original primary setter 423EC0 -> 424100 requires the
actual target's format, so ordinary RGBX only accepts format1. A
rejected primary does not replace the old valid source generation.

Configure/alpha-wave setter owns its wave allocation; source-position
423E80 and filter 424130 never refill it. Global wave redefinition alone
does not change the retained private waves. Map mutation renews only
the packed map receipt. Source mutation follows the bound resource;
reallocation invalidates it, and the native background failure/active
gate clears black while draw-disabled remains distinct. The existing
shared RGBX executor directly reads the three owned input textures
(raw primary, packed map and waves), with literal RGBX copy and the
original signed nearest/Q4 sampling. No CPU scene raster is submitted.

Eight actual native authored phases pass the small Graph91 independent
pixel reference, ordinary 800x600 VM native C ABI source/map/wave and
Godot typed packet checks. Follow-up descriptor polling initially
requested an unnecessary repeated frame; the corrected actual 17-step
run has exactly eight dirty frames (every authored change once, all
intervening waits quiet). Strict plan checks include the actual second
descriptor clip, oversized/foreign map, translation/filter/format and
target-geometry negatives. Local full library 1257 tests plus 3 host
integration tests, wrapper Clippy and native bridge passed. **Actual
ordinary Vulkan full-frame comparison remains required.** Nonzero-origin
or larger-than-display explicit Graph91 capture geometry and other
background/private-target effects remain separate rather than guessed.

### Held native BackD frame table

The actual Graph90:44 pointer table copies 2..32 native bitmap handles
and their generations. Original Draw 421F60 uses the unsigned current
alpha parameter as a table index, validates **only the selected
allocation** generation, clips its descriptor, then calls literal
raw128/p0. A stale unselected entry does not affect the live selected
frame. Initial configuration 4215B0 validates each bitmap's exact
screen extent and native format; the main RGBX route rejects ARGB2 and
nonmatching sizes rather than inventing an alpha composite.

The strict host uses the selected raw immutable texture and existing
shared opaque-copy route, not the previous materialized full background
image. Invalid selected/out-of-range or inactive draw clears black;
draw-disabled shows the underlying ordinary Sprite. Reconfiguring the
pointer table acquires the current generations. Source mutation with the
same generation resolves the new raw source bytes. Explicit Graph91
capture copies the actual selected image on demand.

Small authored Graph91 controls pass all full pixels and format/size
refusal. An authored BP program actually passes a native pointer to its
three-frame table, and the 800x600 normal native C ABI and typed Godot
packet run 18 VM steps with eight dirty frames. The replacement of an
unselected allocation is an actual quiet wait; stale selected and
out-of-range frames clear the lower Sprite, draw suppression preserves
it, and the new bound generation succeeds. Local full 1258 library
plus 3 host integration tests, bridge, wrapper Clippy and plan contracts
are green. **Actual ordinary Vulkan full pixels remain required.**

### Held native BackGRD horizontal effect

The native draw path uses its mode-dependent effective integer parameter,
then clips the source descriptor. Parameter zero is a literal RGBX copy.
For nonzero values the horizontal radius is min(p,255); each unsigned
eight-bit tap truncates its low bit, the bounded sum is multiplied by the
original unsigned Q16 reciprocal (131072 / (2r+1) + 2), then high16 and
saturation. Mode zero pads outside the clipped descriptor with zero; mode
one clamps to its edges, not the full allocation. 1,200 independent
generated original descriptor cases matched all bytes; the former
portable blur differed in 827. The native configuration requires exact
screen size and format1; malformed parameters/foreign destinations are
not admitted merely because the arithmetic exists.

The retained source and effective parameter are emitted through the
existing shared image executor, with one owned dispatch and no CPU
full-frame intermediate. Each invocation initializes a bounded sum then
advances through up to 64 contiguous row pixels by subtracting and adding
one tap. Level zero takes the existing opaque-copy path. Shared GLSL
compiled successfully; the original sliding arithmetic and clipping are
also implemented for explicit Graph91 capture, not a fallback presenter.
Other unaudited uses of the portable blur are intentionally unchanged.

48 authored full-pixel Graph91 controls cover both edge modes,
p0/1/31/32/63/64/127/128/255/256 and blend-dependent effective parameter,
odd and 64-pixel-crossing widths, and format/stale-source refusals.
The actual ordinary 800x600 authored VM has 14 dirty images in 29 ticks,
with exactly current raw source receipts and no duplicate idle frames.
Source property/multiplier updates refresh in the same native step.
C ABI and Godot packet/plan checks, full 1259 library and 3 host
integration tests, native bridge and wrapper Clippy passed locally.
The existing hosted Vulkan job adds four independent Stage2/Stage3
unsigned-Q16 clipped-edge cases and fourteen ordinary full RGBA reference
frames. **Actual hosted hardware acceptance remains required.** Other
private target layouts and unbounded native parameter flags remain
separately unqualified.

### Held native BackMsc two-role mosaic target

Actual Graph90:4A accepts styles 0 and 1 via the original configure
setter; the older metadata incorrectly declared style zero only.
The checked primary and optional linked secondary each retain their
own allocation generation. Stale secondary skips only that pass;
stale primary or inactive target clears black; draw-disabled exposes the
lower object. Link zero ignores the secondary; link one writes the
secondary with level 256-p (or literal black/white sentinel), then
primary with level p and destination-retention weight p. The effective
parameter comes from the mode-specific native GetMaskAlpha.

2,472 independent generated original kernel cases agreed exactly on
all bytes. Style zero repeats the descriptor-local block's top-left
texel. Style one performs a two-stage native Q16 reciprocal average:
each row uses unsigned 16-bit sum, coefficient
min(65535, floor(65536/n)+1), and ((sum+1)*coefficient+1)>>16;
the vertical step first saturates the row-total to signed 32767.
An intermediate 256 is preserved through interpolation before the final
byte saturation. Nonzero block uses signed Q8 destination mix;
level zero invokes the separate literal-copy/Q7 route. Weight256 is
a true no-op. Native nonzero clipping starts at the full source
descriptor local origin; level-zero copy with insufficient destination
extent and unqualified nonzero capture origin remain explicit refusals.

The shared resident executor issues one dispatch per genuine source
role and one invocation per disjoint block. Each actual source texel
is sampled at most once for the block accumulation; each output pixel
is written once. No full-frame CPU pre-bake or extra GPU device/image.
The exact Graph91 capture helper is explicit source materialization,
not an ordinary fallback. Standalone legacy style1 is still explicitly
unqualified rather than silently rendering its former style0 image.

Actual ordinary authored run: 42 VM ticks, 20 dirty images (both
styles, two retained roles, same-key alias, sentinels, p endpoints,
stale secondary vs primary, inactive/draw-disabled and new generation).
Before the same-step shared selected-source refresh, secondary release
appeared one tick late and primary release generated a duplicate;
corrected receipts at the same actual VM boundary and unlinked
replacement is quiet. Native C ABI verifies only raw owned source
bytes and exact kernel roles; actual Godot packet/plan accepts all
20. Small Graph91 full pixels and high 257x257 signed-saturation/
intermediate-256 cases pass; new independent analytic tile oracle
produces 20 full 800x600 RGBA references and five additional actual
Vulkan Stage2/3 checks. Local full library 1261 + 3 host integrations,
native bridge, wrapper Clippy, strict plan and GLSL compile passed.
**Actual official GPU validation remains required.** Arbitrary
private-target layout/origin and other native effects remain distinct.

Mode6's original projective kernel 42BBB4 -> 4103A0 uses packed RCPPS,
a Newton step, four-lane accumulated floating-point coordinates and Q15
weights. The existing portable implementation explicitly substitutes an
exact reciprocal and sequential scalar accumulation. It cannot be
advertised as the exact original cross-CPU renderer. A named original
reciprocal/rounding profile and source-qualified span/edge proof are
required before admitting that route, rather than silently treating
generic affine or exact division as equivalent.

Remaining final-presentation matrix work is not “one missing selector”.
Keep source-qualified modes distinct across:

- Mode-0 plain, mode-1 direct/cached source transition, scaled/rotated mode2,
  mode3 mask and mode4 vector variants beyond the exact main-display subsets above, mode5/6 projected quad and native clip/sampling;
  direct and cache conditions, integer effective parameters and source formats.
- BackB direct current display source producer now qualified; clip/target
  history and stock fidelity still open. BackN literal/raw copy plus native
  inactive/stale black fill, BackF unmasked normal pair, sentinel and strict main-display format3 mask now
  qualified in source; actual newest GPU acceptance pending. Other mask, baked
  effect data and target-history behavior remain separate.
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

### Held native BackDST signed displacement target

`Graph90:45` transfers the qualified screen-sized format1 source and selected
format4 displacement map(s) into the existing main-device resident executor,
not a CPU-baked frame. Map channels are two signed little-endian 16-bit words;
the packet retains the exact independent allocation/revision. Both configured
map allocation generations must remain current even at either dual endpoint.
The unused endpoint map's *content* can change without a new frame; a stale
required allocation instead produces the original black inactive background.

Source-backed dispatch distinguishes: no-map p0 literal copy; single map
weighted nearest (round before signed shift); full endpoint Q4 bilinear;
partial single-map Q3-to-Q4 bilinear; and signed packed dual-map partial
nearest/bilinear, including wrapped differences and nearest rounding. Dual
p0/p256 select one full map rather than applying the partial kernel. Source,
map and destination are clipped together, and every out-of-descriptor tap is
zero rather than reading the un-clipped allocation. Graph91 explicit capture
uses these same semantics, without making the ordinary resident display CPU.

The native `Graph91:10` zoom producer now uses unsigned wrapped accumulation
and the actual low-word write rather than saturating signed displacement.
Blank/cleared/copied exact maps retain their qualification; legacy unresolved
map generators `Graph91:11..17` cannot silently become a qualified BackDST
sampled source. Original source arithmetic was checked with independent
synthetic descriptors (4275 displacement cells/cases in the five kernels,
1200 padded/wrapping zoom maps), with no protected game pixels or assets
included in the fixtures.

Local actual native VM: 37 steps/17 dirty packets with complete raw source
and map word verification, quiet unselected mutation, fresh selected
revision, stale required map and inactive background. Script-visible actual
Graph91 capture: 72 exact full small images over single/dual × nearest/Q4 ×
parameter endpoints/middle × three clipped origins. Strict typed plan admission
rejects aliased source-as-map, malformed/foreign map declarations, unknown
producer, invalid levels and dual endpoint dispatch. The next **hosted**
ordinary Vulkan gate requires all 17 independently authored 800×600 RGBA
frames, zero CPU submissions, prior matrices unchanged; the independent
main-device Stage2/Stage3 matrix additionally requires five new signed/clip/
dual cases. Headless plan checks are not pixels or device acceptance.


### Held native BackSTR / BackRTT direct affine targets

The real `Graph90:48` stretch and `Graph90:49` rotate subclasses retain
an allocation-generation-checked source. The ordinary display uses the true
screen-target descriptor, but the original Graph91 capture callback has its
own actual target dimensions and ignores capture X/Y translation for these
subclasses. The shared inverse fixed16 compiler now receives that descriptor
rather than rasterizing a screen bitmap first or reusing Sprite ARGB coverage.

BackSTR uses the destination extent in its `0x10004` scale numerator,
mode-specific effective parameter and source rectangle interpolation. The
integer half-rectangle and shrink offset are formed before the inverse
transform; native bilinear is signed two-stage Q4, not portable Q7. BackRTT
uses distinct nearest rounding, true target/source centers, original
rotation increments and signed animated scale arithmetic. Both use the
existing retained source/cache/batch and the existing direct RGB1 copy
router, including zero RGB outside the source; no new shader/device or
full-frame CPU intermediary. Valid nonmatching source format is a true
no-draw, while stale required allocation or inactive background is black.
Undefined target animation without a qualified destination property and
out-of-range signed shader arithmetic remain explicit refusals, not generic
UV sampling.

Independent original synthetic source evidence: 500 complete BackSTR Q4
images, 12,000 exact inverse-start receipts, 600 complete BackRTT nearest
images and 1200 animated-scale receipts. The authored ordinary native VM
uses a 9×7 source on an 800×600 display: 32 steps/16 dirty packets, ten unique
original-derived exact fixed16 coefficient receipts, different formats,
valid mismatch/no-draw versus stale/inactive black, and actual source bytes.
Graph91 tests 48 complete images (eight transform states × three destination
sizes × two different capture origins). The typed shared shader route accepts
only exact full-target direct RGB1, not Sprite/row/mix aliases. New hosted
ordinary Vulkan gate requires all 16 complete independent RGBA frames with
zero CPU submissions and the separate independent two-case main-device
Stage2/Stage3 nearest/Q4 comparison, with all prior matrices intact. Local
headless plan/native tests do not establish hosted pixels or handset behavior.


### Held native BackS full four-quadrant source roles

The native `Graph90:42` callback checks every configured allocation generation
before any draw, even a quadrant wholly outside the current display. Inactive
or stale required sources clear actual target black; draw-disabled does not.
Each role is a full screen-sized source rectangle at its own quadrant's
translated seam position. Only the actual target rectangle performs clipping.
The former screen-pre-cropped layers lost valid pixels in larger/translated
Graph91 captures. Strict resident presentation now keeps generation-bound
full roles, resolves live source mutation at the same frame boundary, and
removes only fully invisible ordinary target draws. Multiple roles may share
one immutable texture without losing role geometry or duplicating its bytes.
The existing exact 1:1 RGB1 copy route handles the clipped ordinary GPU
frames; no additional shader or composed CPU bitmap is introduced.

Original scalar callback verification with a synthetic resource registry:
1000 independently generated small padded full pixel images at random
positive/negative capture clips and seam endpoints. Actual Graph91: 20 full
capture images including offscreen portions plus same-texture alias/mutation,
and each of all four stale required generation controls. Actual ordinary VM:
20 steps/10 dirty packets, raw full source bytes, endpoint invisible source
exclusion, alias role packet reuse, mutation, stale/inactive versus disabled.
The separate hosted actual Vulkan gate requires 10 full independent 800×600
RGBA frames with zero CPU submissions, retaining prior matrix cases. Local
native/plan evidence is not hosted readback or handset acceptance.


### Held native BackML ordered raw layer plans

BackML owns eight configure-time bitmap generations at one background
priority. Its replacing base, direct RGB1 interpolation (raw 0/1/20), and
non-direct bitmap selector on a same-format temporary are distinct native
operations. The strict resident path now evaluates the raw roles in order,
uses the existing fixed16 source sampler and exact integer blend executor,
and does not construct/upload a full-screen CPU composite. A missing or
stale base clears the target before the later independently valid roles.
Aliased role keys remain separate ordered receipts. Format1 nearest sampling
preserves the original direct-only out-of-range odd-row tail: the odd last
pixel is literal zero, while the paired outside pixels blend from zero.
Q4 interpolation has no nearest-only tail shortcut.

The ordinary frame scheduler compares the evaluated raw layer receipts,
source generations and immutable texture revisions, rather than the stable
owner marker or newly rendered pixels. Actual generated normal VM initially
submitted only its first image despite changed roles; the corrected route
submits all fifteen actual changed states at ticks 1,3,…29 and leaves the
intervening steps quiet. Source-content mutation and replacement are not
conflated; a reconfigured same source may be shared by two roles.

Explicit Graph91 capture recomputes the original translated Q16 origin for
the actual target, and materializes the requested script-visible pixels
only. Source-qualified native original synthetic callback evaluation covers
the replacing base, ordered direct/intermediate arithmetic and the odd
nearest tail. Actual generated Graph91 comparisons cover 47 complete
RGB1 captures (three target geometries, direct/temporary operation families
and distinct Q4 controls). Native C ABI ordinary fixture: 31 steps / 15
IR submissions, raw source extents/bytes and independent generations.
Hosted gates require 15 actual ordinary 800×600 exact full RGBA GPU frames,
and four separate true odd-width resident GPU direct/Q4/ordered temporary
cases with stage2 and stage3 strict byte equality. Local typed source/plan
evidence does not establish hosted GPU or handset parity.

This is not complete BackML. Format2 layers, signed/negative scale edge
semantics and remaining unqualified selectors are refused in the strict
path. In particular the independently recovered newer original RGB1
overlay8/9 computes a Q8 interpolation of an unclamped high branch
different from the separate published Q7 bitmap-domain implementation.
No generic substitution or title-specific compatibility fallback is allowed.
Complete each native ABI/format variant with an explicit source-qualified
model and corresponding actual ordinary GPU evidence.

### Held BackML direct ARGB source qualification

The next independent BackML slice supports only source2 raw 0/1/20
direct layers onto the actual RGBX target, not replacing/mismatched
source2 base or virtual temporary selector families. Native 419900 admits
a completely covered integral identity crop (full-turn rotation is an
identity; a fractional anchor or pivot alone still disqualifies the fast
path). For the original full-crop p0 path, a pair copies only if both
source alphas are at least 254; a qualifying odd last pixel copies itself.
Mixed-alpha pairs are genuine no-ops. For positive p, the fully covered
path uses Q7 alpha weight with coverage 256-p. The transformed nearest/Q4
direct path instead uses its established original scaled LUT, with
alpha254/255 mapped to weight 128 before coverage; this is not the fast
pair shortcut. Both are typed, source-bounded shared GPU receipts and never
materialize a full CPU source raster.

Original source evidence: 700 complete synthetic transformed direct
callback images exact; 700 fully covered native images exact on RGB lanes
after recovering the p0 pair/no-op branch. Original hidden RGBX fourth
byte differs on 52 full-copy images (pair payload copied; odd copied tail
clears its fourth byte), so the opaque presentation/normalized Graph91
capture is explicitly not claimed as a raw format1 buffer match. Separate
actual authored Graph91 full normalized captures: 36 full-crop pairs and
8 scaled nearest/Q4 states, including endpoint/no-op and mixed alpha.
Actual BURIKO C ABI ordinary fixture: 27 steps / 13 strict typed plans,
correct source1/source2 texture bytes, generation invalidation, full-turn
identity and a nearby genuine non-identity scale; same shared source
packet and no CPU submission. Independent hosted requires thirteen
ordinary 800×600 frames and four separate odd-width resident ARGB cases,
all full RGBA presentation bytes exact. Local stages do not claim hosted
GPU, commercial title or handset acceptance.

The source2 replacing base and temporary modes remain explicit
unsupported in this direct slice; their format-mismatch clear/no-op
predicates and version-specific final bitmap routing are separate work.

### Held BackML 1.656.2 version-qualified temporary and mismatched base

A BackML layer's non-direct transform samples into a **same-format virtual
bitmap**, followed by the version-dependent native bitmap router into
RGBX. This is neither the generic display selector nor a CPU-composed
background. The ordinary host selects the new receipt only through the
existing bounded PE version parser when both Engine **1.656.2** and
Compatibility **1.72** are exact; the qualifier survives independently
selected BP API fallback. No title-name or filename inference, no new
legacy-global kernel replacement. Absent/adjacent/conflicting version
evidence leaves the new modes unsupported.

The normalized opaque target behavior for this qualified domain is:

| Selector | Source1 virtual RGB | Source2 virtual ARGB |
| --- | --- | --- |
| 2,3 / 21,22 | Q8 add; subtract no-op | Q7 alpha-weighted add/subtract; effective p256 is no-op |
| 4 / 23 | Signed Q16 multiplicative delta | Q7 alpha-weighted multiply |
| 6 / 24 | Q8 screen | Alpha-product Q8 before the screen operation (not display Q7) |
| 7 / 25 | No-op | Q8 alpha cutout |
| 8,9 / 26,27 | Unclamped overlay/hard-light intermediate, signed Q8 interpolation | Same native intermediate, signed Q12 alpha-product interpolation |
| 5,C0,C1 | RGB black/white fades with integer shift after the sum | C0 p0 mismatched copy clears, positive p no-op; C1 no-op |
| 40,41 | Nonzero RGB conditional clear / clear | Native alpha conditional clear / clear |
| 80,F0 | Copy; F0 positive p signed Q7 raw-channel mix | Mismatched copy clears; F0 p0 clears, positive p raw Q7 mix, p256 no-op |
| FF | B/G/R channel isolation; p>=4 RGB copy | B/G/R/alpha channel isolation; p>=4 opaque pair or odd-tail copy |

Aliases first invert the authoritative native integer parameter. RGB1 FF
p3 extracts unused hidden source payload, not normalized RGBX alpha; it
remains explicitly unsupported. The versioned shader reads the existing
same-device raw fixed16 source (nearest or sequential Q4), applies the
bounded integer operation to the existing resident target in chain order,
and does not allocate/upload a temporary raster. Older display and
portable-source kernels retain their separately scoped semantics.

Source2 replacing base mismatch has three distinct outcomes: an outer
integral zero-rotation **screen**-cover branch clears before the native
format-restricted blit; otherwise a completely covered inner identity
crop with p0 clears; all other valid source2 base mismatch leaves the
lower background untouched. Missing/inactive/stale base still black.
The explicit base-clear bit and immutable ordered source revisions
participate in retained scene identity, so quiet no-ops do not submit a
fake frame or drop a lower owner's pixels.

Independent original callbacks over wholly synthetic images reproduce
11,000 complete images per source format (22 temporary selector
families; RGB1 hidden p3 excluded), plus 3,000 source2 base predicate
cases. A distinct actual Graph91 test compares all 2,370 full normalized
RGBA captures (both formats, endpoints, nearest/Q4, translated odd
extents) to original callback-derived per-selector synthetic digests.
Raw format1 fourth-byte copy payload equality is deliberately not
claimed. An explicit unbounded scene capture also proves both lower-owner
outcomes and the smaller inner crop; the existing priority-bounded
Graph91:05 background-first order is a separate capture contract and is
not altered or claimed equivalent to ordinary chain order here.
The authored data-only PE resource/ordinary BP fixture verifies
35 strict typed plans with both formats and five observable base
clear/no-op/stale states; negative metadata controls keep the older
profile fail-closed. Hosted acceptance requires the same 35 full
800×600 ordinary Vulkan frames plus 13 independent 9×3 resident
cases, zero differing bytes, no CPU presentation, no threshold
relaxation. Local evidence is not an actual hosted GPU or handset pass.

### Held Sprite mode6 native projective intermediate (explicit AMD profile)

The initial implementation and references in this subsection are historical. The later direct/temporary source correction below retains the actual scanline and profile evidence, but replaces the single-intermediate recurrence/final-render model.

The 1.656.2 / Compatibility 1.72 source path now carries raw retained
RGB1 / ARGB2 source bytes (including the already qualified native selected
mip), not a CPU-rasterized perspective sprite. The source callback uses
binary32 vertex subtraction before widening each scanline slope division,
then a fixed first-span horizontal recurrence, row-local negative-left
rebasing, RCPPS plus a separately rounded Newton step, CVTPS2DQ
round-to-nearest-even and signed Q15 interpolation. Projection weights
are multiplied before their binary32 rounding. Thin and unbounded spans,
unqualified format, source roles, mode, version or nonfinite coordinate
domains refuse before any new presentation.

The reciprocal reference is **AMD EPYC 9V45**, not a universal original
CPU or title-specific heuristic. All 8,388,608 synthetic normalized
mantissas were measured directly; the resulting 4096-entry numeric
calibration table is an explicit Rust source array of 4096 unsigned words
(8192 canonical little-endian bytes, SHA-256
`952d8fccecab68b989288fe863e00e6e4c481238bb851e6259148fd87b34dd3d`) and
transported as validated little-endian RGBA8 words. No original executable bytes,
user media, or GPU full-frame CPU raster are embedded. Other CPU
reciprocal profiles and unqualified ARGB dual-cache/secondary, arbitrary
deformation, filter and private target variants remain distinct gaps.
The 1.656.2 version descriptor, actual source generation and role,
extent, row/projection revision and table identity are mandatory.

The shared main RenderingDevice, existing texture cache and
frame-owned transient image table record a bounded per-scanline compute
prepass, then the same existing exact destination-dependent RGBX
composition. All uniforms and the transient attachment are preflighted
before the visible clear; the prepass and final dispatch share the
same batch. The temporary target is retired through that frame's GPU
ownership, with no separate device, serialization or full-frame CPU
copy. Explicit script bitmap capture alone may materialize an
independently exact bounded image. A typed unsupported-raster receipt
preserves the existing terminal unsupported (-2) path rather than
misreporting format admission refusal as an I/O failure.

Independent original scanline callback analysis verified 738 returned
cases byte-exact with 62 thin non-return cases kept refused. A separate
800-case generated projection/span digest verifies 52 degenerate,
641 returned and 107 thin refused cases. The actual authored BP fixture
executes 28 VM ticks / 14 dirty frames; 13 real projective receipts
exercise both formats, all six rotation orders, selected mip, left/right
clipping, heading rebuild, alpha-only retained geometry and in-place
source mutation in the same interpreter step. Before refreshing Mode6
source receipts at the actual post-VM/explicit-capture boundary, this
mutation terminally refused at tick24. The corrected path retains the
row geometry, uses the new actual raw bytes and preserves all prior
12 native plans and full pixel references byte-for-byte. Source
replacement retires the overlay and its row source at the 14th frame;
missing/adjacent engine metadata and different compatibility values
fail explicitly. Actual native C ABI and GDExtension typed packet/plan
checks pass. Independent real AMD SSE instructions and actual offscreen
software Vulkan compute agree on every byte of 13 intermediate images
and all 13 composited full 800x600 RGBA frames; the 14th frame is the
exact authored base after source retirement. This local physical shader
proof is not yet ordinary Godot main-device or handset acceptance.
The existing official normal-launch matrix must compare all 14 full-frame
references, with exact dispatch counts and no CPU submission. The
independent same-device Stage2/Stage3 control additionally exercises
negative-left row-local rebase, both clipping edges and ordered overlap,
without replacing or weakening earlier goldens.

### Held Mode6 shared pre-projection row deformation

The already qualified native 4293A0/418720 pre-projection source cache
produces the same signed Q16 row coefficient table for mode5 and mode6.
The mode6 source geometry uses the actual expanded virtual extent and
integer anchor shift; it samples the retained raw RGB1/ARGB2 source or
native selected mip through this shared Q4 virtual-row descriptor,
then the exact calibrated SSE/Q15 perspective prepass. The RGB1 format
promotion occurs only at the virtual source tap, never outside its
logical extent, while ARGB2 retains the two-stage source alpha. There is
no CPU-prebaked image, second renderer or device. The typed row-table
validator, immutable role and ownership are shared with mode5.

The actual Graph90:60 authored fixture was previously terminal
unsupported at the first tick (frame0). The candidate executes 26 ticks
/ 13 dirty frames with 12 real virtual/projective receipts. All 56
native signed Q16 offsets match independent authored width/phase/
amplitude math, and all 12 complete local intermediate and full
800×600 RGBA frames match independent Q4 then actual SSE/Q15 and
RGBX composition on offscreen Vulkan. The final replacement retires
the raw and both auxiliary roles. The true heading rebuild retains the
row-deformation revision; an alpha-only setter retains both row
receipts. Actual Graph91 captures for both formats match independent
full expected pixels; malformed source alias, row extent, missing role
and signed coefficient bound controls fail closed. Ordinary 13-frame
and two direct Stage2/Stage3 exact hardware controls remain required
in the existing hosted matrix. This separate candidate does not claim
other CPU profiles, arbitrary negative deformation amplitudes,
unqualified dual sources, or handset parity.

### Held Mode6 live RGB1 paired source

The actual 428120/428E70 projected Sprite keeps both generation-qualified
source roles. Unlike Mode5's separately retained configure/mix cache,
Mode6 refreshes both live image-key/revision witnesses before the current
presentation or explicit Graph91 capture. Exact full-size, equal-format
RGB1 level-zero sources are mixed at the sample, using the source-native
signed Q8 delta and the fixed parameter high word when selector3 is active.
The shared signed Q16/Q4 virtual-row receipt can then precede the same AMD
Q12/Q15 projective sampler. Both roles may be the very same immutable
allocation. Actual source identity and extent are validated before recording;
there is no pre-baked CPU mixed frame or independent rendering device.

The original Graph90:5D wrapper discards status9 for unequal source size or
format after common state handling; these are genuine no-new-configure
no-ops, not render-format errors. Same-format ARGB pairs remain explicit unsupported kernels, not
approximated RGB1. The selected RGB1 dual mip case has its own
source-lifetime qualification below. The exact
dual source must be level-zero full extent, both actual live generations,
with effective mix in [0,256]. Other native reciprocal profiles remain
unqualified as before.

A source-authored generated BP runs 24 VM ticks / 12 dirty frames. Eleven
actual paired projective receipts exercise mix0/1/27/128/255/256, retained
geometry during parameter/pixel updates, Q4 row deformation, same-step
secondary fill, alpha-only update, same-role alias, distinct rebind and
secondary replacement retirement. The preceding row-only implementation
refused the valid initial pair at tick1; actual full native and typed Godot
plan tests now pass with both source roles retained. Independent signed Q8
then Q4 reference and actual AMD SSE instructions agree byte-for-byte with
actual offscreen Vulkan on all eleven intermediate images and full 800×600
RGBA composites. The final stale release is the exact base frame. Further
actual Graph91 whole-image tests exercise endpoints, deformation, immediate
mutation and alias, plus separate size/format mismatch and explicit
unsupported ARGB/mip controls. Two independent clipped physical Vulkan
cases have zero differing bytes. The existing hosted ordinary 12-frame
and direct Stage2/Stage3 two-case gate remains mandatory; this is not a
universal original CPU or real handset parity claim.

### Held Mode6 selected RGB1 dual mip

The native 42AA60/42AB80/42AED0 projected-source pyramid stores independent
levels for both bitmap generations at configuration. Mode6's actual
42A650/Graph90:53 update invalidates a rectangular source region in each
pyramid before reprojection, unlike an ordinary live raw pixel revision or
Mode5's separate configure/mix cache. The shared `ProjectionMipCache` now
has explicit Mode5-cache and Mode6-live selection policies. Level zero
still uses both current raw roles directly; a nonzero selected level
exposes the two existing immutable PAVGB source snapshots, selected by
focal-depth ratio and mip epoch, never a CPU mixed frame. Each reduction
performs rounded vertical then horizontal byte averages with odd edge
repetition; the selected input is mixed at sample time on the same shared
GPU, optionally through the existing Q4 virtual row table, followed by
qualified AMD Q12/Q15 projection.

The actual generated 33×33 paired-source archive executes 30 VM ticks /
15 dirty frames and selects all four retained levels (17/9/5/3 square).
Previously the first selected level terminally refused at tick4. The new
route exposes both configure-time selected sources, preserves their old
bytes after live raw mutations, updates both only at the authored full or
partial Graph90:53 invalidation, covers virtual row deformation, returns
to the current raw sources, aliases one source in both selected roles, and
retires stale owned snapshots on replacement without discarding the
original source generation fence. The two raw-only writes while mip is
selected produce byte-identical visible frames; this is an explicit
retained-pixel proof, not a claim of eliminating their current dirty
submissions. Actual native Graph91 capture, independent per-role full
source bytes and odd-edge/partial-update reference tests pass. All 14
actual projective intermediate and full 800×600 RGBA images match the
independent PAVGB/Q8/Q4 and actual AMD SSE reference on offscreen Vulkan;
the last frame is the exact base after stale retirement. The ordinary
15-frame hosted same-device Vulkan gate remains mandatory. ARGB dual,
unqualified reciprocal profiles and other projected effect/target domains
remain separate gaps.

### Held Mode6 ordered Sprite property11 color filters

The original ARGB2 filter evidence in this subsection is retained. The later direct/temporary correction distinguishes same-format RGB1 filters, actual top/left clip and the original final router; it supersedes the earlier common-intermediate pixel references.

Exact 1.656.2 property11 setter 42F9C0 stores sixteen ordered 12-byte
slots with the entire color DWORD; 42FA60 dispatches 41E760 after
projective sampling. Kinds1–5 are XOR, luma
colorization, constant interpolation, saturating add and subtract:
signed 16-bit low-word/power-of-two and unsigned saturating rules,
not a float overlay. The upper WORD is the full unsigned strength;
kind1 uses the signed strength shift, while kind2 uses an unsigned
strength shift. Kind0 disables its slot. Each subsequent operation
uses the preceding RGBA result. Actual 411590/4118C0 clear fully
transparent pairs and a transparent odd tail, but process both pixels
of a mixed pair. Kind3 color zero uses the distinct 40ECA0
destination-dependent rational composition; after a transformed sample
the source and destination are the same ARGB intermediate. Kind5
411F60 subtracts the high-byte alpha coefficient as well; kind4 masks
that byte. Independent bounded original-function arithmetic matched
45,360/45,360 generated pixels across complete row pairs/odd tails,
hidden RGB, all five kinds, full color and strength boundaries,
in-place/separate and padding. No filter-independent alpha assumption.

The former strict Mode6 path failed the first actual property11 update
at tick2 with unsupported status -2. It now exposes an immutable
2×N coefficient plane (maximum 16 slots) from the existing frame
texture owner; the same bounded shared GPU projective dispatch applies
the slots after source sampling, including native full-width pairs over zero-alpha padding.
No CPU filtered Sprite allocation, second renderer, extra device or
frame upload is introduced. Only actual script-visible Graph91 capture
materializes the same intermediate and filters. Unqualified projection
domains still refuse. Packet validation rejects foreign/aliased
coefficients, malformed dimensions, count, duplicate/out-of-order slots,
or invalid kinds before GPU recording.

Actual generated ordinary BP/PE: 32 native VM ticks, 15 dirty phases
(14 projected, final stale retirement), five kinds and multi-slot order,
strength0/127/128/129/255/256/32768/65535, RGB1 and clipped ARGB2 source
rebind. An identical slot setter at tick24 remains quiet; raw source
bytes and row identity do not change with filter edits. Offscreen
Vulkan compares every intermediate byte and all fifteen full
800×600 RGBA images against independent native-profile hardware
Q15 samples plus independently original-function-validated pair and alpha equations. Three additional
small physical Vulkan controls cover every filter kind, all sixteen
slots with RGB1 dual plus row deformation, and ordered overlapping
clipped sources. The actual same-device Godot ordinary and
independent Stage2/Stage3 hosted gates still must run. Other Sprite
filter modes and offscreen target domains are not thereby qualified.

### Held qualified RGB1/ARGB2 Mode2/Mode5 transformed color filters

The native RGB1 nonidentity Mode2 and Mode5 transforms already produce a
format2 intermediate (41C660/41BDF0/41C410 family). Under the recovered
1.656.2 property11 post-raster path they now retain raw image roles and
apply the same ordered color filter kernel after nearest or Q4 sampling,
before the exact RGBX final router. For projected Mode5 both retained
RGB1 levels may already be mixed via Q8 and virtual row coefficients
via Q4; the filter sees only the resulting sampled pixels. The
existing shared immutable packet validator and one GLSL scalar16
source fragment serve both this and Mode6. Fixed16 evaluates each
clipped pair together and final p0 copy tests the FILTERED peer alpha. No second shader semantics,
renderer, or CPU transformed image is introduced. Script-visible
Graph91 uses the corresponding exact materialized capture only.

Actual 26 VM ticks/12 dirty phases cover nonidentity Mode2 nearest,
rotated/clipped Mode2 Q4, raw Mode5 projection, retained odd 9×7→5×4
RGB1 dual mip and 7×4 virtual row sample, all five filter kinds,
strength boundaries, duplicate slot quiet, disable and stale source
release. Former strict path failed the first property11 tick2.
Identity/plain dispatch and adjacent version
remain explicit unsupported: a changed unqualified slot must advance
the scene stamp to its real refusal, never disappear as an idle frame.
Full native C ABI negative controls, actual strict Godot packet and
independent offscreen Vulkan all twelve complete RGBA images pass;
the actual same-device ordinary Vulkan and three independent
Stage2/Stage3 clipped controls remain required. The dedicated black
fade control promotes alpha239 to254; the old GPU differs in19 lanes,
with five lanes caused by stale peer alpha alone. Corrected exact
shared physical Vulkan differs in zero lanes. Actual source2 transforms
are now separately admitted only on the source-backed branch. Native
42B3C7 (Mode2) and 42B944 (Mode5) skip their 419BF0 direct alpha
optimization whenever any property11 slot is active, invoke 41B280
to a format2 temporary, and then 42FA60 in place. The same typed
source2 descriptor therefore keeps direct_alpha false until all slots
are removed. Actual authored 26 ticks/12 dirty phases verify raw
ARGB2 nearest, clipped transformed Q4, raw projection and retained
odd 9×7→5×4 single ARGB mip with 7×4 row deformation; raw alpha
includes transparent pairs and 1/127/254/255. The ordinary fixture
was old-red at tick2, now all native and strict plans pass; the
shared physical Vulkan shader matches all twelve full 800×600
RGBA images, and 3,435 reference row pixel operations were confirmed
against bounded actual original-function arithmetic. One independent
tiny actual offscreen Vulkan ARGB2 sample/filter/full-target case
also matches. Hosted ordinary and Stage2/Stage3 remain required.
Unqualified ARGB2 dual and plain identity dispatch remain explicit
gaps. Plain dispatch uses
a separate temporary with an out-of-place first slot; RGB1→ARGB2
format mismatch and the black fade with an uninitialized destination
are not admitted. The actual source row proof also cross-checked
6,763 generated ordinary reference pixel operations; revised expected
full-frame hashes reflect the independently recovered math, not a
tolerance relaxation.


### Held deterministic plain ARGB2 Sprite property11

Exact 1.656.2 plain dispatch 42AE6F (including mode2 identity at
42AC07) allocates a separate format2 temporary, then calls 42FA60
with the clipped source as its first input. The first active slot
must initialize all destination pixels. Kinds1/2/4/5, nonzero-color
kind3, and zero-color/zero-strength native copy are deterministic
for same-format ARGB2; subsequent slots are in-place. A first
zero-color/nonzero-strength kind3 reads the newly allocated
destination, and raw RGB1→ARGB2 mismatches the native same-format
kernel. Neither undefined source behavior is replaced with guessed
opaque promotion or black clear.

The typed plain identity receipt preserves the source crop and exact
integer starting coordinate, rejects any transform, auxiliary source,
or invalid first slot, and reuses the existing paired GPU code
without an additional render pass or CPU image. Mode0 source generation
is now retained at actual configuration/rebind (42AC60); same-ID
replacement retires the stale draw until explicit Graph90:57.

Actual authored ordinary 26 ticks/12 dirty phases verify clipped
left/right rows, transparent pairs and odd tails, safe first-slot
copy, source2 mode2 identity, duplicate quiet property, stale
same-ID replacement and explicit rebind. Old actual tick2 returned
-2; new all twelve actual C ABI/typed plans pass, four undefined
format/slot/version controls still refuse. Independent original
arithmetic checked 132 complete first-separate/subsequent in-place
pixel operations, and all twelve full 800×600 frames plus independent
tiny actual Vulkan clipped case match exact RGBA. Hosted ordinary and
Stage2/Stage3 required before release. Raw RGB1 plain first-slot,
first black nonzero-strength, other Sprite mode/selector and private
window target domains remain separate unqualified behavior.

### Native Mode6 direct and temporary callbacks are different

Re-examination of the exact 1.656.2 / Compatibility 1.72 presentation
dispatch supersedes the earlier single-intermediate Mode6 reference.
The earlier hosted passes established that model's implementation,
not equivalence to the two original callbacks. For the qualified
unmasked RGB1/ARGB2 selectors 0/1/20, no active filters selects the
direct 4108E0 / 410C20 path, with each row's own horizontal
binary32 recurrence and clip rebase. RGB1 records whether any source
tap is valid; valid RGB is composed using the native Q8 destination
parameter. ARGB2 uses full sampled alpha: Q15 coefficient
`(alpha * (256-p)) >> 1`. This is neither the generic Q7 final
selector nor the pair fast-copy rule.

The active-filter branch creates the same-format clipped temporary
(4104F0), preserves raw RGBA including hidden RGB/alpha, uses the
first visible raw row's recurrence and each row's own negative-left
clip rebase, then applies the ordered format-specific filters before
the actual current 40B6B0 final router. RGB1 RGB filter math is
distinct from ARGB2 pair/odd-tail gating; nonzero RGB1 black fade
clears its hidden alpha. RGB1 final p0 is literal RGB; ARGB2 final
p0 uses the current global alpha table saturating both 254 and 255
to full copy, independent of its neighbour. Partial parameters use
the proven current Q7 rules. Empty spans are a true no-op. No
unqualified selector, version, profile or source-role fallback has
been added.

All data remains resident on the one shared GPU: bounded clipped
prepass, immutable raw source/row/filter generations, typed direct
or temporary receipt, then ordered final RGBX composition in the
same frame. The only CPU materialization is an explicit script
bitmap capture. Independent bounded actual callbacks verified
42,811 direct RGB pixels (980 calls) and 33,961 temporary full raw
pixels (800 calls), including row pitches, clipped recurrence and
both formats. Independent RGB1 filter controls verified 22,365
pixels; separate current final-router source controls establish the
Q7 endpoint behaviour. The required reciprocal profile remains the
explicit calibrated AMD reference, not a universal CPU claim.

All 69 existing authored ordinary Mode6 phases are re-evaluated
through actual native VM receipts and the strict Godot compiler,
with complete independently source-derived physical Vulkan
RGBA references: 52 direct, 12 temporary and five stale/no-op
frames. **35 of 69 prior model-reference frames change**. This is
a source correction, not a tolerance adjustment. The independent
small physical controls additionally verify both clipped direct
and clipped filtered temporary paths (including exact Stage2);
the previous fixed16 references are retained. Hosted main-device
ordinary/full-pixel and independent Stage2/Stage3 gates remain
required for this exact source. ARGB2 paired cache in Mode6,
other source versions, masks/auxiliary modes and private targets
remain separately qualified or explicitly unsupported rather than
silently inheriting this rule.

### Named current ARGB2 paired cache in Mode5 and Mode6

The original 40D1D0 / 40D4A0 same-format ARGB2 source stage is a
separate operator, not the RGB1 Q8 interpolation or any final
display selector. In the exact 1.656.2 / Compatibility 1.72 profile,
wp=(256-mix)*primary_alpha, ws=mix*secondary_alpha, total=wp+ws.
The packed **raw** RCPPS times wp<<7 is converted with truncation,
without the projective Newton refinement. Its low16 coefficient
interpolates RGB from secondary toward primary by signed Q7;
alpha is total>>8. Zero total gives coefficient0 through the original
indefinite conversion, retaining hidden secondary RGB. Endpoints and
equal alpha do not bypass reciprocal rounding. Independent bounded
original callbacks verified 59,624 pixels over 1028 calls. Physical
AMD instruction comparison verified all 16,842,752 alpha/mix cases,
including 767 zero-indefinite cases and 219,021 differences from
rational division. This is the named AMD EPYC9V45 reference, not a
universal CPU promise.

The existing one 4096-entry numeric reciprocal table is reused.
The bounded GLSL and Rust coefficient use exact unsigned integer
round-to-nearest-even emulation of the binary32 product (no device
floating-point controls, 64-bit requirement or extra lookup).
Typed raw two-role and profile receipts retain both immutable source
generations and the exact table revision. Mode5 retains the actual
configure/mix cache; Mode6 refreshes live level0 roles and selected
explicitly maintained mip roles, even when the same primary is
aliased. The shared fixed16 and shared projective sampler apply
the cache before row deformation/sampling. No materialized CPU
mixed texture or separate GPU device. Explicit Graph91 bitmap capture
uses the corresponding exact source math. Different formats,
unqualified version/profile/table or stale role generations refuse.

Actual authored ordinary phases: Mode5 eight (seven visible, one
native no-op), Mode6 raw twelve and four-level odd dual mip fifteen.
All 35 full independent physical Vulkan RGBX images are exact;
all 25 non-stale Mode6 sampled images are independently exact against
the corrected original row-local direct Q15 path and actual measured
AMD SSE. The separate fixed16 final callback retains its qualified Q7
semantics rather than inheriting that direct projective rule. Two
small clipped independent controls verify the raw ARGB mixed source
with row deformation through the actual fixed16 direct-alpha LUT
and projective direct callback. Native C ABI, explicit capture, strict
Godot packet compilation and exact source-derived test reference
reconstruction pass locally. Hosted ordinary full frames and
independent Stage2/Stage3 on the one main device still required.
Other CPU profiles and private/auxiliary/unsupported selector
domains are separate. Active dual/filter combinations require
their own additional ordinary-matrix proof; no full title or
handset claim.

### Current same-format Mode1 ordinary ARGB cache

The exact no-auxiliary current 1.656.2 dispatch 42AFD4→40CE20
remains the unfiltered direct raw0/1/20 two-ARGB path. The other
native selectors enter 42B011→40D1D0, then 42BE64→42FA60 (inactive
property11 slots in this slice) and 42BE80→40B6B0. This uses the
same named raw AMD ARGB Q7 cache, but the *current* exact raw
format2→RGBX callback, not the fixed16 direct LUT or projective Q15
final. The same-format raw cache profile and final raw profile are
distinct typed receipts. Both independent clipped roles, parameter,
generation and actual table revision are retained. One common shader
uses the shared cache math and already qualified current raw branch;
no CPU mixed image is generated by ordinary presentation. Actual
Graph91 bitmap capture alone applies matching source-cache and final
rules. Other native versions, mixed non-direct formats, unknown
geometry and active auxiliary or filter variants still explicitly
refuse rather than infer.

The real authored BP formerly refused at tick2 with unqualified
mode1 selector3. All 27 actual ordinary phases now pass native and
strict Godot packet compilation: 22 non-direct raw selectors,
mix endpoints, left/right/odd-width viewport clips, distinct nearby
RGB1 owner, same-key alias and true current C1 no-op. Complete
independent physical Vulkan output matches all27 800×600 RGBA
images against the actual current bounded native raw callback
and independently measured AMD source-cache coefficients;
26 ARGB +27 RGB dispatches. The explicit Graph91 route independently
matches all27 complete 6×2 RGBX reference images. Adjacent-version,
mixed source format, malformed profile/role/no-op and stale table
revision refuse. Actual main-device ordinary hosted gate remains
required, with exact full bytes and no CPU frame.

## 5. Completion conditions

The next gap is not another diagnostic wrapper: close hosted normal nonzero-delta
pacing for the actual authored archive without changing the VM clock to hide
missing frames. Broaden actual layered/clipped graph coverage, then measure
sustained real-device frame times and touch-to-visible-frame latency. Retain
original-runtime unknowns rather than treating source-plan coverage as stock
parity.

For #51, accept only an independent original-side Ethornell profile
and actual semantic discovery/actions with the shared original-led
comparison interface. The public embedded VM oracle is useful but is not a
Windows original executable. For Android, an ARM64 export/audit and generated
device witness must be followed by an actual handset normal launch including
persisted document provider, native input, visible presentation and isolated
save/quit. No stock compatibility, missing animation, original audio or
handset performance passes are implied by this matrix.


### Current BGI 1.656.2 retained rain and ordinary raw profile

The exact version/Compatibility receipt selects the retained ARGB rain sender,
not texture sprites per drop. The current screen allocation is format2, and
the display object owns its integer position, priority, visibility and raw
selector. C0:42 backdates the independent stage clock and resets the drop list
from the pending configuration; it is not a particle count. Stage advancement
is independent from draw visibility and global C0:4F publication. Native slot
order shares the CRT random stream, preserving three ordered values per spawn;
the 500ms stage reset, unsigned remainder and single current commit deadline
are distinct. The generator overwrites its private ARGB plane in list order
with the original inclusive clipped Q12 line semantics, including the x-major
last-row admission and updated-X Euler rotation. Unqualified singular
projection, angle/volume domain, dimensions and excessive retained work are
explicit errors, not truncated or synthetic draws.

Main RGBX presentation now has two exact source-qualified paths. Unmasked
and binary-masked temporary use the ordinary current-version raw format2→RGBX
receipt (`bgi_16562_argb_to_rgbx`). It is distinct from older plain/affine or
BackML replacing/temporary callbacks. The original global Q7 coefficient
initialization deliberately promotes alpha7 index127 to128: raw0, raw1/20
with p0, raw80 and p0 fade/interpolation, and the FF fallback therefore differ
from mixed-pair 127 weighting. Positive raw1/20 uses its local unsaturated
Q7 table. Current raw screen uses full alpha-product Q8; overlay/hard light
retain the unclamped intermediate and Q12 alpha-product (including alpha1).
C1 ARGB→RGBX is a genuine no-op. The shared GPU ordinary raw receipt also
preserves the other validated integer raw selector branches.

C0:43's format3 mask uses its own screen dimensions and exact bitmap
generation, including integer subrect. A stale descriptor draws nothing.
The direct raw0/1/20 gate has a *different* local Q7 table: any nonzero mask
byte admits the source, alpha7=127 remains 127 and raw0 passes literal p0.
Every other selector first observes the entire selected ARGB word or four
zero bytes. That virtual source is sampled on the same device before the
native raw operation; no pre-blended CPU final frame or new renderer. Source
alpha/hidden RGB, gate zero/one/255, and raw FF fourth-channel extraction are
separate. Normalized RGBX output does not claim hidden target-byte identity.

Evidence is deliberately source/fixture scoped: isolated native clock,
spawn, coefficient, rotation and line tests; 40,000 synthetic full line images
and 1,000 ordered 12-line frames; 4,000 direct and 4,000 intermediate binary
mask images; exact ordinary generated multi-frame retained plane digests;
all 25 selectors × six parameters in both mask states, 300 full synthetic
native→Vulkan comparisons (14 validated native no-ops); all 62 independently generated fixture packets accepted by the actual shared Godot plan compiler and exact same-device Vulkan readback (60 dispatches, two native no-ops). The resident Godot stage2/stage3 oracle is included for CI; handset and actual hosted resident acceptance are distinct. No commercial title material is included.
The current main ordinary RGBX owner is qualified; older rain versions,
unproven private/window targets, near-plane singular/wrapping/budget cases,
particle render families, nonzero effectors, actual commercial runtime
coverage and Android handset acceptance remain separate and unclaimed.

The first source-qualified Rain/raw + BackML/neutral integration additionally
runs the ordinary generated C ABI VM for nine ticks / eight dirty stages.
The six visible retained 64x48 native source planes match independent original
simulation hashes (including continued hidden clock); ordinary binary gate0/255,
raw temporary selector128, stale descriptor retirement and exact rebind/raw2
are compared as full 800x600 resident RGBX. Local physical Vulkan has zero
unequal bytes across all eight independent native-router references, with six
real compute draws and no scene CPU frame. The existing hosted ordinary renderer
and independent 62-case actual Stage2/Stage3 oracle remain required; handset and
other native effects are not inferred from these cases.

### Current private Window capture and retained Particle source

The current native Window-owned plain format2 backing capture preserves
the private bytes, not its separate main-display alpha/selector. The
qualified complete Window extent/member capture also keeps explicitly
attached parent/child/nested ownership; other private target classes,
text/overlay and unknown formats are not inferred. Independent authored
Graph90:83 and source capture controls are distinct from the ordinary
main renderer.

The current Particle source flow keeps C0:05 display-only, and C0:08
publishes the retained native screen plane, with real generation
ownership, clear/retirement, current CVTT coordinate conversions and
priority validation. The admitted main-screen format2-to-RGBX final
draw borrows the same source-qualified current raw operation as Rain,
not a per-particle GPU fallback or a full CPU frame. Explicit Graph91
ordinary RGBX capture uses this same final route. Firefly same- and
mixed-format centered cache, actual selected half-size source, current
integer format2 destination and named AMD alpha-over pair handling
are independently qualified source-side operations. The exact raw
coefficient profile is not universal across CPUs. Later particle world
generator details, other private targets, and other source profiles
remain separately bounded.

The actual same authored retained source/final receipt was rechecked
after the named current target2 alpha correction: four of eight planes
change for alpha254, and 16 full independent final Vulkan comparisons
(14 dispatches, two source-defined no-ops) are exact. The new ordinary
generated native Snow fixture fails the prior strict core at tick5,
then executes 27 ticks /13 dirty frames on this composition. C0:05
preserves the exact retained token, two explicit live commits produce
distinct 7x5 full source patterns (30 paired pixels and five odd tails),
and the final explicit commit retires them. All13 full independent
800x600 normalized RGBA images and 12 exact current raw shader
dispatches match; the remaining C1 is a true no-op. No CPU final frame
or user game assets. Official ordinary hardware and handset acceptance
remain separate.

### Current Mode1 ordered color slots and live source receipts

BGI 1.656.2 property `0x11` changes native Mode1 dispatch: the direct
raw `0/1/0x20` two-ARGB path is only valid without an active color slot.
Actual `42AFE4 -> 42B011/40D1D0 -> 42BE64/42FA60 -> 42BE80/40B6B0`
constructs a clipped **same-format** cache, applies the ordered in-place
color slots, then uses the current format-specific raw final operation.
Here the initializer is the real two-source mixed cache; the separate
plain-mode uninitialized first-slot refusal must not be reused. The
shared GPU obtains both immutable roles, the exact mix, bounded ordered
slots and (ARGB2 only) the already-qualified named reciprocal table;
it never precomposes an ordinary frame on the CPU. RGB1 and ARGB2 slot
semantics, clip-relative pairs/tails, and native no-op rules remain
separate. The source stamp now includes Mode1's live secondary revision,
mix, binding/profile and exact active slots, including a stale profile
revision; equal slot state is quiet and release/replacement retires the
old role. Explicit Graph91 capture uses the same source-domain rules.

Proof: 34 ticks / 16 dirty native plans with the actual ordinary authored
VM, 14 main compute draws and 16 neighboring RGB-cache draws, each exact
800x600 RGBA via compiled shared Vulkan against the independent physical
cache/source arithmetic. The local Godot packet compiler and full
malformed/alias/direct-source contract are separate from the official
main-device ordinary Vulkan gate. User-title/handset parity not implied.

### Current transformed temporaries and filtered dual sources

The current BGI 1.656.2 Sprite transformed temporary is a distinct
format-2 native bitmap even when sampled from format 1. The recovered
42B498 -> 42BE64, 42BAD2 -> 40B6B0 and
42BE80 -> 40B6B0 branches apply the current global alpha lookup to the
completed temporary. The plain current format-2 route reaches the same
raw router (42AED6 -> 42AEE9). At zero parameter, raw 0 and raw 1/0x20
use the native 408550 table: alpha 254 and 255 become coefficient
128 independently of the neighboring pixel. This is distinct from
the original direct transformed callback, the masked local table,
and older/other bitmap domains. The exact-version raw-profile packet
therefore distinguishes a plain or non-direct sampled Sprite from a
direct scaled Sprite, rather than replacing every generic RGBX operation.

The source-derived correction changes exactly six prior fixture images
(the RGB1 fixed16 tick 22; ARGB2 fixed16 ticks 2,4,6; plain ARGB2 ticks 1,2).
Those former exact GPU/model comparisons remain real, but their old
expected pixels are not the newly recovered original renderer behavior.
The old high-alpha odd-width transformed temporary differs by 49 RGB bytes
from the independently evaluated current original router; the corrected
compiled Vulkan output is exact. Every comparison still uses the full
800x600 normalized RGBX image and an exact hash, no tolerance or narrowed
region. Native explicit Graph91 captures independently verify raw p0,
partial opacity and the distinct direct callback.

This also admits the exact current format-2 two-role cache in filtered
Mode5 (11 actual dirty phases, including mixed high-alpha/odd-width
controls), Mode6 live raw (12 phases) and selected retained dual mip
(15 phases). The shader applies ordered color slots after the qualified
source cache/sampling on the same device, with direct vs temporary final
routing preserved. Requalification covers 55 whole images including the
existing eight Mode5 ARGB cache and 36 adjacent fixed16/plain filter
images; another 27 live/selected Mode6 images retain identical native
packets, shader constants and physical pixels. The native and headless
Godot contract proofs are not a claim of hosted or handset acceptance.
Exact pure identity Mode5 dispatch with both roles, private targets,
foreign reciprocal profiles and unqualified branches remain distinct.

### Current Mode5 identity is live Mode0/Mode1, not a projected cache

Original current Draw dispatch 42AB9B..42ABEB selects Mode0 (no
secondary) or Mode1 (a secondary exists) when the applied rotation and
fractional position words are zero, both scales are exact 16.16 identity,
and row deformation is disabled. The current integral-pivot and exact
source-bounds case now exposes the real ordinary live bitmap descriptors,
with the existing direct-ARGB/no-op or same-format temporary/filter
semantics. A retained Mode5 transformation cache is still owned at
configuration and rebuilt by the recovered transformed-branch rules;
changing the live identity mix or source bytes does not overwrite that
retained cache. Exact source generation replacement retires the draw,
and a real rebind establishes fresh ownership. No precombined ordinary
CPU image or new renderer. Fractional/clipping combinations not yet
source-qualified remain explicit refusal.

An independently authored Mode5 BP formerly fails strict step1 (selector1)
and now executes 34 ticks /16 dirty phases, both live RGB1 and ARGB2,
raw direct and ordered property11, clipped neighboring owner, changed
mix/secondary, quiet same-slot and stale generation. Each compiled actual
Godot compute constant and 16 complete physical RGBA images matches the
independently established Mode1 native callback; there is no change to
those reference bytes. Actual native Graph91 includes all16 filter and
27 unfiltered current-ARGB full captures plus retained-transform and
single-source identity lifecycle. Official ordinary Vulkan remains
pending; not commercial-title or handset acceptance.

### Current fractional pivot in the identity dispatch

The original current 42E2D0 geometry callback was independently executed
on 1,000 generated bounded inputs: integral display position, exact
65536 scales, zero angle/deformation, positive and negative fractional
16.16 pivots. It returns the unchanged bitmap width/height and signed
ceil pivot origin in every case. Thus the exact native identity route
does not unnecessarily require an integral pivot; a differing projected
bounds extent remains explicitly unqualified. The original raw128
format2 route is destination-independent premultiplied copy, not the
raw0 source-over rule. Six actual authored native states now exercise
negative and positive near-integer/fractional pivots, all sides clipped,
single ARGB2 and two live RGB1 roles, one truly offscreen. Prior strict
core fails tick1; candidate 12 VM steps /six full exact source-derived
RGBA frames on compiled physical Vulkan, five real compute draws.
Independent Graph91 whole images also pass. No change to previous
ordinary expectations and no CPU final frame; official hosted gate pending.

### Current plain property11 uses the full versioned raw selector router

In 1.656.2 the deterministic format2 first-slot path (42AE6F →
42FA60 → 42BE72) calls the ordinary format2→RGBX 40B6B0 raw
router. It does not restrict this temporary to raw0/1/20. The
existing exact current profile therefore qualifies all 25 known
selectors with their authoritative native parameter, all 16 ordered
filter slots and exact clipped source. The older/foreign profile,
direct scaled alpha, uninitialized first-slot black fade, RGB1
first-slot mismatch and unrelated temporary/transform families retain
their previous refusal. No new shader or software display path is
needed; the current typed shared computation already implements each
family and its independently established integer coefficient rules.

The generated actual Mode0/Mode2 identity/Mode5 identity program
executes 56 VM ticks /26 dirty frames, with every 25 raw selector
actually reaching the strict packet, plus three p256 drawable
endpoints (first retirement, two quiet). Its previous strict core
fails tick1 at raw2. The real native C ABI and Godot compiler now
retain unmodified format2/three-slot descriptors; physical Vulkan
dispatches24 sampled/filter/final operations, and all28 complete
800×600 normalized RGBA references (including C1 no-op and the
three endpoint phases) are exact against independently recovered
filter and original current raw callback output. All28 separately
executed native Graph91 captures are exact. Ordinary main-device
hosted Vulkan verification remains mandatory; not handset or
commercial-title-wide acceptance.

### Current genuinely transformed property11 full raw selector router

The distinct transformed Mode2 (42B42D) and Mode5 (42B993 and
selected-source variants) allocate format2 for source1 or source2,
sample with 41B280, and join the in-place filter/final path at
42BE64 → 42FA60 → 42BE80 → 40B6B0. The original direct
optimization checks raw0/1/20 and an absent slot list only; an
active property11 always takes the temporary path. Thus all 25
known raw selectors are admitted for that exact versioned temporary,
not for an unqualified direct sampler or another profile. The
packet requires the exact current profile even for C1's true no-op
before its early retirement. No new shader needed.

A separate actual authored Mode2/Mode5 program uses scale2/scale1.5,
RGB1 promotion and ARGB2, nearest and Q4, left/right clipping,
and all25 typed raw selectors plus three p256 endpoints. Original
geometry callback 42E2D0 returns exact extents in all six generated
position/scale combinations. Prior strict core fails tick1 raw2;
new 56 VM ticks/26 dirty frames and two quiet ticks. Actual strict
Godot packet compiler records24 real shared compute operations;
all28 full independent source-derived 800×600 normalized RGBA
frames (including C1 and quiet cases) match physical Vulkan, with
all28 separate actual Graph91 captures exact. The ordinary hosted
main-device regression remains mandatory. Perspective Mode6,
Sprite mask/vector active slots and raw fourth-channel provenance
are separately qualified domains, not inferred from this proof.

### Current Mode6 complete qualified RGBX raw-selector routing

The 1.656.2/1.72 Sprite perspective caller chooses the direct callback
only for raw 0/1/20 with an empty property11 table. The remaining
qualified selectors call the temporary path, preserving the source's own
format (1 or 2), then the ordered property11 mutation and same raw router.
The two paths retain their independently established direct row-local
versus temporary first-visible-row perspective recurrence, and the named
AMD reciprocal profile; they are not interchangeable.

For format1 temporary output, the ordinary RGBX final callback preserves
the native RGB arithmetic/mask/channel/copy/fade behavior. For format2
temporary output, the final callback uses the exact current ARGB-to-RGBX
raw profile, including the global Q7 saturation and distinct alpha lanes.
C1 with format1 remains a real white fade; C1 with format2 is a true native
no-op (no GPU prepass or final compute). Raw FF parameter3 on format1 is
not admitted: the original reads the retained fourth byte, whose general
RGB1 provenance has not been established. Other FF channel modes are
independently qualified. Invalid format, absent/foreign version, wrong
direct callback and unsupported property11 entries still fail closed.
No CPU screen, compatibility path, or second renderer is introduced.

The authored ordinary BP now exercises all 25 raw selectors in each of
both source formats, with alternating active/inactive filters, clipping,
actual typed direct/temporary packets and normalized RGBX capture. The
predecessor refused at its first raw2 draw. The new generated sequence has
100 VM ticks, 50 dirty frames, 49 ordered prepass/final pairs and one true
format2 C1 no-op; all 50 normalized 800x600 RGBA frames and the explicit
Graph91 captures match the independently derived current native pixel
reference. The shader is separately exercised using actual compiled GPU
constants. An additional eight clipped/filtered small complete-frame
cases cover arithmetic/fade/hidden source2 channel/F0 and the distinct
source-format C1 behavior; seven prepass/final pairs and one no-op.
The underlying format1 raw callback itself matched 150 complete synthetic
native/Vulkan images (25 selectors x six parameters). Hosted main-device
Stage2/Stage3 and ordinary Vulkan checks remain mandatory. This does not
qualify the original RGBX fourth-byte provenance, unverified reciprocal
CPU profiles, private targets, or commercial title/handset parity.

### Current Sprite mode3 ordered property11 and exact raw final

The actual draw dispatcher 42B5D7 only chooses the direct mask callback
for raw 0/1/20 with no active property11 slots. Otherwise 419500 emits
a format2 temporary (including promotion from source1), then 42FA60
performs the existing ordered in-place integer filters, and 40B6B0
applies the current raw selector. Threshold zero clears all four
temporary bytes before the filters. A positive threshold keeps the
original hidden RGB and clamps the temporary shift and alpha; source1
and source2 remain distinct at that stage. This output is the exact
current format2-to-RGBX raw profile, not the direct Q12 mask and not the
older generic RGBX callback.

The shared executor now retains the original raw bitmap, separately
owned configure-time mask and immutable property11 coefficient records
on the existing device and batch. The final masked/filter pass uses
the existing pair/tail filter arithmetic and current raw selector;
no CPU-produced display texture, alternate renderer, or full-frame
intermediate is introduced. Filter-only and threshold-only changes
alter their actual scene descriptor/receipt, while mask mutation after
configuration does not change the retained detached mask. Native C1
format2 remains a true no-op after validating the complete descriptor.

At threshold >=256 the original 42ABED dispatch collapses to the plain
bitmap branch. The existing independently initialized plain source2
filter route now handles that exact endpoint; the deterministic first
slot rules still apply. Source1 with an active first slot at this
endpoint remains unqualified (format-mismatch initializer), and absent
or foreign current profile is refused. The unfiltered source2 endpoint
uses its exact ordinary raw profile. Explicit Graph91 captures apply
the same actual filter operations and raw output with source-role
provenance.

An independently evaluated original 419500 callback matched 600
complete generated raw ARGB images across both formats, clipped row
pair/tails, thresholds and shift bounds. The actual ordinary BP
sequence exercises all 25 raw selectors in both formats and separate
live threshold, filter, threshold-256 and filter-clear changes: 108 VM
ticks, 54 dirty stages, 52 actual compute passes and two native C1
no-ops. Every complete normalized 800x600 RGBA result and explicit
Graph91 capture matched independently invoked original mask/filter/raw
arithmetic. A separate eight small exact complete-frame tests (seven
dispatches, one true no-op) validate ordered mask/filter source roles
through the existing main-device Stage2/Stage3 oracle. The hosted GPU
gates remain mandatory. No broader legacy/profile/private destination
or commercial title/handset parity is asserted.

### Current Sprite mode4 ignores property11, exact same-format raw1 final

For the exact current 1.656.2/1.72 source, the ordinary mode4 caller
42B65B invokes 414900 with a clipped source/vector descriptor and a
separate complete allocation, always a same-format temporary. It then
jumps to 42B2FE **after** the property11 callback; Graph90:5B configures
raw1. Valid property11 slots are stored but are not sampled or applied
to this current mode. They must not become an extra CPU raster or GPU
filter. Other modes and unknown/older active-slot combinations are not
qualified by this bypass.

For the current format2 temporary the shared vector path uses the
current raw1 ARGB-to-RGBX profile (including exact global p0 alpha254/255
saturation independently of its peer). Format1 retains the already
qualified Q7 RGB interpolation. Both share the original Q16/Q4 vector
sampling, flat-allocation versus XY clipping, exact source/map/wave
ownership and a single same-device compute pass. Explicit script-visible
capture follows the same current callback. Background vector writes
are not admitted by this profile; forged filter inputs, wrong blend
or source format, and unrelated raw domains are refused.

Six hundred actual bounded original clipped 414900 callbacks matched
all complete generated raw sampled images across both source formats,
both clip modes, variable source/clip sizes and signed vectors/waves.
The authored ordinary BP has 32 VM ticks, 14 dirty full frames, two
separate ignored-property-only epochs with no submission, and exact
current raw1 parameters 0/1/27/128/255. The predecessor refused active
property11; with the old generic blend profile isolated separately,
a real mixed-alpha p0 vector frame differed by two bytes. All 14
complete normalized 800x600 RGBA frames match the independent original
sampler and raw callback physically, as do the explicit Graph91 port
captures including both ignored-property controls. Six additional
small full-frame independent current source cases distinguish current
format2 from format1. Mandatory actual ordinary Vulkan and main-device
Stage2/Stage3 remain hosted; private targets, original unused format1
byte and real handset acceptance are not asserted.
### Held current main-target Effector prefix operations

The exact current 1.656.2 RGBX main owner is a full-target, raw-copy
node, with a current display identity, no parent/foreign target, move,
clip, mask, multiplier or warped quad. The ordinary presenter no longer
precomposes its display prefix into a CPU texture. The shared resident
renderer snapshots the actual current color/storage image on its own
RenderingDevice immediately before an ordered target-local operation;
subsequent raster/compute draws remain in the same batch. No separate
renderer/device or scene CPU submission is added. Private/shifted targets,
nonqualified format and mixed destination-reading owners are not admitted.

* Mode1 horizontal 0/1: zero radius is a true no-write identity;
  radius1..256 clamps the native kernel radius at 255, halves every sample
  byte before accumulation and uses the native integer reciprocal/high-word
  rule, with distinct zero-padding/clamped edges. 480 independently generated
  raw images and 40 physical full RGBX images matched. Live radius changes
  invalidate the actual effect stamp even when its old CPU bitmap does not.
* Mode3 affine: signed Q16 start/steps, current native integer centre,
  nearest rounding or two exact Q4 stages. Only worker-partition-invariant
  geometry is admitted; a native stripe may recompute an inequivalent Q16
  start or use its integral fast-copy branch. Generated 2,600 raw image and
  1,300 coefficient checks, plus 40 physical normalized RGBX images, matched
  their native reference. The full-turn integral identity is elided only
  when actually covered. Non-invariant workers/nonlinear unknowns remain
  explicit. Live progress changes use the exact derived coefficient stamp.
* Mode0 displacement: the native constructor receives strength before
  bilinear, not the reverse. Both configured allocation generations must
  remain current even at dual endpoints, and full map dimensions must agree;
  an invalid native pair is a storage-preserving no-write. Maps may exceed
  the target, reading only their top-left target extent. Endpoint reduction
  selects the real map, while an intermediate dual alias still uses the
  two-operand signed word/Q7 arithmetic. Existing packed format4 maps and
  shared displacement kernel are reused; only source-proven map generators
  are admitted. 1,120 independent raw full images/96,177 pixels and 352
  native worker-band cases matched, followed by 66 physical full RGBX
  images/11,968 normalized bytes. Actual VM live selected-map mutation,
  stale unselected allocation, and explicit rebinding remain distinct.
* Mode2 ripple: exact current format6 map has the full target extent and
  its native generation; stale binding is a no-write. The same packed
  signed XY/unsigned phase map and independently retained private wave
  descriptor as BackRPL feed the existing shared direct vector kernel,
  with separate native flat-address and XY-bound flags, high-word nearest
  rounding, and Q4 interpolation. Native constructor resets the private
  wave offset; property256's current arguments are offset then amplitude.
  A global wave-table redefinition alone does not refill the owned window.
  Property255 explicitly sets the independent ripple filter, which remains
  retained across other mode constructors; unestablished filter state is
  not guessed. The exact current compact/extended source wave domain is
  quarter-period0..32 (zero's native default1), unsigned amplitude0..32767,
  attenuation shift0..15 and nonnegative block parameters. A portable
  mathematical quarter-wave Q40 table with source-proven half-boundary
  receipt avoids host libm rounding drift; wider wave domains remain unknown.
  69,206,016 bounded base phase/amplitude pairs, 480 complete native wave
  tables/223,848 words and 967 owned window cases/51,236 words matched.
  Current axis and bounded radial map generation matched 1,280 native
  generated maps/289,717 records. The direct vector kernel matched 880
  independent full native frames/82,729 pixels and 60 actual physical shared
  Vulkan full RGBX images/10,320 normalized bytes. Actual ordinary VM tests
  include extended/compact ownership, live map/clip/filter/refill, stale
  no-write, rebinding, and invalid wave phase/domain refusal.

The combined local source-only peer-compatible VM suite passed 1,277 tests
(19 existing ignored) and 18 ordinary embedded tests. The existing real
C ABI ordinary fixture passed all 15 phases, retaining only the real
source and required map/wave textures, with no extra CPU screen texture.
The exact headless shared plan contract passed. Its existing hosted
main-RD stage2/stage3 gate is extended with 10 horizontal, 6 affine,
8 displacement and 8 ripple complete generated sequences; the local
parser and separate physical Vulkan math are green, but the actual hosted
ordinary main-RD gate and handset/title acceptance remain **not yet
verified**. Stateful mode4 feedback, private targets, other source profiles,
unknown generators and unproven worker/wave domains require separate work;
no full renderer or original-title parity claim is made.


#### Current ordinary Effector mode 4 retained feedback (held, not full capture parity)

1.656.2/Compatibility-qualified ordinary full main RGBX owner only.
The native draw at `425110` reads the existing private feedback bitmap,
then applies source1 interpolation from that prior private source toward
the actual preceding destination with `(256-alpha)>>1`. It copies its
**own output at that display-chain point** back into the private bitmap,
before later draws. Alpha 0 still updates the bitmap; alpha 256 retains
prior RGB. The initial private bitmap is blank. Independent generated
native controls: 2,400 successive full draws (247,620 raw pixels), 720
disjoint horizontal worker partitions, and 240 clipped callback cases.
The existing ordinary scheduler requires a due, dirty scene draw; the
native active Effector refuses a partial ordinary target update. A forced
retained present does not traverse that chain.

The native frame plan now owns a bounded roster of eight native feedback
slots with nonzero monotonically issued configuration/reset lifetimes,
including hidden owners. Fresh qualified draw commands contain only the
owner, exact epoch and integer alpha (no CPU target pixels). Reconfigure
and actual main canvas reallocation reset the lifetime. Hidden/show keeps
the same private state. Release and recreated slot cannot reuse stale
history. The existing shared main GPU command executor uses its sealed
transient image versions: each operation samples the previous private
version, dispatches the existing source1 Q7 kernel against the exact
main attachment, then makes an ordered same-format copy of that result.
The same resident scene transaction publishes new private versions only
after the real scene accepts its target; a refused scene discards its
candidates. On a retained scene token, the exact accepted final image is
copied between the existing resident targets instead of rerunning an
effect. No CPU final frame, second device or fallback renderer.

Local checks: actual authored ordinary BP/C ABI phases (128, 0, 256,
ordered dual owners) fail on the earlier strict core and pass on this
bounded path; 1,278 embedded unit tests plus 19 ordinary generated
entry tests passed, and the headless strict packet/owner contract passed.
Independent native source vs actual compiled shared Vulkan kernel:
60 successive full normalized RGBX images / 14,080 bytes exact, carrying
the previous *actual GPU* result to the next draw. The existing hosted
main-device oracle also contains 13 accepted exact stage2/3 cases,
one actual scene-binding rejection after GPU work, stale retired slot
refusal and altered retained-token refusal. It must still execute in
official CI; local headless compilation is not that proof.

**Still explicitly unresolved:** exact current 1.656.2 native dispatch
tables contain Graph90:04 (retained backbuffer copy) and Graph90:05
(new full-current-display bitmap + priority-bounded actual manager draw),
but Graph91:05 is **absent**. The newer portable Graph91:05 contract can
invoke equivalent clipped mode4 math; independent callback controls
demonstrate 239/240 altered following ordinary histories. Do not confuse
that clipped mathematical qualification with a current native opcode.

The actual current 90:05 route allocates the destination and traverses
the native root/child display chain through the packed unsigned priority.
Its mode4 callback modifies the same private retained feedback; an
included owner is now explicitly refused *before* changing any bitmap
slot. Priority-excluded portable behavior is retained. Actual 90:04
copies the retained backbuffer and must not recompose after mode4 changes.
Even if the object was just released, the last accepted image can still
contain feedback; it too is refused before changing the slot. The typed
host-render refusal is not a guest save or modal error. New tests
demonstrate the previous strict host silently completed both real
ordinary work-bitmap opcodes; now both return a precise unsupported
status without attempting to write BGIError.txt. Current composed
1,278 unit/20 ordinary generated cases pass. Neither opcode is claimed
fully synchronized. A true explicit GPU bitmap transaction must return
only the requested script-visible bitmap and update the exact private
history without replacing the displayed scene. Allocation zero-init is
not established, so a first bounded capture must have an actual full
overwriting source before any destination-reading effect. Private/moved/masked/window effects, global movie
overlap, unknown profiles and unsupported canvas ownership are not
qualified. This does not claim full native Effector or game parity.

### Composed current ordinary Effector product proof

This composition adds only the already individually reviewed current
ordinary target-prefix H gradient, mode3 affine, mode0 displacement,
mode2 ripple and mode4 feedback, with exact owner-local renderer
operations and no second renderer. It does not include the later
explicit script-visible Graph90 bitmap work API or unqualified private
targets. Current Sprite Mode6/3/4 specialization remains ahead of
generic RGBX routes; the vector tag20 is distinct from Sprite tag22,
the current dual-source cache tag14 remains intact, and only feedback
tag21 normalizes its owned output alpha.

The exact composed core passes all 1308 generated VM unit tests and
27 embedded ordinary tests, previous complete native bridge and packet
contract, and all current Effector native ordinary source receipts.
Independent actual Vulkan replay recompiled the composed shader and
the current packet constants: 40 gradient, 40 affine, 66 displacement,
60 ripple and 60 feedback history images (552664 exact normalized
RGBA bytes), and all 118 prior current Sprite Mode6/3/4 independent
800x600 reference hashes remain exact (no original game assets).
Five further actual authored native ordinary fixture plans are admitted
by the real GDExtension and compiled into their actual current typed
shader constants. Independently derived whole images across all five
modes match 9,600,000 bytes on the actual compiled isolated Vulkan
shaders. The existing normal launcher hardware test now requires
those five actual authored frames on its one resident main device,
one compute effect and zero CPU submissions. That specific hosted
main-device ordinary gate remains unexecuted locally.
### Current Graph90 work bitmap: bounded synchronous shared-render path

The refusal above is now lifted for the following exact bounded current
1.656.2 cases, and **only** when the resident host capability is negotiated:

- Real Graph90:05 creates a new unaliased slot. The actual root draw order
  must begin with a complete active format1 BackN overwrite (no clip,
  transform, dependent child, invalid source, or partial priority), then
  qualified full-main mode4 owners included by the actual priority. The
  issuing opcode synchronously sends the ordinary typed immutable source
  plan to the same renderer; its private feedback history is committed
  only after the exact new bitmap pixels exist. The slot is installed by
  the same native bitmap resource operation before the next BP opcode.
- Real Graph90:04 reads exactly the last accepted resident image with
  matching size and owner. It must not rerun the display chain or update
  feedback. In particular, a preceding Graph90:05 in the same native
  step may update history while the retained accepted display is still
  unchanged.
- No secondary device/renderer, fabricated texture, reentrant guest
  callback or ordinary CPU presentation. The host capability is an
  independent versioned ABI. It transfers explicit bounded source
  snapshots with the same native texture ownership stream and consumes
  only the requested script bitmap. The existing render-thread owner
  uses its finalized COPY_FROM target and shared capture budget.
  Godot 4.7's [RenderingDevice::texture_get_data implementation](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/rendering_device.cpp)
  validates render-thread ownership/usage and performs the required graph
  flush/fence. Ordinary frame submission still has zero synchronous
  readbacks/submits/syncs; the explicit opcode has different semantics
  because the game requests a CPU-visible bitmap.
- Unsupported target, stale owner, aliased destination, arbitrary
  partial/linked/private/moved/masked chain, unknown profile,
  mismatched response shape or nonopaque response fail closed. Exact
  newer Graph91:05 remains unqualified. The existing stateless graph
  capture path is not broadened by this work.

Local generated evidence: 1,278 VM unit tests, 21 ordinary entry cases,
native core unit test, actual C ABI with two synchronous callbacks in the
same BP step, exact next-opcode texture bytes (both independent results),
aliased/nonopaque refusal, strict Godot packet and actual GDExtension
callback negotiation/admission, and prior ordinary handoff all passed.
The ordinary native C ABI fixture independently expects authored
RGBX (40,68,100) → retained (20,34,50) → redrawn (30,51,75).
A new real ordinary launcher Vulkan fixture and the independent
resident-device stage2/3 oracle verify all requested pixels, rejected
capture rollback, preserved display and next-frame history with zero CPU
scene submissions; both compile locally but **hardware execution is
pending official hosted main RenderingDevice CI**. The generated
headless reference provider validates only ABI/VM consumption, not GPU
readback. This is not full work-bitmap or original-title acceptance.

### Current root-priority bitmap: shared four-prefix source compiler

The previous narrow full-BackN + feedback capture is now composed using
the *same* ordinary source/texture compiler and typed command lowering,
with an independent temporary source allocation scope. No secondary
renderer, duplicate shader or new host ABI. Native Graph90:05 compares
the actual packed unsigned root key (upper 16-bit priority plus native
sort fields); the ordinary projected-Sprite/BackF compatibility reorder
is **not** reused. The selected roots must have unique exact packed
order and matching effective priority; tied, linked, private,
multi-item or unknown root order refuses. Roots strictly beyond the
requested priority do not execute. All retained private owner epochs,
including excluded owners, still belong to the one shared history
transaction. A source map or wave allocation is never confused with the
script bitmap or retained display, and its temporary texture IDs retire
after the immutable lease has been acquired.

Scope: first actual active full format1 BackN overwrite, then only
already source-qualified current Effector modes 0 (displacement),
1 (gradient), 2 (ripple), 3 (fixed16 affine), and 4 (feedback), or an exact
further full BackN; at least one included mode4 is required by this
transaction route. Independent ordinary base and later effect descriptor
budgets/validity checks remain the same. Other native object families,
mismatched priority transforms, equal packed key insertion rules,
arbitrary aliasing, windows, partial/private targets and newer-profile
Graph91:05 remain explicitly unqualified. Stateless-only GPU prefix
work and existing stateless retained readback also need independent
qualification; this change must not be read as claiming those paths.

Generated actual BP controls create the roots in reverse priority order:
pure mode at 50, included feedback at 100, excluded feedback at 200.
A cutoff at 100 followed by retained 90:04 returns two distinct exact
800x600 RGBA textures. The prior narrow executable truthfully refused
the mixed gradient case before the callback. The reused compiler accepts
all four cases; independent integer reference checks all two returned
full bitmap byte arrays per case (3,840,000 bytes total per case), exact owner and
order, raw displacement and retained wave/table descriptors. The actual
ordinary launcher GPU gates contain four cases with exact 3-frame image
references and no ordinary CPU display/readback; the existing resident
Stage2/3 oracle now verifies the excluded owner's next actual history
against a separately calculated image after explicit capture, rejection
and forced present. These hardware tests compile locally but await
official hosted execution; no headless/native provider success is a GPU
or original commercial-title pass.

### Current pure-only work and retained display after release

The same exact Graph90 work capability now handles a selected current
pure Effector root even when there is no feedback owner. Actual 90:05
compiles the qualified BackN/packed-root source chain with the ordinary
presenter, reads only the explicit owned offscreen target and returns
its normalized script-visible bitmap. A genuinely stateless transaction
has no provisional/final private-history commit and never binds that
work target to the scene. Where a previous stateful owner was actually
released, the existing ownership roster still controls normal retirement.

Actual 90:04 remembers whether the last emitted ordinary scene contained
one of the five exact GPU prefix command families. Normal hosted stepping
remains blocked until the prior render owner has accepted its scene;
the retained callback validates that exact displayed target/physical
generation. Releasing or changing a pure Effector before the opcode
cannot turn its actual retained image into a newly recomposed CPU scene.
An explicit retained request before any accepted display refuses rather
than assuming a blank canvas. No ordinary synchronous readback or
CPU display path. No additional host ABI.

Actual generated BP controls for all four pure classes:
first ordinary source contains two colors, then the script mutates the
same bitmap allocation and performs 90:05, releases the pure owner,
then performs 90:04. The prior generalized executable returned success
with zero callbacks (silent CPU recomposition). The corrected native
C ABI executes both callbacks in the same BP step, sends an empty
feedback-owner roster with exact source/map/wave descriptors, and
the next two script bitmap frames match the independent transformed live
and old retained references (15,360,000 bytes total across four cases).
The actual GDExtension gradient control also passes both callback
packets and exact subsequent texture bytes; all ordinary mixed feedback
callbacks are still green. Four real ordinary hosted Vulkan generated
fixtures and a shared-device Stage2/3 stateless work/retained/cold
refusal oracle compile locally and remain pending official execution.
No claim of commercial-title or handset acceptance.

Still unqualified: arbitrary non-prefix stateless scene 90:04 retained
semantics, nonselected/unproven native families, linked/private/moved or
aliased priority chains, equal packed-key manager order, alpha/fourth-byte
domains beyond normalized RGBX, and the distinct newer Graph91:05
capture. Existing stateless CPU path is not claimed universally exact.

### Uniform current strict retained Graph90:04

The actual current retained-copy entry (44A0B0) does not depend on
whether an Effector is present. All strict current 1.656.2 resident
Graph90:04 requests now use the one negotiated exact displayed target
callback; the previous prefix-membership tracking is removed. No re-draw,
history mutation, inferred static image or CPU scene synthesis. An
unnegotiated strict host or missing accepted physical owner is an
explicit refusal before the native script bitmap changes. Older and
standalone/non-strict profiles remain separate.

Actual authored ordinary plain BackN regression: previous image RGBX
(40,68,100), then mutate the same source to (90,44,200) in the next BP
step and request 90:04. Prior pure-aware build silently returns success
with zero callbacks and the wrong visible retained pixel (90,44,200,255).
Corrected C ABI dispatches exactly one retained callback (no draw plan),
and all 1,920,000 next texture bytes equal the earlier accepted RGBX.
No-capability and first-step no-accepted-owner cases are refused.
Actual new GDExtension retained callback/texture passes, as do previous
mixed and pure work contracts. Ordinary hosted two full RGBA frame
fixture compiles but awaits actual main-device CI. This closes the
current strict uniform retained route, not arbitrary Graph90:05 priority
capture, raw alpha or newer native profiles.

### Current strict prioritized work: actual full singleton background

The current background manager is a native singleton: its concrete
class-change path (43E190) destroys the previous background before
creating the new class. The former first-BackN-only explicit capture
qualification could therefore never represent a BackD/BackGRD/BackDST
subscriber by placing a fake BackN behind it. Each must itself prove
a complete first write to the newly allocated current RGBX target.

Current strict Graph90:05 now follows the one negotiated GPU work path,
independent of whether an Effector exists. This first group admits the
active current full in-bounds format1 BackN, selected source BackD,
source-proven BackGRD Q16 and BackDST signed map callback as the actual
first overwrite. The shared ordinary source compiler/lowerer and exact
packed root priority ordering are reused. Included qualified Effector
roots can still follow. Unknown class, linked/private/multi-item roots,
aliased slot, unknown tie/priority, clipped or partial first source, or
no selected first overwrite refuse before writing a script bitmap. An
excluded singleton cannot turn uninitialized native allocation into a
fabricated black CPU composition. Older/non-strict and distinct newer
portable capture behavior are not claimed current native equivalents.

Actual generated current BP/C ABI: four full singleton classes mutate the
same live source after prior ordinary display, then request prioritized
90:05 and display its next captured bitmap. The older CPU capture
silently completed with zero owned callbacks; importantly **all four
old generated pixel arrays already matched** the independent reference
(0 of 1,920,000 bytes unequal each), so this is verified shared ownership
and removal of that CPU path, not a claimed visual defect in these
specific exact cases. Corrected C ABI executes one owned callback per
family, validates exact source/table-selected generation and actual map
words, and all four next bitmap arrays remain exact. Actual four
GDExtension packet admissions and next textures pass. Priority-excluded
no-overwrite and alias cases explicitly refuse. Four real ordinary
hosted Vulkan two-frame gates compile locally; actual main-device
execution remains required. Further singleton classes (RPL/STR/RTT/MSC,
paired BackF/B/etc.) are not admitted until their first-write target
contracts are independently qualified.

### Current full singleton prioritized work: additional exact group

Four further current full-write backgrounds are admitted as the first
actual singleton callback, without a fake BackN, second device, copied
renderer or CPU image synthesis:

- BackRPL: actual source format1, unshifted source descriptor covering
  the complete current target, full vector map extent and qualified
  retained wave/filter receipt. Translated/partial target remains refused.
- BackSTR/BackRTT: actual source-qualified direct full-target
  `NativeAffineBackground::Copy` RGB1 inverse mapping; source-outside
  RGB zero is the known direct callback, not a fabricated destination
  base. A valid format mismatch/NoDraw cannot initialize the allocated
  bitmap and is explicitly refused.
- BackMSC: unlinked current primary, complete source format1 and exact
  zero destination retention. A linked/stale secondary may leave an
  uninitialized prefix for the primary mix, so linked is not admitted
  here. All first-target clips must actually cover every target pixel.

Actual generated BP cases cover a nontrivial retained BackRPL wave/map,
BackSTR current 0x10004 reciprocal Q16 start (1599,1199), step 65532 and
Q4, BackRTT nearest inverse scale, BackMSC level26 top-left block27,
each followed by live source mutation and current prioritized work.
First-group strict executable refuses these four before callback; the
older CPU path had already matched independent pixels in these specific
fixtures (zero unequal of 1,920,000 each). Corrected actual C ABI uses
one owned callback per family, validates all raw map/wave/axis/selected
source descriptors and exact next texture. Actual translated RPL,
valid affine NoDraw and linked MSC controls remain refused. All four
new GDExtension source/next-texture fixtures are green; prior four
families and previous mixed/pure/retained controls are unchanged.
Eight current singleton families now have exact source admission
within the stated first-write bounds. Eight actual ordinary two-frame
hosted Vulkan fixtures compile; no main-device hardware or commercial
title is claimed locally. Paired/multi-role BackB/F/S/ML and all
unknown linked/private scene chains remain separately unqualified.

### Current prioritized work: paired and quadrant first writes

The current native background singleton can produce several roles at one
packed native manager order. Different owners with the same packed key
remain unqualified; duplicate owner roles are accepted only as a fully
qualified known singleton group. Raw stable native role order is retained;
the subsequent exact Effector group is unchanged.

- BackB / unmasked BackF: both genuine live full-screen RGB1 bitmap roles,
  secondary raw80/p0 before primary F0 (BackB) or raw1 (BackF). Both roles
  independently pass the existing source generation, layer, exact geometry
  and raw native_rgbx_parameter_draw qualification. No sentinel, shifted,
  masked, clipped, stale, or format2 pair is inferred.
- BackS: four genuine live RGB1 native quadrant roles, each independently
  accepted by the existing native quadrant source/geometry qualifier.
  Their intersections with the full target are disjoint and cover its entire
  area, so the allocated target does not depend on uninitialized destination
  data. An actual source reallocation/staleness control remains refused.

Three authored ordinary source mutation/capture cases add genuine current
BackB and BackF secondary-first p128 blending and shifted BackS coverage
at (400,300) across all four quadrants. Prior strict group2 returns
unsupported with zero work callbacks for all three. The new actual C ABI
and GDExtension each validate one owned callback with exact source
descriptors/order, and the subsequent texture equals the independently
derived 1,920,000 bytes. Eleven background groups now have bounded
source qualification; exact hosted main-device Vulkan fixtures are added
but were not executed locally. No claim of complete arbitrary BackB/F/S
or BackML, mask/source2 or native private/linked graph semantics.

### Current prioritized work: explicit BackML initialization

The current BackML item's synthetic black key establishes its owner,
not automatic proof of an initial write. Admission requires exactly
that full opaque black owner item, an active matching singleton and
a configured enabled generation-current format2 replacing base.
The existing native_backml_layers decision must explicitly return
clear_base=true before any other layer compiles. In the qualified native
format-mismatch outer full-cover branch, the actual initial clear is
followed by the existing typed fixed16 native ordered layer lowering.
False clear, absent/disabled base, stale generation and other base
formats are not inferred; no invented destination base or CPU renderer
has been added.

The authored ordinary current BackML case binds a full format2 base,
actual outer clear, and an independently generated full RGB1 layer
with native alpha p128 and exact identity Q16 start. The previous strict
executable's work opcode refuses (-2, zero callbacks); the current actual
C ABI and GDExtension submit one exact owned request with the explicit
black source and retained RGB1 layer, and the subsequent texture matches
all 1,920,000 independently expected RGBA bytes. Full-turn inner
mismatch/p128, disabled base and stale source are separately refused.
All twelve native background classes now have a bounded, source-qualified
first-write scope through the existing shared compositor. This does not
mean arbitrary BackML base/layer, target, priority/link, private, masked
or partial semantics are complete; hosted main-device Vulkan execution
of the new ordinary fixtures remains required.

### Current prioritized work: full RGB1 BackML replacing source

Separate from the explicit format2-base clear, native current layer zero
with a live RGB1 base and raw C0 performs a source-only Q8 fade. It
initializes every target pixel when the actual typed first layer has
full exact unrotated identity nearest source coverage, zero Q16 start,
identity Q16 strides and the full source region. This is not generalized
false-clear admission. It requires exact base generation, layer index
zero, RGB1 format and the native BackgroundLayer C0 route; nonidentity,
partial/absent/stale/mismatched no-write cases remain refused.

One authored ordinary mutation of the live base proves the prior strict
work refusal (-2, no callback) versus a single actual owned callback
with exactly the source1 C0/p128 fixed16 receipt, no fabricated black
texture, and all 1,920,000 independent expected next RGBA bytes. Real
C ABI and GDExtension pass; nonidentity base scale refuses before work.
Hosted actual ordinary GPU acceptance remains required.

### Dependent current explicit capture composition proof

The dependent capture candidate is composed separately on the exact
ordinary Effector product candidate. The only current peer integration
adjustment retains all three existing Sprite/Mode1 coefficient texture
checks using the shared lowerer's explicit sink parameter; no predicate,
source profile or shader changed. The production shared GPU executor
source blob is identical to the independently replayed ordinary
composition, including all 266 effect histories and 118 prior Sprite
Mode6/3/4 comparisons.

The actual frozen ordinary product core without the new optional work
ABI was rerun on the same authored normal capture fixtures. Plain
retained capture incorrectly used the changed live source:
1,440,000 of 1,920,000 bytes differ from the accepted prior display.
The feedback priority redraw used the previous half-strength state
instead of the actual next redraw: 1,440,000 bytes differ. The current
unmasked RGB1 BackF work path also had a distinct rounding defect:
720,000 bytes differ from independent native role arithmetic. The
remaining twelve of thirteen authored background work variants have
identical old CPU pixels, but had no actual owned shared-device work
callback, so are not misrepresented as visible old pixel failures.

On the exact composed capture candidate, all thirteen background
variants validate real owned work callbacks and exact subsequent
generated native textures, including all twelve background classes
within the explicit first-write bounds. The strict old-red,
alias/nonopaque/stale/no-first-write/unknown paths retain their
refusals. Real current VM unit 1308, embedded ordinary 29, full native
bridge, C++ generated controls, host Rust static checks and complete
Godot plan/actual GDExtension tests are green. Existing hosted native
main-device tests require the full generated work/retained/priority/
stateless/background flows with exact RGBA and no CPU final frame.
That hosted main-device acceptance is still required; the local
GDExtension callback controls do not claim GPU execution or original
commercial-title parity.


### Held current unlinked plain Sprite auxiliary bitmap and ordered filters

The exact 1.656.2/1.72 mode0 branch has a separate Graph90:55 live
auxiliary bitmap owner, not the configure-time Sprite mode3 mask.
Native setter 42CF50 accepts format2 or format3, retains the actual
handle generation, and clears it on -1. The native 42AD74 route
copies or promotes the cropped source into a format2 temporary
(opaque alpha for format1), clips the auxiliary bitmap against the
actual destination rectangle, then 417310 multiplies the covered
alpha by the mask byte with truncation at eight bits. Format2 uses
alpha, format3 its scalar byte. A smaller auxiliary bitmap modifies
only the covered top-left part of that temporary; its untouched
right/bottom texels retain their initial alpha. An entirely disjoint
or stale auxiliary owner produces no draw. The actual ordered
property11 filters run on that initialized temporary before the
40B6B0 current raw selector, including the exact pair/tail domains
and channel extraction from the promoted format2 bytes. This is
neither a binary Rain mask nor a mode3 threshold mask.

The held shared plan carries separate immutable source, mask and
optional filter coefficient identities and a bounded integral mask
crop. It executes that temporary math per sampled pixel in the same
resident GPU pass and current-format2 raw profile; it does not upload
a CPU-produced masked image or allocate a CPU framebuffer. An
explicit same-value bitmap write still advances the original source
revision, so it is not falsely treated as quiet. The on-demand port
Graph91 capture uses the same qualified main-origin descriptor;
linked, private, translated and same-allocation source/mask aliases
remain refused here. Unrelated Sprite modes are not admitted by
this qualification.

The independent current native callback proof covers 1,600 complete
authored raw images, including 739 partial and 784 disjoint cases.
The ordinary authored fixture covers all 25 raw selectors in each
source format, both auxiliary formats, clipping, ordered filters,
real revision mutation, disjoint/stale, explicit rebind and detach.
It previously failed strict boot at its first filtered draw. The
held implementation yields 116 VM ticks and 58 dirty full 800x600
normalized RGBA frames, with 54 compute operations, one ordered
base raster per frame, and no CPU frame. All 58 full frames and six
additional small independent cases match the original callback
reference via the actual compiled Vulkan shader. The final hosted
normal GPU and Stage2/Stage3 gates are still required; these are
local physical software-Vulkan and authored native controls, not
stock title, hardware handset, raw spare-byte or complete renderer
acceptance.
