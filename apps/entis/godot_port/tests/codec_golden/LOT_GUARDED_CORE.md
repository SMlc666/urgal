# Guarded LOT profile and standalone witness

`YZK_CODEC_LOT_CORE_API` defaults to **OFF** and is incompatible with
`YZK_BUILD_GDEXTENSION`. It adds separate `lot::LotMovie` entry points
to the standalone native archive only. The Godot extension enables the
same qualified geometry by default via `YZK_CODEC_LOT_NATIVE_PREVIEW`.
The ordinary standalone `inspect_mei` remains DCT-only. There is no runtime
vendor SDK dependency. The SDK authors and checks the private controls.

## Admitted scope and memory

- Snapshot cap 2 MiB. The indexed source is an owned, immutable copy;
  a caller cannot bind stale offsets to another media file. `decode`
  accepts an indexed picture and caller-supplied previous/next RGBA
  views, not caller-supplied offsets, flags or dimensions.
- RGB/RGBA, 4:1:1/4:4:4, top-down, up to 1024 pixels per axis.
  Odd width and height work separately or together in both layouts,
  with and without Alpha, including 4:4:4 on a final 1–8 pixels if the
  actual anchor packet contains its full lapped coefficient grid.
  ERISA 1.07e's stock encoder groups eight-pixel units into pairs with
  floor division for 4:4:4, while its decoder rounds directly to sixteen
  pixels. On 53×64 RGBA, for example, the encoder writes 20,480 symbols;
  the SDK decoder asks for 25,600 and attempts to read after EOF.
  Previously these dimensions were blocked outright. The port now
  verifies the actual complete grid and legal zero flush padding;
  it opens complete files and rejects incomplete stock anchors before
  publishing any image. No data is guessed or borrowed from another
  packet. Lapped I
  anchor packets and ordinary DCT P/B delta packets are the
  qualified combination. The typed packet transform, picture order and
  lengths come from the validated snapshot. The input starts with I
  and cannot end on a B without its future reference.
- Either no soundtrack or lossless Huffman PCM16 mono 32 kHz with at most
  65,536 declared sample frames. The API delegates decoding to the
  existing bounded PCM path. Video-only input never calls the PCM
  destination allocator. The only audio witness is the 11,200-sample
  SDK control; no A/V timing or other soundtrack claims.
- `MemoryQuote` gives source/index/visible surface sizes and separate
  conservative parse, lapped I, DCT delta, and PCM live-set bounds.
  It accounts for one extra lapped macroblock on each rounded-up axis, owned
  coefficients and operations, overlap state, constant decode scratch,
  staging RGB and display/reference/filter surfaces, including Alpha. There is no
  signed-plane trace in the runtime-shaped function. DCT uses the
  existing estimator with both predictors. The maximum admitted quote
  for **one operation** is 80 MiB (bounded by actual quoted peak). A reduced caller limit is checked
  before the parser and against the completed preflight quote. Other
  caller-held buffers, queued output, parallel calls and audio sink
  lifetimes require owner reservations. These are bounds, not RSS
  readings or a whole-player admission policy.
- Shared DCT motion now follows the SDK's portrait origin choice.
  A bounded zero guard defines interpolation beyond the visible raster
  where a stock SDK process would depend on allocator bytes. The
  adjusted SDK witness isolates that policy from the transform.
  The format gate does not qualify LOT-coded deltas, untested
  entropy or local filters, interlacing, arbitrary released formats,
  or every resolution/platform combination.

## Reproduce

Use the pins in [VIDEO_WITNESS.md](VIDEO_WITNESS.md). Build the test-only
witness and the guarded API together. Run the commands in
[LOT_MIXED_WITNESS.md](LOT_MIXED_WITNESS.md), with the additional
`--guarded-core` flag. Build the separate zero-guard SDK oracle and
pass `--portrait-oracle-player` with `--expanded-rgb --expanded-rgba`
to also cover the widened RGB and Alpha matrices:

```sh
cmake -S ../../tools/codec -B "$LOT_BUILD" \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_LOT_REFERENCE=ON \
  -DYZK_CODEC_LOT_CORE_API=ON -DYZK_CODEC_CORE_TESTS=ON \
  -DAU_SOURCE_DIR="$ARC_UNPACKER_CHECKOUT"
cmake --build "$LOT_BUILD"
ctest --test-dir "$LOT_BUILD" --output-on-failure
```

### Complete and short 4:4:4 grids

