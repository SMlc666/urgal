# Original SDK DCT still ERI

The standalone codec accepts the qualified standalone `ImageInf` v0x20300
DCT, top-down opaque RGB32, 8×8-block profile with exactly one independent
`ImageFrm`. The header declares Gamma (0xffffffff), but the unchanged
`28 00 01 08` picture uses the same ERINA intra packet as MEI. The
existing neutral intra kernel reconstructs either 4:1:1 or 4:4:4, using
their respective quantizer and chroma layouts. It receives no movie
clock, reference image, or loop-filter policy. The original lossless
still path is unchanged.

The ordinary SDK writer directly creates the four positive controls:

| Sampling | Aligned control | Edge control |
| --- | --- | --- |
| 4:1:1 RGB32 | 64×48, case 10 | 61×47, case 10 |
| 4:4:4 RGB32 | 64×48, case 11 | 61×47, case 11 |

The independent Win32 API (`dfTopDown | dfNoLoopFilter`) returns the
same normalized RGB SHA-256 as the production Godot still adapter.
The port's output alpha is opaque in every pixel. Still alpha, LOT,
bottom-up stills and dependent or multi-frame DCT stills are outside
this profile. Do not confuse qualified still input with MEI playback.

Regenerate cases 10 and 11 as described in [SDK_FORMATS.md](SDK_FORMATS.md),
then point the helper at the outputs of the writer:

```sh
python3 -B witness_sdk_dct_still.py --work-root "$WORK_ROOT" \
  --godot "$GODOT" --port-codec "$PORT_CODEC" \
  --case411 "$CASE10_MEDIA" --case444 "$CASE11_MEDIA"
```

For the 61×47 controls, build a private copy of the same writer with
only width and height changed for these two entries in its preset table,
rerun the same cases in fresh scratch directories, and add
`--edge411 "$EDGE10_MEDIA" --edge444 "$EDGE11_MEDIA"`. These flags are
optional together. The helper verifies every author-output pin before
calling the port; no authored bitstreams, SDK binaries, or pixel dumps
are committed.
