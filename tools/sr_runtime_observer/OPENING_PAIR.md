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
