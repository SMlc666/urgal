# MEI exact-kernel candidate

The optimized codec paths do not pick an ISA in project code. Google
Highway handles CPU feature selection when built with
`-DYZK_CODEC_USE_HIGHWAY=ON`; `OFF` retains the portable scalar reference and
does not fetch Highway. Both builds retain sparse IDCT, rolling scratch
and immutable reference borrowing without starting another thread.

- `-DYZK_CODEC_EXPERIMENTAL_MEI_IDCT=ON`: use the exact DC-only short path
  when every dequantized AC coefficient is zero. Dense transforms can use
  Highway; signed arithmetic and clipping are shared with the scalar reference.
- `-DYZK_CODEC_EXPERIMENTAL_MEI_FILTER=ON`: keep three reusable horizontal
  scanlines instead of allocating a full region per invocation. The
  authored boundaries, filtering order and display/reference distinction stay unchanged.
- `-DYZK_CODEC_EXPERIMENTAL_MEI_PREDICTION=ON`: preserve the order of
  upward averages in half-pixel and B-frame blending, and borrow immutable
  previous/next surfaces during synchronous decode rather than copying them.
  Highway processes the interior; scalar code handles borders and tails.

Each algorithm can be disabled independently with the corresponding CMake
switch set to `OFF`. No compiler-wide ISA flags are added.

## Arithmetic properties

The 8×8 transform retains the asymmetric row/column shifts 14/16 and its
intermediate signed 16-bit saturation. For each matrix row, a compile-time
check verifies the absolute sum of each group of four weights is less than
65536. Products and each four-term subtotal therefore fit in signed 32 bits
for any signed 16-bit coefficient. The combined subtotal can exceed signed
32 bits and is never added directly. SIMD computes its floored right shift
using two arithmetic shifts and a carry from their low-bit remainders.
The final signed output saturates only after the exact shift. Pixel signedness
and clipping remain the adapter's existing behavior.

The legacy MEI profile takes the signed low 16 bits of inverse-quantization
before shifting, accumulates motion in wrapped signed bytes, rounds signed
chroma averages upward (vertical before horizontal), and doubles RGB
residuals only after color conversion and rounding. Scalar and accelerated
paths share those rules. Diagonal motion also keeps the two last bottom
taps of every eight-pixel group on the left; the top taps still go right,
even when the bottom row is edge-clamped to the top row.

The 4:2:1 movie filter uses nested upward-rounded byte averages through
Highway's `AverageRound` or the canonical portable arithmetic. This is
independent of Godot's sprite Shading filter. Borders and odd-width tails
remain scalar, with no loads beyond the source row. The in-place vertical
result reads only finalized horizontal rows held in the three-row scratch
ring.

## Tests and gates

From the repository root, run the portable arithmetic checks (a C++17
compiler is sufficient; no Godot or Highway is required):

```sh
godot_port/tests/run_codec_mei_exact_math.sh test
godot_port/tests/run_codec_mei_exact_math.sh scalar
godot_port/tests/run_codec_mei_exact_math.sh sanitized
godot_port/tests/run_codec_mei_exact_math.sh bench
```

The exact tests compare to the independent division/remainder arithmetic
reference and full-horizontal two-pass scalar filter. Cases cover all 65,536
signed DCs, dense and irregular 8×8 blocks, intermediate horizontal output,
unaligned SIMD loads, narrow images, a range of byte tails, subregions,
edges, all RGBA channels and retained scratch over disjoint filter runs.
With `YZK_CODEC_CORE_TESTS=ON` in a CMake build, `codec_check_targets` and
CTest also run all three kernels through every generated Highway target the
current CPU supports. A typical run covers 82,448 transforms, 6,257 filter
subregions, and 65,472 motion rows per applicable target. Android API 24
AArch64 binaries can be cross-run on a QEMU Cortex-A53 for bit precision;
emulated latency does not qualify Android hardware or playback.

The rolling filter's 800×600 scratch is 9,600 bytes, versus 1,920,000 bytes
for the full-horizontal reference. Standalone timings exclude parsing,
Godot, audio, rendering and frame pacing, and cannot predict game FPS.
Port-to-port MEI equivalence should additionally compare ordered display
RGBA, reference RGBA and PCM with identical private real inputs, including
flags 0, 0x0400, 0x0800 and 0x0C00. Run against the original SDK golden
corpus before changing defaults. Physical AArch64 and Android execution
are separate acceptance gates.

## Optional macroblock scheduling

