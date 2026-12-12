# LOT I-picture reference, not a runtime format switch

The earlier SDK matrix independently authored and played LOT RGB 4:1:1
and 4:4:4. This optional standalone target now goes further: it matches
signed transform planes and the visible, unfiltered RGB of both I
anchors in each of those two SDK-authored movies, with no vendor code in
the implementation. The Win32 SDK is a private test oracle only.

| Independent control | I pictures | Post-ILOT 16×16 macroblock positions | Signed 8×8 planes | Visible RGB pixels |
| --- | ---: | ---: | ---: | ---: |
| 64×48 LOT RGB 4:1:1, SDK CPU26 | 2 | 40 | 240 | 6,144 |
| 64×48 LOT RGB 4:4:4, SDK CPU26 | 2 | 40 | 480 | 6,144 |

Every one of the 46,080 signed samples and 12,288 RGB pixels agrees,
including the outer lapping border. The byte-oriented checks are
specified by `reference_sdk_lot_i_v1.json`, the movie source hashes in
`reference_sdk_formats_v1.json`, and the original SDK build pins.

## Scope and state

- Required: RGB 4:1:1 or 4:4:4 LOT I-picture payloads in the qualified
  integer profile. This target does not implement audio, alpha, filtered
  display, P/B frames, motion, or ordinary container playback.
- A visible 64×48 picture has a 4×3 macroblock grid; the I-picture
  transform runs over the 5×4 lapped lattice. State is reset per picture,
  horizontal state per lapped row, vertical state per column and color
  tile. The zero outer edge contributes to reconstruction but is never
  copied to the visible destination.
- The observed legacy profile has signed-word saturation after overlap
  butterflies, explicit word truncation at fixed shifts, and distinct
  middle horizontal weights for the two positions of a row pair. It
  uses existing port ERINA entropy parsing and IDCT basis, with I-LOT
  coefficient layout and overlap state introduced here. This fallback
  has no ISA or vendor runtime dependency.
- Bounds are checked before allocation: at most 1024×1024 visible input,
  2 MiB encoded payload, 16 MiB conservative budget including input,
  coefficients, retained signed-plane witness, visible RGB, overlap
  caches and fixed decode scratch. Other profiles are not admitted. The signed-plane storage is for the witness, not a
  proposed playback allocation.
- Important future P/B rule: both vendor-authored movies declare LOT
  in ImageInf, but their I packets use `fEncodeType=0` and every
  observed differential packet selects DCT in `fEncodeType=1`. A
  future production index needs per-frame transform and separate visible
  motion versus lapped transform grids. The separate
  [standalone mixed-playback witness](LOT_MIXED_WITNESS.md) verifies that
  dispatch for these two complete controls; neither witness enables it
  for ordinary runtime files.

## Verify without adding a dependency

From this directory, with pinned SDK/wrapper setup from
[VIDEO_WITNESS.md](VIDEO_WITNESS.md):

```sh
cmake -S ../../tools/codec -B "$LOT_BUILD" \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_LOT_REFERENCE=ON \
  -DAU_SOURCE_DIR="$ARC_UNPACKER_CHECKOUT"
cmake --build "$LOT_BUILD" --target codec_lot_i_witness
bash erisa_video/build_format_feasibility.sh \
  "$ERISA_LZH" "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
bash erisa_video/build_lot_trace_witness.sh \
  "$ERISA_LZH" "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
python3 -B witness_sdk_lot_i.py --work-root "$WORK_ROOT" --wibo "$WIBO" \
  --generator "$WORK_ROOT/format_feasibility_win.exe" \
  --oracle-trace "$WORK_ROOT/lot_trace_win.exe" \
  --candidate "$LOT_BUILD/codec_lot_i_witness"
```

The default codec does not compile the reference code or admit LOT. The
build rejects enabling the witness and the GDExtension together. The
test only passes SDK-generated positive files, saves outputs in temporary
scratch, and deletes them at exit. Keep the evidence-only target separate
until owner-scoped playback, supported edge sizes, filters and a measured
memory budget have independent all-frame coverage.
