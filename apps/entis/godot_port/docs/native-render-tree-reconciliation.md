# Coherent render-tree publication

This follow-up builds on E (`8e5ff61`). It removes repeated source walks
rather than trusting a render-dirty flag:

* A publication resolves weak Window roots once. It passes the live root
  list to coverage and reuses the exact IDs actually projected for ADV
  ownership. Standalone ownership queries still check the live graph.
* The pre-VM phase prepares Tone inputs but does not update fallback CG
  controls. The completed batch publishes the authored/fallback handoff
  together. Already inactive fallback nodes need no material/geometry writes.
* Sprite coverage stops below an invisible or non-opaque ancestor. This
  only prunes opacity proof: it does not discard child state or controls.
* Sibling-order reconciliation avoids allocating the projected child list
  to locate the first authored wrapper. A coherent publication snapshots the
  current CG ID and avoids sweeping the wrapper map when the traversal has
  already visited exactly that many mapped IDs.

The source can still change through ordinary properties, directly edited
arrays/dictionaries, reparenting, saved-state restoration, and weak-root
retirement. The authoritative source traversal remains so those edits, input
scope, and text/effect changes still publish on the correct tick. The local
CG cache is used only when no active Tone or other effect needs work. It
never uses a prior frame's membership, property hashes, or owning references.

## Verification

Official Godot 4.7 (Linux x86-64) and the same exact-main native codec binary
on both sides. No game assets are in the repository. Source fixture hashes
remained unchanged.

* HostWindow projection smoke verifies immediate CG attach/detach, no new
  membership searches in a committed batch, active Tone and material
  retirement, unseen root cleanup, direct edits, ordering, and focus.
* Render projection headless guard, graphical GL Compatibility pixel check,
  and real authored Story compositor / B27A Tone ownership checks pass.
* Real runtime replay after the patch: 169 equal command/continuation events
  across two fresh sessions, from Story through Config and Voice Details,
  escape back to Story, and authored line advance.
* Graphical touch selection, cancellation and application lifecycle smoke
  passes under X11/llvmpipe. This smoke is not a headless gate: exact E and
  this change report identical missing press-delivery assertions headless.
  The graphical smoke does not qualify a physical Android device.

## CPU measurement, first production commit

Three fresh-process alternating pairs per scene: E `8e5ff61` vs first
reconciliation commit `48c8d9a`; 1,000 samples per stage. Both use the real
authored Title wait or `00_Z000` Story input wait, with isolated save folders
and the same codec. Host CPU pinning reduces, but does not eliminate,
scheduling variation. Percentiles shown are medians of run percentiles.
The measured runtime callback is not a displayed frame or whole game route.

| Scene and timed path | E p50 / p95 / p99 (µs) | Reconciled p50 / p95 / p99 (µs) |
| --- | ---: | ---: |
| Title projection | 76 / 135 / 172 | 76 / 111 / 181 |
| Title runtime callback | 419 / 1496 / 1805 | 481 / 1432 / 1602 |
| Story projection | 235 / 344 / 466 | 225 / 308 / 384 |
| Story runtime callback | 274 / 392 / 494 | 255 / 354 / 442 |

Wall duration of 1,000 Story projection calls was 254.3→238.6 ms, and of
1,000 Story runtime callbacks 291.0→268.5 ms. Title wall duration of 1,000
runtime callbacks was 722.3→694.6 ms, but the per-callback Title distribution
was mixed. Process wall time includes startup, so is not reported as a
runtime percentage. There is no justification here for moving the renderer
to C++.

## Final-code CPU rerun

Two further alternating pairs per authored state compared E with the final
reconciliation code `5d985df`. Each run again timed 1,000 direct projections
and 1,000 runtime callbacks.

| Scene and timed path | E p50 / p95 / p99 (µs) | Final p50 / p95 / p99 (µs) |
| --- | ---: | ---: |
| Title projection | 87 / 118 / 152 | 72 / 121.5 / 240.5 |
| Title runtime callback | 1154.5 / 1407.5 / 1624.5 | 735 / 1279.5 / 1511 |
| Story projection | 226.5 / 312.5 / 395.5 | 214 / 319 / 397 |
| Story runtime callback | 264.5 / 366.5 / 455 | 236.5 / 328.5 / 453.5 |

Final Story callback batch wall time was 279.4→251.8 ms (9.9% lower);
direct projection batch wall time was 240.3→230.0 ms (4.3% lower). The Story
callback p99 and projection tails were essentially flat or mixed. The Title
distribution remains too variable to make a broad claim. These are CPU-side
numbers for the measured authored screens, not gameplay frame rate.


## Software-rendered frame pilot

With Godot's GL Compatibility driver under X11/llvmpipe, the first Title pair
provided 180 post-draw timings per side and 179 intervals between process
callbacks. Median interval was 39.983→39.977 ms; p95 was 47.388→48.120 ms.
Median callback-to-post-draw time was 35.171→34.986 ms. This single pair
does not demonstrate a display-cadence speedup. The driver did not support
disabling VSync; these are software display observations, not physical
display timestamps, a GPU benchmark, or Android measurements.
