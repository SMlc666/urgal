# Gated sequential LOT / DCT qualification

This **standalone witness** covers normal RGB movies independently authored
by the pinned ERISA-Library 1.07e Win32 SDK. Its code never links the SDK.
The ordinary neutral `inspect_mei` and the Godot extension still do not
accept LOT. The optional build cannot produce a Godot extension.

| Original authored control | Stored presentation order | Filter configurations | Candidate comparison |
| --- | --- | ---: | ---: |
| LOT, RGB 4:1:1, 64×48 | I B P B I B P | 3 | 21/21 Display and 21/21 Reference RGB exact |
| LOT, RGB 4:4:4, 64×48 | I B P B I B P | 3 | 21/21 Display and 21/21 Reference RGB exact |

The numbers cover every stored picture, including the last P, in modes 0
(authored default), 1024 (no loop filter), and 2048 (forced filter).
That is 84 separate output surface comparisons and 258,048 RGB pixel
positions across both compared surfaces, not 84 distinct pictures.

Further independent ordinary aligned fixtures extend this to
**252 exact surface comparisons** across both layouts and 64×48, 96×64,
and 256×256. Each of the four extra 96×64 and 256×256 cases retains the
same seven I/B/P/B/I/B/P packet shapes and matches every surface in all
three filter modes. These are separately encoded movies, not scaled or
edited bitstreams. Their original hashes are pinned in
`reference_sdk_lot_geometry_v1.json`.

The original runner invokes the SDK's own presentation queue on CPU
profile 26, not the project's scheduling code. The source and per-frame
hashes are already in `reference_sdk_formats_v1.json`; capture checks
include original cursor, layout, display and reference identities.
These witnesses do not establish which CPU profile a game selects.

## Dispatch and state

- The ImageInf transform says LOT (5), but picture packet byte 2 must be
  checked separately. The observed I pictures are `ImageFrm`, encode
  type 0, flags 4, with a lapped grid one macroblock larger in each
  direction. P/B pictures are `DiffeFrm`, encode type 1, flags 5/7, and
  use ordinary DCT coefficient/motion grids. Never infer LOT for every
  packet from the stream header, or dispatch by frame reordering alone.
- To emit the next presentation group, decode its upcoming I/P anchor,
  hold the preceding and succeeding **raw prediction** surfaces, then
  decode the intervening B pictures against both. A new I resets the
  lapped state, not the queue's ability to emit preceding B pictures.
  Full-picture filtering only changes displayed RGB, not the raw
  predictor. The SDK exposes the displayed B pixels in both output
  slots; these frames do not become references.
- The witness tracks no signed-picture trace during mixed playback. The
  original independent [signed-planes witness](LOT_I_REFERENCE.md)
  still checks all four I anchors. The mixed runner retains only the
  prior predictor, the next anchor and its optional predictor, and
  one decoded B at a time. Input/coded picture size is bounded to 2 MiB;
  the experimental view is restricted to top-down, visible dimensions
  no larger than 1024×1024, multiple of 16, and RGB format 1/32-bpp, with
  either no audio or a bounded (up to 65,536 frames) lossless Huffman
  PCM16 mono soundtrack. Independent parity is established only for the
  stated controls, not all dimensions allowed by the research parser.
- No claims are made for LOT-coded differential packets, non-16-aligned
  edges, alpha, other soundtracks, additional flag combinations (such
  as local filtering), other entropy alphabets, interlaced media,
  arbitrary unknown files, or the game's native executable. The direct/public
  ERI path is unchanged.

## Portrait DCT predictor: SDK origin and bounded edge samples

The 48×80 LOT and matched pure-DCT RGB clips in both layouts isolate
the difference to the DCT P/B predictor, not inverse lapping or filtering.
The Win32 ERISA-Library 1.07e source and the linked `SetupMovingVector`
object use the picture width to qualify both motion axes. Bounds that
reject a source move reset the **integer** origin to the destination
macroblock but retain the half-pixel flags. The port preserves this rule
and also bounds origins by actual reference height.

