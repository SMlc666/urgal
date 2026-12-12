# MeshWarp: what the title uses and what the SDK specifies

## Original title vs official SDK

We audited the active Windows PE32 (`dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf`)
and its main CSX (`157be9eb39cdc2d3cb654096340ca686f4ef48ac7fd7a6255673ba5f0c79afb6`).
Neither name (`MeshWarp`, `SetMeshWarpEffect`) occurs in ASCII or UTF-16LE in either
file. Positive controls `SetEffectParameter` and `TileImage` occur in both.
The native `SetEffectParameter` handler at PE virtual address `0x47dc30`
looks up an effect name in the null-terminated pointer table at `0x54cb84`.
This table has 13 entries; after `Shimmer` at 8 it lists `ShadingOff` at 9,
not MeshWarp. Hence the later SDK's numeric mode 9 is **not** valid to
assume for this game. In a full bytecode census of 1,414,381 instructions
and 780 named functions, `audit_native_api.gd` reports zero direct
`SetMeshWarpEffect` calls and no MeshWarp literal. Its only recognized
nonempty effect literal is `TileImage` (twice). The three generic
`SetEffectParameter` locations are `AdvScreen::update` (`0x10703`),
`AdvScreen::beginAnimation` (`0x20DA5`) and `AdvScreen::endAnimation`
(`0x21064`). This does not rule out every indirect call or other build,
but does not establish that this game's original executable uses MeshWarp.

The [official EntisGLS4.07.03 download](https://www.entis.jp/gls/download.html)
includes an independent **EntisGLS3** source tree. The SDK is a reference for
this port's optional MeshWarp support, not a substitute for this title's PE.
Reference files in `EntisGLS3/`:

| File | SHA-256 | Relevant routines |
| --- | --- | --- |
| `GLS3/Source/glssupsprite.cpp` | `05fd919f6841a1821d4757b510aa8fb4416df8ae60554a352ec52e3ab103a511` | `GetBlendDegree`/`SetBlendDegree` 374–429; `SetMeshWarpEffect`/`SetDegreeOnMeshWarp` 519–641; `draw_MeshTransformation` 1219–1307 |
| `EGL/Include/egl2d.h` | `87bfec856563b42d8aff38d28bfc7f553145f629cd228090849619952d20b4f1` | `E3D_VECTOR_2D` 533–597 |

## Verified contract and decisions

- For (n>1) poses and degree (d), slot `floor(d*(n-1)/256)` and interval
  `floor(256/(n-1))` are computed separately. The within-slot fraction is the
  remaining degree divided by that truncated interval, capped at one. The
  resulting brief steps at some pose boundaries are part of the SDK contract,
  not interpolation glitches to smooth out. A single pose does not interpolate.
- Point deltas round to binary32; the binary64 fraction multiplies those
  deltas before rounding the product to binary32. The final sum is also
  binary32. Generic Godot `Vector2.lerp` narrows the fraction to `real_t`
  earlier on the normal 32-bit-real build. Ordinary visual samples may not
  expose this precision difference.
- Degree 256 explicitly holds the final supplied pose in the port.
  The SDK routine can select the final frame and still evaluate its
  successor there; this is not a defined source output to reproduce.
  The port clamps render degree to the supported 0–256 transition domain.
- Default source grid placement rounds the per-cell step before deriving
  the vertices. Explicit source coordinates are normalized to the texture
  for Godot. Each cell splits along the top-right to bottom-left diagonal.
- A MeshWarp degree is separate from the sprite's ordinary transparency:
  the renderer uses integer `floor(d*d/256)` as its transition transparency
  in 1/256 units. Reusing the degree as ordinary sprite transparency applied
  a second (linear) fade. The fix scopes this separation to MeshWarp; existing
  modulation by the wrapper/ancestors and other effects are otherwise unchanged.

## Verification and limits

Run the asset-free `sprite_effect_smoke.gd`. It goes through the VM's
`SetMeshWarpEffect` and `SetBlendDegree` dispatch and compares packed mesh
coordinates for **2,048 poses / 24,576 vertices** with SDK-source-derived
SHA-256 values. It additionally tests the safe final pose for each mesh,
default source-grid precision, an explicit sub-texel source grid, tessellation,
and integer fade. Reproduce the fixture, with a local copy of the fingerprinted
SDK, using:

```sh
python3 godot_port/tools/generate_mesh_warp_sdk_goldens.py /path/to/EntisGLS3
```

The generator executes the isolated SDK arithmetic and its exact vector
operators over deterministic synthetic grids; it does not package original
SDK source, game files or binaries. It excludes degree 256 from the SDK
oracle and that degree is checked separately as a safe port endpoint.

`native_render_projection_smoke.gd -- --require-render` checks produced Godot
framebuffer pixels at degrees 0, 128, 256 for an explicit two-color subimage
while it moves and fades. This covers the production HostSprite → Godot mesh
path, not Windows pixel parity. The SDK draws each mapped triangle through
a software renderer with fixed-position coordinate rounding; its raster
coverage/filtering, material composition and cross-platform pixels were not
established by these checks. Script Pointer variants and opaque original
runtime save serialization are outside this numeric differential.
