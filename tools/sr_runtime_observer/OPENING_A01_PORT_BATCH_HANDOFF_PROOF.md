# Local rehearsal: A01 port projection writer handoff

The authored test fixture can delegate to the **real** legacy
`observe_letter_state.gd::_write` and write its actual prior packets
while progressing through the unmodified software route, rather than
manufacturing a seed packet. The opt-in is test-only; the legacy
production script, its existing one-edge caller, and the hosted
environment mode are unchanged.

Both writers use the same player, Window, private scope, file and nonce.
At the accepted still-unclicked A01 seed, the test stops entry to the old
write path and verifies that its synchronous callback has returned. The
new writer adopts that exact packet and its generation; all successors
go through the source-plan-aware writer. The old callback is exercised
after the fence and after transfer. Neither attempt can append, change
sequence or regain authority. Only the existing five software pairs
are reused; there is no terminal input. The two independent negative
runs refuse a modified same-nonce generation and a foreign Window;
neither sends any input after reaching the seed, and a second transfer
or old callback cannot recover the failed lease. The test also refuses
a modeled already-entered legacy callback before drain.

Run on the already-authorized authored software test source with an
isolated NoSync profile. The legacy writer relies on a private umask;
do not chmod an already published file to make an invalid seed pass:

~~~
(
  umask 077
  godot --headless --audio-driver Dummy --path . \
    --script tests/kogado_hy/prove_hy_a01_writer_handoff.gd -- --actor-batch-writer
)
~~~

Repeat with `URGAL_TEST_A01_HANDOFF_NEGATIVE=changed_generation` and
`URGAL_TEST_A01_HANDOFF_NEGATIVE=lost_receiver` in the command's
environment, and look for `PORT_ACTOR_BATCH_HANDOFF=EXPECTED_REFUSAL`.

This fixture checks the actual legacy file output and one synchronous
callback path, not a drain of real queued signals or proof of an XID.
Before live use the reviewed host must stop new old-writer entry and
drain any in-flight and queued RenderingServer callbacks for the exact
old producer, retain the existing nonce/reader and validated same-role
application/window/process and private directory, attest that no other
writer can publish, and revoke the application lease on failure before
any newer authorization. It must independently bind actual pixels and
delivered input to that owned receiver. No live caller, original,
protected mode or game action is enabled here.
