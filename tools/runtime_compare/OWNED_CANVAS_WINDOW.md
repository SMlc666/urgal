# Owned CPU canvas windows

`drivers/owned_canvas_window.gd` records one bounded, opt-in observation
from an owned `UrgalFramebuffer.canvas_submitted` signal. It's the CPU
image passed to the texture upload, not a display scanout. The identity
callback must inspect only the declared visual scope and return a bounded
integer, without retaining the borrowed image. Identity equality is only
meaningful under the same independently configured sampling definition.

The caller must independently establish an accepted action before its
output and bind stable readiness to a fresh submitted sequence. Start the
observer in time to capture the outgoing submission. Reports retain that
baseline and fresh samples with sequence (relative to baseline), time
(relative to accepted input), identity and observed time to the next CPU
submit. They never supply a final sample duration. An unreadable sample,
producer sequence hole, elapsed coverage gap or exhausted budget is
incomplete, not a matching prefix. Repeated identities with distinct
sequences are separate submissions, not proof of stutter.

Hy has this signal at its completed CPU canvas. Entis currently projects
multiple sprites and controls; script command completion is not a complete
CPU canvas submit. An independently owned, freshly drawn viewport observation
would be a different output boundary, not a substitute for this Hy signal.
This collector does not by itself attest an authored original/port pair.

After importing the project, run the generated test on the ordinary CPU
submission path:

```sh
godot --headless --audio-driver Dummy --path . --script tests/test_owned_canvas_window.gd
```

## Opt-in phases (local, already admitted)

A caller that needs more than a first mixed frame may close the same recorder
with `finish_phases(settled_sequence, scope, channels, phase_table)` instead.
It inherits all acceptance, sequence, clock, sample and settle checks.
The code-bound table names each sampled identity as an ordered vector in the
profile's named channels. The report keeps every submit, even repeats, with
its relative ordinal and time. No raw identity, image, or absolute clock is
carried. Unknown IDs, channel order/count or observation boundaries are not
an absence. The recorder can close only once.

`canvas_phase_window.compare_closed_canvas_phases` compares independently
admitted closed reports using each channel's ordered v1 events. Equal first
and last values do not forgive missing intermediate phases. Validate both
owners, capture scope, equivalent intervals and cleanup *before* calling;
the packet is not an authenticity token. A missing closure, malformed row,
dropped ordinal or uncovered interval invalidates the whole observation.
Repeated submits add no phase transitions. One channel's phase order does not
impose an order on another. Missing ordered evidence is only a difference
inside the qualified interval, not proof of a missing animation globally.

Timing is opt-in and only meaningful with verified equivalent local anchors
and uncertainty bounds. A random blink at an arbitrarily sampled idle
time is not such an anchor. The earlier one-bit/first-mixed and audio modes
are unchanged. This helper does not open a process or act on an original
recording, and no public wire, workflow or automatic original scope is
enabled here.

`PYTHONPATH=tools/runtime_compare python3 -B -m unittest test_canvas_phase_window`
runs the phase contract controls.
