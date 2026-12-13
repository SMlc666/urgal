# SR01 first action: private paired witness (#51 / #53)

This is **not** proof of native execution, internal clock state or replay
in the same process. Synthetic coverage exercises the verifier only. Live
results require four fresh captures; do not publish their inputs or output
directories. It samples output without setting the clock, patching games,
writing profiles, or issuing commands inside either game.

## Independent, private fixtures

Use identical unlocked SR01, difficulty and speed, manual play, no autoplay,
and disposable profiles. Start at Free Play selection with PLAY enabled.
Use a dedicated 640×480 Xvfb per game and a dedicated PulseAudio daemon with
only the 44.1 kHz stereo null sink named sr_probe (see sr_accept.py), with
its Unix socket in a 0700 directory. Start only the game on that server;
shared mixer playback is not a valid witness. Requires PIL, NumPy,
xdotool, pactl, parec. Use a fresh root and the same profile for all trials.

A dedicated, policy-only PipeWire Pulse shim is also accepted when it attests
the same private socket, sole 44.1 kHz stereo null sink and reciprocal monitor,
both owned by the same `module-null-sink`. Physical audio devices and the
ordinary desktop audio session are not test inputs.

Prepare outside Git, from independently verified original evidence:

* select.png (selected SR01, before PLAY), wait.png (loading header at the fade
  midpoint, upper background about 40% of the selection brightness), ready.png (chart with zero score) and score-35.png,
  score-40.png etc. (each accepted nonzero first score worth recognizing).
  All are opaque 640×480 RGB captures. The numbers in reference filenames
  are labels only, not score OCR. Include all expected successful outcomes.
* key.txt: one lowercase a-z, verified first key for that chart. Target is
  the SR01 fixture's 869395 / 88200 seconds from track start.
* sr01.wav: isolated clean track, 44100 Hz stereo signed 16-bit PCM, first
  twelve seconds including leading silence, NOT a capture of the UI mix.
  SR01's first 9.5 s are nearly silent: the first 19 half-second blocks
  measured only 16–19 RMS counts, then approximately 3,797. The v1
  loudness prerequisite for the first two seconds was incorrect. Use a
  direct decode retaining the low-level residual, not a noise-gated file.

Example in Bash (set variables from the disposable test launch):

    root=$(mktemp -d)
    probe=(/usr/bin/python3 -B tools/sr_runtime_observer/rhythm_pair.py --root "$root" --profile "$PROFILE")
    "${probe[@]}" capture original control --display "$DISPLAY" --window "$XID" --depth 16 --socket "$SOCK"
    # Repeat with original hit, port control and port hit, each from fresh
    # selection and the corresponding display, XID, socket and depth (24 for port).
    "${probe[@]}" compare

Capture only reports RECORDED. Version sr01-x11-v2 stores selection, the
PLAY location, relative timestamps from release, packed RGB grids / header /
digits / staff crops, monitor block times and PCM, and hit key time if any.
Digests detect changed bytes, not forged evidence. No raw files belong in CI.
Comparison re-reads the files, checks roles, fixture identity, time ordering,
sampling gaps and digests. Scheduling uses two unique, exact stereo sign
sequences at 7 and 7.25 s only as a hint. The verifier independently
requires strong normalized waveform matches at [10.5,11) and [11.5,12)
seconds, agreeing on the inferred origin within 5 ms. Before trusting that
origin the verifier rechecks the early signs on the full monitor recording.
A missing early match, early/late disagreement over 5 ms, or simultaneous
exact zeros on both channels lasting over 5 ms in [7,12) s without a
corresponding contiguous silence in the independent WAV (±5 ms alignment)
blocks strict timing on either side (ENVIRONMENT_BLOCKED). These checks
cannot attribute the cause to the game or the recorder. No disputed
offset is reported; the separate visual verdict is preserved. A valid later origin
is used to audit when the external key command was issued, never to retime an
input. When present, `key_command_ms` is the caller-side command span, not
when X11 generated the event or the game received it. A long command span
and its offset are separate measurements. Repeated audio, silent references,
missing evidence, excessive timestamp jitter and key-command starts outside
±75 ms cannot establish a pass.

Both games must show the Wait header before chart, first with the dim
selection and subsequently over black. Header ink overlap is measured
separately from the backdrop, so a flat dim layer is distinguished from a
missing header. Both games must show visible staff motion, zero before
the target, and a recognized nonzero score after the first physical key only
in the hit trial. A different score can be unrecognized if the profile only
calibrated one independently verified score frame. Rejection then means the
required score witness was absent, not that the game received no key or that
the displayed score was necessarily zero. Control must remain zero. Three early staff changes before
the detected track by >100 ms fail; >250 ms difference in first observed
motion relative to audio between games fails. These thresholds are provisional,
not a sample-accurate audio clock. Staff motion is a visual proxy; animation
or cursor noise can confound it and hidden chart advancement is NOT_RUN.
Sampling can miss brief loading; inspect the original if that happens.
A control run is a separate no-key test, not a retry inside the same game.
No attempt is made to claim all songs, glyphs or exact score equality.

