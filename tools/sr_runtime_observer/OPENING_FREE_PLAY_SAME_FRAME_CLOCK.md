# Generated passive same-frame chart clock

Run:
`godot --headless --path . --script res://tests/kogado_hy/test_hy_musicu_same_frame_clock.gd`

This test-only SceneTree uses a generated two-row chart, synthetic note
atlas/paper, and the actual Hy controller, Musicu renderer and framebuffer
`ImageTexture` update. It never sends a key or opens a game or protected
route. The clock values are deterministic inputs to the real controller,
not audio-device observations. The fixture records the controller sample,
chart-row identity, owner epoch, exact surface and current texture from the
same synchronous render invocation. Before/after scope and publication
sequence must agree; issuing a ticket does not authorize a valid receipt
from an arbitrary call to `present()`. Consumption is single-use. The
receipt compares the CPU surface pixel actually submitted; it does not
claim physical display, X11 capture, GPU completion or native Wine.

At generated first-L origin x137 the rightmost source column remains visible
at sheet x163, while the next separately floored clock bin at origin x136
draws no note pixel there. The controller still returns the same chart rows
in its visible query, so this is not proof of row disposal. The renderer
also drops origins at local x<=-18, which begins at this second bin. Scope
controls exercise changed cursor or epoch during present, equivalent-content
row replacement or in-place chart metadata mutation, another texture submission after rendering, stale ticket,
and rewind/wrap-sized clock alias. All are rejected, not presented as
original-vs-port discrepancies. An actual passive dual-end reporter would
still need a same-owned drawable and original-source clock producer, plus
independent optical and sampling controls; there is no new acceptance or
native MISS inference.
