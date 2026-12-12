# Independent codec compatibility witnesses

For broader independently qualified outputs, see the [full ERI sweep](ERI_WITNESS.md), [full MIO sweep](FULL_SWEEP.md), and [full legacy Win32 MEI playback comparison](VIDEO_WITNESS.md). See [separate backup and format variants](FORMAT_VARIANTS.md) for the original unmodified archive and independently encoded normal PCM8/PCM16 material. The earlier CLI sample below is retained as independent historical evidence.

These tests use original, privately held game resources in place. They do not
download assets, change the originals, run a game's executable, or ship an
official decoder as a runtime dependency. Commit only scripts and metadata:
encoded resources, SDK contents, working files, decoded pixels and PCM belong
in private scratch. The tests read input separately from their temporary output
and do not run the game's test teardown.

## What the evidence establishes

| Surface | Qualified evidence | Unresolved |
| --- | --- | --- |
| ERI RGB8 | Entis's unmodified ERI Converter CLI 1.02 exported 27 single-frame sprites/images and the first frame of four 27-frame ERIs. All 31 exports match exactly: 8,394,780 pixels, zero differing RGB channels. | Four ERI-N inputs gave exit zero without a bitmap. Alpha, the remaining 104 animation frames in the sample, other ERIs, and 50 NOA-compressed ERI inputs are not independently validated. |
| Standalone MIO PCM | Six sound assets and one voice asset exercised three actual formats: 16-bit 44.1 kHz mono/stereo and 16-bit 22.05 kHz mono. The declared portions matched the source oracle, but the original port returned 65–444 extra frames per file. | [Full active-archive sweep](FULL_SWEEP.md) separately confirms all 18,174 game MIOs. Non-game format variants are not certified. |
| MEI audio | The source oracle decoded all 835 `SoundStm` chunks in `opening.mei`. Reference: 5,556,600 stereo frames, 22,226,400 bytes of interleaved PCM16 LE, SHA-256 `0e0bc10e259ce7f2dd36385506240438b88291ea56f95681b7a9855446094c8b`. | Does not cover the video. |
| MEI video | Input census identifies 2,520 picture sections: 582 I, 259 P, 1,679 B. Header declares 2,521 frames. | No independent output hashes yet for I/P/B pixels, reference frames, or the loop filter. A comparison against another build of the port is not an official golden. |

`active_census_v1.json` identifies eight input files by SHA-256 and enumerates
2,420 ERI, 18,174 MIO and one MEI. The active `data1.noa` includes a patch; the
separately supplied original build's `data1.noa` is identified in
`original_data1_census_v1.json`. Do not mix their entries or claim a golden
against an original build with data from the active archive. `media_index` is
the zero-based index common to ERI/MIO/MEI entries in each NOA, not the raw
archive record number.

### PCM defect demonstrated

`reference_pcm_v1.json` preserves the pre-fix measurements, including each
chunk's start, sample count and independent PCM hash. Both `fb9a3bb` and PR A
`4e852a5` produced the same observations. The first error in opening audio is
at stereo frame 64,512, left channel (~1.463 seconds), exactly the start of
chunk 4. Chunk 3 declares 7,168 frames but the decoder emitted 8,192. Simply
truncating the entire stream to the header's duration cannot fix this: that
keeps the internal padding and drops legitimate audio from the end. The
diagnostic rewraps the identical original audio sections in a private MIO
container to observe the padded intermediate; retaining only the declared
frames in **each** of its 835 chunks yields exactly the reference. Do not
update the golden to match the padding.

The per-chunk length correction at `d108453` passes the committed witness:
8/8 PCM outputs and all 1,062 PCM chunks match exactly, with no change in
the ERI RGB results.

### Oracles and limits

- [Official ERI Converter 1.02 archive](https://www.entis.jp/eridev/download/bin/ericvt.lzh)
  with [Wibo 1.2.0](https://github.com/decompals/wibo/releases/tag/1.2.0)
  (the pinned Linux x86-64 build). The adapter canonicalizes BMP to
  top-down RGB; a 32-bit BMP is not evidence of alpha.
- [Official ERISA-Library 1.07e source archive](https://www.entis.jp/eridev/download/bin/erisa107e.lzh),
  by Leshade Entis / Entis-soft. The isolated builder compiles the vendor's
  portable C++ audio routines. Our adapter supplies Linux memory and file
  I/O; it fixes the Windows 32-bit type mapping and dependent template
  lookup for GCC, and excludes unrelated trailing image functions. It
  does not substitute decoder math or declare equality within a tolerance.
  This runs the 1.07e portable source, not the 4.07.03 Windows executables.
- The [4.07.03 SDK archive](https://www.entis.jp/gls/bin/EntisGLS4.07.03.zip)
  contains modern tooling, but this environment did not run it: Wibo hit
  unavailable Windows imports, and checksum-pinned Wine WoW64 could not
  initialize its local socket. A downloaded binary or workflow pass is not
  an executed reference.

## Reproduce locally on Linux x86-64

Use Python 3.11+, an exact Linux Godot 4.7 binary (its SHA-256 is in the RGB
reference), and the port's rebuilt `libyzk_codec.so` for the revision under
test. The PCM witness also needs GCC C++20 and `libarchive` with LHA support.
Set `GAME_ROOT` to the extracted read-only resources and `WORK_ROOT` to a
writable private directory with sufficient free space outside it. Set
`GODOT`, `PORT_CODEC`, `PORT_COMMIT`, `WIBO`, `ERICVT` and `ERISA_LZH`
to full local paths or, for `PORT_COMMIT`, the full source revision.

```sh
cd godot_port/tests/codec_golden
python3 -B -m unittest -v test_tools
python3 -B inventory.py "$GAME_ROOT" --summary --output "$WORK_ROOT/census.json"
python3 -B compare.py --committed-reference \
  --game-root "$GAME_ROOT" --work-root "$WORK_ROOT" \
  --godot "$GODOT" --port-codec "$PORT_CODEC" --port-commit "$PORT_COMMIT" \
  --wibo "$WIBO" --ericvt "$ERICVT" --output "$WORK_ROOT/rgb-result.json"
python3 -B build_mio_oracle.py --source "$ERISA_LZH" --work-root "$WORK_ROOT" \
  --output "$WORK_ROOT/oracle-mio" --metadata "$WORK_ROOT/oracle-mio.json"
python3 -B compare_audio.py --committed-reference \
  --game-root "$GAME_ROOT" --work-root "$WORK_ROOT" \
  --godot "$GODOT" --port-codec "$PORT_CODEC" --port-commit "$PORT_COMMIT" \
  --oracle "$WORK_ROOT/oracle-mio" --oracle-metadata "$WORK_ROOT/oracle-mio.json" \
  --output "$WORK_ROOT/pcm-result.json"
```

The RGB flag verifies 31 proven results and the exact identities of the four
recorded oracle gaps; gaps are not counted as passes. The PCM command exits
nonzero if any byte differs, any original sample is missing, any padding is
returned, or any pinned independent golden/timing changes. It still saves a
metadata report for a normal comparison failure. For private additional samples
both comparators accept explicit `--case` options. Output filenames must be new.
