# Siglus Rendering Feature Matrix & Dual-Backend Lockstep Verification

Authoritative, evidence-grounded reference for the `siglus_scene_vm` rendering pipeline, the target backend trait boundary, and Urgal's Dual-Backend Lockstep Differential Verification protocol. All enum names, field names, blend equations, and shader stage orders below are verified directly against `crates/siglus_scene_vm/src/`.

---

## 1. Core 2D Sprite & Composition Matrix (`layer.rs`, `render/mod.rs`, `render/shaders/sprite.wgsl`)

### 1.1 `SpriteBlend` (6 modes)
Defined in `layer.rs` (`SpriteBlend::from_i64` clamps `OBJECT.BLEND` to `0..=4`; `Overlay` is an internal renderer mode):

| Code | Variant | Shader Pre-Mix (`render/shaders/sprite.wgsl`) | Color Blend (`op`, `src`, `dst`) | Alpha Blend (`op`, `src`, `dst`) |
|---:|---|---|---|---|
| 0 | `Normal` | none | `Add`, `SrcAlpha`, `OneMinusSrcAlpha` | `Add`, `One`, `One` |
| 1 | `Add` | none | `Add`, `SrcAlpha`, `One` | `Add`, `One`, `One` |
| 2 | `Sub` | none | `ReverseSubtract`, `SrcAlpha`, `One` | `Add`, `One`, `One` |
| 3 | `Mul` | `color = mix(vec4(1.0), color, color_org.a)` | `Add`, `Zero`, `Src` | `Add`, `One`, `One` |
| 4 | `Screen` | `color = mix(vec4(0.0), color, color_org.a)` | `Add`, `One`, `OneMinusSrc` | `Add`, `One`, `One` |
| 5 | `Overlay` | Samples backdrop `tex3` at screen UV, computes `overlay_rgb(dst.rgb, color.rgb)`, outputs `vec4(mix(dst.rgb, ov, color.a), 1.0)` | `Add`, `One`, `OneMinusSrcAlpha` | `BlendComponent::OVER` (`Add`, `One`, `OneMinusSrcAlpha`; shader outputs `a = 1.0`) |

### 1.2 Geometry, Sizing & Clipping
- **`SpriteFit`**: `FullScreen` (stretch to logical framebuffer), `PixelRect` (pixel-space quad using `size_mode`, `object_anchor`, `texture_center_x/y`, `pivot_x/y/z`, `scale_x/y/z`, `rotate/rotate_x/rotate_y`).
- **`SpriteSizeMode`**: `Intrinsic` (source texture dimensions), `Explicit { width: u32, height: u32 }`.
- **`ClipRect`**: `{ left: i32, top: i32, right: i32, bottom: i32 }` — applied as `dst_clip` (hardware scissor rect) and `src_clip` (source UV sub-rectangle).
- **Sorter & Partitioning (`RenderSprite`)**: Painter order uses `(sorter_order: i32, sorter_layer: i32)` (`S_tnm_sorter`); stage wipe range selection uses top-level `(wipe_sorter_order, wipe_sorter_layer)`.

### 1.3 Fragment Color / Tone / Mask Pipeline Order (`render/shaders/sprite.wgsl:fs_common_2d`)
Every 2D sprite fragment MUST execute these stages in exact order:
1. **Base / Per-Sprite Wipe FX Sample**: Sample `tex0` (or `wipe_fx_mode` sampling `tex0` + optional `tex3` `wipe_src_image_id`).
2. **Alpha Modulation**: `color = c * vec4(1.0, 1.0, 1.0, i.alpha * tr)`; snapshot `color_org = color`.
3. **Sprite Lighting (`light_on`)**: Per-pixel world-space point lighting (`world_pos`, `world_normal`, `single_light_pos_kind`, attenuation `1.0 - dist / 2000.0`) or CPU `light_factor` fallback.
4. **Fog (`fog_on`)**: Linear depth fog `clamp((depth - fog_near) / max(fog_far - fog_near, 1e-5), 0.0, 1.0)` using optional scrolling `fog_texture_image_id` (`tex4`, `fog_scroll_x`) or `fog_color` fallback.
5. **Pre-Tonecurve Luminance**: `mono_y = dot(color.rgb, vec3(0.2989, 0.5886, 0.1145))` (computed *before* tonecurve/reverse, matching `shader.cfx`).
6. **Tonecurve (`has_tonecurve`)**: `apply_tonecurve_from_mono(color.rgb, mono_y, tonecurve_row, tonecurve_sat)` via `tonecurve_image_id`.
7. **Reverse**: `mix(color.rgb, vec3(1.0) - color.rgb, reverse)`.
8. **Monochrome**: `mix(color.rgb, vec3(mono_y), mono)`.
9. **Brightness / Darkness**: `color.rgb + vec3(bright)` then `color.rgb - vec3(dark)`.
10. **Color Rate Tint**: `mix(color.rgb, color_tgt, color_rate)`.
11. **Color Add**: `color.rgb + color_add`.
12. **Blend Pre-Mix & Alpha Restore**: Apply `Mul` (3) or `Screen` (4) RGB premix using `color_org.a`, then restore `color.a = color_org.a`.
13. **Masking**: Compute `final_gray = dot(color.rgb, vec3(0.2989, 0.5886, 0.1145))`; if `has_mask`, multiply `color *= sample_mask(i.uv_aux)` (`CLAMP` addressing, `mask_offset_x/y`); apply `mask_mode` (`0` = off, `1` = set `color.a = final_gray`, `2` = keep texture alpha).
14. **Alpha Test**: If `alpha_test` enabled and `color.a < 1.0 / 255.0`, `discard`.
15. **Overlay Composite**: If `blend_code == 5` (`Overlay`), blend against `tex3` screen backdrop.

---

## 2. 3D Mesh, Lighting, Shadows & Fog (`mesh3d.rs`, `layer.rs`, `render_plan/mod.rs`)

- **Sprite-Level `Sprite::mesh_kind` (`layer.rs`, `0..=3`)**:
  - `0`: regular 2D sprite or 3D camera-projected quad
  - `1`: static mesh (`.x` / mesh asset without skinning)
  - `2`: billboard mesh (camera-facing mesh)
  - `3`: skinned mesh (4-bone-per-vertex GPU skinning, `MAX_GPU_BONE_PALETTE = 64`; primitives exceeding 64 bones split into multiple draw batches)
- **Draw-Plan `MeshDrawKind` (`render_plan/mod.rs`)**:
  - `SpriteQuad`, `StaticMesh`, `SkinnedMesh`, `ShadowCaster` (`vs_shadow_common` depth-only shadow pass)
- **All 10 `MeshLightingType` Modes (`mesh3d.rs:9-21`)**:
  - `0` `None`, `1` `Lambert`, `2` `BlinnPhong`, `3` `PerPixelBlinnPhong`, `4` `PerPixelHalfLambert`, `5` `Toon` (1D toon LUT `tex6` or 4-band fallback), `6` `FixedFunction`, `7` `PerPixelFixedFunction`, `8` `Bump` (tangent-space normal map `tex5`), `9` `Parallax` (height-offset UV + normal map `tex5`).
- **Shading, Rim & Shadows**:
  - `MeshShadingType`: `None = 0`, `DepthBuffer = 1`.
  - `MESH_SHADER_OPTION_RIM_LIGHT = 1 << 0`.
  - `shadow_cast` / `shadow_receive`: dedicated shadow-map pass writing depth to `shadow_tex` (point-sampled with white-border emulation outside `[0,1]`).
  - `fog_use` / `fog_enabled` / `fog_color` / `fog_near` / `fog_far` / `fog_scroll_x` / `fog_texture_image_id`.
- **Mesh diffuse sampling**: The existing Godot Vulkan mesh path uses the same lazily leased native RGBA8 mipmapped image and sampler as external wipe masks, with explicit perspective UV gradients reconstructed on the source triangle's 2x2 helper quad. Ordinary sprite storage sampling stays unchanged. A genuinely untextured mesh uses the shared opaque white neutral image, matching the upstream material path rather than treating absent texture as transparent black; a missing named texture is refused rather than silently treated as untextured. The generated 64x48 tilted-mesh controls keep the same 374-pixel coverage in both renderers (including a left viewport edge case), vary 8/16/32-pixel texture size, replacement alpha, out-of-range UV and untextured material, and require identical coverage plus a full-frame max-2-LSB cap (untextured exact) in addition to the existing Stage-1/2/3 gates. Local actual WGPU/Godot minification exposed old maxima 1/13/50 (8/16/32-pixel textures), 50 with alpha, 255 untextured, 32 out-of-range UV and 18 viewport edge; candidate 0/2/2/2/0/2/2 respectively, with the other 52 original standard frames byte-unchanged. The reused Godot mip chain independently matched the upstream byte-space box filter exactly at all 21 checked levels, including odd dimensions and varying alpha. The remaining 1–2 LSB sampling/derivative residuals are explicitly retained, not exact equality or a commercial-original/general mesh lighting or geometry parity claim.
- **Runtime Lights (`SpriteRuntimeLight`)**:
  - Fields: `id: i32`, `kind: i32`, `diffuse: [f32; 4]`, `ambient: [f32; 4]`, `specular: [f32; 4]`, `pos: [f32; 4]`, `dir: [f32; 4]`, `atten: [f32; 4]`, `cone: [f32; 4]`.
  - `VsUniform` packs up to 4 directional, 4 point, and 4 spot lights (`mesh_light_counts`).

---

## 3. E-mote Compositor (`render/emote.rs`, `render_plan/emote.rs`, `render/shaders/emote.wgsl`)

The native software framebuffer can draw a stateless, resource-backed E-mote
target used by an ordinary 2D normal-alpha outer sprite. The CPU and IR consume
the same native draw plan. The CPU executes pixel-center triangle coverage,
clamped linear texture sampling, the shared target clip, internal alpha wipe
and discard, stencil phases, and the six native blends; it composites the
result in painter order using the upstream outer quad geometry. No Vulkan
device or texture readback is used to make that framebuffer.

This is not a full CPU renderer. Feedback textures, alpha hit readback,
E-mote during global wipes, unsupported outer effects (including source clips,
masks/tonecurves and camera/3D), and excessively large raster work still retain
the best-effort fallback. If any required visible E-mote draw is not executed,
a produced CPU frame sets `URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE`; capture
still refuses that frame as visual evidence. Hidden packets do not by
themselves set the flag. An ordinary image is not evidence for an omitted
E-mote draw. Neither a clear flag nor the generated tests certify other CPU
features, a particular GPU's color rounding, or commercial game equality.
Render-IR-only mode does not run the new CPU rasterizer.

The authored generate/launch test checks that the two independent CPU VM
runs match all eight 64×48 frames byte for byte through the real launcher,
produce 256 changing E-mote pixels on the first three ticks, and clear them
on FREE. It compares these frames against the existing Godot Vulkan backend
with exact ink coverage and the unchanged lockstep gates, including the
existing E-mote color tolerance of up to three unit steps (LSB) in the
interior. It does not claim byte-equal color across renderers. A separate
authored alpha hit-readback control must still refuse CPU capture. The CPU integration
test also runs 42 exact clip/stencil frames from the shared analytical oracle
(12 each at 720p and 1080p, 18 alpha threshold cases at 64×48). Separate tests
cover rotated outer placement, all six blends, raw RGB doubling, frame budget
refusal, and framebuffer ownership across FREE.

Each E-mote object renders into an offscreen `Rgba8Unorm` target with a `Depth24PlusStencil8` attachment and a persistent `feedback` texture before being drawn as a normal outer Siglus sprite.

