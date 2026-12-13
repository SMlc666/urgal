# Option: Return press carried across the opening wipe

This optional private archive replay is separate from the twelve-witness
acceptance matrix, the broad Option animation gate, and the release/first-wipe
sprite witness. It compares one finite Return interaction in the original
Wine window with the port, with the same frame-rate preset and unscaled
640×480 capture. The established original/port pair uses **30 fps**.

## Capture and replay

Acquire independent stable Title and Config reference PNGs for each runtime.
Then capture this gesture, with no other clicks or keys:

1. Open Option from Title with a normal press and release. Sample a visibly
   mixed opening wipe, move to Return, and enqueue exactly one left press while
   the wipe is still visibly mixed. Sample both before and after the early press.
2. Keep it held until Config is fully visible and stable for at least half a
   second. Release just once, with the pointer still on Return. Config should
   remain stable for another half second.
3. Press Return afresh. Config should still be visible before release. Release
   on Return. Observe a closing wipe, then stable Title and no reopening for at
   least one second. Aim for extra observation margin on all three dwells since
   the replay uses only fully bounded samples.

The archive per side is the original private capture format: `metrics.json`
with `area` (count of pixels in the broad discriminating mask), `score_columns`
(the exact six column names in the verifier), and the chronological `samples`.
An input command row is `[role,before_ms,after_ms]`; a frame row appends
`[config_near,title_near,closer_to_config]` to those three fields. Use a single
monotonic clock per run. The exact ordered roles are `PHASES` in the verifier
(`!` denotes an input command, not part of the actual role name). Record all
samples in each frame phase and save its last sample as `<role>.png`. Preserve
the raw evidence for any earlier contradictory sample separately. Keep the
independent reference images and all game data and captures outside the repo.

```sh
python3 tools/sr_runtime_observer/option_terminal_witness.py \
  --original /private/original --original-title /private/original-title.png \
  --original-config /private/original-config.png \
  --port /private/port --port-title /private/port-title.png \
  --port-config /private/port-config.png
```

Requires Python 3, Pillow and NumPy. The replay pins the sampled role frames
against the two controls independently, checks ordered action/observation
windows and dwell durations, and rejects identical mixed frames across the two
captures. Exit 0 is `ARCHIVE_PASS`, exit 1 is an observed contradiction in a
complete port record, and exit 2 is `ENVIRONMENT_BLOCKED` for invalid/limited
evidence or a missing original baseline. A premature recorder exit can leave
a real mismatch unproven: retain a complete bounded observation and the first
unexpected frame instead of stopping at the first assertion.

## Scope

The result is bounded to the sampled frames and enqueued commands: a left
press carried across the wipe had an inert release; the next same-target
gesture closed once; no reopen was observed during the final dwell. It does
not attest every frame in the scalar score stream, the first physical present,
exact input-ready tick, OS/game event receipt, other frame-rate presets, or
keyboard behavior. It is not protection against fabricated archives.
