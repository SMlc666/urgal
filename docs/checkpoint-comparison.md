# Private differential checkpoints

This tool compares two recorded runs. It does **not** capture the original game,
infer a timeline from a screenshot, or prove full compatibility. The public test
suite generates small synthetic files in temporary directories. Keep private
captures, manifests and reports **outside the checkout**. Do not publish them
or store game files in CI artifacts.

## Capture protocol

1. Start both runs with the same title/build, language, sound configuration,
   resources and fresh isolated save state. Record these and the exact input
   script, initial cursor position, sample clock origin and platform in private
   run notes. Do not compare unrelated runs just because they have the same ID.
2. Establish ordered, game-defined checkpoints, e.g. title after opening skip,
   first Da Capo text pause after revealing the line, or immediately after
   reloading that slot in a new process. Record which frame/tick is sampled.
   For animated states use a common phase, not arbitrary wall-clock delays.
3. Export the same observed modalities on both sides. Record **only directly
   observed** state fields that have a common meaning. An unavailable original
   field is not a zero, and port output is not an original reference.
4. Write a separate manifest in each private capture directory. Paths are
   relative to the manifest. IDs must be unique and contain only ASCII letters,
   digits, dots, underscores or hyphens. At least one observation per ID is
   required; missing observations or different checkpoint order fail comparison.

```json
{
  "version": 1,
  "checkpoints": [
    {"id": "title", "pixels": "title.png"},
    {"id": "first-pause", "pixels": "pause.png", "state": "pause.json"},
    {"id": "song-0", "pcm": "song-0.wav"}
  ]
}
```

## Comparison rules

- **Pixels**: capture the exact client framebuffer, not a desktop screenshot
  with borders or cursor. Accept a single truecolor 8-bit PNG (RGB or RGBA,
  no color key) or 24-bit BMP. Size and mode must match; no scaling, cropping,
  compositing, color management, alpha removal or orientation correction.
  Exact channel comparisons include RGB under transparent pixels. Reports
  include changed pixel count, maximum channel error, mean absolute channel
  error and a left/top inclusive, right/bottom exclusive bounding box.
- **PCM**: use uncompressed little-endian signed 16-bit WAV from the same
  playback event and start sample, in the same channel order. Do not include
  unrelated OS audio. Rate, channel count and frame count must match exactly.
  No resampling, shifting, trimming, padding or loudness normalization. Sample
  deltas are in integer PCM units. First different frame/channel are zero-based.
- **State**: use a nonempty JSON object, e.g.
  `{"scene":"a01","pc":22,"call_stack":[],"waiting_click":true}`.
  Both recording adapters must normalize aliases, units, opcode boundaries,
  flag keys and indices to the same definitions before comparison. Exclude
  transient pointer addresses, native struct padding, wall clocks and other
  host-local metadata. Do not submit process memory dumps. Key order and JSON
  whitespace are immaterial. Values, scalar types, key sets and array order
  remain strict. Changes include up to 20 JSON Pointer paths, not values.
  Never use dialogue text or sensitive identifiers as field names.

## Run

