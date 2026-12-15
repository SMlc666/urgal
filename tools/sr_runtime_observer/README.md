# Symphonic Rain runtime evidence kit

This opt-in kit observes a privately supplied original SR.exe without modifying
it or playing on behalf of the script VM. Keep the original, saves, any private
screen captures and run directories outside Git. It is not part of the player
build and ships no original resources. Each evidence channel has a different
scope:

| Channel | What it can establish | What it cannot establish |
|---|---|---|
| i686 Win32 observer DLL, explicitly loaded by its own host | PID, visibility, focus, client geometry, dimensions, cursor and RGB565 frame hash from an explicitly selected game window | Code running inside SR.exe, its script state, or the final audio mix |
| Wine trace channels | Real API entry counts for drawing, surface access, sound and input, from Wine itself | API success unless a return is captured, or equivalent game behavior |
| Game-specific paused GDB profile | Selected execution sites and numeric VM memory in the verified binary | Native payloads from another build, unobserved points, or unperturbed wall-clock timing |
| Standalone slot decoder | Canonical SR10 snapshot fields or inner SR10 in URHY | Producer identity or a successfully restored chart |

## Build and smoke

Urgal CI runs every top-level Python observer test with synthetic data and
uses `vm/test_vm.sh` for the synthetic range-codec and trace fixtures. The
private original-image check is skipped when its image is absent; no native
parity is claimed from these CI checks.

On Linux with i686 MinGW GCC and Wine available, run
`sh observer/build.sh`. The DLL is an ordinary import of `sr_observer.exe`;
keep both beside each other in a diagnostics directory, not with the game.
With a disposable 32-bit Wine prefix and a display,
`wine observer/build/sr_observer.exe --self-test` must emit `dll_loaded`
and a passing synthetic-frame hash. The smoke fixture, if built, is a separate
synthetic window and must never be copied to the game tree.

## Run original and compare

Once private pairs have been collected, [replay the acceptance matrix](ACCEPTANCE_MATRIX.md)
for separate pass, fail, missing and blocked results. A focused subset does
not count as a complete matrix.

Use a separate, already prepared, save-free 32-bit test prefix, not a player's
personal prefix. The unattended runner uses a disposable clone, an isolated
Xvfb display, bounded output, a pinned original image and a fresh output dir.
Use `640x480x16` if the original rejects the display mode. A headless machine
without a working audio server can also fail DirectSound initialization.
Pass `--null-audio` to start a private PCM sink just for that run.
For example, with Python 3, Pillow, Wine, Xvfb and xdotool:

```sh
python3 sr_accept.py run --game /private/SR --prefix /private/wine-test32 \
    --out /private/baseline --screen 640x480x16 --null-audio --timeout 60
python3 sr_accept.py run --game /private/SR --prefix /private/wine-test32 \
    --out /private/observed --screen 640x480x16 --null-audio --timeout 60 \
    --observer "$PWD/observer/build/sr_observer.exe"
python3 sr_accept.py compare /private/baseline /private/observed
```

Optional `--mix-summary` uses `parec` on the private sink's monitor.
It writes only 100 ms block hashes and level summaries, never raw audio.
This is the Wine mix, not native Windows audio or direct per-channel evidence.

Use optional `--pointer` only to test one guarded genuine Start gesture. It
requires observed title and hover frames. A 640×480 candidate, a splash, a
Windows error dialog, mouse injection success at the X11 layer, or a nonzero
frame are not a pass on their own. The checker reports the first absent
boundary rather than inferring click dispatch, a scenario change, or any
kind of save from emitted timestamps.

See [VM profiles and save decoder](vm/README.md) for animation updates,
loading, rhythm handoff and save-write/reload evidence. Test with and without
debugging before interpreting timing. The full mix and gameplay cadence require
additional independent captures. No native kind-4 save roundtrip is claimed.

## Aligned evidence

`python3 joined_trace.py /private/joined.json` checks a private capture of a
single test run: pinned original and VM process, ordered Start/a01 evidence,
and timestamped frame hashes and non-silent private mix blocks after the
verified loader return. This is a consistency check of observations from a
controlled launcher, not proof that an arbitrary JSON file came from Wine.
The timestamps are observation times on the same host clock, not calibrated
speaker or display time. A co-capture does not imply a first dialogue wait,
a scored chart, or a successfully reloaded native slot.

For an already aligned background ROI, `rgb565_tone_probe.py observed.png
undimmed-base.png --roi LEFT TOP RIGHT BOTTOM` checks whether each RGB565
component is halved with a floor. A zero delta identifies the pixel
transform in that region, but does not by itself identify the compositor
branch, ordering, or enabling flag. Do not turn this hypothesis into a
screen-wide mask to make the parity report pass.