Compare exit codes: 0 paired witness PASS, 1 observed divergence, 2 missing
or blocked. Unusable original evidence can never bless the port.

## Private SR01 Normal observations (manual, no autoplay)

Wine 16-bit and Godot 4.7 X11 24-bit at 640×480, separate private null
sinks. The reference first letter is L; the earlier port at 368d464 showed
O. A separate visually triggered original trial produced 0 → 35 on L,
but was **outside** the audio timing window and is not a paired pass.

| Runtime | Trial | Samples | Wait header samples | L dispatch vs estimated target | Result |
| --- | --- | ---: | ---: | ---: | --- |
| Wine | control | 549 | 35 | none | PASS |
| Wine | hit | 562 | 50 | −25.80 ms | score unchanged |
| 7363b39 | control | 414 | 49 | none | missing fade to black |
| 7363b39 | hit | 466 | 101 | +21.57 ms | missing fade to black; score unchanged |

The original control's upper background brightness relative to selection
was 83%, 64%, 48%, 28%, 9%, 0% at 199, 392, 588, 779, 971, 1172 ms.
The port control held near 20% from 200 to 1775 ms. This is a transition
defect, not absence of the header. The first observed staff motion in
these controls was 7.742 vs 8.698 seconds after the estimated track origin.
This is not a measurement of the internal game clock.

On both hit recordings every sampled score crop from 350 ms before to
550 ms after dispatch remained byte-identical within that run. Dispatch
times measure the external command, not the game receiving it. With
the original timed hit itself failing, the correct combined verdict is
**ENVIRONMENT_BLOCKED**, not input parity or proof that a key sample played.
A competing older Wine process was present on this two-core host. No claim
is made that contention alone explains these results.

## Independent first-L trial after the loading and curtain changes

This additional mode is **not** a replacement for the strict audio-triggered
trial. It requires a new capture root and the same private profile with:

* key.txt containing lowercase `l` (SR01 Normal, no automatic play).
* l.png, a full original 640×480 RGB frame with the first L unobscured,
  and l-x.txt, the integer left edge of its 27×66 tile, x=310…613.
  Verify the reference by eye before use. The lane is y=345…410. Use the
  tile origin, not the stem or letter center. No port output as reference.
* An independently verified zero-score ready.png and nonzero score-*.png
  from the same original. The score crop alone is compared. If positive
  references are unavailable or incomplete, do not infer acceptance.

Run from the same prepared, focused SR01 selection as above, using separate
fresh profiles and isolated sinks. Repeat for each of the four combinations
(original and port × control and hit) with their own display/window/depth:

    probe=(/usr/bin/python3 -B tools/sr_runtime_observer/rhythm_pair.py --visual-l --root "$FRESH_ROOT" --profile "$PROFILE")
    "${probe[@]}" capture original control --display "$DISPLAY" --window "$XID" --depth 16 --socket "$SOCK"
    # ... original hit, port control, port hit, then:
    "${probe[@]}" compare

sr01-visual-l-v1 appends the full-resolution approach strip to each private
frame. The verifier decodes it again rather than trusting a supplied x.
The old half-size x≥270 strip cannot certify the crossing. A single matching
yellow pixel, a timer, an unseen stem or a terminal score is insufficient.
Require unique yellow head and stem, matching dark outlines and light letter,
a first sighting at x≥430 and directed motion with no jump >30 pixels or
stall >160 ms. Movement closer to the lamp before the L rejects the route.
Only the first center in [251,265] can dispatch once, after a fresh host
check, within 45 ms of starting that grab. No key is sent in control.
The previous visual pilot's 35 points motivated this route, but did not
record its full-resolution approach in this format. Do not count it here.

`visual_pair` requires zero before each crossing, then a persistent recognized
score on hit and persistent zero on control in both [80,280] and (280,550] ms
windows. Compare the per-trial `strict`, `audio_offset_ms`, and the combined
`status` separately. The original audio offset limit remains ±75 ms. A visual
success outside it is not a synchronized pass. A missing/ambiguous L, stalled
presentation or ignored input is a visual failure, not permission to advance
the chart or retry on a subsequent note. Re-run without `--visual-l` in a
different root for the original audio-driven route.