`decode_mei_frame` accepts a host-provided synchronous `MeiTileExecutor`.
Default playback still passes no executor and starts no extra threads.
After serial entropy decode and cumulative motion vectors, each dispatched
row range owns its output rows and luma extrema. All ranges must finish
before the fixed-order luma reduction, reference publication, or either pass
of the loop filter begins. References are borrowed only for the synchronous
call and must remain immutable until it returns.

Build `codec_mei_tile_probe` with CMake `YZK_CODEC_CORE_TESTS=ON`. Run it
with an explicit licensed local MEI path, decimal flags, and optional frame
limit. It owns and joins one reusable auxiliary thread, compares serial vs
two-lane coefficient bytes, display/reference RGBA, and luma bounds, and
reports decoder-call medians. It is intentionally not an asset-free CTest.
Using a licensed real opening, the 160-frame prefix passed all four flag
combinations (640 two-lane frame calls including I/P/B). Medians were mixed
under shared Linux CPU load: 8.0→7.8 ms (default), 7.7→7.1 ms (filter
disabled), 8.4→8.8 ms (filter forced), and 9.1→7.8 ms (both flags). These
measurements do not justify enabling an extra worker for default playback.
Production scheduler integration should first prove that the additional lane
fits its single-session memory/thread budget and improves physical-device
frame pacing.


## Google Highway backend

`-DYZK_CODEC_USE_HIGHWAY=ON` selects a pinned Google Highway 1.4.0 static
backend. Fresh native Linux x86-64 and ARM64 builds choose Highway unless opted out;
other standalone CMake targets retain the scalar build unless Highway is
selected explicitly. The Android packaging script enables Highway for all
three packaged ABIs (arm64-v8a, armeabi-v7a, x86_64). Both Linux and Android
build scripts accept `YOSUGA_CODEC_HIGHWAY=0` or `1` to override selection.
The backend uses CPU/OS feature dispatch without adding an ISA requirement to
the whole codec. Core types and the Godot adapter never expose Highway
vectors. No supported target executes an instruction solely on the basis
of an architecture name. Explicit `-DYZK_CODEC_USE_HIGHWAY=OFF` needs no
Highway download and retains the portable integer math.

CMake verifies the upstream immutable tarball against its SHA-256 pin. For
a disconnected build, `FETCHCONTENT_SOURCE_DIR_YZK_HIGHWAY` may point to
already extracted, verified source from that pin. The caller must verify
the archive before overriding the download.

The rolling filter uses the dispatched target's vector width; edges retain
the portable path. Motion keeps fixed 128-bit groups so the four packed
RGBA pixels map to the documented eight-pixel repeating diagonal rule. Any
part of a row crossing the source boundary remains portable. Both paths
preserve the two separate upward-rounded averages and use the same scalar
reference for tails. Scalar-only and vector-emulated targets fall back
instead of changing the algorithm or taking unqualified vector paths.

## Opt-in caller-owned adaptive tile scheduling

`media/mei_adaptive_tiles.h` supplies a reusable, opt-in scheduler for the
core's existing synchronous disjoint macroblock-row contract. The current
decode stays on its existing worker; a shared pool adds **at most one**
persistent helper across its callers. It accepts only frames with multiple
rows, a caller-selected macroblock threshold, a spare lane in the allocator's
whole decode budget, and an uncontended pool. A missed lease falls back to
the existing serial path, without allocating reconstruction scheduler state.
Do not launch a pool per movie. The caller must stop and join users of the
pool before destruction, and must budget other runnable media work as well.

Neither the game adapter nor Android enables a pool by default. The
positive worker-budget test includes tiny, odd-sized, and whole-frame-filtered
pictures, lease contention, and 64 repeated exact disjoint dispatches.
The licensed-stream probe compares serial and adaptive modes per frame and
reports separate median and p95 decoder times, excluding input and hashing;
it is not an end-to-end playback, power, or frame-pacing test.


## Linux x86-64 motion default evidence

Earlier qualification of the motion/borrowing policy (with IDCT and
rolling filter enabled) matched the independent Windows legacy decoder on
2,519 display and reference RGB pairs for each of default, no-filter and
forced-filter playback. They also match all 23 original reference pairs
for the independently authored local-filter case. Against the scalar
port, all 2,520 active RGBA pairs and the 48-picture local-case prefix
for each tested flag are bit-exact. See the format audit for coverage
limits; this is not independent parity for every SDK profile.

In four order-alternating trials pinned to one shared-cloud logical CPU,
the exact native motion plus immutable views reduced summed decoder
time on the first 276 timed opening pictures: paired median speedup
1.22× at default (range 1.11–1.32×) and 1.10× with forced filtering
(range 0.96–1.16×). The p95 for default P pictures varied with load. These
historical timings measure the motion/borrowing policy before the Highway
migration; they are not Highway timings, frame pacing or GPU results.
