# Exhaustive active-archive ERI witness

Independent oracle: original Win32 ERISA-Library 1.07e binary linked into
private read-only wrappers, using the same pinned toolchain and Emulation
provenance as [VIDEO_WITNESS.md](VIDEO_WITNESS.md). This is a test of image
outputs, not timing fidelity of the game's animation or a commercial file
redistribution.

| Active corpus scope | Assets exact | Stored image frames exact | Actual RGBA frames exact |
| --- | ---: | ---: | ---: |
| Raw NOA members | 2,370 | 3,098 | 2,701 |
| ERISA-N compressed NOA members | 50 | 50 | 50 |
| Total | 2,420 | 3,148 | 2,751 |

Only images authored with alpha are compared in RGBA. RGB images ignore
padding bytes. Gray8 is expanded as equal R/G/B, not treated as alpha.
All 28 multi-frame resources are compared frame by frame against the
candidate's concatenated decoded strip. The outer NOA result independently
compares all 50 compressed resources *before* comparing the inner image
frames: the vendor's original ERISAArchive reads each named member and the
candidate's actual NoaArchive.read_entry produces exactly the same bytes.
The witness includes all three in-use ERI coding architectures.

`legacy_complete_eri_v1.json` contains source input pins, asset/frame
aggregates, and private case manifest SHA-256 digests. It contains no
commercial resources or raster data. The active patched data1 archive is
distinct from the separately inventoried backup. This exhaustive result is
for the active archive set only and does not cover other games or arbitrary
ERI layouts.

## Reproduction

Copy/build the Win32 oracle adapters into private scratch as in
[VIDEO_WITNESS.md](VIDEO_WITNESS.md). From `godot_port/tests/codec_golden`:

```sh
bash erisa_video/build_eri_witness.sh \
  "$ERISA_LZH" "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
python3 -B inventory.py "$GAME_ROOT" --output "$WORK_ROOT/full-input-inventory.json"
python3 -B sweep_legacy_eri.py --game-root "$GAME_ROOT" --work-root "$WORK_ROOT" \
  --output "$WORK_ROOT/eri-sweep" --inventory "$WORK_ROOT/full-input-inventory.json" \
  --godot "$GODOT" --port-codec "$PORT_CODEC" --port-root "$CANDIDATE_GODOT_PORT" \
  --wibo "$WIBO" --oracle-eri "$WORK_ROOT/eri_stream_win.exe" \
  --oracle-noa "$WORK_ROOT/noa_extract_win.exe" --committed-reference
```

The candidate root points at the same revision as `PORT_CODEC`. It supplies
only the production archive script and its supporting scripts/CP932 table.
The process decodes files in bounded temporary batches and leaves the input
archives untouched. Its final output directory contains only hash metadata;
leave per-file private manifests in scratch.