Python 3.10+; PCM/state checks use the standard library. Pixel checks and the
synthetic tests also require Pillow (`python3 -m pip install Pillow` inside a
virtual environment, or the distribution's Python Pillow package).

```sh
python3 -m unittest discover -s tests -p test_compare_checkpoints.py -v
python3 tools/compare_checkpoints.py \
    "$PRIVATE/original/manifest.json" "$PRIVATE/port/manifest.json" \
    > "$PRIVATE/report.json"
```

Exit 0 means every **recorded** observation matched exactly. Exit 1 means a
difference (including absent checkpoints or mismatched formats); inspect the
JSON report. Exit 2 means unusable input or missing dependencies, not an
observed behavioral difference. Keep original-versus-port runs distinct from
port-versus-port smoke tests. A measured mismatch remains a mismatch until its
cause is explained and a new independently captured pair passes.

## Optional Wine RGB565 diagnostic

For an original recorded on a 16-bit Wine display exported as bit-replicated
RGB888, use the original as **reference** (first), and the RGB888 port second:

```sh
python3 tools/compare_checkpoints.py --diagnose-wine-rgb565 \
    "$PRIVATE/original/manifest.json" "$PRIVATE/port/manifest.json" \
    > "$PRIVATE/report-with-diagnostics.json"
```

For each paired pixel observation, `diagnostics.wine_rgb565` compares the
unchanged reference with a temporary port image. It keeps the high 5/6/5
bits of R/G/B and fills each channel's low bits by repeating its high bits:
`(v & 0xf8) | (v >> 5)` for red/blue, `(v & 0xfc) | (v >> 6)` for green.
The diagnostic reports `skipped` if sizes differ, either image is not RGB,
or the reference contains a value outside these expanded levels. Compatible
levels alone do not establish how the original was recorded. No pixels are
masked, including any cursor drawn by the game. The raw pixel metrics,
checkpoint verdict and exit code are unchanged; even a perfect diagnostic
match cannot turn a raw difference into a pass.

## Opt-in Hy port captures (Linux)

After importing and building the root project, run
`bash tools/capture_hy_checkpoints.sh /path/to/SR "$PRIVATE"` with an existing
private parent directory outside both game and checkout. It creates a new
private directory and runs two scenarios. Each scenario starts standalone
and launcher in separate processes with fresh, independent save directories.
The driver uses logical controls, not OS mouse injection.

- `standalone/` and `launcher/` record `title-default`, `title` after
  moving outside the buttons to (620,460), and `title-start-hover` after
  moving onto Start at (80,48). `title-start-down` records the pressed
  state before release. Da Capo (a01) must present both authored waits
  (5000 ms, then 3000 ms). `a01-first-stage` and `a01-letter-stage` sample
  500 ms into each via the player clock. `first-pause` follows natural
  completion of the first reveal at PC 0x86. A fresh profile must
  **not** show SideWin. AVG state includes message visibility. Compare the
  title checkpoints only against original captures with the same pointer
  position and matching hover or pressed state.
- `side-profile/standalone/` and `side-profile/launcher/` record only
  `side` after setting SRSys flag 0x3D in an isolated test profile,
  re-entering the title and clicking Start (80,48). This is a separate
  prepared scenario, not part of the fresh run. Compare it only against
  an independently observed original with the same unlock state.

No dialogue text is stored in state JSON. The pictures remain private game data.
Each scenario writes its own `port-vs-port.json`.

Each manifest contains lossless native RGBA frames and selected semantic
state. When all frames are opaque, each entry also gets a separate
`rgb.json` for explicit RGB-only comparison with an RGB video source.
The generated `port-vs-port.json` tests shared behavior between entries,
**not** original-game parity. For the latter use an independently recorded
manifest from the original and include only matching observed modalities in
both manifests. The driver does not record PCM.

For a long frame sequence, label each capture with its semantic event and
relative **observed logical tick**, such as `a01.fade.t0003`. Use
`--first-difference --diagnose-wine-rgb565` to report the verified common
prefix length and the first missing/reordered checkpoint or differing pixel
box, PCM sample, or state field. An RGB565 match is diagnostic only and does
not erase a raw RGB difference. This mode does not infer ticks, re-time
draws, or declare later frames equal; a capture adapter must provide those
labels from both engines.


### Urgal opening tick capture

Set `HY_CAPTURE_OPENING_TRACE=1` when invoking
`tools/capture_hy_checkpoints.sh` privately. In addition to the usual
captures, each Urgal entry records its software framebuffer and VM fields at
production Start return (`a01.start-return.t0000`) and after successive
`1/30 s` calls from the first AVG frame after title loading until the first
click wait (up to 481 samples). The verifier checks both 32-tick stage fades,
both authored timer waits including their zero and release samples, and the
five-step NovelWin ramp before the first protected append. Prior captures
without this phase data are not accepted as evidence for the new schedule.
The visual guard also rejects blank or repeated placeholder art. This is a
port trace; the real-window original clock remains a separate check.
These port checks do not establish the original rain cadence or wall time.
There is no bulk reveal or
synthetic advance during this sample. The wrapper compares launcher and
standalone; the counter is for this **port driver**, not an inferred
original DirectDraw presentation number. Do not align it to original
wall-clock screenshots without a proven common phase.


## Esc at the first letter (private port benchmark, #53 A15)

With a built and imported project, use a fresh process for each pair:

```sh
KOGADO_SR_DIR= URGAL_SR_DIR=/path/to/SR godot --headless --audio-driver Dummy \
  --path . --script tools/measure_hy_letter_esc.gd
```

The probe clicks Start through the viewport, checks both opening waits and
stops at a01 PC 134 (0x86), with the original letter background and the
first message waiting for input. It prints two `LETTER_ESC` JSON records:
the first menu opened in this process (not a cold filesystem) and its first
reopen. No images, saves or dialogue are exported. It fails on missing data,
wrong VM/menu progression, missing visual change or redundant texture writes.
Timing variance alone is **not** a test failure.

- Esc submits one composite with all rows offscreen. The uncovered right
  edge must match the pre-Esc letter throughout the slide. The first row's
  image band must differ from the initial composite on the
  following 30 Hz step, and input becomes ready on step 13. Those are logical
  steps, not a measured wall-clock wait.
- `dispatch_us` times the key-down call. `work_to_first_row_us` adds synchronous
  step time up to the first changed row. `slide_us` sums the 13 step calls,
  excluding key dispatch and image checks. `step_us` retains individual samples.
  Texture writes count ImageTexture change notifications, not GPU transfers.
- Do not use these figures as physical input-to-display latency, original
  Windows timing, or a conclusion about the user's device.

Godot 4.7 stable Linux headless, Dummy audio, isolated profiles, same private
assets and native library, six runs per revision in all six orders. Medians in
milliseconds, first menu / first reopen:

| Revision | Esc dispatch | Work through first row | 13 steps | Writes (dispatch + steps) |
| --- | ---: | ---: | ---: | ---: |
| ba6970b before #64 | 11.07 / 7.86 | 20.08 / 15.27 | 104.50 / 107.12 | 2 + 26 |
| aed7ef0 after #64 | 12.19 / 7.26 | 17.32 / 12.37 | 71.31 / 71.32 | 1 + 13 |
| 368d464 later main | 13.17 / 7.47 | 19.04 / 12.81 | 71.79 / 74.23 | 1 + 13 |

Only the first two revisions isolate #64. For historical reproduction use
the pre-correction probe (Git blob `ef9ba09`, which expected extra dimming)
in all three checkouts. The pre-fix revision emits both samples
but fails the write-count guard as expected. First-open slide work decreased
by about 32% across #64; initial dispatch did **not** show a speedup.
