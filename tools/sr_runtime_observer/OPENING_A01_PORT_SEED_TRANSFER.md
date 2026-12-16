# Port-only seed transfer witness, unwired

The existing port actor route still drives and observes the unchanged
passive aperture through the ordinary unclicked A01 PC1162 wait. No
workflow, protected worker, observer default, parser, or pointer holder
is changed. This proof does not continue to 1184.

The private Godot helper wraps the **sole** legacy draw callback before
it is connected. On the owning main thread it fences entry before
disconnecting, explicitly refuses a still-in-flight callback or a
changed connection, and permanently drops the old callable on revocation.
A deferred bound invocation that was queued earlier still reaches the
entry fence and cannot call the old writer. This is exclusion, not a
claim that a general rendering queue is empty: in
[Godot 4.7's render server](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/rendering_server_default.cpp#L1311-L1320)
the threaded renderer defers the post-draw routine, and
[that routine emits the signal](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/rendering_server_default.cpp#L1445-L1469).
A process-frame tick or a successful disconnect by itself is not
evidence of drainage.

The seed helper adopts one already-owned app/Window/VM and existing
private scope, nonce, file and prior legacy generation. It reuses the
pinned A01 writer but prohibits observation outside 1162. A matching
legacy-shaped token does not prove a new writer; the seed must advance
the same stream generation under the new attested owner. New-generation
numbers are private and are not a visual result.

The independent host witness accepts an injected, trusted transfer
receipt only after a qualified previous passive close, and checks it
again before/after a new exact owned RGB888 application frame. Its
typed readbacks independently require a new same-stream generation,
the same ordinary seed cursor, book, supporting layers and unchanged
body. No root/fallback image substitutes for app pixels. It has no
adoption transport or trusted receipt producer today, and no recorder,
actuator, workflow, or asset export. It can return only fixed local
scope/refusal labels. It does not certify hardware scanout or physical
input; it issues no input of its own.

The authored Godot software fixture reuses the real legacy file writer
and normal authored route up to PC1162. It exercises an actual deferred
Godot callable with a generated post-draw signal and a modeled reentrant
old callback, checks newer file generation and newly composed optical
evidence, and stops without a new click. Python controls exercise the
host API with generated ownership, bytes, and mock RGB888 XImage, not X.

```sh
(
  umask 077
  godot --headless --audio-driver Dummy --path . \
    --script tests/kogado_hy/prove_hy_a01_port_seed_transfer.gd -- --actor-batch-writer
)
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tools/sr_runtime_observer \
  python3 -m unittest test_opening_a01_port_seed_transfer
```

The first command requires the same previously authorized NoSync
authored source as the other port software checks. Before a hosted
caller can use this: authenticate the actual passive close, arrange an
explicit after-close control to the sole wrapped writer, attest the
one-use drain/new-writer epoch independently of reading its output
file, and reverify the exact role process/window/reader during the
optical bracket. There is no such live handoff/control in the current
output-only projection protocol. Hosted transfer and original parity
remain **NOT_RUN**.
