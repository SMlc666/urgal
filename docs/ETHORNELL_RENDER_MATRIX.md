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
- The actual hosted gate verifies one ordered raster draw list and no
  redundant copies/dispatches/submits/syncs/readbacks in an ordinary
  accepted submission. Explicit observer readback is separate and tied
  to the exact displayed generation. This is not an Android FPS result.

## 2. Recovered operations and evidence

The fork's `core/mod.rs::classify_native_blend` and
`render/shared.rs::native_plan_blend` are the selector boundary. The
compatibility CPU/WGPU compositors may approximate unrecovered selectors
as source-over; **the strict Urgal affinity plan rejects an unrecovered
selector**. No source-over approximation is original evidence.

| Family | Supported source contract | Verified generated evidence | Remaining qualification |
|---|---|---|---|
| Clear, ordered affine bitmap draws | Exactly one initial clear, ordered texture draws; finite bounds and exact owner packet | Independent WGPU `ordered-composite`; ordinary real VM opaque background and mutation | Arbitrary multi-pass/filter history, native scene coverage |
| Native selector 128 | Opaque full-opacity can replace; otherwise source-over, source alpha retained unless explicitly ignored | `replace-nearest-crop`, `source-over-linear-rotation`; real VM red/blue → green | Native animation and more actual VM layered placements |
| Native selectors 2 / 3 | Recovered additive and subtractive paths | `additive-affine`, `subtractive-rotation` | Actual VM-authored effect sequences and original behavior |
| Native selector 0xF0 | Shared constant interpolation; source note describes 1/256 transparency | `constant-interpolation` on independent WGPU and Godot | Full-range per-channel native original formula not established from static fixture |
| Other native selectors | Unrecovered; strict IR fails explicitly, no automatic answer/replay | Unknown selector 777 rejection in source/typed plan; native modal capability refusal separate | Recover actual selector semantics; distinguish CPU compatibility approximation from parity |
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

### Actual authored timed-runtime reference (hosted)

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

## 4. Completion conditions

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