- **6 Native Blend Modes** (`low = blend_mode & 0xFF0F`; optional `(blend_mode & 0xF0) == 0x10` doubles RGB clamped to `[0,1]`):
  - `0` **Normal**: `Add(SrcAlpha, OneMinusSrcAlpha)`, alpha `Add(One, OneMinusSrcAlpha)`.
  - `1` **Add**: `Add(SrcAlpha, One)`, alpha `Add(Zero, One)`.
  - `2` **Sub**: `ReverseSubtract(SrcAlpha, One)`, alpha `Add(Zero, One)`.
  - `3` **Multiply**: shader `rgb *= alpha`, `Add(Dst, OneMinusSrcAlpha)`, alpha `Add(Zero, One)`.
  - `4` **Screen**: shader `rgb *= alpha`, `Add(OneMinusDst, One)`, alpha `Add(Zero, One)`.
  - `5` **InvSub**: shader `rgb = 1.0 - rgb`, `ReverseSubtract(SrcAlpha, One)`, alpha `Add(Zero, One)`.
- **Clip & Alpha Discard (`render/shaders/emote.wgsl`)**: Discards outside `clip_rect` in model space; applies optional `wipe` alpha ramp; discards when `c.a <= 0.003`.
- **Stencil Passes**: `plan_emote_draws` skips `EmoteDrawPass::MaskGeneration` and `StencilCompositeMask` for color draws and builds `stencil_groups` per sprite (`phase == 1` inner increment, `phase == 2` outer decrement) with `stencil_initial_reference` and `stencil_final_reference`.
- **Feedback & Alpha Readback**: `EmoteTexture::Feedback` samples the previous rendered target (`feedback_valid`); `packet.alpha_readback` triggers `schedule_alpha_readback` tracked by `alpha_readback_version` for pixel-accurate hit-testing.
- **Measured numerical residual (ordinary outer blend and feedback)**: On the generated rich E-mote matrix (standard frames 14/15 at 64x48, Godot 4.7 and WGPU on Mesa llvmpipe LLVM 19.1.7), changing only the outer sprite's authored alpha-blend flag to replacement exposes each renderer's own sampled target RGBA bytes; the other 51 standard frames and all unrelated IR fields stayed unchanged. The two original final frames reconstruct exactly (3,072/3,072 pixels each) from those actual samples and the same constant backdrop. For integer UNORM8 source `s`, destination `d`, alpha `a`, WGPU's observed fixed-function result is `round(s*a/255) + round(d*(255-a)/255)`; Godot's storage-compute result is `round((s*a + d*(255-a))/255)`. Swapping the models fails hundreds of pixels. On 2,411 interior feedback pixels away from the generated InvSub overlay and viewport boundary, WGPU's pre-outer source also reconstructs exactly from the previous actual target using independently rounded horizontal then vertical half-pixel UNORM8 averages and the ordinary alpha product. Godot's screen-space triangle weights, float32 bilinear interpolation and float32 vertex-color multiplication with final rounding reconstruct the same 2,411 pixels exactly under its arithmetic. This isolates different sampler/attachment quantization: frame 14 source max1 / final max2 LSB and frame 15 feedback source max2 / final max3 LSB (eight max3 pixels). The existing ordinary crossfade frame 4 is byte-exact. No shader emulation of a particular GPU's rounding or tolerance change is justified by these measured residuals; wider E-mote effects and original D3D output remain unqualified.

---

## 4. Per-Sprite Wipe FX, Full-Screen Wipes & 3D Page Wipe