Use two SDK encoder builds. The default generator is stock. Build an
additional test-only generator with `ENTIS_ORACLE_FULL_LOT_GRID=1` and
`build_format_feasibility.sh`, and pass it as `--complete-grid-generator`
alongside the stock `--generator`. This replaces only the encoder's
geometry calculation. The independent SDK decoder is unchanged except
for the already documented explicit zero motion guard. The harness
checks complete anchors with 1- or 8-pixel tails on either or both axes,
RGB and RGBA, aligned and wider-edge controls, and I/P/B playback with
all three filters. It also checks four stock outputs that lack the full
grid. Their exact hashes are pinned, but no PCM, pixels, SDK executable,
or encoded bytes are checked in. Both types are exercised through the
default Godot player by passing the privately generated `.mei` fixtures
to `native_lot_sdk_preview_smoke.gd`. Add `--wide` to check 513×513,
601×801, 800×600, 960×540, 1024×576 and 1024×1024 with RGB and RGBA in
both chroma layouts. The 2 MiB encoded cap and parser allowance are
unchanged. The 80 MiB operation cap covers the larger canvas under the
existing conservative DCT estimate and stays subject to the existing
global admission checks. A consumer can still impose a lower limit.

The guarded call uses a smaller-than-quoted memory limit as a refusal
check on each ordinary SDK positive, then frees its input buffer after
a permitted snapshot open and compares the actual decode to the SDK.
The two RGB pure-DCT landscape controls continue to exercise the
ordinary codec, not the guarded API.

## Historical standalone witness prerequisites

Use the same owned index with the actual background media open, first
picture, grouped presentation and seek workers. Verify every stored
target, including B frames adjacent to the second I, in all three
filter modes; compare each returned picture and the selected anchor
against the original SDK, not against another port call. Verify
superseded/cancelled generations and rejection under combined video,
PCM and finished queue reservations. For the soundtrack piece verify
PCM seek clocks and return provenance as well as decoded bytes. This older standalone witness does not establish platform playback. The
production AdvPlayer path is evaluated separately by
`native_lot_sdk_preview_smoke.gd` and Android qualification.

## Standalone D worker witness

The optional `YZK_LOT_WORKER_TRANSPORT_DIR` target uses the exact
`MeiFrameSource`, `MeiWorker`, `DecodeWorker` and `MediaBudget` headers
from D commit `ed578e1ec9065c2822ef251656f83ab984d6cf72`, checked by SHA-256
when CMake enables the witness. Nothing from that tree is compiled into
Godot by this option. OpenSSL is a test-only dependency, for hashes, not
a codec dependency. The guarded LOT adapter in this witness is for the
test harness only: it exercises D's native neutral worker transport
without routing LOT through production Godot open or playback admission.

Rebuild the approved SDK positives in private storage if needed (the SDK
recipes and hashes linked above apply). The Python verifier only opens
the seven allowlisted fixture IDs (4, 5, 15, 16, 19, 20, 25) and pins
their sources before passing any to the codec. It never opens portrait
media. Reproduce, for example:

```sh
cmake -S godot_port/tools/codec -B "$LOT_WORKER_BUILD" \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_LOT_CORE_API=ON \
  -DYZK_LOT_WORKER_TRANSPORT_DIR="$PINNED_D/godot_port/tools/codec/media" \
  -DAU_SOURCE_DIR="$ARC_UNPACKER_CHECKOUT"
cmake --build "$LOT_WORKER_BUILD" --target codec_lot_worker_witness
python3 -B godot_port/tests/codec_golden/verify_lot_worker_witness.py \
  --candidate "$LOT_WORKER_BUILD/codec_lot_worker_witness" \
  --case "4=$SDK_LOT_411" --case "5=$SDK_LOT_444" \
  --case "15=$SDK_LOT_411_WIDE" --case "16=$SDK_LOT_444_WIDE" \
  --case "19=$SDK_LOT_411_SQUARE" --case "20=$SDK_LOT_444_SQUARE" \
  --case "25=$SDK_LOT_PCM16"
```

The independent matrix checks initial/grouped presentation, every exact
seek target and ready tail, the raw reference anchor and both predictors
actually passed to the B decoder, including either side of the second
I. Retired generations already hold real decoded pictures when canceled
or superseded. A finished video result and an active/ready PCM job remain
charged along with the retained source/index during an over-budget
request, and no output lease is left when the final owner is destroyed.
The isolated ledger's working-set quotes are not RSS or whole-engine
limits. The soundtrack replays an actual worker decode once and checks
10 sample-index slices of that completed result against independently
authored PCM, including chunk edges and EOF. It does not claim native
compressed audio seek/resume, a device clock, a Godot multimedia path,
or additional release-enabled formats. No test prints raw assets.

## Fixture-only Godot publication bridge

