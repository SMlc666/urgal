# Standalone Entis codec core

The native extension delegates format preflight, ERI pixels, MIO samples,
native-context and NOA ERISA-N, scalar MEI reconstruction and audio, and
shading to `tools/codec/core/`. It retains only the Godot API and value
conversion, the existing copy-on-write MEI snapshot/cache, and C ABI shims.
The source and registered Godot method names are unchanged at the boundary.

The public core headers use C++17 library types without Godot or
arc_unpacker headers. The native build depends on the project's pinned
arc_unpacker source tree; it does not need the arc_unpacker CLI or Boost.

## Build and check without Godot

Use the exact arc_unpacker pin from `tools/codec_build_sources.sh` (currently
`456834ecf2e5686813802c37efd829310485c57d`), kept outside the checkout.

```sh
cmake -S godot_port/tools/codec -B /tmp/yzk-codec-core \
  -DAU_SOURCE_DIR=/path/to/pinned/arc_unpacker \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_CORE_TESTS=ON \
  -DCMAKE_BUILD_TYPE=Release
cmake --build /tmp/yzk-codec-core --parallel
(cd /tmp/yzk-codec-core && ctest --output-on-failure --timeout 90)
/tmp/yzk-codec-core/codec_core_benchmark
```

On Linux GCC, use a separate build directory and set
`-DYZK_CODEC_SANITIZERS=ON` for ASan and UBSan. No libGodot, Godot executable,
or game data is required by any of these standalone checks. The Linux codec workflow runs the standalone tests and, separately, the
instrumented extension with stock Godot.
The tests include scalar byte parity, bounded section metadata checks,
pinned-context and checksum fixtures, exact RGBA/PCM and MEI I/P/B/filter
witnesses, and a fixed-seed positive corpus using legal writer-generated
streams. They are not coverage-guided malformed-media fuzzing or a proof of
behavior for every format variant.

The benchmark reports deterministic in-memory fixture timings (no I/O,
texture upload, GPU, or whole-game performance). Optimizations must be
measured separately; this refactor keeps the scalar algorithms and output
contract.

## Ownership and results

- `ByteView` borrows immutable bytes only for the duration of a call. It
  does not own memory. Parsed offsets must be applied back to the same
  immutable bytes; do not reconstruct from an unrelated container.
- The ordinary public MEI audio API validates the bytes it decodes. The
  adapter-only preflighted function binds to the same read-only snapshot
  as the cached index, so the GDExtension does not re-parse on cache hits.
- A synchronous output callback either consumes a borrowed span during
  the call, or returns a caller-owned writable buffer of the requested
  size. Staged output must be discarded on any failure. The Godot
  adapter continues to avoid a full intermediate ERI RGBA copy.
- PCM keeps only each Entis sound chunk's declared samples, not decoder
  alignment scratch between chunks (the PR B behavior). The production
  adapter allocates the final PCM once. Independent users can instead
  request a consuming callback over a staged contiguous output.
- The bounded lossless Huffman mono/stereo PCM8 variant retains the
  original unsigned sample bytes in core and in native decode results.
  Only the playback adapter recenters them for Godot's signed PCM8 WAV.
  Existing signed little-endian PCM16 does not undergo that conversion.
- Each operation reports a stable status category and bounded text.
  The legacy ERISA-N C ABI still returns 0, -1, -2, -3 or -4, and native
  context streams are not mistakenly interpreted as NOA checksummed data.
- MEI displayed RGBA and its independent prediction reference are distinct
  when filtering requires it. An empty core reference indicates that the
  display buffer is also the prediction reference. Public Godot methods
  still always provide the appropriate `reference_rgba` array.
- The extraction does not add worker threads, SIMD, new formats, or a new
  compatibility claim against the original engine. Full original SDK
  evidence is a separate gate.

### Positive-format coverage report

On Linux with GCC/gcov, CMake and Python 3.9 or later, run the standalone
positive-test allowlist with:

```sh
godot_port/tools/run_positive_codec_coverage.sh /path/to/pinned/arc_unpacker /tmp/new-codec-coverage
```

The output directory must be new and outside the project. The script
reports executed lines and taken branches in `positive-coverage.json`,
excluding vendor, test and header code. It runs the consumer, shading,
ordinary decode and writer-generated positive corpus suites. The corpus
covers deterministic ERISA-N data patterns, varied valid chunk counts,
PCM16 and mono/stereo PCM8 in MIO and MEI with exact output assertions.
This is not a malformed-media fuzzer or a measurement of security.

A GCC 14.2 Debug baseline observed 758 of 982 lines and 664 of 1,212
branch edges in the selected core translation units. Use those numbers
as a local baseline, not a universal threshold across compilers. The
independent game-resource and official vendor checks are separate.