- **Historical per-sprite `wipe_fx_mode` renderer fields** (not current VM-emitted screen wipes):
  - `0`: `none`
  - Single-source (`tex0`): `1` `mosaic` (`c.a = 1.0`), `2` `raster_h`, `3` `raster_v`, `4` `explosion_blur` (10-tap radial weights `0.19..0.01`, `c.a = 1.0`), `5` `shimi` (luminance `<= threshold`), `6` `shimi_inv` (luminance `>= threshold`).
  - Dual-source (`tex0` + `tex3` via `wipe_src_image_id`): `10` `cross_mosaic`, `11` `cross_raster_h`, `12` `cross_raster_v`, `13` `cross_explosion_blur` (`c.a = 1.0`).
  - The upstream refactor [a1cd442](https://github.com/xmoezzz/siglus_rs/commit/a1cd442220f87d0587a18b5f0f88e9dabb119eaf) removed the old synthetic sprite compositor and its nonzero material writes. Current normal `WIPE`/`WIPE_ALL` emits the following whole-scene plan instead.
- **Full-Screen Two-RT Wipe (`WipeRenderPlan` + `render/shaders/wipe.wgsl`)**:
  - Partitions scene into `under`, `current`, `next`, `over` sprite lists, with `wipe_type: i32`, `option: Vec<i32>` (16 floats packed into `option0..option3`), `progress: f32`, `mask_image_id: Option<ImageHandle>`, and fixed `random_seed: u32`.
  - **Upstream WIPE source sync (6ac1cd8)**: The real VM fixes lower-order inclusion, computes the speed curve only once, and publishes linear progress in exact 1/65536 ticks. New WGPU preserves NEXT→FRONT polarity in movement/scale and generic fallback, shows the opaque UNDER at the cross-raster midpoint, reads the first texel of the quantized mosaic grid, uses separately weighted single/cross blur taps, and applies the discrete rotating-mask transform. In page type 301 at the midpoint, the ordinary direction leaves OLD's left and FRONT's right stationary; the reverse direction swaps them. The fork's native producer and WGPU renderer now use the same Rust evaluator for the fourth option vector of types 220/221, 230/231, 240–243 and 901. Quake coordinates come from each live render owner's existing visual recurrence, not the script RNG or the built-in mask seed. The native frame freezes the vector once; malformed, missing and nonfinite vectors fail before GPU dispatch. The Godot converter passes these same four floats in the existing parameter layout and keeps its one compositor.
  - **Reference evidence for the sync**: On headless WGPU Vulkan (llvmpipe LLVM 19.1.7) the plain upstream merge rendered 627 actual generated-VM frames / 124 sequences at each of 64×48 and 65×49. Each size has 496 samples that disagree with the old unquantized progress expectation; every generated sequence follows the independent fixed-point clock. Both sizes also completed 17 real authored interruption/completion frames and all 18 real basic WIPE frames byte-exact against native CPU. The exact independent controls check the new cross-raster midpoint, page polarity, typed constants, rectangles, mosaic grid and genuine-null mask. No Stage 1/2/3 thresholds were widened. A local shader compilation or headless packet test is not actual Godot Vulkan parity, and none of these authored results qualify commercial-original behavior.
  - Factoring those constants into the owner-local native planner preserves all 1,383 actual WGPU reference framebuffers byte-for-byte versus the plain upstream merge, including both global/lifecycle/basic matrices and all 59 rich frames. The only new plan field is the intended parameter vector. Independent checks cover 60 mosaic parameter frames, 30 quake coordinates, 12 page midpoints, four cross-raster midpoints, and 72 genuine-null controls. The three moving/scale reference records more than 1 LSB from the exact independent calculation differ only at its analytic rectangle boundary (33, 49, and 33 pixels); the full existing strict gate still reports them separately. Historical results below refer to the previous accepted matrix unless explicitly revalidated for this source sync.
  - **Stationary UNDER clear contract**: The independent hosted WGPU/Godot rich matrix caught the old opaque-black FRONT/NEXT clear in controls 23 and 24 after upstream switched these inputs to transparent when a separate UNDER exists. The first affected frame mixes the moving partitions without an UNDER composite; the second reveals the stationary white UNDER wherever the selected layer has no coverage. The native plan now derives the clear from the same partition-presence rule, retains black for ordinary full-scene plans, and keeps UNDER itself opaque. No fixture geometry or comparison threshold changed.
  - Renders `under` -> `rt_under`, `current` -> `rt_current`, `next` -> `rt_next`; runs fullscreen triangle `render/shaders/wipe.wgsl` binding `under_tex`, `current_tex`, `next_tex`, `mask_tex`, and `WipeUniform`; then draws `over` on top.
  - Godot's existing global Vulkan compositor transports the sixteen option slots and exact f32 progress; its auxiliary shader vector carries the native derived constants only for parameterized effects. The stable mask seed remains a native texture-generation identity, not a substitute for quake coordinates. The compositor supports Shimi (50), movement (200), zoom/scale (210–215), cross/single raster (220/221), mosaic (230/231), explosion blur (240–243), masks (900) and rotating/tiled external masks (901), in addition to basic 0/1/2. It samples the existing composed storage targets, without extra full-size targets or a second effect pipeline. Actual external masks lazily use a native RGBA8 mip texture and sampler with the same backing-entry identity/lifetime; compute gradients follow the upstream 2x2 sampling quad and clamp odd-viewport helper lanes before tile wrapping. Ordinary sprites keep the storage texture path.
  - The generated ordinary VM `WIPE_ALL`/`MASK_WIPE_ALL` fixture exercises its original 117 cases at five real interior progress frames each at 64x48 and 65x49, including both raster and movement directions, inverse Shimi, single mosaic stages, random/explicit blur centers, move/scale anchors and actual resolved generated external masks. Existing strict Stage 1/2/3 gates remain unchanged. The independent mathematical controls check exact mosaic bins and strict rectangle sampling with rational pixel-center coverage; all non-boundary frames meet strict max-1-LSB comparison. Any reference-boundary disagreement is explicitly recorded without qualifying it as equality. Actual external mask rotation/tile/threshold cases are compared to WGPU without a mask boundary exemption. The 59 built-in generated-mask kinds use the shared upstream mask generator through the owner-scoped native cache (one immutable RGBA allocation keyed by type, options, dimensions and actual wipe seed). Native load and translation admit logical dimensions against the same 8192-pixel per-axis viewport limit before allocating VM/frame/mask data. The same leased mask and shader path is used throughout the progress sequence; an external mask or completed wipe retires the cache, while any outstanding frame lease keeps its own pixels alive. The 60 generated-mask sequences (including a repeated random wipe with a fresh seed) at both dimensions require byte-exact WGPU output and unchanged strict temporal gates, with correct opaque grayscale lease pixels. The independently measured temporal peak gate can still fail for transient 0-to-1-LSB rounding; that result is explicitly recorded, not claimed as strict temporal parity.
  - **Type 215 inclusive logical rectangle:** The former WGPU reference normalized the authored rectangle before interpolating it, which can lose a whole row exactly at the inclusive pixel-center edge. Keep the original clamped endpoints, one-pixel minimum and incoming/outgoing opacity in logical pixels until the existing rectangle sampler. Godot already uses this geometry; no production Godot shader changed. Two authored `WIPE_ALL` options extend the existing suite to 126 actual sequences / 637 frames per size. On actual WGPU Vulkan (llvmpipe LLVM 19.1.7), the unchanged accepted shader fails four independent frames (258 pixels, max 175/102, all at inclusive y=0.5 for 64×48 and 65×49). The corrected shader passes all 50 independent type-215 frames (29 byte-exact, remaining ≤1 LSB); all 1,274 draw plans and leased textures stay equal, 1,224/1,224 non-type215 framebuffers are byte-identical, and the only changed pixels are row zero in the four authored midpoint frames. Independent rectangle 150/150 strict and mosaic 60/60 exact; no threshold change. This local reference qualification is separate from the mandatory actual paired hosted Godot/Vulkan matrix.
  - **Separate filtered-sampling follow-up (source isolation, not a parity claim):** The prior hosted matrix has 12 strict Stage-3 temporal one-LSB records. Reconstructing 60 actual generated WGPU frames from their native uniforms and leased opaque rectangles reproduces all 60 framebuffers byte-exact with native UNORM sampling on the same local Vulkan device. Replacing only the generic warped scene texture samples with manual four-texel normalized bilinear (matching the arithmetic of the existing Godot storage-buffer path, with textureLoad in this diagnostic) reproduces 11/12 actual prior temporal signatures, with the same first drift frame and reason; 32/60 local frames remain exact, all 60 within the unchanged 1-LSB bound. The 65×49 type200 [0,1,1] record remains separately unexplained: sampler-only control is exact. No source renderer behavior or qualification is changed by this observation. Future work should render into shared typed transient sampling+storage RGBA8 targets under the existing batch owner, not add full-size staging copies or weaken the temporal gate.
  - **Reference fallback / initial endpoint**: The current upstream VM accepts raw mask-family types even when its generator returns no image, and `MASK_WIPE_ALL` can name an unresolved file. Godot now follows the upstream compositor's already-bound opaque white sampled texture for a genuinely null mask (including raw 6 and 199 and missing external 900), with the same old-to-new direction and fade options rather than a reversed generic crossfade. A declared but absent texture lease is rejected, not treated as the genuine-null fallback. Initial progress zero returns the saved NEXT scene for all mask types, including known generated masks. The real VM emits this initial frame and five interior samples, then retires its WIPE plan; no fabricated live progress-one frame is claimed. Six additional fallback cases include raw 3 generic and missing external 901 unchanged negative controls, plus one known generated type-5 initial-endpoint control. Both actual GPU paths match all 84 added frames byte-exactly and all 14 added chronological sequences pass the unchanged strict temporal gate; an independent model using the actual rect leases checks the white-mask and generic fallback arithmetic. The original 1,170 generated framebuffers are byte-identical old versus new; the 13 existing analytically classified reference-boundary frames and 33 existing strict temporal peak failures remain explicit. These checks qualify reference-compatible fallback behavior only, **not** the missing types' commercial-original effect semantics or any unresolved resource's actual contents.
  - **Authored interruption/restart lifecycle**: The existing global-wipe oracle now also covers a real named `WIPE_ALL(wait=false)` with an in-progress retrigger, explicit `WIPE_END`, an ordinary visible scene, and a fresh default-wait wipe through natural completion. Both actual 17-frame sequences at 64×48 and 65×49 passed byte-exact WGPU/Godot Vulkan rendering, independent old/new solid-color scene controls, strictly ordered progress, and three distinct stable masks. The production Godot texture-frame replacement API (not a preloaded texture set) uploaded seven and retired six material bindings per sequence, with one sampled mask RID active during a wipe and none after cancellation/completion. A separate existing native C ABI test holds the old IR lease through retrigger, explicit end, actual mid-wipe 64×48→65×49 resize and natural completion; it checks unchanged bytes/command plan, fresh native materials and removal of retired NEXT colors. In the same-device old-to-new A/B, all 1,254 global-wipe and 59 standard framebuffers and IRs remained byte-identical for each renderer (2,626 frames total); previous texture manifests and strict gates are unchanged. These generated controls qualify the tested native lifecycle, not commercial-title equality or handset timing.
  - **Measured inverse Shimi numerical residual (type 50, options [2, 1])**: The real five-frame VM sequence has chronological max differences [0, 1, 0, 0, 0] at both 64x48 and 65x49. Only progress 1/3 differs, at exactly 1,536 and 1,625 channel values respectively, with zero net error growth. Independent arithmetic from the actual opaque rectangle leases predicts all 250,280 RGBA components per renderer over both resolutions and both type-50 options (including the unchanged [0, 0] negative control). The observed WGPU bytes match f32 normalized sampling modeled as byte * f32(1/255), while Godot's buffer unpack matches f32 byte / 255, each followed by the same source alpha-over arithmetic and nearest-even quantization on this measured llvmpipe implementation. The two exact mathematical half-ties 102.5 and 42.5 become 102.50001525878906 and 42.500003814697266 in the former model, producing 103/43 rather than 102/42; every other component and all other 18 frames agree. Local LLVM 19.1.7 reproduces the exact hosted LLVM 20.1.2 Stage-3 peak/mean/slope for this case. This isolates a normalized-input rounding difference, not accumulated animation drift; the unchanged strict temporal peak gate still fails. This evidence classifies only these two size-specific records among the 33 reported temporal failures. It neither qualifies the other 31 records nor changes any comparison threshold or original-game claim.
  - **Measured scale/alpha numerical residual (type 213, options [1] and [7])**: The four real five-frame VM sequences at the same two resolutions all have chronological max differences [0, 1, 1, 1, 1]. Independent arithmetic from the actual immutable opaque rectangle leases, pixel centers, live progress and source alpha predicts all 250,280 RGBA components per renderer across these 20 frames. On the measured LLVM 19.1.7 implementation, WGPU output exactly matches quantized 8-bit fractional bilinear weights, nested round-half-up byte interpolation, reciprocal normalization and final alpha-over; Godot output exactly matches its continuous bilinear interpolation of divided normalized bytes, with separate f32 products/subtraction when forming the sample coordinates and final alpha-over. The observed differing channel counts are [0, 33, 101, 108, 203] and [0, 32, 96, 128, 96] at 64x48, and [0, 33, 158, 111, 206] and [0, 33, 230, 129, 98] at 65x49. These are the measured sampling arithmetic differences, each predicted without using any preceding frame; the last-sampled-frame net increase of one channel value in the maximum metric is not accumulated temporal drift. The unchanged strict temporal gate still fails these four records. Together with the two inverse Shimi records, six of the 33 reported temporal records have this independent numerical classification; the other 27 remain unqualified. No change to renderer behavior, tolerance, or original-game parity claims.
  - **Native CPU basic WIPE0/1/2:** The real VM plans already promote lower orders into both independent complete scene inputs and clear `under`; the CPU now draws NEXT and CURRENT separately against opaque black and mixes their completed pixels once (type 1 chooses CURRENT, 2 chooses NEXT), then draws the actual OVER list. It no longer applies progress to each sprite and composites the scenes over each other. Current scene strips use the same ordinary software sprite operation and full logical coordinates with at most 1 MiB temporary pixel storage; the completed NEXT framebuffer is the mix destination. The asset-free real restricted ordinary WIPE fixture has promoted order 0, overlapping orders 10/11, an uncovered black region and independent order-20 badge, at actual progress zero and five interior samples per kind. CPU-only independent mathematical tests check all 54 actual frames at 64x48, 65x49 and 1025x517; the latter crosses two scratch-strip boundaries. The same real authored fixture checks every CPU RGBA byte against the independent WGPU backend and then Godot at both small dimensions through the unchanged Stage 1/2/3 gates. The separate 160x120 generated explorer's full-raster phase palette is independently derived from the same completed-scene rule using exact rational k/6 weights (no half-byte tie for its authored colors); endpoint hashes and all five required intermediate phases remain exact. Its existing cut and deliberately missing-observer negatives are unchanged. Existing ordinary compositor clipping/sampling behavior and its unsupported sprite features are not changed. Visible E-mote in any wipe partition retains its conservative CPU omission flag. Other CPU wipe effects still use the previous alpha approximation and remain unqualified; this is not commercial-original, broad CPU or full mesh/E-mote parity.
- **3D Page Wipe (`render/shaders/page_wipe.wgsl`)**:
  - Renders curved/folded 3D page mesh (`clip_position: vec4<f32>`, `uv: vec2<f32>`) sampling `page_tex` with `color.a <= 0.0` discard.
  - Native Urgal IR now carries the same shared ordered 2/4 perspective quads, source selection and exact f32 clip vertices for real `WIPE_ALL` types 300/301. Godot clips the planner triangles against the Vulkan homogeneous volume once per command, then uses the existing global compute targets for quantized subpixel coverage, Back culling, LessEqual depth and perspective-correct samples. No scene texture duplication or second wipe pipeline. Historical page-only DrawPlans lacking native geometry retain their marked straight-split approximation; the strict comparison runner refuses that fallback.
  - Ten actual VM page direction/FOV/range cases at five progress frames across both small dimensions require strict per-frame and temporal gates. Independent midpoint controls verify the edge-on page reveals only the under scene (300) or the two stationary half-pixel-shifted halves (301). Focused local 720p/1080p actual controls (four cases, 20 frames each) were 37/40 strict, with three isolated 720p stationary-half texture-sampling pixels exceeding 1 LSB; strict high-resolution equality is not yet qualified. CPU page and commercial-original parity remain unqualified.

---

## 5. `FrameCaptureBackend` & Target 7-Method `RenderBackend` Abstraction Contract

### 5.1 `FrameCaptureBackend` (`runtime/mod.rs:341-351`)
```rust
pub trait FrameCaptureBackend {
    fn capture_render_frame(
        &mut self,
        images: &ImageManager,
        frame: &RenderFrame,
        logical_width: u32,
        logical_height: u32,
    ) -> Result<RgbaImage>;
}
```
Captures MUST execute the exact same render graph as live presentation so 3D meshes, depth, fog, wipes, and E-mote state are preserved verbatim.

### 5.2 Target 7-Method `RenderBackend` Abstraction Contract
> **Note**: `RenderBackend` is Urgal's **target abstraction contract**. In `siglus_rs`, `render::Renderer` (wgpu), `render::horizon::Renderer`, and `render::vita::Renderer` currently implement methods 1–6 as inherent backend methods and implement method 7 via `impl FrameCaptureBackend`.

| # | Method | Responsibility |
|---:|---|---|
| 1 | `adapter_name(&self) -> String` | Report active GPU/driver identifier (e.g., Lavapipe vs Godot RD Vulkan). |
| 2 | `logical_size(&self) -> (u32, u32)` | Return current logical canvas dimensions. |
| 3 | `resize_with_logical_viewport(&mut self, surface_width: u32, surface_height: u32, scale_factor: f32, logical_width: u32, logical_height: u32, viewport_x: u32, viewport_y: u32, viewport_width: u32, viewport_height: u32)` | Update physical surface, DPI scale, logical canvas size, and physical viewport rectangle. |
| 4 | `set_wait_display_vsync(&mut self, wait_display_vsync: bool)` | Apply Siglus `wait_display_vsync_total` present-mode setting. |
| 5 | `clear_runtime_image_textures(&mut self)` | Evict cached GPU textures on scene/archive reload. |
| 6 | `render_frame(&mut self, images: &ImageManager, frame: &RenderFrame) -> Result<()>` | Execute the full frame render graph to the presentation surface. |
| 7 | `capture_render_frame(&mut self, images: &ImageManager, frame: &RenderFrame, logical_width: u32, logical_height: u32) -> Result<RgbaImage>` | Execute the identical render graph offscreen and return RGBA8 readback (`FrameCaptureBackend`). |

### 5.3 Native IR-only CPU framebuffer lease ownership (#808)

The production Siglus Vulkan path selects `RENDER_IR` and consumes only its
native draw plan and leased texture pixels. Previously the same owner step
also allocated, cleared and composited a complete software framebuffer,
although `FRAME_DIRTY` was not returned. IR-only ordinary and global-WIPE
frames now retain the actual submitted sprite order, only the ordinary CPU
geometry and immutable ordinary image allocations during the same owner
step, then defer that fallback work. They do not retain a live ImageHandle,
whole sprite, unrelated E-mote/material owner or mesh data for CPU drawing.
An explicit v1 framebuffer acquire materializes the same existing
software operation once for that captured frame, including the existing
ordinary-image fallback for E-mote; it never resolves a live ImageManager
handle after the step. Subsequent same-frame leases share that allocation
but keep their distinct ABI lease IDs. Earlier CPU and IR leases remain
independent through image replacement, later steps and resize. CPU/HYBRID and inherently flat RealLive/AVG32 captures remain eager;
no new ABI mode, shader, rendering capability or numerical gate is asserted.

The generated ordinary project exercises actual normal VM rectangles and a
normal key transition. Before this change the real IR-only owner retained
76,800 CPU framebuffer bytes on its first 160x120 visible frame despite
only acquiring IR. With this change three ordinary frames retain none until
explicit acquire; the resulting complete RGBA8 bytes equal the separately
eager native instance, including a 1281x721 resize (3,694,404 RGBA bytes).
The tests also hold both old native texture and CPU leases across real steps,
replace an image in place before materialization and drop its manager,
check visible/hidden E-mote fallback and a foreign image handle, and drive
real authored global WIPE back to ordinary rendering plus flat-engine IR
leases. The global-WIPE path freezes only the needed same-frame geometry
and pixel allocations, preserving the basic WIPE completed-scene row-strip
math, endpoint selection, and prior non-basic CPU approximation on explicit
acquisition. The real authored transition at 160x120 and 1281x721 produced
28 complete native frames including 12 live WIPE frames. Direct comparison
of 52,850,556 bytes of old/new IR, ordered descriptors and their pixels, and
explicit CPU ABI RGBA was exact. The IR-only owner now holds zero CPU
framebuffer bytes for each live transition until acquire (formerly 76,800
and 3,694,404 bytes). The local compact unoptimized native step medians from
30 live samples per extent changed 1,478 to 671 microseconds and 28,090 to
623 microseconds; no GPU or handset timing is implied. These establish
removed redundant CPU raster work and v1 lifetime equivalence, not a new
software renderer capability or numerical parity claim.

---

## 6. Dual-Backend Lockstep Differential Verification Protocol

To guarantee 100% rendering parity between the **Reference Oracle** (`siglus_scene_vm` headless `wgpu` on Mesa Lavapipe) and the **Target Backend** (Urgal Godot 4.7 `RenderingDevice`), every rendering PR must pass a 3-stage lockstep gate:

1. **Stage 1 — Logic & Command-Graph Diff (`UrgalRenderIR` -> `render_lockstep_diff.py`)**:
   - Both backends emit a Schema v1 normalized draw-plan JSON (`addons/urgal_core/render/urgal_render_ir.gd` for Godot).
   - `diff_draw_plans()` compares pass count, pass order, render target switches, scissor rects, transforms, blend/depth flags, texture keys, and uniforms (with explicit float epsilon, strict bool-vs-int typing, and NaN/Inf fail-closed).
   - Fails immediately with the exact first divergence path (e.g., `passes[1].commands[3].blend_state.blend`).
2. **Stage 2 — Pixel Diff (`render_lockstep_diff.py`)**:
   - Compares RGBA8 readbacks from `capture_render_frame()` at identical logical resolution and virtual clock tick.
   - **`2d_wipe` mode**: Strict `max_abs_diff <= 1` LSB across every RGBA channel of every pixel.
   - **`3d_emote` mode**: Interior pixels MUST satisfy `max_abs_diff <= 1` LSB; rasterization/MSAA silhouette edge pixels (identified strictly from the Oracle reference frame via gradient + 1px dilation) are bounded by `edge_max_lsb` and `max_edge_mismatch_ratio`.
   - On failure (or when requested), optionally emits a 4-panel diagnostic PNG (Reference / Candidate / Amplified AbsDiff including Alpha / Gate-Violation Mask) when Pillow is installed.
3. **Stage 3 — Multi-Frame Feedback Drift Gate (`render_lockstep_diff.py`)**:
   - Runs virtual-clock `FrameCapture` and E-mote `feedback` loops across `N` frames and evaluates the Stage-2 diff series.
   - Fails if any frame violates its per-frame gate, carries non-finite/invalid metrics, OR if error drifts upward beyond configured `max_drift_delta` / `max_upward_slope` / `max_max_delta` (including mid-sequence peak spikes), catching subtle rounding accumulation in persistent render targets.


### Ordered device command aggregation (shared renderer work, #808)

The Godot local RenderingDevice execution uses a neutral `UrgalRdCommandBatch`
for command/fence and RID lifetime only. Each existing compute dispatch still
ends its own compute list, and an Overlay backdrop copy is still a distinct
GPU command. Godot 4.7's `RenderingDevice::compute_list_end` records resource
usage into `RenderingDeviceGraph`; `buffer_copy` records the same source/dest
resource trackers, and the graph inserts dependency barriers. No shader, pass
ordering, input texture, geometry, blend equation or numerical gate changes.

A successful full render closes one owned batch before it can publish a frame.
An actual CPU observation (including E-mote history materialization or final
framebuffer readback), bounded command/upload/retired-target residency, or
failure cleanup closes recorded GPU work with submit+sync. Command-local
uniforms and uploaded buffers, and logically retired targets required by
pending commands, survive to that fence; their dependent uniform sets are
released first. An already retired target cannot be borrowed again. Non-frame
callers and the test oracle's explicit historical mode remain synchronous.
This deliberately does **not** remove the full-frame CPU readback/upload or
change E-mote target representation, which are separate work. GLES and native
CPU behavior are unchanged.

The existing Vulkan matrix still runs all unchanged independent WGPU/IR/pixel/
temporal gates. It also replays the rich generated plans and the real authored
64x48 global-wipe interruption/restart sequence on the same device with every
command fence restored, requiring identical plan bytes and every RGBA8 byte,
identical actual dispatch/copy/readback counts, no live batch, and at least one
frame with fewer explicit submit/sync pairs. The original cold-first A/B reduced explicit fences but was not a
valid speed comparison (rich cold batch 621572 µs versus later synchronous
50817 µs on the recorded llvmpipe runner). Each timing series therefore
reuses one actual local RenderingDevice in one Godot process, runs one complete
synchronous and one complete batched warmup, clears scene/history/lease
backings between full replays, and measures both orders (sync→batch then
batch→sync). Every repeat, including both warmups and the original cold
capture, must again match every input-plan and RGBA8 byte. Device identity,
replay order, and closed resource lifetime are required; per-repeat totals,
median total time, and pooled p95 exclude warmups. The result measures only
this device/fixture, without a hardware-independent speed claim. The direct Vulkan contract additionally checks a known green draw,
GPU-only copy, later red overwrite, independent snapshot and final target,
then deferred retirement and failure cleanup before a fresh frame. Headless
lifetime recording validates fence/resource order only, not GPU rendering.

### Main-graph resident ordinary 2D output (shared renderer work, #808)

The explicit resident entrypoint uses the same validated ordinary single
main-pass commands, sprite packer, shader and GPU Overlay copy as the
qualified local renderer, on Godot's actual main RenderingDevice render
thread. It records one final packed RGBA8 storage-buffer-to-sampling-texture
resolve into a fixed-size reusable owned texture (at most two live targets
for an explicit old/new presentation handoff). It does not allocate
an ImageTexture copy, read the final framebuffer into CPU memory, or submit/
sync the main device. Godot 4.7 (5b4e0cb0f) records draw-graph dependencies
when each compute list closes; free_rid queues resources for the current
frame's deferred disposal and _begin_frame waits the corresponding fence
before destroying them. Uniform sets retire before backing buffers; the
main-graph logical retirement budget is not a fake physical fence. Command
and temporary upload limits count the whole logical frame, while the
ordinary stateless target budget accounts for clears and Overlay's reused
snapshot. The local command submission and shader/numerical gates do not
change. The first explicit scope refuses mesh, global wipe and E-mote
history, foreign/oversized targets and resident generation reuse.

A resident target advances its generation only after recording the actual
resolve. An observer can explicitly request an asynchronous snapshot of
that exact still-current generation; older generations cannot be
re-requested after overwrite. Godot's texture_get_data_async captures
request-time bytes. The normal submission returns the texture owner and
generation, not CPU pixels or a scanout assertion. The main graph admits at
most three outstanding explicit capture requests and at most 64 MiB of
logical raw RGBA payload across all resident owners. A denied request
returns false; completion retires only its own ticket, and incomplete
callback bytes are not a valid observation. Release/dispose does not reset
that admission budget. Godot's texture download request retains the
request-time graph copy and staging indices, and `_stall_for_frame` maps
those bytes and calls back on the rendering thread before frame-deferred
physical disposal. The caller must not mutate scene objects from that
callback. These bounds are not a total physical VRAM/staging allocation
claim. A caller binds the
Texture2DRD on the scene thread and detaches it before releasing the target
on the render thread. The shared framebuffer never emits its CPU-image
signal or exposes stale CPU pixels on this attachment; a subsequent CPU
presentation atomically rebinds its own ImageTexture only after preparing
the complete new frame, including first use and resolution changes. A
rejected local render retains the old display and emits no CPU submission.

The existing hosted Vulkan job additionally discovers eligible ordinary
frames from its already-qualified rich plans and authored VM interruption/
restart sequence at both small resolutions. It uses the same actual local
comparison output, then reads distinct exact generations asynchronously
(including two writes before the first callback), requires all pixels
byte-exact and zero ordinary CPU readback/local-submit/sync counters, and
compares two distinct actual Texture2DRD canvas outputs with their
independent ImageTexture presentations. An appended invalid affine draw
fails after genuine earlier GPU work; its cleanup must leave the prior
resident generation byte-exact and ready for a later fresh frame.
Wrong-size/generation, bounded target ownership and actual teardown are
checked. The real GPU control also saturates three pending requests across
an independently rendered then released target, refuses a fourth, verifies
all three exact request-time completions and admits a new exact request
after retirement. The fallback control executes the normal independent local renderer
on a genuinely different verified plan while the resident target is still
bound. A rejected plan must preserve the resident owner; the successful
retry must emit exactly one CPU-image submission and a distinct exact
visible canvas, not a provisional black frame. These are explicit main-graph acceptance
tests, not default gameplay, commercial-original parity or handset
performance claims. Product integration must preserve VM/input pacing and
owned capture generations; the existing normal local path remains default.

The shared `UrgalRenderTexturePacket` separates native capture from renderer
allocation. An owner-thread capture stream holds at most the preceding
complete frame, deduplicates content keys and alias bindings and transfers
changed content once. Its packet contains a distinct stream token, sequence,
and an explicitly witnessed native step index when the caller has acquired
the exact matching IR on the same live host. Capture refuses a changed step,
owner, thread, ambiguous alias or malformed descriptor before publication;
it inherits the native bridge's existing 512-descriptor / 128 MiB complete
packed-byte bound (including duplicate descriptors), before backing reads;
legacy generated replay has an unlabeled native step and separate sequence.
PackedByteArray is reference-shared in Godot: the payload detaches once
from the host, exposes read-only metadata and copies only on explicit
inspection. Audited internal renderer upload/reference paths borrow that
backing read-only; each consuming renderer owns its own bindings, RID and
retirement. The ordinary synchronous path uses this same packet contract.
The existing hosted main-graph lifecycle replay now captures the actual
native-lease fixture packets on the scene thread, queues two distinct
immutable packets to the render thread and later executes the ordinary local
fallback from the same earlier held packet without rereading the source.
This enables (but does not yet activate) a production asynchronous main-graph
presentation session with separately owned input/VM/frame epochs.


### Shared renderer-device texture bindings

The immutable frame packet remains a source-side snapshot; the neutral
`UrgalRendererTextureBindings` owns only the consuming renderer's logical
names, local entry IDs and reference counts. Native packet aliases borrow
one immutable payload without another host transfer or pixel copy. Manual
registrations detach their input, and renderer-owned auxiliary tables
can borrow an entry through the same local accounting. Other owners
cannot bind to those tables, even when the requested name is empty. The renderer device owns
actual RIDs and supplies retirement callbacks only during each mutation;
neither native ownership nor another renderer's numeric IDs are reused.
Full device clear resets the binding/source epoch in place, invalidating
held pre-reset entries while preserving monotonically allocated local IDs;
it does not individually retire resources a second time. Siglus' E-mote
feedback/history rules remain in the Siglus compositor, not in this cache.

The shared contract probes ordinary aliases, auxiliary borrowers, foreign
and pre-reset entry rejection, independent native packet consumers and
last-borrower retirement. The existing Siglus actual device residency,
texture-transfer, feedback, dispatch and three-stage render fixtures also
exercise the same shared cache. This is a code-sharing boundary, not an
expanded renderer effect claim or a change to the production backend default.


### Shared actual RenderingDevice texture cache

`UrgalRdTextureCache` now owns the existing storage-buffer uploads and
explicit linear-mip sampled images/dummies/sampler. It is tied to one exact
logical binding owner, actual RenderingDevice, command batch and owner thread.
It never frees the device itself or accepts a local fence policy for the
borrowed main graph. The same verified storage and sampled texture bytes,
mip behavior and unknown-size backing retirement through the existing batch
remain unchanged. Independent engine shader/affine/blend semantics remain
outside the cache; linear-mip sampling is explicitly selected, not a default
for every engine. Missing declared, foreign or pre-reset entries cannot
silently turn into dummy textures or collide with another owner's local ID.
The full logical/device cache reset removes its own RIDs and cannot make an
old ID refer to a newer backing. A mutation retirement callback also carries
its exact device epoch, so even a retained earlier callback cannot release a
reopened device allocation of the same still-live logical ID. No new
software raster effects or backend
default changes are involved.

The existing strict actual GPU matrix verifies storage texture reuse,
sampled wipe/mesh reuse and all prior ordinary pixels/frame lifetime.
Additional actual-device controls exercise two logical owners on a genuine
device with equal local IDs but distinct backing/color, thread and device
refusal, held old entries through cache reset, and fresh exact upload after
teardown; a real ordinary compute draw checks complete texture and failed
declared/foreign texture behavior. Headless checks assert unavailable-device
refusal only, never simulated GPU success.

The opt-in shared scene presentation session now owns one in-flight frozen
normalized JSON plan, immutable texture packet, exact native generation and
stream/epoch. The render worker exclusively owns the injected renderer and
main-device targets, never the native VM or scene object. It renders into
one of at most two ping-pong targets, not the currently displayed texture;
a failed render returns the same frozen plan/packet for local fallback and
leaves the old scene intact. Same-size targets and wrappers are reused;
resize detaches the unused incompatible wrapper before allocation and the
old displayed wrapper only after successful new binding. Godot 4.7's
Texture2DRD valid-RID setter queues its actual render-thread update, so the
scene waits an explicit FIFO completion marker and exact RID/dimensions
before binding. Teardown waits its own exact FIFO termination marker after a queued setter
before detach and release, invalidates late observer receipts, and blocks
all normal presentation following a fatal control receipt. One lost close
marker may be requeued; persistent failure explicitly retains the targets
rather than freeing a potentially in-flight wrapper. One optional outstanding
capture is tagged to an actually accepted presentation, separate from
ordinary CPU signals. The existing hosted native lifecycle sequences test
one-flight, old canvas retained while pending, two exact distinct target
bindings, same-size reuse, actual render refusal, independently rendered
resize, and close during binding. This verifies presentation ownership,
not yet default native VM/input/audio pacing or a commercial game claim.


### Strict sampled RGBA8 transition attachments (validation scope)

The existing compositor wrote the current/next scene into packed storage
buffers, then manually interpolated four texels for warped lookup. Independent
native sampler isolation over the actual authored move/scale/raster matrix
reproduced eleven of the twelve prior one-LSB temporal signatures by changing
only this lookup. This is not evidence all previous failures had one cause.

The new opt-in **validation** path makes the two mutable scene attachments
RGBA8 storage-and-sampled images. It writes directly to the same physical
image through the existing sprite compute shader, and the existing WIPE
shader reads that image through the shared base-level linear clamp sampler.
No packed-scene-to-image copy, CPU intermediate readback, second device,
or duplicate immutable texture cache is involved. Clear commands are
quantized before Color conversion and count against the existing command
batch; image owner, exact extent, active frame epoch, exact cache incarnation,
linear sampling format support, and delayed physical retirement are checked
separately. Prior-frame mutable targets cannot be borrowed merely because
the device/batch pointer remains live. Allocation accounting includes
early-retired images in the same frame, not only the live RID table.

Qualification initially covers the three full-size independent cleared
scenes, fixed-front/basic WIPE (0–2), and move/scale/raster families
(200, 210–215, 220–221), with an optional actual draw continuation onto the
completed output. The existing sprite, mesh and E-mote compute producers
share the same typed target access. Overlay has an explicit copy-source
capability and takes exactly one same-format pre-group snapshot when the
established group semantics require it: this necessary snapshot is not a
packed-scene conversion. The shared command batch tracks image snapshots
as a subset of copies.

Versioned E-mote prepasses use the same TargetFrame transaction for fresh,
same-version, replacement, feedback and failed-frame semantics. A completed
typed image is sealed (no more writable access), with an exact immutable
device lease separate from immutable CPU texture uploads. Same-frame
sources borrow the actual image. Prior accepted versions can be borrowed
only through their exact owner/lease; new candidate versions are published
only after the whole accepted frame/fence. A failed frame drops provisional
leases without replacing committed prior versions, and inactive/replaced
versions retire through the existing command batch. Existing source shader
sampling arithmetic stays identical; there is no intermediate CPU readback
or upload of a completed E-mote image. CPU history is explicitly not
promoted into a typed version.

Incomplete/aliased bindings, unsupported source/mip/effect scope, missing
explicit version or clear, unavailable storage/sampling/clear capability,
or failed pipeline/command execution refuse this required validation path.
It is not the current default, main-graph presentation qualification, or
a claim the other effects are complete.

Local independent source proof: glslang/spirv-val validated fourteen exact
GLSL variants (ordinary and typed producers, typed source/Overlay bindings,
and WIPE compositor). Actual offscreen Vulkan on Mesa executed the exact
typed sprite/WIPE SPIR-V modules, real production-packer authored
parameters and fresh RGBA8 transfer clears. Both 64×48 and 65×49 generated
move/scale/raster VM sequences matched independent native WGPU **135/135
byte-exact** (270 frames, all 54 complete temporal sequences); separate
producer/native sampling checked 540 exact intermediate images. The
existing basic WIPE0/1/2 sequences additionally matched native CPU and
independent WGPU exactly in all 36 frames at the two extents.

The same actual local device then ran the exact established packed-buffer
and typed SPIR-V producer variants over 28 existing rich controls: seven
mesh, four E-mote versions with actual stencil and feedback, two real
WIPE1 Overlay/OVER plans, and all other selected Overlay groups. For
ordinary main-scene controls, a fixed-front endpoint wraps the already
generated source plan for typed destination comparison; the two real WIPE
plans remain unmodified. All 28 new/established shader A/B frames were
byte-exact; all 28 retain the existing native WGPU comparison limits (19
byte-exact to that independent reference; remaining prior mesh/E-mote
max 3 LSB). Exactly 23 necessary pre-group snapshots (21 image→image and
2 unchanged output-buffer copies), no conversion copies. Actual typed
feedback used the previous version image; all four same-version reruns
reused that exact physical image without re-rendering the prepass and
matched pixels. A late failure after actual staged feedback producer
dispatch discarded its new backing with no final readback and preserved
the accepted prior texture until successful replacement. These are local
shader/driver/fixture proofs, not actual Godot integration certification.

The existing hosted Vulkan matrix reuses its independently verified
generated WGPU and ordinary Godot references. It runs the unchanged full
matrix first, then strictly compares all 270 selected move/scale/raster
frames with the same Stage 1/2 limits and strict Stage 3, all 36 basic
WIPE controls byte-exact, and all 28 rich producer frames byte-exact
against the existing qualified ordinary Godot output. Typed receipts
enforce exact necessary snapshots, explicitly qualified image versions,
same-version/replacement/failed-feedback rollback, one final readback,
one aggregate fence and no outstanding transient targets. Unknown paths
are not counted. Real Godot RD integration and physical Android storage
image read/write, sampling and lifetime behavior remain mandatory before
production promotion; headless checks never report GPU success.


### Direct sampled transition output on the owned presentation graph (qualification)

The preceding typed attachments still wrote the completed swapchain into
packed storage before a final output operation. For strictly qualified,
independent full-size WIPE scenes and their sprite/mesh continuation, the
same compute shader now writes every pixel directly into the existing
scene session's non-displayed RGBA8 presentation image. The common resident
target owner loans that exact image and current size/generation to its
already-owned command batch; the typed transient table borrows rather
than allocates or retires the actual output. The same image is read/written
in place by OVER, with the existing necessary pre-group Overlay snapshot
if its established semantics require one. There is no buffer-to-image
resolve, copy-format conversion, ordinary readback, additional rendering
device, local fence, cache, or parallel renderer. The main graph records
direct-presentation and resolve counters separately from the existing
local compute-only fence receipt.

The loan invalidates prior spare observability immediately, because a
failed direct frame may have written pixels before a later command
refused. Only the exact frame owner, size, generation and active batch
epoch may use it; a loan cannot release/seal the resident RID, a completed
write proof permits one direct publication, and failure returns it without
making either old overwritten or failed generation capturable. Previously
queued observer snapshots are independent and remain valid. The scene
session stages only into its non-displayed spare; it preserves the old
visible target until the actual Texture2DRD binding acknowledgment, then
reuses both targets. No retained E-mote image history is qualified here:
the four versioned rich prepasses remain explicitly unadmitted until
their image version transaction can commit at this same scene
acknowledgment instead of an earlier render submission.

Local independent same-device Vulkan source proof validated all fifteen
exact shader variants, including the existing WIPE shader's direct image
output variant. The generated move/scale/raster 270 frames at 64x48/65x49
and independently exact native CPU+WGPU basic sequences (36 frames) were
byte-exact. On the same actual compiled typed producer source the 24
no-history rich controls were unchanged byte-for-byte. All five direct source series used exactly two persistent physical output
images each (330/330 frames exact against the established typed output);
there were no output resolves or conversion copies. Their 23 necessary
Overlay snapshots were all same-format image-to-image copies; basic
needed none. The single explicit test capture per frame is an observer,
not part of ordinary presentation. This confirms shader and physical
image allocation/dispatch behavior on local Mesa Vulkan, not actual Godot
or physical Android qualification.

The existing hosted Vulkan gate reuses all independently verified typed
references, without generating another native oracle: all 270 sampled,
all 36 basic, and each of the 24 qualified rich frames must match exact
main-graph capture. A raw capture matrix never binds its repeatedly
written image to the display; the same existing scene-owned session
independently verifies distinct actual canvases, frozen packets,
non-displayed spare writes, late failure after real commands, pending
observer preservation, ping-pong identity, resize and close. The four
unqualified history plans cannot be counted as direct output.
Unsupported real RGBA8 storage/linear-sampling/copy capability returns a
refusal (not equivalent software success). The production path remains
unchanged pending actual Godot hosted and physical Android proof, complete
native VM/scene pacing, and the retained-history acknowledgment contract.

### Scene-acknowledged retained image versions (subsequent qualification)

The four generated versioned E-mote plans omitted from the raw direct
capture path above can use the same physical transition image and common
scene-owned presentation session. The producer's completed image is sealed
as a provisional GPU lease. A candidate is validated while its frame owns
the mutable resources, then validated again after the command batch closes.
Its history transaction is separate from its staged final output image.
It cannot change the renderer's accepted history, permit a next frame, or
be cleared by another texture packet before the exact scene decision.

The scene owner validates the actual Texture2DRD binding and, only for real
history replacement/retirement, requests one explicit render-thread
finalization for its exact epoch, target, generation and previous display
owner. The old presentation references remain owned until the finalized
receipt returns. A stateful acceptance does not expose a completed frame or
its observer capture before this receipt. No GPU fence, intermediate
readback, shadow CPU history, pixel copy or additional renderer is needed.
A same-version immutable reuse changes no history and retains the original
stateless handoff without the extra stateful acknowledgment. If the scene
rejects a valid completed candidate or closes while a new texture binding
is pending, the renderer discards provisional versions and invalidates
that image generation; already queued observer bytes cannot be admitted
as a successful scene observation. Mismatched finalization is terminal;
old owned presentation references can be restored without re-rendering
while the session retains both targets for safe close.

The independent local Vulkan proof extends the same exact source-packed
direct shader run to all 28 rich frames, including actual versioned
source plans 1, 5, 100, 101. All 28 old typed → direct output RGBA8 frames
are byte-exact on the local device. Four same-version physical rerenders
reuse their exact retained source image with no prepass recreation. 32
accepted direct frames reuse exactly two physical final images. In the
actual 100→101 feedback case, both a late producer failure and a separately
completed final spare followed by simulated *scene decision discard*
preserve the actual previous version-100 image; no output observation
or accepted spare advance occurs until the successful same-plan retry.
These are real offscreen Vulkan dispatch, image lifetime and fixture
results, not a local Godot scene acceptance measurement. All 23 required
Overlay snapshots stay same-format; no output resolve or conversion.
Prior independent native WGPU residual limits for rich frames are unchanged.

The existing hosted actual Godot direct gate keeps the 24 no-history rich
raw capture controls and additionally submits the full chronological
28-frame rich sequence to the existing scene-owned session. It verifies
actual exact canvases/observer bytes, four fresh version transactions,
four immutable same-version repeats (no stateful commit), five stateful
commit/retirement decisions, late malformed producer after real feedback,
valid completed GPU candidate refused by the scene, exact fresh retry
against the still-accepted old version, and a fresh version discarded on
close before the real binding barrier accepts it. It explicitly checks the
pending stateful phase does not expose the scene owner generation or
capture. Headless checks cover source eligibility/protocol refusal, not
successful GPU scene output. Hosted complete matrix and physical Android,
native VM pacing and production promotion remain separately required.

### GPU-cleared UNDER attachment on the direct graph (subsequent qualification)

The direct main graph now writes the independent full-size UNDER pass into
the same shared mutable RGBA8 storage image owner used for current/next,
rather than creating and uploading a full packed CPU clear. The compositor
loads the exact integer pixel through storage-image access and the same
UNORM8 quantization; it does not filter or convert UNDER. It explicitly
requires three distinct typed source images and the exact borrowed final
destination. The existing local typed reference retains the packed UNDER
buffer, so its comparison is independent from this new representation.
The direct receipts must record three real scene clears, plus any genuinely
fresh E-mote prepass clears; every required Overlay snapshot is now a
same-format image-to-image copy. No new device, extra resolve or readback.

Independent actual local Vulkan compared the exact previous compiled
direct-output SPIR-V module with the new typed-UNDER variant, reusing the
other exact producer source and immutable parameters. All 334 authored
frames at 64x48/65x49 (270 simple, 36 basic, 28 rich) are byte-exact across
that representation change. All 306 simple/basic frames are also exact
independent native output; rich keeps the same prior independent WGPU
limits (19 byte-exact, remainder max3). The four real history versions,
same-version repeats and both previous-version rollback controls stay
exact. The final two resident image identities do not change.

A focused **constructed** control reuses all fifteen existing generated
ordinary Overlay command sets, putting their unchanged draw order and
clear on UNDER. Both affected scenes are transparent, and the compositor
is an actual authored type200 alpha-over control (WIPE1 deliberately
ignores UNDER and would produce a vacuous transparent image). The
independent original ordinary reference has 46,080 nonzero-alpha pixels
over the fifteen frames, including the actual 2,064 partial-alpha pixels
and one opaque-black Overlay case. All fifteen constructed outputs match
that independent original generated reference and the old/new actual
Vulkan shader outputs byte-for-byte. Their seventeen necessary backdrop
snapshots change from packed buffer copies to same-format image copies
without adding another copy. The existing hosted matrix reconstructs
this exact source-derived control, compares its independent original
ordinary/typed-buffer baseline byte-exact, then the actual direct image
and normal scene-owner receipts with all seventeen snapshots, no resolves
or local fences. A clear-only or all-transparent result cannot pass.

Avoiding a full 1920x1080 packed RGBA8 UNDER seed removes 8,294,400 bytes
of CPU clear/upload data per qualified logical frame (calculated from
extent/format, not a measured FPS, driver-transfer or Android claim).
Actual hosted Godot and physical Android still must pass; this does not
qualify additional untested native effect families or product pacing.

### Direct ordinary authored scenes (subsequent qualification)

Ordinary native main passes now use the same strict direct resident
graph, without converting a normal plan into a synthetic WIPE or
resolving packed output. Its explicit authored main clear writes the
borrowed final RGBA8 image through the actual shared image owner. A
clear-only frame can seal that written loan with zero shader dispatches.
Ordinary sprite, mask, Overlay, mesh, E-mote and versioned prepass
producers reuse the same integer-preserving typed shaders, texture owner,
required snapshots and scene-acknowledged history transaction. An
independent main pass must have an explicit clear and exact swapchain
extent; an unrelated pass/source cannot be mistaken for a qualified
one. Strict direct owners allocate only direct-storage targets and do
not instantiate the legacy packed sprite or output resolve pipeline.
The common image capability is checked on the real owner. Producer
variants compile on their first actual draw, and the WIPE variant only
on its first actual WIPE, not on an ordinary or clear-only frame.

The local exact source-packed Vulkan proof selects the **51 unmodified
ordinary plans** from the existing 59-frame generated/native WGPU
sequence. All 51 packed-baseline → direct-image frames are byte-exact,
including the real four retained E-mote versions and both rollback
controls. There are 55 accepted direct frames with four same-version
reuses on two actual final images; the 17 necessary Overlay snapshots
remain, now same-format image copies rather than packed buffers. 34 of
the 51 frames also match the independent native WGPU output byte-for-byte;
the remaining prior rich comparison limit (maximum 3 channel LSBs)
is unchanged, not waived. No extra output resolve, conversion copy or
ordinary readback is used. Three separately constructed analytical
13x9 clear-only controls (opaque color, partial alpha, transparent
black) matched independently calculated exact uniform RGBA8, old packed
and new direct Vulkan output, with no producer or snapshot commands.
These are actual offscreen Vulkan GPU-API computations on local Mesa,
not a local Godot main-graph or physical Android qualification.

The existing hosted Vulkan matrix now also replays those same
51 ordinary source plans against the already generated independent
ordinary Godot reference, through the actual direct image owner.
It uses 47 no-history raw captures and all 51 normal scene-session
submissions, including the four stateful plans, previous-version
rejection/retry, same-version reuse, and ownership/retirement controls.
The strict owner additionally proves exact clear-only output after an
explicit observer capture with zero producer dispatch, resolve, copy or
local fence. The ordinary-only owner must never compile the unused
legacy or WIPE pipelines; the prior actual WIPE matrix must compile its
WIPE pipeline when needed. The eight actual WIPE frames remain outside
the ordinary count and must not be counted as ordinary success;
three source mask-900 transition plans are still unqualified by the
strict direct graph. Existing CPU/packed reference comparisons remain
separate from this new hardware route. Product promotion, full native
VM/scene pacing and supported device/Android qualification remain
separate gates; an unsupported branch does not become a success by
falling back.

### Complete authored native transition families (subsequent qualification)

The existing typed compositor now qualifies the finite actual Siglus
generated-mask family, Shimi, raster/move/scale, mosaic, explosion blur,
external mask/rotate, and native page 300/301. No separate effect shader
or copied renderer is introduced. The mask is the immutable native
texture's actual mipmapped RGBA8 sampling binding from the existing
cache; it cannot borrow mutable scene or history attachments. Native page
commands require their actual complete projected geometry (the shared
packer clips it as before). A page pass is a full-screen compositor,
not an ordinary clear or approximate historical page split. Unknown
effect selectors, missing required effect constants and absent/malformed
page geometry remain refused. The three explicit authored upstream
fallback selectors and absent external-mask reference controls preserve
the already verified upstream reference fallback; their commercial
original effects remain explicitly unverified.

All 637+637 unmodified native generated VM plans were packed with the
production parameter and page geometry packers and actual Godot RGBA8
mask mip generation. Local independent same-device Vulkan verified
1274/1274 direct frames within the unchanged strict native-WGPU bound,
1272 byte-exact, against 1006 exact old packed outputs. The only remaining
two nonexact direct frames are 64x48 type300 option [0,1200,0] at actual
indices 565 and 568: one pixel apiece, respectively three and one
channels at one LSB. No frame's independent maximum error worsened.
The unchanged existing full native verifier accepts every strict
temporal sequence (including 10/10 page sequences per extent, 61/61
generated mask sequences and 6/6 explicit reference fallback sequences).
All 306 generated mask frames and 25 external mask frames per size are
byte-exact. Independent page midpoint, moving rectangle and mosaic
controls remain exact/strict as previously defined.

The full 59-frame unmodified ordinary mixed plan sequence, including the
eight actual WIPEs (three real mask900), and four retained E-mote versions
is byte-exact old packed → direct image on the same device. 63 accepted
frames from four actual same-version repeats reuse two physical final
images. The true version100→101 feedback late failure and fully drawn
scene-decision discard retain the previous source image. All 23 required
Overlay snapshots remain same-format image copies. Native independent
WGPU comparison: 40/59 byte-exact, the pre-existing rich maximum3
unchanged; no intermediate output resolve/copy or software parity
claim.

The existing hosted Vulkan lane now consumes the complete generated
637+637 input, not just the prior 135+135 typed subset. Its complete
typed local reference must pass the unchanged strict all-frame and
temporal controls, and the actual sampled direct main graph must
byte-match this exact independently verified typed reference. The prior
135 selected controls reuse the exact receipts/IR/bytes from the full
actual execution (no redundant selected renderer). The raw ordinary-only
owner still validates its no-WIPE/lazy-pipeline contract independently
of all 59 actual mixed chronological scene-owner submissions. No local
Godot actual GPU or physical Android result is claimed here.

The rich local sampled history control now distinguishes two actual
failure stages on the same native feedback frame. Malformed native
WIPE constants are rejected by preflight before creating a new batch;
all prior accepted image leases, backing RIDs, version metadata and batch
counters must stay unchanged. A separately malformed final sprite has
valid pass structure and fails only at affine parameter packing, after
actual feedback and WIPE commands have been recorded. That late failure
must preserve the same physical versions, leave zero transient targets,
pending submissions or deferred resources, and retain the existing
nonzero clear/dispatch assertions without any readback. The subsequent
unmodified source frame still has the original strict independent
pixel comparison and replaced-version retirement checks.

Godot 4.7 (5b4e0cb0f) separately emits a shutdown-thread diagnostic
in hosted X11 separate-render-thread runs; this was already observed
after successful scene-owner retirement before product promotion.
Upstream assigns the global RenderingDevice to the worker in
`RenderingServerDefault::_assign_mt_ids`. Its worker shutdown does not
reassign that borrowed global object's owner before display-server
destruction on the main thread, where `RenderingDevice::finalize` checks
the original thread. The existing Vulkan job includes an empty-project
control which observes the actual global device on its render thread
without any Urgal resources. Its shutdown warning is reported as
observed or not reproduced, not suppressed; no engine-owned local
device or resident image lifetime assertion is weakened.

### Native ordinary transparent-target alpha component

The actual native order-limited WIPE200 generator now emits seven
chronological 64x48 frames for each of the five script-addressable
OBJECT.BLEND values 0..4. An opaque blue stationary UNDER and two
independent alpha96 moving source rectangles per side are produced
by real native script commands. The first moving layer is Normal;
the second has the actual selected blend property. Their transparent
affected targets and native blend values are verified by the producer,
not patched into a reference plan.

The upstream WGPU hardware pipeline uses the independent saturated
ONE+ONE alpha component for Normal, Add, Sub, Mul and Screen; the
native CPU compositor already uses saturating alpha addition.
The prior Siglus sprite compute shader incorrectly used source-over
alpha for these alpha-blended ordinary modes. Two alpha96 overlapping
sprites thus wrote 156 instead of native 192. Their RGB blending math
was not the problem; the subsequent native WIPE composited that
incorrect affected coverage over stationary UNDER. Independent overlap
expected Native/WGPU frame-zero RGBA8 are (42,68,49,255),
(68,68,49,255), (68,0,49,255), (42,0,49,255), (68,68,49,255)
for OBJECT.BLEND 0..4 respectively. The prior Normal example emitted
(34,55,78,255). Opaque blue (0,0,200,255) remains outside the affected
source. Only the ordinary alpha component is corrected in the common
Siglus compute shader source (all its target/source variants). Internal
Overlay, no-alpha-blend, E-mote, page shaders and other engine blend
contracts are not changed or requalified by this proof. The existing
native CPU fallback is not changed.

Actual accepted upstream WGPU versus prior physical Vulkan direct:
max29 per family, exactly 8,960 pixels/family above 1 LSB. The isolated
single-line correction on the same device yields WGPU = typed local =
resident direct **35/35 byte-exact** and the analytical overlap and
unaffected UNDER pixels are exact. In the old packed-buffer comparison,
three corrected Add frames retain their separate 1-LSB sampler-
interpolation difference (40 pixels each); the actual typed local and
resident direct paths are exact. The previously independently authored
637+637 complete effect frames and all 59 rich ordinary/mixed frames
are byte-identical old→corrected direct and corrected typed-local→direct;
no native WGPU maximum worsens (1 / 0 / 3). No tolerance is relaxed.

The existing actual hosted Vulkan lane now independently generates all
five native source fixtures, requires complete exact WGPU/typed-local
pixels and IR with unchanged batch/owner receipts, then exact direct
scene frames and no conversion copy, local fence or ordinary CPU
fallback. The source-pixel gate fails the actual prior physical
render at frame0 in all five cases and passes the corrected physical
local/direct outputs. These local Vulkan proofs are not native Godot
hosted or mobile device acceptance. The independent software replay
helper is not used as this WGPU oracle.

### Bounded ordinary sprite compute dispatch

The previous sprite program launched a full-target 8x8 workgroup grid
for every sprite, including tiny moving text glyphs. The existing shader
now receives only a workgroup origin and extent via its push constant.
It continues to evaluate the exact same absolute framebuffer pixel
centres, native scissor, coverage, UV, tint, mask, blend and alpha, with
the same full logical target binding and lifetime. No renderer, texture
copy, batch, draw ordering or fallback semantics are replaced.

The neutral affine coverage helper narrows to the trusted integer
scissor and a conservative f32 rectangle or Q8 affine bound. Bounded
f32 rectangle endpoint sums are covered with an additional one-pixel
guard. Exact axis-aligned Q8 quads (including reflections) keep their
horizontal/vertical side sign even after f32 arithmetic. For general
affine triangles, the helper only qualifies exact non-tie Q8 corners
in a bounded scalar domain. Exact area sign must exceed its f32 error
bound; any shader-accepted edge implies a true barycentric weight at
least -E/area, so the enlarged AABB retains all possible extrapolated
coverage. Degenerate/uncertain area, half ties or coordinates outside the
proof domain keep the original scissored GPU extent, and malformed
scissor or target metadata keeps the full grid. Empty/ambiguous geometry
still records the original dispatch. It never changes clipping or
qualifies an unsupported renderer operation.

Physical local Vulkan (one llvmpipe device, exact production sprite shader
variants compiled and validated): old saturated-alpha full-grid vs
bounded-grid outputs are byte-identical **1,374/1,374 per typed-local and
resident-direct path**. This comprises the complete 637+637 actual
transition source matrix, 59 rich ordinary/mixed frames (mask, Overlay
and genuine E-mote history/replacement/rejection), 35 independently
authored transparent-alpha frames, 3 additional actual native authored
affine frames and 3 real native text frames including the full 219-draw
page. Existing independent WGPU residuals, required snapshots and exact
ownership/rollback are unchanged. All non-sprite shader sources remain
byte-identical. The new native affine fixture executes real rotations,
negative and fractional scales, pivot, native clipping and blend
properties: 33 actual sprites, 27 general affine and six clipped,
physical workgroups 9,900→1,311. The three selected real text frames
contain 329 sprites and physical workgroups 2,467,500→8,158
(157,920,000→522,112 invocations), same dispatch count. The actual
complete 219-sprite hard/manual source page has 1,642,500→3,766
workgroups; the authored 42-frame chronological text source totals
30,105,000→108,432 (calculated from every production-packed sprite).

On six warmed alternating local Vulkan pairs with both pipelines
retained, identical full pixels each run, the three selected text frames
queue wall-time medians were 232.269→24.777 ms (local) and
232.813→28.286 ms (direct). Record medians 4.451→4.380 ms and
4.440→4.595 ms. For the three general frames, queue medians
3.655→2.893 and 3.956→3.132 ms; record 0.314→0.387 and 0.276→0.328 ms.
The production bound+push-byte packing measured on the actual 219-draw
text page was 0.504 ms median; 11 general draws 0.052 ms. Initial cold
shader JIT can cost substantially more than prior warmed shader (the
initial local general new queue 123.6 ms versus 3.8 ms); these are
warmed offscreen software-Vulkan numbers, not real Android GPU FPS,
a phone latency claim or complete game parity.

Existing hosted Vulkan adds the actual native affine fixture and
same-device old-full-extent vs bounded-extent exact complete-pixel
comparison using the same local shader and owner, with the complete
native texture packet and unchanged draw counts. Native source also
checks both full 219-sprite text scopes and the existing core-host
negative guards. All prior independent WGPU/typed local/main-graph
actual and native owner tests remain required. No tolerance change.

### Ordinary native player on the direct resident graph (product promotion)

The ordinary Siglus-family player now selects the real main
RenderingDevice when its native core and immutable texture bridge
advertise Render IR; it does not open a local RD to probe that choice.
An explicit unavailable hardware selection is refused. The existing
explicit/no-device CPU mode remains distinct. The native IR-only player
cannot present a CPU framebuffer, even if a malformed or rejected
hardware frame carries a CPU dirty flag. Hybrid, if explicitly
requested by a native caller, still presents only accepted IR.
Unsupported exact effect/pass/capability is a real hardware refusal,
not an admitted compatibility approximation. The exact direct receipt
also reports `upstream_reference_fallback` for previously documented
native reference-only fallback selectors or absent masks; it cannot
qualify those commercial original effect semantics.

The player uses the same shared immutable native texture stream,
resident presentation session and asynchronous owner retirement used by
Ethornell. It captures the native packet before another source step;
only the plan and frozen packet cross to the actual main render graph.
Each accepted frame has its exact native generation and device-owned
Texture2DRD. The initial hardware framebuffer does not manufacture a
provisional CPU black image. A pending native frame cannot advance the
VM, lose elapsed fractional milliseconds, or silently perform an
ordinary readback or local resolve. Actual PCM is drained during the
pending window; a warm same-size accepted frame permits the next
elapsed tick in the same scene callback, with its displayed image
protected by the pre-existing two-target owner. A zero-time receipt
retirement does not manufacture another native tick. Already-admitted
physical releases still enter the ordered native queue while the
previous frame is in flight; a new positional press cannot use a
not-yet-established or changed logical extent. Native close waits for
the real last presentation decision and transfers its exact pending
owner through the shared asynchronous retirement. Explicit observer
captures are separate from normal presentation, and never manufacture
CPU frame submissions or accept a stale/foreign generation.

The existing 96ms authored native `WIPE_ALL` fixture now also exercises
the **ordinary** hosted player with exact independent complete 160x120
mathematical RGBA8 for all five interior phases, Enter down/release and
pointer down/release through the normal native queue, including release
arriving while the pressed hardware frame is in flight. The user's
actual render owner accepts the whole native plan; no plan is replayed
from the reference directory. The genuine normal local CPU run uses 14
actual native ticks; its source packets and exact production packer
were independently exercised on local Vulkan. All 14 direct images
match both the mathematical authored plane and old packed output
byte-for-byte, with two physical final images and no required copies.
The independent RealLive six-frame and real native E-mote eight-frame
generated ordinary host sequences likewise match their independent
native reference on local CPU and source-packed actual Vulkan exactly
(the latter uses real E-mote versions 3, 5, 7 followed by five clear-only
frames). True native IR-only packet capture of these 14 frames verified
all generated material aliases and bytes, not merely parameter shapes.
The existing AVG32 authored fixture genuinely quits on its first native
step; its first IR|QUIT packet is source-qualified and its real normal
CPU first-frame quit passes. The existing four-frame renderer-only
oracle remains separately truthful, and the normal hardware quit gate
does not invent multi-frame native product pixel coverage.

The existing ordinary native MOV acceptance now requires real resident
generation/work receipts and explicit accepted image color observations,
not a CPU surface behind a GPU label. Local ordinary CPU audible,
silent, short/long-audio and restart synthetic fixtures all retain their
real mixer drain, visual cycles, subsequent native wait and retirement.
The existing hosted actual Vulkan job tests the same normal playback,
complete native Wipe chronology, RealLive and E-mote ordinary native
capture against independent source references with strict unchanged
Stage1/2/3 and close receipts. The normal AVG32 first-frame quit
retirement is explicit (pixel observer not run). These local source/
physical Vulkan checks do not claim the actual hosted Godot product
gate passed, handset performance, original commercial game parity, or
that flat RealLive/AVG32 VM pixel generation itself is hardware
rasterization. Formal actual device/platform/Android evidence remains
required before acceptance.

### Exact immutable manual-WAIT presentation retention

A distinct native frame is not necessarily a different image. The ordinary
resident session may retain the exact already accepted scene for the next
logical native generation, but only when the **real native ABI observation**
still offers the same exact manual hard DECIDE or independently qualified
fully revealed MESSAGE_KEY wait (scope/activity, offers, wait sequence and
observed process generation), no action was consumed, no input was
admitted since the physical submission, and no observer/active audio/quit
is pending. Absence of the optional native observation tail is not evidence.

The narrowly qualified plan is a single independently cleared normal
sprite pass, with exactly the same known plan/material/geometry fields,
ordered commands and immutable native image bindings. Only the emission
`frame_index`, which the sprite packer and shaders do not consume, may
advance. Every binding must retain the same actual owner-issued immutable
payload allocation/revision and every native descriptor's exact ordered
key/extent/allocation/revision, including independently verified duplicate
glyph descriptors. Legacy V1, empty or alternate alias bindings, changed
descriptor/order/stamp, another owner, unknown fields, masks, other
blend/mesh producers, history/feedback, effects or changed logical extent
refuse retention and take the existing full render path.

The common resident scene owner checks the live attached wrapper and
physical RID, true previous direct-work receipt, zero version/history
and copy/resolve/fence/readback counts, no pending capture or in-flight
submission, and strict increasing logical generation. It retains at most
one accepted source packet and complete native compact source signature,
drops them when a new physical submission is queued or the owner closes,
and does not call the rendering worker or change the wrapper on a retained
logical receipt. The real
native VM and fractional clock still advance. Native audio/physical input
delivery are unchanged. `resident_generation` and physical queue/present
counts remain actual completed work; separate
`resident_visual_generation`/`resident_retained_frames` describe the
unchanged image qualified for a later native logical frame. Explicit
capture always needs a new physical submission.

The existing generated 96ms native WIPE fixture exposes 37 genuine hard
WAIT frames with independent authored full-plane RGBA8: all 37 actual
native Hybrid rasters are byte-exact, and all 36 subsequent distinct
generations carry identical stateless plans (except frame index) and the
same native issued source payload. Two actual unrelated A down/up frames
also leave identical image/wait/source, but must render physically due to
the real input admission. A genuine Enter produces different native
image, texture provenance and wait. Source controls cover missing/changed
observation, changed extent/geometry/material/texture revision, different
owner, legacy provenance, duplicate/alias bindings, history/feedback/mask,
unknown fields and exact type/value changes (214 assertions after
including ordered duplicate revision/byte and adversarial source-token
controls). Local compact comparison of 36 plain sprite source/owner
packets took about 0.5ms total; this is not mobile FPS or actual resident
scene timing.

The same 37 actual native source plans were exercised through the existing
production descriptor packers and independent local offscreen Vulkan
shader harness. Old packed and direct image actual outputs both match
all 37 independent native planes byte-for-byte, with no copies/feedback
and only two physical final images in the full direct baseline. Thus the
same accepted image is a valid pixel invariant for these qualified plans,
not a local Godot or Android performance claim. The existing hosted
ordinary Vulkan launcher test must separately prove 38 native logical
WAIT ticks retain their actual attached image without new physical
submissions, two nonobserver real input frames require physical work
(including a release admitted while the previous frame is in flight),
and explicit fresh observers compare exact authored pixels after skipped
generations. All prior chronological WIPE, input and retirement controls
remain. The initial hard-WAIT control excludes other native scope/activity
pairs. The independently qualified manual MESSAGE_KEY case below is a
different exact scope, not generic admission of activity8 or scope2.
Active audio, other dynamic/effect/engine families and commercial game
parity remain outside this qualification.

#### Complete static glyph page and changing same-WAIT controls

The existing authored 109-character MWND page at 800x600 reaches native
hard WAIT on frame30 when advanced at 128ms per native tick. Its real 219
draw/descriptor rows include 52 canonical image bindings and 167
different-stamp duplicate glyph allocations. Every initial allocation
is actually byte-verified before coalescing. The next twelve distinct
native generations preserve all 219 ordered key/extent/stamp rows,
canonical immutable payload identity and complete native CPU raster.
Only an opted-in capture stream on the script-free native bridge may
borrow an independently verified duplicate row across strictly advancing
positive native generations. The exact same issued provenance, ordinal
and canonical Payload identity remain required. Ordinary capture,
same-frame reacquisition, legacy and script peers keep their independent
alias reread and conflicting-byte rejection (including a counterfeit
unchanged stamp at a new generation). The actual source compares
ordinary and same-frame alias rereads against zero repeat reads for the
qualified advancing scene, after the initial 219 validations. A separately generated native fully
revealed manual MESSAGE_KEY page is separately qualified below; it is
not confused with the hard-WAIT admission.

The shared native bridge can optionally issue the exact bounded ordered
descriptor receipt of its already fully acquired current frame. UTR1 is
the instance epoch, descriptor count and fixed little-endian ordered
scalar rows (ID, extent, source stride, immutable allocation token and
existing canonical content key), not a sequence hash, pixel sampling or
a native address. The native owner refuses stale, foreign, transition,
empty, malformed or legacy snapshots. This adds one GDExtension getter,
not a new native core ABI or engine-specific renderer. Only an explicitly
opted-in script-free native capture on a strictly advancing frame with
complete canonical descriptors and exact same receipt bytes can issue a
new logical packet sharing the same immutable validated rows/dictionaries.
The previous accepted visual plan remains independent; this receipt never
qualifies rendering, input, history or display reuse on its own. Any
changed receipt takes the existing complete capture. A first packet,
default capture, alternate aliases, script peer, same-frame acquisition,
legacy or non-current source may not use the shortcut. An unknown format
only declines the optimization.

Actual local authored native A/B across six alternating pairs (same native
core and all three full-raster hashes exact in every process) reduced the
12-tick hard-WAIT capture median from 17.29 to 0.83 ms and manual
MESSAGE_KEY from 17.64 to 0.83 ms. The complete pre-render fast-path
medians for the same 12 ticks changed 62.19→50.60 ms and 69.68→55.31 ms;
cold full qualification measured 18.43→19.95 and 18.26→19.42 ms; changed
Enter measured 0.46→0.52 and 0.67→0.50 ms. A same-process alternating
exact previous/new packet-only control over 55 actual chronological frames
independently gives 13 unchanged median 1224→25 us, 40 changed
528.5→532 us, and 36 paired cold 219-row captures 1223→1236 us, with every
ordered descriptor/payload exact. It isolates small changed/cold receipt
cost rather than inferring it from full-process measurements. Existing
native unit, shared real Siglus/peer Ethornell provenance, same-frame and
default 167 independent alias reads, forged script, legacy, epoch,
owner, stale frame and changed input controls remain required. This is
local source/host work, not a measured phone frame rate, hosted GPU
acceptance or commercial-original parity.

A real accepted compact source is first fully validated against a narrow
known schema. Every dictionary key count, scalar leaf/known string, clip,
explicit 2D pivot and exact frame-index field is checked; duplicate,
escaped, whitespace-ambiguous or nested/unknown fields refuse. The
complete exact compact byte string replaces only the literal
frame-index numeric token with its known key/comma boundary, once per
required command. All other bytes, including order, types, exact float
spelling, material and source bindings remain unchanged; no hash or
approximate comparison. A later frame may avoid another JSON parse only
if that candidate signature matches the previously physically accepted
validated signature and the real WAIT/input/observer and current full
immutable texture ownership also match. Any difference takes existing
full plan parsing/rendering, including a changed-provenance packet
already captured against the exact canonical bindings. Requalification
occurs at real new waits/input/observer requests or after a changed
physical source actually repeats. Continually changing sources record
only a cheap unqualified probe, never a retained physical proof.

The exact text fast source path (native raw acquisition, real WAIT,
signature and complete owner packet capture/comparison) measured about
62.0ms for twelve local ticks (~5.17ms each). Ordinary JSON parse and
alias enumeration alone were about 90.2ms/12 (~7.51ms each, excluding
acquisition/capture/render); full initial candidate qualification was
17.6ms, with separate additional schema qualification 71.9ms/12 in the
deliberate repeated control (not charged per retained frame). Real
unrelated A down/up leave identical source/wait/pixels and must both
physically render; a true Enter changes native source and full raster
and takes normal parsing/capture (local changed source 0.44ms). These
are actual generated local source measurements, not a phone or hosted
GPU frame timing.

The independently authored real X_EVE control moves a red rectangle
x=8,16,24,32,40,48 then remains stable during the *same* actual hard
WAIT. All thirteen native 160x120 full planes match the independent
analytic rectangle. The hosted ordinary device test must accept the
first seven real physical frames, qualify only the initial and
repeated seventh source (not the five changing successors), retain
the six later native generations with the same live displayed RID, and
perform a fresh eighth physical observer with the exact final authored
full plane. This is actual native state plus future hosted device count
acceptance, not a hand-authored replay.

Two real complete 219-draw text source frames were independently
source-packed and executed through actual local Vulkan old packed/direct
shaders: both physical outputs are byte-identical to each other and
to the same-device prior packed outputs (2/2); no copy/feedback; two
physical final images. **Native CPU versus both GPU outputs differs**
at 2,196 pixels (2,182 max1, 14 max2; alpha exact; exact nonblack
bounds and high-ink >=128 support). Do not describe this distinct
CPU/GPU source rounding limitation as pixel parity or relax another
matrix gate. The added actual hosted text test must compare every byte
of fresh actual GPU observations before/after twelve retained native
ticks, require the independently observed exact alpha/high-ink
support/nonblack extent for its first actual GPU capture, force new
physical submissions for real input and explicit observers, and verify
a genuine changed next page. Actual hosted Godot text retention/device
gates and Android performance remain NOT_RUN locally.

#### Fully revealed manual MESSAGE_KEY: actual source and next-page boundaries

On the accepted fork source, the native offered-decide gate assigns the
message occurrence only after the actual reveal procedure pops. It requires
the message window to be waiting with all text visible, no relevant
stage-button focus, no nowait/script auto/system auto/voice-auto, and
the ordinary skip/modal/interception checks. The real message offer is
Enter only. Thus the retained source qualification requires exactly
scope2 + activity8 + offer1, the exact current generation, nonzero native
wait sequence and no consumed action or consumed sequence. It does not
admit a guessed pointer, active reveal, automatic key waits or unknown
activities. The actual audio/quit step flags retain their existing
refusal; source equality never suppresses a native step or mixer work.

The independent authored R/PAGE fixture provides the same 219 ordered
descriptors / 52 canonical bindings at native frame30 as the hard wait.
All 13 actual complete 800x600 native rasters are exact; no repeated
RGBA reads. Twelve local full candidate acquisitions took 63.9ms
(~5.33ms/tick), versus 92.0ms (~7.67ms/tick) for ordinary parse and
alias enumeration alone. Actual unrelated A down/up and pointer motion
preserve the offered wait and full source but require new physical
submission by the input-count rule. Altering the actual message
observation to pointer offers 2/3 (or no offer) is refused. A real
Enter consumes actual wait sequence1, then real PAGE reveal changes
the source and emits distinct wait2 with 512 new native RGBA reads
during the transition on the pre-glyph-reuse native core. The independently
proved native glyph change below reduces that actual transition to 76.

Separate actual authored source controls: the first Enter during
incomplete reveal makes the first wait visible at frame5 without any
consumed receipt; a second Enter releases that wait with the exact
consumed sequence, followed by 11 newly revealing frames and fresh
wait2. Temporary script auto mode with 4,096ms minimum yielded 26 real
activity8/no-manual-offer frames, then natural changed source and the
separately authored hard wait3, with zero input receipts. A generated
isolated calibration tone yielded four active mixer/manual-message
frames, all refused. Pulling native PCM had measured peak
0.2899169921875; after the actual mixer drained, precisely the same
source/manual wait1 became eligible. No stock game sound is involved.

The real complete two-page native source was separately packed and
executed by the actual local Vulkan old packed/direct image shaders.
Both page outputs are exact A/B (2/2), zero copies or feedback, two
physical final images. Native CPU/GPU differences remain a separate
rounding limitation (max2 at 2,196 and 703 pixels respectively);
each page independently matches alpha, high-ink >=128 and nonblack
bounds (50,400..749,549). The existing hosted text gate now executes
a separate normal MESSAGE_KEY launcher, requires thirty-frame reveal
and first physical accepted wait, twelve logical retentions with the
same actual GPU image, real pointer/key and explicit observer physical
work, actual next-page consumption with a fresh physical submission
through revealing frames, and exact complete second GPU page before/
after one retained native generation. The independent native ink
constraints remain for both pages. Hosted Godot and Android are
NOT_RUN locally; these local timings and offscreen shader proofs are
not phone FPS, stock game parity, or CPU/GPU byte parity.

### Native projected glyph raster owner lifetime

The native MWND projected-glyph path previously rerasterized all glyph
shadow/fuchi/body layers whenever text reveal marked the projection dirty,
even though those raster inputs were unchanged. The existing ImageManager
replaced the Arc and revision of every baked image, so the host correctly
observed new texture ownership and could not avoid retransfers. The fix
retains only the existing per-glyph slot's proven raster, not a generic
content hash cache or an alternate renderer. The key is the actual local
raster character, size, vertical mode, complete style and owner-local
selected font epoch. Glyph positions, reveal and visibility are separate
layout/sprite state. Every retained layer needs the exact ImageHandle,
current ImageManager owner, immutable Arc, revision and raster bearing
offset. Changes, disabled layers, missing glyphs, failed/foreign/stale
owners, mutable image replacement, clear/inactive slots and selected
font/project/host/fallback changes take the existing raster path. A
failed no-font resolution does not repeatedly dirty unchanged emergency
bitmap text. No missing glyph is certified as a valid loaded face proof.

The actual normal R/PAGE fixture, old and new native cores, 42 distinct
native frames, was executed in six paired alternating processes each:
all 12x42 full IR JSON, complete CPU RGBA8, exact ordered native descriptor
key/extent and canonical payload bytes, and native input/wait receipt
matched. Allocation stamps 3,973→289; actual native RGBA reads
3,973→295 (first reveal 3,461→219, next 512→76). Existing shared renderer
binding execution on those actual packets created 1,370→87 local texture
IDs and retired 1,334→51. These are actual binding owner results, not
measured Godot driver uploads. Median native step sum was
650.405→418.059ms across 42 local Hybrid ticks; first reveal
526.704→312.986ms/30, next reveal 119.342→103.106ms/12, first
post-Enter step 13.586→12.063ms, and cold first step
18.313→18.618ms (no claim of a cold speedup). Actual source acquisition
median 56.866→41.106ms/42. These local generated controls are not
phone FPS, a device performance gate, or stock game parity.

The separate actual authored same 20-character mixed A/中 line uses real
R/PAGE, actual clear and explicit Sans→Serif primary font selection,
with native fallback for the CJK scalar. All 14 complete old/new IR,
native raster, ordered descriptors/payloads and exact wait receipts
match, while the two selected-face page rasters differ as intended.
First+second actual new glyph allocations 321→81; every 40 glyph layer
stamps of the changed-face page are newly witnessed, sharing only the
unchanged background with the preceding page. The fork source tests
also verify actual fresh raster comparison, exact offset/size/vertical
and style changes, mutable image repair, missing/disabled layers,
foreign owner refusal/retry and native font/project/host/fallback
invalidation (484 full VM tests passed, seven existing ignored).

Actual independently captured 42-frame old/new generated sources were
both run through the existing production parameter packer and offscreen
Vulkan old packed/direct shaders. Both A/B series exact42/42 and every
direct physical RGBA8 output matches old/new source42/42 on the same
local device. This does not claim CPU and GPU byte parity (existing
text rounding residual remains), nor Godot or mobile upload timing.
The new source gate in the existing hosted Siglus job is red on the
actual old native library at frame3 (previously visible immutable owner
vanishes), green on the final new native core, and requires exact
ordinary and changed-face allocation/transfer/binding counts, actual
same-line/clear/new-scope receipts and fresh changed-font ownership.
Native host and existing actual Vulkan ordinary device gates remain
required; no new diagnostic workflow.
