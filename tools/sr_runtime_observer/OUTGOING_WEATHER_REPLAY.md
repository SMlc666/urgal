# #51: retained outgoing rain replay

This offline hook checks one specific difference that can hide behind
identical start and end frames: the outgoing Type 5 window rain stays frozen
while its fade still happens. It does not run the game, capture the old and
new stage surfaces, authenticate a producer, or enroll any route in the
native matrix. The current hosted observer only has the displayed image,
not the independently prepared bank observations, and must report this
check as NOT_RUN.

## Authored anchors

Use the fresh authored scene entry in Normal Display with no Ctrl, Auto,
Skip, or script foreground rain. Wait for the stated ready PC before the
last relevant Enter press/release; an intervening automatic Stage chain
may start afterward. Watch the assembled client area, not the window
chrome. ROIs are 640×480 game-client coordinates (x, y, width, height).

| Anchor | Script and last ready PC | Stage PC before→after | Old→new, kernel | ROI |
|---|---|---|---|---|
| a01-rule | 1 @ 1610 | 1626→1628 | 265→999, 14 | (0,54,90,230) |
| a01-uniform | 1 @ 2404 | 2420→2422 | 265→524, 0 | (0,54,90,230) |
| a03-uniform | 8 @ 168 | 242→244 | 24→44, 0 | (0,44,390,310) |
| btm05-uniform | 21 @ 1052, scene btm05_1 | 1068→1070 | 54→24, 1 | (0,44,475,396) |
| al01-unmasked | 5, scene al01_1 automatic entry | 164→166 | 74→white, 0 | (0,44,640,396) |

## Caller obligations

Use the in-memory function
`outgoing_weather_replay.replay(anchor, scope, left, right, verify_take=..., compositor=...)`.
There is deliberately no file importer, default approval, native adapter, or
CI call with recorded inputs. A trusted caller must authenticate each exact
immutable `Take` against its independent role/build/run, input record, Stage
identity, calibrated common clock *within that role*, crop geometry and RGB
planes, and actual terminal receipt. Distinct IDs are necessary but not
evidence of separate capture. For a recorded pair, verify the sample-time
calibration and role-specific visual codec independently; arbitrary
timestamps, screenshots with metadata, or an assertion inside a replay
manifest cannot provide verification. The fixed logical test clock is
accepted only in generated and port-before/after regression scopes.

Supply the retained phase-0 crop, and for each sampled tick (2, 4, 8) the
expected **fresh** outgoing bank, the actual independent incoming bank,
and the actual visible crop. The fresh outgoing bank can come from an
independently validated replay of the admitted old weather state, including
the generator's bank order. It cannot be guessed from the final composited
pixels. A truly frozen renderer may expose only an unchanged old bank; that
alone is insufficient to construct a fresh counterfactual. For the
terminal, require the actual target to present and old bank to stop
contributing at tick 16 (kernel 1) or 32 (kernels 0 and 14). The check does
not equate terminal display with VM release.

The compositor must independently reproduce the observed role's RGBA-to-
RGB or equivalent RGB quantization. `q7_rgb` is a small RGB8 port/reference
implementation (the already-resolved rule values are supplied by the caller
for kernel 14). It does not calibrate native RGB565/MMX. Both predictions
use the **same current incoming bank**, because in wet→wet transitions the
two banks share a generator and later incoming rain can legitimately
differ from an old-build run.

The replay counts at least 16 pixels per required phase where its two
predictions actually differ. Only those pixels can vote; changed but
nondiscriminating UI is ignored. A missing phase, missing bank, ambiguous
mix, occluded deciding pixel, identical predictions, or unverified admission
yields NOT_RUN. A live original and wholly frozen port returns
`comparison: FAIL, status: SAMPLED_OUTGOING_FROZEN`; live in both returns
a sampled PASS, with no coverage/timing credit. The separate port-regression
result compares old port to candidate port and never implies native parity.
No raw bank data, digest, path, or image is returned from the hook.

## Exercised entry point

```sh
PYTHONPATH=tools/sr_runtime_observer python3 -B -m unittest test_outgoing_weather_replay
```

Generated tests include full-width identical start/end conditions with a
frozen interior, both uniform kernels and rule kernel 14, only differing
pixels counting, wrong role/clock/input/ROI, missing bank or phase,
compromised terminal, and the refusal to manufacture native evidence.
