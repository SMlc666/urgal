# Sampled PC1162 colon and feather cadence (generated only)

This reusable reducer has no launcher, current workflow input, or
behavior change. The protected PC1162 pair (#117) finds visible motion in
all four ROIs and the same typed endpoint clock. It retained no cadence
sample data; that record cannot be replayed as cadence evidence.

## Source and scope

For the pinned original, 42C9D3–42CA1E increments feather once per
delivered stage update, changes each second update, and maps the
fourth atlas index back to 1: visible 0→1→2→1. It is not an elapsed-tick
difference: a delayed update does not advance this routine repeatedly.
The independent colon path 432BE4–432C23 adds elapsed logical ticks,
reduces modulo 30, and exposes TimeSep while the remainder is below 15.
Nominally these imply feather pose dwell 2/30 s and colon half-cycle
15/30 s, not physical intervals established by disassembly.

The same-worker caller must independently own both fixed NoSync/Normal
PC1162 roles and their exact optical ROIs. An explicit verifier must
bind each read's sampling bracket, role, clock, stable typed stage and
input-free visibility lease; it must refuse stale/frozen acquisition
sources, not infer liveness from synthetic or prior public receipts.
The reducer checks disjoint named role scopes under one pair scope,
static scene/digit guards, and independent pose morphology. Its use of
the optical adapter's typed stamp is not a re-interpretation of that
stamp's legacy port field as a displayed minute. Never pass screenshots,
JSON or previously recorded outcomes to impersonate a lease.

## Conservative comparison

The last-old sample may have been read as early as its bracket start;
the first-new may have been read as late as its bracket end. The
transition belongs to that closed interval after widening per
producer clock uncertainty (maximum 2ms). With edges e[i], separately
for each role, look for a common feasible local origin and fixed dwell
d such that origin + i*d lies in edge bracket i. Pairwise interval
bounds give the exact feasible dwell band; compare full cycles (two
colon edges, four feather edges), with at least two complete cycles.
Neither timestamp epochs nor phase origins are compared across roles.
No raw intervals, poses, times or counts are returned.

A twofold rate change is inside the deliberately bounded comparison
domain. The maximum possible separation of any adjacent samples must
be shorter than the channel's minimum candidate dwell (200ms colon,
32ms feather). Exact role-local 0/1 alternation or the complete
A-B-C-B optical order is necessary. An isolated held/skipped phase,
irregular/stuttered sequence, too few cycles, stale lease, changed
controls or poor sample density produces UNKNOWN, not absence or
difference. Whole hidden cycles outside the declared observable
dwell domain cannot be disproved from discrete frames. Uniformly
skipping underlying logical updates can also be observationally
equivalent to a slower *visible* animation; the reducer does not assign
that cause or establish logical tick timing or physical scanout.

Bands that meet even at a boundary are COMPATIBLE_IN_APERTURE *in this sampled
cohort*, not equality. Only disjoint qualified bands yield
DIFFERENT_IN_APERTURE. The current live passive capture has a 25ms
sleep plus acquisition cost; it may not provide a sufficiently dense
feather cohort. Do not loosen the gate or claim FPS parity if it
cannot. Blink and window rain have no cadence score in this leaf.

Run the independent generated controls with:

~~~sh
PYTHONPATH=tools/sr_runtime_observer python3 -B -m unittest \
  test_opening_actor_cadence test_opening_actor_effects
~~~

## Optional private colon bridge (not wired to any worker)

A future protected NoSync/Normal worker may create a single ColonSession
in process. For each independently owned receiver, create the one-shot
slot only after that ownership exists: first original, then port. Pass
the original slot to opening_a01_first_actor.capture(effects=True,
cadence=slot) or the port slot to opening_port_actor_route.capture_port
(cadence=slot, nonce=the existing port nonce). The port's fixed passive
callback is selected internally, not supplied by a new caller.

Inside the existing PC1162 listener the current Endpoint, role and
monotonic producer clock are bound before collecting. The cadence hook
is invoked only after the existing post-verification returns, including
XRecord END, exact ongoing focus/owner/typed stage and liveness.
Both roles require locally recurrent book pixels for cadence; missing
recurrence on the original still allows its existing motion-presence
result. No sleeps, frame count, stage/cursor checks, or gestures change.
The interval already wraps the received X acquisition, rather than
treating the grab as instantaneous. Unknown timestamp resolution or a
different producer clock cannot be scored.

Only the exact Take minted by that completed passive callback may be
reduced. It is immediately reduced in process to an immutable role-local
period band plus a categorical quality label. No raw Take, per-sample
clock, image or callback is retained by the pair or written to any
artifact/report. The completed role wrapper separately binds its exact
outward typed route row in memory, whether or not timing was acquired.
Cadence separately requires both a drained XRecord END and clean
recorder destruction. A cleanup failure withholds cadence even when
existing presence remains observed. Cadence is mutually exclusive
with actor-tail/after-close admission at both route and receiver entry,
so enabling cadence cannot authorize a terminal click. After the role
block and owned teardown both succeed, call session.complete(slot,row,exited=True). On teardown
failure consume the slot with exited=False; never pass True for work not
owned and reaped by this worker. A prior result or equivalent JSON row
cannot substitute for the in-memory identity.

Session expiry, reused scope/slot, absent role, failed teardown or a
missing final bracket cannot yield a comparison. The session stores
only the two small period bands in memory and its own operational
deadline; the final summary returns fixed colon labels only. Existing
motion presence, route statuses, matrix/coverage and any future
cadence result remain separate. No feather capture score or protected
activation is provided by this leaf.
