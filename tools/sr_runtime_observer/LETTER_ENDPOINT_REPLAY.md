# #51 / C10: optional first-letter endpoint replay

This checks independently observed full light, first ink, first visible book
and rejected/accepted input. It does not change the hosted opening observer,
launch either engine, or provide trusted input/asset evidence. No producer
or default verifier is bundled. Existing sampled stage labels estimate
brightness from a pause reference; they do not admit a fully lit asset here.

Use `letter_endpoint_replay.replay(scope, original, port, verify_take=...)`
only when an independent trusted caller can verify each immutable `Take`:

- Participants must be different, build- and role-bound, with an authenticated
  Start-release origin. Time is role-local; compare elapsed intervals, not
  absolute clocks across different platforms. Supply a measured error bound.
- Full lit, toned and no-ink/first-ink reference crops are independently
  authored/calibrated per role and provided as exact game-client RGB8 planes
  after that role's normalization. A generic bright or faded frame, or a
  frame with a book in some other position, is not evidence. The script
  checkpoints 76/78 (Stage 1585), 132 (first Novel print) and 134 (first wait)
  are authored scope guards, not raw native addresses or measured paired
  frames. The caller must independently verify those normalized script-1
  A01 checkpoints and the same running instance.
- Both a click rejected before the book and a later accepted click need
  authenticated down, handler decision and up, each bracketed by the
  corresponding sampled frames. A command returning, PC movement alone
  or a book alone is insufficient. The later successful sampled click is
  not a measurement of the earliest theoretically acceptable instant.

Report time as conservative intervals between genuinely observed samples.
An overlap with the ±100 ms decision margin is unresolved; a coarse
sequence cannot prove one-frame equivalence. If all witnesses are verified,
an unresolved comparison still reports its sampled endpoints, with
`evidence_scope` distinguishing generated from recorded input. Missing/different input
ownership, color/asset identity, clock alignment, distinct reference
frames or a calibrated role yields NOT_RUN rather than a pass. Jitter in
real captures may make this narrow check inapplicable. The return value
contains no frames, asset names, private locators or freeform verifier data.
Neither generated nor recorded results grant matrix coverage
(`coverage_credit=NONE`); no new claim about native timing is made.

Generated controls are discovered by the normal observer suite:

```sh
python3 -B -m unittest discover -s tools/sr_runtime_observer -p 'test_letter_endpoint_replay.py'
```
