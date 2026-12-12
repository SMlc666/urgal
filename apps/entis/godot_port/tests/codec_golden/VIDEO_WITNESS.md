# Legacy Win32 vendor codec witness

This is the unmodified Entis ERISA-Library 1.07e Win32 **binary** codec, not
the 1.07e portable C++ implementation and not the potentially different game
executable. The adapter links the vendor's original `xerisa.lib` and
`esl_new.lib` under the Microsoft x86 ABI. It does not alter Entis codec
code. The adapter passes read-only fixtures, wires Win32 file I/O and links
compiler run-time arithmetic to LLVM implementations. The wrappers are
for private validation, not distributable parts of the port.

The sequential tests use the vendor's `ERIAnimation`, including its own
frame queue, I/P/B reference selection and independent display/reference
buffers. The readback contract for this movie is format 1/RGB, 800×600,
32 bpp BGRA storage with 3,200-byte positive pitch, top-down. The container
has negative authored height and the witness explicitly selects
`dfTopDown`. Byte 4 is not alpha for this RGB movie. The comparisons
canonicalize to tightly packed RGB8. RGB ERI and RGBA ERI are not conflated.

## Pinned scope

- Movie SHA-256:
  `9509dc23f0060f0ac98b67a3d7c3331bc0a0efc95450c8e0f311c51c592bf137`.
- The vendor default detects processor mask 26 (MMX, SSE and SSE2).
  Disabling SSE yielded mask 2, disabling all acceleration mask 0. Those
  variants differ on some real nontrivial frames; their existence does not
  identify the user's original game's selected code path.
- The frame table contains 2,520 stored pictures. The 2,521 frame header
  is not a count of distinct decoded pictures. In the observed sequential
  vendor session, steps `0..2518` are present (581 I, 259 P, 1,679 B), and
  step 2519 changes the official cursor directly to 2520. The last stored
  I picture at 2519 can be decoded via the same vendor library independently.
  `legacy_intra_rgb_v1.jsonl` therefore contains 582 independent I hashes,
  marking the last row as direct rather than a playback observation.
- Default and forced-off filtering produce identical 2,519-frame results
  on this movie. Forced-on filtering changes 568 I and 250 P display
  outputs relative to their reference buffer. Use the separate stream
  hashes in `legacy_playback_profiles_v1.json`, rather than comparing
  forced-on display against a forced-off reference.
- `legacy_loop_filter_v1.json` applies the two rounding models to the
  **same** captured unfiltered original reference. For each of the four
  nonconstant I pictures, the SSE rounded average equals official forced
  display exactly; the floor-rounded model differed by 307k–362k pixels.
- `legacy_injected_anchors_v1.json` preserves the pre-fix P/B differences
  after injecting official unfiltered original references into the port;
  discloses no rasters. `legacy_eri_alpha_v1.json` includes four actual
  ERI-N inputs the older ERI CLI couldn't produce and qualifies alpha only
  for an authored RGBA format.

## Production legacy profile result

On source revision `fa1a442735bc77ac8c0bf4cbe32ec9bd665c7f7d`, the corrected
port matches all 2,519 common display and reference RGB hashes in each of
default, no-loop and forced-filter modes. Its 2,520th stored picture (index
2519) separately matches the vendor's direct no-loop I decode. This does
not assert that the original game itself presents the final picture, or
extend qualification beyond the tested legacy CPU profile and resource.

## Build and rerun the independent oracle

Obtain and extract the [official 1.07e source SDK](https://www.entis.jp/eridev/download/bin/erisa107e.lzh)
with your usual LHA tool into a private directory. Point `ERISA_SDK_ROOT`
at the extracted `erisalib`. Use
[LLVM-MinGW 20251216 MSVCRT x86-64 Linux](https://github.com/mstorsjo/llvm-mingw/releases/tag/20251216)
archive SHA-256
`c892f0155c2201c43257b2c5d1e12b899229d8dc957aa3e5937ce00e3ca09e91`
and pinned Wibo 1.2.0 as in [README.md](README.md). Do not download or
redistribute game data through CI. Use a new private writable `WORK_ROOT`
outside the original data.

```sh
cd godot_port/tests/codec_golden
bash erisa_video/build_windows_witness.sh \
  "$ERISA_LZH" "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"

python3 -B capture_legacy_video.py --movie "$GAME_ROOT/opening.mei" \
  --work-root "$WORK_ROOT" --output "$WORK_ROOT/no-loop" \
  --wibo "$WIBO" --animation "$WORK_ROOT/animation_stream_win.exe" \
  --direct-intra "$WORK_ROOT/image_win.exe" --filter off
```

Replace the output name and `--filter` with `default` and `forced` for
those conditions. The adapter reads a temporary read-only copy of the
movie, streams decoded rasters through a pipe, and saves only metadata and
hashes. The work root must have at least enough space for that input copy.
Keep the per-frame full-stream manifests private if not needed for CI.

`verify_legacy_intra.gd` can run in an isolated asset-free candidate Godot
project with its codec extension loaded, taking `opening.mei` and the
checked-in intra JSONL as script arguments after `--`. It requires 582/582
independent RGB matches for display and reference and never modifies the
input movie.

For sequential port comparison, also copy the candidate revision's
`scripts/mei_group_decoder.gd` into the isolated project's matching
`scripts/` directory. Run the playback verifier against the reference
manifest built with the matching filter mode:

```sh
"$GODOT" --headless --path "$CANDIDATE_PROJECT" \
  --script "$TOOLS/verify_legacy_playback.gd" -- \
  "$GAME_ROOT/opening.mei" "$WORK_ROOT/no-loop/playback_sha.jsonl" 1024
```

Pass 0 for default and 2048 for forced filter. The port prototype at
`bb101e3` independently matched all 2,519 RGB display and reference
hashes in both forced-off and forced-on playback modes. It decodes all
2,520 stored pictures; the separately qualified I-frame checker covers
the terminal stored I picture without claiming native playback shows it.