Use an installed Japanese UTF-8 locale for this SR build. The runner sets
both `LANG` and `LC_ALL` only on its private children: an inherited
`LC_CTYPE=C.UTF-8` otherwise gave Wine ANSI code page 1252 even when its
thread locale was Japanese. A standard Win32 probe distinguished that
case from ACP 932, where Shift-JIS lead bytes are recognized. A run with
the wrong code page is not a text-rendering parity baseline.

### Option: two real input runs, one ordered gate

This is a **private visual phase check**, not an assertion that the whole
player, transition timing, audio, or input ownership is equivalent. The first
route is Title → Option → Title (#53 A01). It never calls a game function,
sets VM time, edits a save or sends keys. The only input is an ordinary mouse
click on each of two measured targets in the 640×480 client. The required
phase order is fixed in the reader, not chosen by the capture manifest.

1. Prepare two disposable save-free profiles with the same relevant settings
   and resources. Record binary/build hashes and these settings separately
   with the private test setup. Use independent **local, dedicated Xvfb**
   displays with one unobscured focused game client at (0,0), covering the
   entire 640×480 display. Use a plain :N display number and no window
   decoration, scaling, inspectors, or other applications. Install Python 3.10+,
   Pillow (XCB for depth 24), xdotool and xwininfo. For depth 16 keep
   `sr_accept.py` and `pcm_summary.py` beside the driver. The routine reads
   the test-display lock/PID, client focus and geometry before input; it does
   not find or activate a window in a personal desktop session.
2. Independently sample one neutral title and one fully open Option page from
   a trusted original run as **opaque RGB PNGs at native size**. Keep these
   calibration images and outputs outside Git in a user-private directory.
   Do not calibrate each candidate against its own output. Return both
   clients to the title. Record each focused client XID, not the desktop
   XID. An original full-screen PointerRoot requires SR's unambiguous
   visible full-screen window.
3. Run from this directory. Replace the example XIDs and displays with the
   isolated clients. Output parents must exist and leaves must not exist.

```sh
opt() { python3 option_pair.py --title /private/title.png --config /private/config.png "$@"; }
opt capture original --display :41 --window 0xa00005 --depth 16 --out /private/wine-a
opt capture port --display :42 --window 0x400003 --depth 24 --out /private/godot-a
opt compare /private/wine-a /private/godot-a
```

Capture status `RECORDED` is **not** a pass. Each run writes a fresh directory,
read-only content-addressed PNGs and a read-only manifest containing monotonic
sample times, input releases and hashes. Comparison reopens the files,
recomputes hashes, checks run IDs, roles, both reference digests and ordering,
then derives phases from pixels. The manifest is not a signature: the caller
must supply independent trusted runs; synthetic or relabelled files are not
proof of Wine provenance. The reader never requires a port-provided phase
label and never aligns by raw frame index.

- A conservative 40×30 grid uses only cells whose largest endpoint channel
  difference is at least 80. At least 200 must be eligible. Within 36 levels
  of one endpoint marks a cell as source or target. A wipe must visibly retain
  both pages (≥8% each; ≥72% explained), not just show a black/faded frame.
  At least two observed wipe samples must advance by ≥15 percentage points.
  Two consecutive target samples are required after each release. Because the
  Star mask visually saturates before input is released, the X11 driver keeps
  sampling the Config endpoint for another 700 ms before clicking Exit. All
  recorded hold samples must remain on that page. Returning to Title is the
  witness that the normal Exit gesture took effect; this guard is **not** a
  measurement of the first interactive tick.
- Compare spatial occupancy at 25%, 50% and 75% coverage. A sparse sample
  set is inconclusive. A spatial mismatch above 18% fails and names the
  first divergent phase and frame rows. These are initial coarse, testable
  thresholds, **not** measured native constants; the grid alone does not
  certify the exact shape, feather width, transition curve or individual
  pixels. Use `tools/compare_checkpoints.py` on aligned images for exact
  pixel work. The live loop buffers up to 128 unique RGB frames
  (~113 MiB) and defers PNG encoding until after both gestures. Capture
  overhead can still miss short stages;
  observed times are host observations, not engine tick durations.
- Exit 0 `PHASES_MATCH` means only the checks above; exit 1 `FAIL` includes
  skipping a wipe in the candidate; exit 2 `BLOCKED` includes an incomplete
  original baseline, unsuitable calibration, capture setup or sparse phase
  alignment. Never record blocked/uncaptured routes as successful. Retain
  partial evidence privately, correct the setup and rerun into fresh paths.

**Optional input-boundary diagnostic (not a parity verdict).** Run the normal
pair first. On the same kind of private, warmed, isolated Xvfb client, start on
settled Title for `open` or settled Config for `close`. Each invocation makes one
round-trip attempt, never retries, and emits only aggregate timing intervals.
For example, for a port window on Title:

```sh
python3 -B option_gate.py port open --display :42 --window 0x400003 --depth 24 \
  --title /private/title.png --config /private/config.png --after-half-ms 700 --hold-ms 70
```

- Anchor the return press to **this** wipe's observed 50% crossing. Compare
  `down_from_half_ms` and `down_from_target_ms` intervals, not requested delays.
  The latter uses 93% coverage, **not** proof of input readiness. Intervals
  include adjacent grab brackets and X11 command duration, not display latency
  or exact client event times. No PNG encoding occurs during probing.
- Repeat both directions independently. Interleave early/long holds (e.g.
  500/450 ms), boundary sweeps (650, 700, 750 ms with a 70 ms hold), and fresh
  late controls (900/70 ms). Verify and restore the starting page between
  attempts. Compare outcomes only for overlapping measured intervals.
- `RETURN_OBSERVED` requires a reverse wipe and two source observations.
  `NO_RETURN_OBSERVED` means the page remained visible for the 1.5 s observation
  window, not that input was necessarily delivered or rejected. Both are
  measurements (exit 0), not passes. Retain `BLOCKED` (exit 2) separately;
  do not infer a threshold from a missing control or a single trial.

Asset-free checks: `python3 -B -m unittest discover -s tools/sr_runtime_observer -p test_option_pair.py -v`
from the repository root. The fake host proves only the driver's recording
and verifier logic. Tests deliberately remove each wipe, reverse its spatial
direction and corrupt input/time/frame evidence. A successful CI run is not a
private original-vs-port replay.

The optional [Option source witness](OPTION_SOURCE_WITNESS.md) replays private
release-bracket captures to detect a pressed Exit sprite retained in the first
sampled Config-to-Title wipe frame. It is not an input-readiness witness or an
additional matrix row.

The additional CI smoke uses a disposable Tk window on Xvfb and **real**
xdotool mouse releases. It checks that two moving synthetic wipes pass and a
third client which jumps straight to its target fails. All generated images
and manifests are discarded. Reproduce it with `python3-tk`, `python3-pil`
(with XCB), `xdotool`, `xauth` and `xvfb` installed:

```sh
timeout 45s xvfb-run -a --server-args="-screen 0 640x480x24 -nolisten tcp" \
  /usr/bin/python3 -B tools/sr_runtime_observer/option_window_smoke.py
```

### Independent A01 art check

With the production-scheduler patch and the opt-in, time-driven opening trace,
run `python3 tools/check_hy_opening_stages.py /private/run/opening-trace` against
the two private Urgal entry captures. This gate independently rejects blank or
stale art, even when the two port images are identical. It is not a substitute
for the original-side trace, rain-motion comparison or Wine/native timing.

Private Linux/Xvfb acceptance witness (640x480, real mouse press/release,
pinned SR.exe under Wine and Godot 4.7 standalone): main 4d0aaa71 rejected
twice at `open.missing_wipe`. The Option implementation at b2427aca
returned `PHASES_MATCH` against the original on the same route. The paired
runs sampled 8/9 opening and 10/8 closing mixed frames (original/port).
Time to the first near-target observation was 873/700 ms opening and
760/681 ms closing on this capture. This validates ordered visible stages
and shape tolerance, not pixel identity, exact timing, or input-readiness
time. Endpoints, timing, missing stages, and true input are independent
checks. Private frames and game resources were not added to the repository.

The updated post-Start port capture preserves both authored waits. With the
integrated opening renderer, launcher and standalone accepted all 351
opening samples and the independent visual guard found textured first/letter/
pause screens and a material scene change in both. This is a port regression
check, not a claim of original wall-clock, frame or rain equivalence.


## Text preflight

For private source-tree comparisons that depend on Japanese text, run
`python3 tools/sr_runtime_observer/port_preflight.py "$PORT_PROJECT"` under the
same Linux fontconfig environment as the port. A hand-packed archive of only
scripts and scenes can still launch and draw the sky but omit the tracked
`assets/codepages/cp932.tbl`. Include that file **from the tested revision**.
An absent or changed table, or no Japanese coverage from the profile's
fontconfig match, is `ENVIRONMENT_BLOCKED` (exit 2), not evidence of a missing
letter or a time regression. The check does not prove which glyphs Godot drew.
[Opening and Escape](OPENING_PAIR.md) also require actual visible text and book.

[Cold LOAD and one confirmation](COLD_LOAD.md) is a separate opt-in route for
a known private kind-1 slot. The title modal checks alone never activate LOAD.

[Backlog interaction](BACKLOG.md) checks the captured drag, delayed close
release, one confirmation and reopened page from independently prepared
matching waits. It does not verify how either client generated that history.

[Outgoing retained rain](OUTGOING_WEATHER_REPLAY.md) is an offline, separately
admitted #51 bank replay check; the hosted window-only capture cannot run it.

[Cold first-letter endpoints](LETTER_ENDPOINT_REPLAY.md) is an optional report
for independently verified full light, actual glyph and routed click evidence.
