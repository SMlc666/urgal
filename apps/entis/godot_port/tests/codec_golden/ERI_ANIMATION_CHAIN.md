# SDK-backed standalone ERI animation

For the supported lossless Gamma profile, an `ImageFrm` is an independent
picture and a `DiffeFrm` adds its color channels (and authored alpha) modulo
256 to the previous composed picture in the **same** stream. A subsequent
`ImageFrm` replaces the predictor. Pictures are returned as a top-down RGBA
strip. No filesystem resource lookup is involved in this path.

The reference producer uses `ERIAnimationWriter` and the original
`ERIAnimation` reader from the pinned SDK. Each of four independent 17×13
RGB24/RGBA32 and top-down/bottom-up cases emits the sequence
`ImageFrm, DiffeFrm, DiffeFrm, ImageFrm, DiffeFrm, DiffeFrm`. The two keyframes
exercise predictor replacement; the witness checks every decoded byte.

Use [the existing SDK witness build script](erisa_video/build_eri_reference_base.sh).
Run the Windows witness in an empty, writable fixture directory, then use the
generated files locally:

```sh
codec_eri_reference_base_probe "$SDK_WITNESS_DIR"
godot --headless --path godot_port --script res://tests/eri_chain_sdk_smoke.gd \
    -- "$SDK_WITNESS_DIR"
```

The Godot probe needs the codec extension built and loaded, and compares frames
through the standard decoder as well as the six-frame order and 300 ms duration.
Do not commit the generated media, decoded rasters or SDK binaries.

This qualification covers the documented 0x20100 Gamma profile, not arbitrary
ERI variants or alternate sequence tables. External reference composition is
a separate explicit-base API; this does not introduce `#reference-file`
auto-resolution.
