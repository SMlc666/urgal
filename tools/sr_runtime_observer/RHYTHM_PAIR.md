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

Prepare outside Git, from independently verified original evidence:

* select.png (selected SR01, before PLAY), wait.png (dim selection with
  loading header), ready.png (chart with zero score) and score-35.png,
  score-40.png etc. (each accepted nonzero first score worth recognizing).
  All are opaque 640×480 RGB captures. The numbers in reference filenames
  are labels only, not score OCR. Include all expected successful outcomes.
* key.txt: one lowercase a-z, verified first key for that chart. Target is
  the SR01 fixture's 869395 / 88200 seconds from track start.
* sr01.wav: isolated clean track, 44100 Hz stereo signed 16-bit PCM, first
  three seconds including leading silence, NOT a capture of the UI mix.
  Windows [1,1.5) and [2,2.5) must be distinctive and non-silent.

Example in Bash (set variables from the disposable test launch):

    root=$(mktemp -d)
    probe=(/usr/bin/python3 -B tools/sr_runtime_observer/rhythm_pair.py --root "$root" --profile "$PROFILE")
    "${probe[@]}" capture original control --display "$DISPLAY" --window "$XID" --depth 16 --socket "$SOCK"
    # Repeat with original hit, port control and port hit, each from fresh
    # selection and the corresponding display, XID, socket and depth (24 for port).
    "${probe[@]}" compare

Capture only reports RECORDED. Version sr01-x11-v1 stores selection, the
PLAY location, relative timestamps from release, packed RGB grids / header /
digits / staff crops, monitor block times and PCM, and hit key time if any.
Digests detect changed bytes, not forged evidence. No raw files belong in CI.
Comparison re-reads the files, checks roles, fixture identity, time ordering,
sampling gaps and digests, then locates two unique, gain-tolerant waveform
matches. Repeated audio, silent references, missing evidence, excessive
timestamp jitter and keys outside ±75 ms cannot establish a pass.

Both games must show loading before chart, visible staff motion, zero before
the target, and a recognized nonzero score after the first physical key only
in the hit trial. Control must remain zero. Three early staff changes before
the detected track by >100 ms fail; >250 ms difference in first observed
motion relative to audio between games fails. These thresholds are provisional,
not a sample-accurate audio clock. Staff motion is a visual proxy; animation
or cursor noise can confound it and hidden chart advancement is NOT_RUN.
Sampling can miss brief loading; inspect the original if that happens.
A control run is a separate no-key test, not a retry inside the same game.
No attempt is made to claim all songs, glyphs or exact score equality.

Compare exit codes: 0 paired witness PASS, 1 observed divergence, 2 missing
or blocked. Unusable original evidence can never bless the port.
