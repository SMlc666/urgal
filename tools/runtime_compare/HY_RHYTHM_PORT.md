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
zero displacement (`stationary_first_draw`). The first-draw result alone does not prove a full trajectory. This driver
records software audio and CPU image submissions, not OS keyboard input,
display scanout, physical audio, or Windows-original parity.

### Port-only: follow the note through recovery

The same first-hit driver now attempts to follow the independently matched
glyph on fresh, same-session CPU submissions. It aligns horizontal scrolling
from the current cursor before finding each vertical displacement. A missing
or ambiguous glyph is not evidence of non-submission. A coalesced first
submission, failed alignment, continued motion without a return, or a missing
logical tick cannot pass the full five-frame gate:

```sh
grep '^HY_RHYTHM_PORT_KEY=' port.log > port-key.result
python3 -B tools/runtime_compare/check_hy_rhythm_port_trajectory.py port-key.result
```

The checker keeps the first shift, intermediate progress, observed return with
gaps, and exact `16,12,8,4,0` distinct. Run `--expect-flat` only on a
disposable render-only negative control that still scores the same keyed hit.
A complete stationary draw must fail the stock criterion; a partial sample
does not count as that control. The trace does not qualify native Windows,
GPU presentation, or physical audio. Do not substitute a port result for one
from the original or combine it with the natural-timeout schema.

The asset-free Musicu integration test in CI separately drives an ordinary
key through a generated chart. The exact-tick variant checks the five
fresh submitted pixel positions as a renderer regression; it does not prove
that an authored stock run delivers those five frames at real-time cadence.

### Authored SR01 result, 2026-12-19 (port only)

Godot 4.7, Linux headless, Dummy software audio, chart and ADP pins verified,
and independent empty save directories. Each keyed trial reached the real
title, Free Play, and PLAY controls, then sent one ordinary viewport L
down/up on the first note. Both trials scored 0→35 and independently read
five fresh CPU submissions with displacements `16,12,8,4,0`. The separate
no-key route timed out at tier 0, score 0→0. In the disposable renderer-only
control the same hit still scored 0→35, but five fresh visible glyphs stayed
at `0,0,0,0,0`: `--expect-flat` passed and the stock comparator exited 1.

The unmodified candidate also passed the clean asset-free suite (207 Python
tests, 94 Godot script invocations and native tests). These are port software
observations, not Windows original frames or physical scanout/audio. The
separate stock Windows selector/first-note check currently supplies natural
timeout or a passive window, not a live keyed original bounce.