The research branch can build a **different library and class**,
`libyzk_lot_fixture_witness.so` / `YzkLotFixtureWitness`. It is not part of
the game project, stock extension, Android build, or CI release. Explicit
Linux x86-64-only opt-in still requires `YZK_BUILD_GDEXTENSION=OFF`,
`YZK_CODEC_LOT_CORE_API=ON` and the three hash-pinned D worker headers.
Combining LOT with the stock `YZK_BUILD_GDEXTENSION=ON` remains a fatal
configuration error. The supplemental test binary also checks the exact
SDK-positive source SHA-256 **before** calling `LotMovie::open`. It rejects
ordinary DCT, unqualified LOT geometry, and all game-supplied inputs.
Do not copy the fixture's content hashes, fixed seven-picture shape or
small display queue as production admission rules.

Build using the previously pinned `arc_unpacker` and `godot-cpp` trees
and the unchanged D media headers from `ed578e1`:

```sh
cmake -S godot_port/tools/codec -B "$BUILD" -DCMAKE_BUILD_TYPE=Release \
  -DYZK_BUILD_GDEXTENSION=OFF -DYZK_CODEC_LOT_CORE_API=ON \
  -DYZK_LOT_GODOT_WITNESS=ON -DYZK_LOT_WORKER_TRANSPORT_DIR="$D_MEDIA" \
  -DAU_SOURCE_DIR="$AU_SOURCE" -DGODOTCPP_SOURCE_DIR="$GODOTCPP_SOURCE"
cmake --build "$BUILD" --target yzk_lot_fixture_witness
python3 -B godot_port/tests/codec_golden/verify_lot_godot_witness.py \
  --godot "$GODOT_4_7" --extension "$BUILD/libyzk_lot_fixture_witness.so" \
  --ordinary-sdk-control "$SDK_CASE_02" --case 4="$SDK_CASE_04"
```

Repeat `--case ID=PATH` for the six other listed SDK fixtures. The script
creates the actual `*.gdextension` from a non-discoverable template in an
isolated Godot project and sets private user-data/cache roots. An explicit
`.gdignore` keeps the fixture project out of the ordinary Godot editor's
scan. The script changes no
source fixtures, and compares normalized RGB hashes to the independent
Win32 SDK captures. Each run queues a detached fixture open, drops the
GDScript input copy, queues all seven exact stored-frame seeks, and applies
their decoded data to a Godot `ImageTexture` on a `TextureRect`. It verifies
the stored target / following anchor / ready tail around both I frames.
It cancels, supersedes and closes three separate, already-decoded real
worker generations; the canceled frames never publish. The source lease
and active worker charge retire on close; the displayed CPU publication
charge survives until the texture owner is dropped. The ledger finally
returns to zero. Valid DCT case 02 is explicitly refused by this bridge,
not by the stock codec.

Official Godot 4.7 Linux headless release: 21/21 combinations for seven
fixtures and filters 0, 1024, 2048; 168 matching SDK RGB publications
(seven targets plus one replacement each); 21 each active cancellation,
supersession and close. Case 25 retains its correct soundtrack metadata;
the bridge intentionally neither decodes nor plays it. The headless check
covers actual GDExtension/engine value and scene texture ownership, **not**
GPU readback, user-visible presentation cadence or timing. A working Linux
desktop display can rerun with `--rendered` to check texture readback.
These tests do not bound total RSS or other systems' allocations.

### Before proposing an actual AdvPlayer opt-in

1. Introduce an explicit format-tagged, immutable source adapter at the D
   open transaction, not a fallback after arbitrary ordinary decoding fails.
   Ordinary DCT and packaged `res://`/PCK precedence must stay unchanged.
   Refuse unsupported profiles before allocating decode state; the existing
   portrait differential discrepancy is still outside the approved set.
2. Retain one source/index lease from open, plus decoder scratch and queued
   references, using the **production process-wide** media ledger. Give the
   shared D `MeiFrameSource` a format-neutral identity; preserve actual
   filter mode and the separation of display pixels from raw predictors.
   Use the same ready/cancel/fail state transitions and authored VM tickets
   as ordinary MEI. Keep the owner alive until workers are idle and old
   image/audio owners have truly retired.
3. Add actual authored `PlayMovie` tests, including no-skip, timed
   presentation, modal pause/resume, and overlapping reopen/close from
   a real story surface. The seven per-target fixture seeks are not
   playback cadence or a substitute for the earlier native group witness.
   Extend SDK evidence to actual release-intended profiles and desktop
   GPU readback. Test actual packaged resource precedence before shipping.
4. An audible route needs independently qualified PCM reconstruction and
   an original sample-index/timestamp basis for seek, rollback, EOS and
   A/V clock. Preserve stock WAV audio and read-only packaged resources;
   do not invent a streaming seek, or let an async seek commit only one of
   audio and video. Add long real-platform timing/teardown before enabling
   it. The fixture bridge and the guarded core do not by themselves
   authorize general playback or a game default switch.
