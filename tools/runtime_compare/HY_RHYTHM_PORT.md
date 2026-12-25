# Hy Free Play: first natural timeout

Use only a locally owned, complete Symphonic Rain installation. The original
Windows observer and the standalone Godot port driver use different profiles,
independently pinned to the same packed chart and its first two native row
identities. The port driver also verifies the exact authored ADP. It needs
no game changes, extra hooks in scenes, cached frames, or rhythm input.

After building the Urgal native extension and importing the project with
Godot 4.7, run the driver with the installation path and a fresh empty save
directory (both absolute paths; use forward slashes on Windows):

```sh
export URGAL_PRIVATE_HY_GAME="/path/to/owned/game"
export URGAL_PRIVATE_HY_SAVES="$(mktemp -d)"
godot --headless --path . --script res://tools/runtime_compare/drivers/hy_rhythm_natural.gd > port.log
```

The driver uses the real title and selector controls, then observes the
stock manual/Normal Wave session without touching its notes, clock or
score. Before recording the first timeout, it requires decoded nonzero
mixer PCM, an advancing playback cursor, and repeated texture submissions
from the authored Music form. A first row already completed, simultaneous
completion of both target rows, or missing audio/render evidence refuses.
Headless means software PCM and framebuffer submissions only: no sound
device, displayed pixels, atlas motion or animation is verified.

For comparison, extract exactly one terminal receipt per *successful* run
from the Windows stock game's `capture_hy_rhythm_natural.py` and the port
driver respectively (no timestamp prefix):

```sh
grep '^HY_RHYTHM_NATURAL=' original.log > original.result
grep '^HY_RHYTHM_PORT=' port.log > port.result
python -B tools/runtime_compare/compare_hy_rhythm_receipts.py original.result port.result
```

The shared comparator checks one event: natural trigger, tier, actual score
before and after. Motion remains unresolved; timestamps, images and audio
are not compared. The comparator does not authenticate manually copied
receipts. Treat host/backend provenance and exit status as part of the
run record; generated protocol controls are not gameplay evidence.

## Port-only: first manually judged L and first bounce draw

From the same authored installation and a fresh save directory:

```sh
godot --headless --max-fps 120 --audio-driver Dummy --path . \
  --script res://tools/runtime_compare/drivers/hy_rhythm_first_hit.gd
```

This test drives the real title and Free Play UI, then sends one L down/up
through the Godot viewport on the live first-row GREAT window. Read the
single `HY_RHYTHM_PORT_KEY=` receipt. Its award (tier 3, score 0 to 35),
bounce state, and visible note-glyph displacement in the submitted CPU
image are independent measurements. Expected stock: `bounced`, 16 pixels
down on the first draw. An `unresolved` motion is not a pass; neither is
`stationary_first_draw` for stock. Do not compare this receipt against the
natural-timeout comparator.

A disposable negative-control copy with only `+ mc.note_visual_y(n)`
removed from the note renderer produced the same award and bounce state but
zero displacement (`stationary_first_draw`). The test records software audio
and CPU image submissions, not OS keyboard input, display scanout, physical
audio, the entire bounce trajectory, or Windows-original parity.


## Opt-in dual-end canvas trace producer

Add `URGAL_HY_COMPOSITE_TRACE=1` and use `--max-fps 120` for either command above. The normal
natural/keyed receipt is unchanged. The driver also emits one
`HY_COMPOSITE_TRACE=` JSON packet containing chronological frames and
actual engine-input/score-commit timestamps. It samples the CPU game canvas
as it is passed to `ImageTexture`; it does not query the controller for
what displacement was supposed to be drawn. It retains a 27×71 rectangle
around the first-row L glyph, covering signed vertical offsets from −24 to
+24 pixels. This measures a moderate wrong-direction/overshoot, not an
unbounded search across the frame.
Pixel comparisons happen after the short capture window closes. No pixels,
paths, buffers or asset bytes are emitted. Ambiguous or out-of-clip glyphs
omit `note_dy`, never claim a stationary note. An overflow emits a gap; no
samples are invented or resampled. The trace ends by the next row's authored
cursor, not a claim that all second-row eligibility begins at that point.

`tests/kogado_hy/test_hy_composite_trace.gd` checks freshness by retaining
multiple submitted frames and then changing the borrowed image without
submitting it. Generated natural, keyed recovery, keyed-flat, reversed and
overshoot cases separate actual score commits from submitted pixels. The existing
asset-free Musicu visual test independently drives the normal Window input
entry and enforces five fresh renderer submissions in its deterministic
30 Hz control. Neither control proves stock-game behavior or display output.
The final-canvas producer can run alongside the original process; its tiny
packet is flushed after the window, so no comparison or output is on the
capture hot path. On a host where two live windows interfere with playback or
input, repeat the same case separately to establish an independent baseline.

## Protected same-run keyed check

The canonical owner/main exact-cache paired workflow defaults to natural
miss. Explicitly selecting `hy_paired_first_l_great` runs the first SR01 L
case instead; it excludes the no-input opportunity probe, WGC, and every
other observer option. Both owned workers must complete a ready/open/closed
window and return independently verified first-L input and +35 commit
receipts. Missing, mistimed, or unobservable opportunities refuse rather
than retrying a key. This is distinct from standalone port input and the
natural canary. Output is the existing scalar comparison, not screenshots
or raw timings. A scored flat observation still needs the existing 175 ms
qualification, an unverified bounce/lookalike is never parity, and receipt
window overlap does not align independent clocks.


### Generic local note layout receipt

The existing Hy scrolling-note painter can optionally attach its actual
live chart-row references, clipped stem and alphabet draw rectangles,
nominal glyph position, and sheet/scroll bounds to the same completed CPU
submission. The receipt carries the exact framebuffer, chart and sequence;
offscreen composition cannot emit it. The retained observer joins that
submission's already borrowed CPU image and timestamp. It does not use
the placement Y as optical displacement: it independently matches the
actual glyph pixels in the bounded search region. Another drawn row's
overlap, a missing/ambiguous row identity, a partly clipped glyph or
geometrically out-of-view live row remain unverified optics. Unmatched
pixels in the bounds of a later visible clef are only
`clef_overlap_unverified`, not proof of occlusion or disappearance.
No note identities, placements or pixels leave the owned process; only
the existing bounded scalar trace and reason counts do.

The original-side analogue is not yet admitted. The documented Perform
update writes four scalars per native draw-list slot; the chart ordinal
exists at the actual record-write boundary, not in the finished list
record. A snapshot of `unit+C00h` at the existing update return alone
cannot distinguish filtered rows, equal projected notes, or the
synchronous paint that may occur before the slot has been written.
The next native adapter must independently verify the record-write
landmark and live ordinal, bind each completed slot to its chart/list
generation (and bounded count), and prove that the actual staff paint
consumed that identity before the existing final-canvas handoff. A
synchronous/partial or unjoined generation stays unknown. Then the
same kind of localized optical witness can use the actual final pixels
without inferring Y or visibility from the draw list. No new native
hook or original-game observation is introduced by the port receipt.