At the right edge the original half-sample code addresses the next
pixel in contiguous raster order, not the last pixel of that scanline.
Past the visible allocation, stock SDK captures depend on neighboring
allocator bytes; the port substitutes zero and never reads such bytes.
For an independent comparison the Win32 fixture-only wrapper may allocate
and zero prefix/suffix guard storage while leaving the SDK decoder, visible
pitch, dimensions and PCM unchanged. The guard is never a runtime
dependency. A match with this oracle does not mean every out-of-raster
byte of an unguarded vendor process is reproducible. SIMD handles in-bounds
vector groups; the same bounded scalar edge path handles the last taps.

Set `ENTIS_ORACLE_ZERO_MOTION_GUARD=1` when running
`erisa_video/build_windows_witness.sh` into a separate output directory.
Pass that output's `animation_stream_win.exe` as
`--portrait-oracle-player` alongside the normal `--oracle-player` when
running the command below. It compares all four portrait cases against
the zero-guard oracle and keeps the eight normal controls tied to the
existing stock-SDK hashes. It does not expand production LOT admission.

## Production integration remaining

Keep this reference branch separate until a feature-gated production
integration independently passes the following checkpoints:

1. Qualify the accepted ImageInf and packet fields (transform and
   degree, architecture, sampling, format, flags, alignment,
   orientation, record type, initial I, and no trailing B without next
   anchor). Add an explicit transform to the immutable per-picture
   metadata; a DCT stream and a DCT delta inside LOT must stay
   distinguishable from a LOT anchor. Do not treat this research flag
   list as a complete format specification. Expand dimensions only
   after SDK-authored coverage for the admitted shape classes.
2. Make open/preview, synchronous I/P/B and the background
   `MeiFrameSource` consume the same validated packet and surface
   contract. Replace temporary RGB-to-RGBA staging with direct bounded
   visible output if it pays off. Keep signed-plane tracing outside
   runtime. In the working-set estimator, include the extra LOT
   coefficient row/column, row/column overlap caches,
   entropy/workspace, display/reference copies, filter scratch, index,
   immutable source and any pending/ready queue buffers. Decide
   cancellation granularity between bounded picture work units before
   enabling on public files.
3. Independently compare the actual worker/seek and Godot adapter paths
   for both fixtures, including every exact stored target in all three
   modes, B pictures immediately before and after the second I, queue
   order, reference identity, and mid-request cancellation/stale
   generations. Keep existing real DCT opening and PCM baselines exact.
   Portable process/energy/device performance and wider profile safety
   are additional gates. Do not generalize from this test-only runner to
   public untrusted inputs, or rely on the vendor SDK at runtime.

## Reproduce

From this directory, build the same Linux core as the previous LOT I
witness; the target is only created when that opt-in is on. Use the
existing pinned wrapper recipes from [VIDEO_WITNESS.md](VIDEO_WITNESS.md)
and [SDK_FORMATS.md](SDK_FORMATS.md).

```sh
cmake -S ../../tools/codec -B "$LOT_BUILD" \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_LOT_REFERENCE=ON \
  -DAU_SOURCE_DIR="$ARC_UNPACKER_CHECKOUT"
cmake --build "$LOT_BUILD" --target codec_lot_playback_witness
python3 -B witness_sdk_lot_playback.py --work-root "$WORK_ROOT" --wibo "$WIBO" \
  --generator "$WORK_ROOT/format_feasibility_win.exe" \
  --oracle-player "$WORK_ROOT/animation_stream_win.exe" \
  --candidate "$LOT_BUILD/codec_lot_playback_witness"
```

Release and a separately instrumented standalone ASan+UBSan build
match the same SDK hashes. The replay verifies the positive sources
and removes temporary generated media and pixel payloads. No SDK,
third-party binaries, user game files or decoded images are distributed.
