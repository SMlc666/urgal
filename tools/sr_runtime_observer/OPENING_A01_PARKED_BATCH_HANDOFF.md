# Parked port batch handoff rehearsal

This test-only bridge does **not** reuse the app, pipe, or receipt of the
protected no-input seed run after native EOF. That app revoked its writer
and closed. A future independent opt-in run has to reach the same authored
PC1162 handoff again, retain its live same-process private receiver, and
authenticate its continued ownership. None of the current production,
protected workflows, one-edge observers or the seed-only pipe protocol
selects the new subclass.

The same plan-aware writer that published the parked seed is retained. After
its old callback fence has drained, the new owner may try one Godot deferred
handoff. The expected generation, old callback skip, writer, Window, VM,
private file and directory must still be the same, as well as an independently
supplied live role receipt; a matching payload or reconstructed object is
not enough. Check again on the queued callback and on single-use consumption.
The budget is a conservative fixture freshness bound, not a measured frame
interval. The returned plan order is a copy of what the writer derived
from the exact pinned script; it does not grant a click at any PC.

The returned opaque offer only permits renewing the valid **same PC1162**
seed. There is no input API, no dispatch, no automatic OPEN of the ledger,
and no post-seed VM writer. Start the independently owned continuous
XRecord source before any future first actuation. The next integration must
provide a fresh same-live-role optical and typed readback under the current
writer and *that* recorder's uninterrupted empty-prefix barrier. The
existing ledger then separately enforces its authorize/preflight/settle
sequence and independent Button1 outcomes; terminal 1262 has no token to
click. Earlier published output and same packet text cannot substitute for
live role, recorder or generation attestation. A future app mode allowing
the writer to continue beyond the seed needs distinct review.

To rehearse with the existing **private authorized** NoSync tree and Godot
4.7 from an already imported test checkout, run with an isolated profile
and umask 077:

```sh
URGAL_SR_DIR="$APPROVED_NOSYNC_TREE" URGAL_TEST_PARKED_BATCH_CASE=positive \
  "$GODOT_BIN" --headless --audio-driver Dummy --path . \
  --script tests/kogado_hy/prove_hy_a01_parked_seed_batch.gd -- --actor-batch-writer
```

Repeat with `reconstructed_receipt`, `stale_generation`, `queued_owner_lost`,
`wrong_offer` and `revoked`. They must give EXPECTED_REFUSAL after reaching
the same unclicked seed. Positive also refuses duplicate queue/consumption
and requires unchanged authored stage, actor, time, dialogue pixels and
book; local tests use a modeled host receipt, not a forged hosted witness.
No material, nonce, frame, or audio is exported. The rehearsal requests
one actual CPU-side repaint; it is neither X11/scanout nor native parity.
