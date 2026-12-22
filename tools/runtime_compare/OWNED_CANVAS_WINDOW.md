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
