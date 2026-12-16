# Authored headless seed pipe: main-loop paint control

This explicitly optional case uses the same test launcher, normal
authored route and scoped one-shot protocol as the existing blocking
**headless-only** probe. No change to that default, the protected
runner, or any live scene. The existing prior modeled route stops at
the unclicked A01 PC1162 wait; the added case sends no gameplay input
after that stop.

A dedicated fixture worker owns only bounded anonymous stdin reads
and a locked mailbox of copied bytes and completion flags. It never
calls a scene or renderer method. The main thread consumes the receipt
only after parsing exact current receiver, nonce and generation. It
does not join a live reader: the parent closes its pipe after normal
or failed protocol completion and, as a last resort, its bounded
watchdog terminates only the fixture process it created. The early-EOF
control exercises orderly shutdown before a request; the trailing
control refuses even after a provisional acknowledgement.

The parent waits for at least four distinct verified texture
submissions before sending a byte. It then requires a separate same-seed
submission **after** adoption and before the provisional receipt, and
at least four more before supplying EOF (or the intentional trailing
byte). The counts are **requested fixture repaints**, not natural idle
frequency. Each requests the current scene's normal
`_render_current_state()` on a distinct main frame; the probe listens
only to that exact existing framebuffer `ImageTexture` and counts it
only when the real update emits `changed` inside the requested render.
The signal follows `texture_2d_update` in [Godot
4.7](https://github.com/godotengine/godot/blob/4.7-stable/scene/resources/image_texture.cpp#L1470-L1496).
Each repaint checks unchanged live ordinary seed, app body and support
pixels. No elapsed sleep or artificial arithmetic increments the
submission counter. This is CPU-side software texture submission,
**not** GPU execution, dummy renderer post-draw, X11 or physical
presentation.

Use the previously authorized imported checkout, Godot 4.7 binary and
NoSync authored source, just as for the existing process test:

~~~
/usr/bin/python3 -B tools/sr_runtime_observer/check_a01_godot_seed_process.py \
  --loop-control --godot /path/to/pinned-godot --game /path/to/authorized-nosync-source
~~~

Repeat with `--case early-eof` and `--case trailing`. The fixed host
receipt reports CPU-side submission only. An authenticated graphical
same-window framebuffer/render-server/display bracket remains NOT_RUN,
and no mode is enabled outside this test.
