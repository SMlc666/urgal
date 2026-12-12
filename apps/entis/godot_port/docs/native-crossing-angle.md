# Native CrossingAngle geometry

## Contract and original evidence

The ordinary orthogonal case is 90 degrees. A different crossing angle
changes the direction of the **vertical** axis, not the horizontal axis.
The two axes multiply their own signed scale factors. The pivot in sprite
local space maps to the destination anchor (to native fixed-point precision
in the nonorthogonal case). Parents and children compose these local
placements in paint, bitmap readback and the port's logical/GUI hit paths.

Evidence comes from two independently checked sources:

- Original Windows game PE SHA-256
  `dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf`:
  the CrossingAngle parameter read at VA `0x48b71c` reaches SetParameter at
  `0x4b42a0`, then EImageSprite placement at `0x4b3d00`. Nontrivial
  placements promote integer position/center to signed 16.16 unless the
  input already sets the fixed-position flag. The math routine at
  `0x507150` uses independent sine/cosine pairs for rotation and rotation
  plus crossing; it subtracts the two transformed pivot components and
  stores signed integers with x87 rounding. Seven synthetic probes of that
  pure math routine under QEMU i386 matched the port's 16.16 origin exactly
  (including reflection, explicit 16.16 input and ties-to-even), with axis
  values matching to the witness's nine-decimal output precision. This
  was an isolated math test, not a run of the Windows game.
- [Official EntisGLS 4.07.03 SDK](https://www.entis.jp/gls/bin/EntisGLS4.07.03.zip),
  EntisGLS3 `EGL/Source/eglbase.asm` (`eglGetRevolvedAxes`) and
  `GLS3/Source/glscsobj_sprite.cpp` (sprite parameters and DrawImage)
  independently describe the same vertical-axis and pivot convention.
  The target title's older binary, not the SDK's 3D placement path, is
  the basis for the 16.16 choice.

The original game's CSX input (SHA-256
`157be9eb39cdc2d3cb654096340ca686f4ef48ac7fd7a6255673ba5f0c79afb6`) has
two literal `rCrossingAngle` references, both in its SpriteParam declaration
and default constructor area; the latter loads 90.0. There is no other
literal name in its image or constant table. This does not rule out
dynamic name construction, or imply that other Entis titles never use
nonorthogonal transforms.

## Port architecture

- `NativeRenderGeometry` provides the placement and invertibility rules.
  `HostSprite` uses them for readback descriptors and logical hit tests;
  DrawImage uses the same affine basis for its transformed draw branch.
- Orthogonal Control projection remains on the existing placement path.
  Godot Control cannot itself express shear. Only a sprite with a
  nondefault crossing needs an affine Node2D carrier; the same
  inner Control still owns its content, input, masking and children.
  Sorting/reparenting/retirement operate on the carrier when present.
  Position/center use standard display floats on the 90-degree path;
  its existing no-skew and resize behavior remains unchanged. The
  existing detached-bustup backend also carries a skewed base pose.
- Exact collapsed axes hide the branch and don't hit. Nonfinite geometry
  or out-of-range fixed-point geometry doesn't reach a renderer or
  picker; CPU Window readback reports invalid placement.
- The actual game's separate CSX `IsHitSprite` helper at image
  `0x34c1` calls `GetRectangle`/`IsHitRect`; this is not the
  same contract as Godot Control's alpha-tested picking. This change
  does not change the script-facing GetRectangle bounds/rounding
  or claim parity for all original hit ABI variants. It also does
  not claim original raster edge precision, exception behavior,
  3D placement or every native material effect.

## Regression

`native_crossing_angle_smoke.gd` runs 60/125-degree nested transforms,
a mirrored button, transformed art cutouts, viewport input/press dispatch
to the correct host command, parent-local alpha masks, 180-degree/NaN
recovery, 90-to-nonorthogonal carrier reuse/removal, and 270-degree
handedness. Its optional rendered lane compares 40,733 unaffected
framebuffer samples against Window CPU readback (intentionally excluding
points within 0.1 local pixel of raster edges). The test doesn't need any
game assets. The unmodified-title path is separately qualified with real
Title pointer, Story HostWindow compositor/bustup handoff and History
scroll tests; it is not a live original-Windows-image comparison.
