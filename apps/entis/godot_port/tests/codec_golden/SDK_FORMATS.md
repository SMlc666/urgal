# Original SDK positive media-format matrix

These are ordinary self-generated rasters and animations authored by the
pinned Win32 Entis ERISA-Library 1.07e. The writer is called with normal
SDK presets and public profile enumerators. An accepted header alone is
not a result: successful originals are decoded again through the binary
SDK. The captures below use CPU mask 26 via the pinned Wibo executable,
not the game's original executable.

| Format | Original SDK evidence | Port status |
| --- | --- | --- |
| DCT RGB 4:1:1 | 64×48, seven I/B/P pictures, three filter modes | Control: display and reconstruction reference RGB exact |
| DCT RGB 4:4:4 | 64×48 and 61×47, seven I/B/P pictures each, three filter modes | Both: display and reconstruction reference RGB exact, including odd edges |
| DCT RGB 4:2:2 | Public enum is declared, but the 1.07e encoder rejects it during initialization and produces no media | Not supported; no valid positive fixture from this author |
| LOT RGB 4:1:1, 4:4:4 | Seven pictures each, three filter modes | Separate [LOT I-reference witness](LOT_I_REFERENCE.md) is pixel-exact and not production playback |
| DCT RGBA 4:1:1 | 64×48 and 61×47, seven I/B/P pictures each, three filter modes; up to 256 alpha levels | Display and reconstruction reference RGBA exact |
| DCT RGBA 4:4:4 | 64×48 and 61×47, seven I/B/P pictures each, three filter modes; up to 256 alpha levels | Display and reconstruction reference RGBA exact |
| Lossy DCT alternative entropy flags | Win32 writer rejects Huffman and Nemesis architecture values at initialization | No authored media; 0x28 DCT currently needs the qualified Gamma/ERINA hybrid |
| Standalone lossy ERI | Independent still decode of RGB DCT 4:1:1 and 4:4:4, and LOT 4:1:1 | DCT 4:1:1 and 4:4:4 qualify separately in [SDK_STILL_DCT.md](SDK_STILL_DCT.md); LOT is original-only |
| Other ERI/MEI layouts | No independently checked sample here, including indexed-palette composition or lossy Gray8 | Not certified |

The RGB 4:4:4 path has 12 blocks per macroblock: four independent 8×8
samples each of Y, U and V. The vendor's general quantizer setup differs
from the six-block 4:1:1 specialization, even on the same x86 CPU.
The RGB 4:4:4 path uses the differently rounded setup and no chroma
interpolation. Both typed working-set estimates account for the larger
coefficient footprint.

The official 61×47 clip exposed two independent edge rules that also
apply to RGB 4:1:1 when selected by its dimensions. Each scanline's final
1–3 differential pixels use the legacy unsigned-luma/byte-clamping
scalar remainder before the bytes are interpreted as signed residuals.
For an odd image width, 421 filtering selects floor-rounded byte averages
and retains the penultimate raw pixel for the horizontal edge. The usual
even-width SSE-rounding rule is unchanged. These are bounded in-buffer
operations; neither path reads beyond the decoded extent.

In RGBA streams, the four full-resolution alpha tiles follow Y/U/V,
starting at subblock 6 for 4:1:1 (ten blocks) or 12 for 4:4:4 (sixteen
blocks). They use the luma quantizers and an independent DC predictor.
The legacy general quantizer applies to all subblocks in either alpha
layout; the port does not reuse the six-block RGB specialization. Alpha carries
through the same bounded reference motion sampling and saturating
signed residual accumulation as the other channels. 421 filtering
preserves the original alpha contribution too. At the native boundary,
`video_has_alpha` is taken from the validated format, not inferred from
whether a particular frame happens to be opaque.

## Repeat the independent witness

Use the pinned source archive, Win32 wrappers and toolchain described in
[VIDEO_WITNESS.md](VIDEO_WITNESS.md). From this directory:

```sh
bash erisa_video/build_format_feasibility.sh \
  "$ERISA_LZH" "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
python3 -B witness_sdk_formats.py --work-root "$WORK_ROOT" --wibo "$WIBO" \
  --generator "$WORK_ROOT/format_feasibility_win.exe" \
  --oracle-player "$WORK_ROOT/animation_stream_win.exe" \
  --oracle-eri "$WORK_ROOT/eri_stream_win.exe" \
  --godot "$GODOT" --port-codec "$PORT_CODEC"
```

Omit the last two arguments together for original-only verification.
The replay checks frame record flags, source SHA, per-frame display and
reference hashes, channel packing and independent still hashes against
`reference_sdk_formats_v1.json`. For features marked "original only",
that manifest is not a claim that the port decodes them. The executable
and generated media or decoded pixels remain private scratch files.
