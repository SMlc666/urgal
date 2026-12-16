# Authored port first-edge handoff rehearsal

This optional test opens the parked receiver in a **new live fixture**.
It cannot reuse the closed no-input protected run. A single-use app
preflight starts from that offer, the unchanged source writer at PC1162,
the exact current file generation, and a separate source/focus witness.
The destination is the first successor in the writer's pinned authored
outline, not a PC from the caller. No API grants a second edge.

The app gate authorizes only a local write boundary, not physical input.
The fixture separately delivers **one** fixed ordinary Godot Button1
press and release at the existing gameplay target. Its app-side witness
represents the external owner and delivered pair only inside this test.
The real X11 mode would need a continuous owned XRecord trace and a fresh
ledger preflight for this same receiver immediately before delivery.
The earlier two-window one-edge run didn't retain this writer and does
not satisfy this new handoff contract.

Until the one accepted release acknowledgement, the writer cannot
publish any next row. Afterwards it must report an observed pending
phase and the exact settled next wait, from the *same* writer, same VM,
window, nonce, path and generation stream. If pending evidence was missed,
or the receiver changed, there is no recovered success or retry.
The headless test independently checks unchanged authored actor, room,
clock and dialogue UI plus stable new dialogue/body turnover over actual
CPU-side app frames. It does not measure wall-clock rendering latency or
claim X11 delivery/capture, original parity, or parity after this first edge.
It revokes at the supported first successor, without sending a second pair.
If the role itself is lost, let the private directory be disposed; do
not overwrite the no-longer-attested receiver's row.

Run only against already-approved, private NoSync paths with the pinned
Godot 4.7 and normal asset-free import/native codec setup. Use umask 077.

```sh
URGAL_SR_DIR="$APPROVED_NOSYNC_TREE" URGAL_TEST_FIRST_BATCH_EDGE=positive \
  "$GODOT_BIN" --headless --audio-driver Dummy --path . \
  --script tests/kogado_hy/prove_hy_a01_first_batch_edge.gd -- --actor-batch-writer
```

Repeat with `focus_before_preflight`, `missing_ack`, `forged_ack` and
`focus_after_ack`. The first two refuse without even modeled local input.
The last two independently check that even after one modeled pair no new
target is published with forged delivery or lost scope. The positive
control requires identical writer identity and rejects a second arm,
preflight, acknowledgement, and permit use.

Nothing in the existing protected modes, port game, or default CI calls
this fixture or selects this app gate.
