# Start → first letter (private X11, SR 640×480)

Use fresh isolated game data, Japanese text enabled and the same settings on
both sides. Keep all PNGs, reference material and manifests outside Git.
Supply verified original lossless RGB title and first-letter pause frames,
including the readable Japanese line and inline book. A missing-font original
is not a valid reference. Each process must already be showing its title on
its own dedicated, focused 640×480 Xvfb. Use the actual client IDs.

```bash
root=$(mktemp -d)
probe=(python3 -B tools/sr_runtime_observer/opening_pair.py --title "$TITLE_PNG" --pause "$PAUSE_PNG")
"${probe[@]}" capture original --display "$WINE_DISPLAY" --depth 16 --window "$WINE_XID" --out "$root/original"
"${probe[@]}" capture port --project "$PORT_PROJECT" --display "$PORT_DISPLAY" --depth 24 --window "$PORT_XID" --out "$root/port"
"${probe[@]}" compare "$root"
```

The port command requires the actual unpacked project directory, with the
same fontconfig environment as the game. See [preflight](README.md#text-preflight).
Older port traces without the checked environment are unverified, not failures.

One guarded left click, no retries, no scripted VM jumps. The observer
records 220 samples over ~22 seconds after release. PNG encoding follows capture (allow ~195 MiB for RGB buffers). Replay checks timestamps,
input, role, reference hashes and decoded frame digests, not saved stage labels.
The 100 ms quantized numbers measure first **visible** matches from release;
>500 ms difference flags timing for investigation, not attribution to the VM.
The JSON also includes the preceding and first matching capture times
(`sample_bounds_ms`), and the conservative port-minus-original interval
(`delta_bounds_ms`) accounting for both sampling gaps. These describe the
observer, not the engine's exact first frame or the monitor's scanout. They
do not replace or relax the original timing gate.
Large sampling gaps invalidate the run. Exit 0 = sampled stages match, 1 =
observed difference, 2 = missing/invalid evidence or bad native control.

The smoke test needs a textured grayscale sky with both HUD corners, repeated
sparse multi-region motion, the bright letter, then a sustained dim letter
with text and the inline wait marker. It checks for stale date/time on
both representations of the letter. Paired sky checks include top/bottom
bands separately. The art comparison excludes the pointer, text and book;
exact glyphs, weather physics, every transition frame, marker cadence, actual
VM click-wait state and audio are **not** proved. Keep the separate
`HY_CAPTURE_OPENING_TRACE=1` launcher/standalone timer and anti-black gate.
Synthetic unit runs do not count as game evidence.

Add `--escape` **before** both `capture` and `compare` to sample the menu
after verifying the first book again. Times start before the Escape keydown
command. The reported dispatch duration and maximum sample gap bound the
precision of this X11 observation; it is not a VM or GPU timer. A change in
right-margin luminance over 8% identifies shading. After compensating for it,
row 1 must visibly travel before rows 1 and 9 match their final crops. The
paired check flags different final shading ratios (>0.08); row timings are
diagnostic only, not evidence that all rows moved identically.
The report includes the last-before and first-after capture timestamps for
both landmarks, exact mean luma error in the right margin, and the count
and longest interval of observed image changes in the menu region during
the slide. A capture interval can contain multiple presentations, so
neither count nor longest interval measures dropped frames or refresh rate.

### Separately observe the title loading phase (C11)

Use [the same captured opening pair](#start--first-letter-private-x11-sr-640480).
Supply one independent opaque RGB native-size picture of the original black
Wait page, either from a different valid original run or composed privately
from its verified Wait art on black at the authored position. Do not use an
image learned from the port or from the very candidate being judged.

```sh
python3 -B tools/sr_runtime_observer/opening_preroll.py "$PAIR_ROOT" \
  --title "$TITLE_PNG" --pause "$PAUSE_PNG" --wait "$WAIT_PNG"
```

This replay rechecks the genuine Start gesture, ordered timestamps, and image
hashes through the rain handoff. It separately
projects the title artwork and the fixed Wait header through the visible
blend, requires a stable sampled Wait on black, checks the header's fade out
before a confirmed rain scene, and ignores the heartbeat tile's changing
frame. A cut, a black screen without Wait, or a static overlay on the still
visible title does not pass. Exit 0 = both sides passed these visible
witnesses, 1 = validated original plus an observed port divergence, 2 =
missing or unusable evidence. This optional visual detector does not assert
exact scheduler ticks, heartbeat cadence, load completion, or that the full
opening wall-clock gate passes; run the opening comparison separately.

For the stricter [matrix](ACCEPTANCE_MATRIX.md) row, copy one complete
pair to `opening/{original,port}`. Retain the exact `refs/title.png` and
`refs/pause.png` bound by both Start manifests. Place the independently
decoded original SR/Wait atlas (240×352 RGB or RGBA) in `refs/wait_atlas.png`.
Copy the original private calibration composite, not a sampled game frame,
to `refs/wait.png`: RGB black 640×480 with the atlas's first 240×72 RGB
pixels at (384,392). Use the same calibration across trials. Never commit
these private files.

```sh
python3 -B tools/sr_runtime_observer/acceptance_matrix.py "$PRIVATE_MATRIX" --case opening_wait
```

This works with the original v1 captures without rewriting their manifests.
They bind title and pause, not Wait. The matrix therefore reconstructs the
calibration from the supplied original atlas and requires an exact pixel
match. The source of the atlas must be verified independently. Identical
observed post-click RGB sequences through the rain handoff are rejected even
under different run IDs. These checks cannot establish process provenance
from untrusted files. Missing manifests or references yield NOT_RUN. Invalid
bindings, replays or an unusable control are ENVIRONMENT_BLOCKED. After a
valid control, absent Wait or a missing fade on the port is FAIL. Nothing
in this row evaluates post-handoff timing, letter appearance or Esc.
