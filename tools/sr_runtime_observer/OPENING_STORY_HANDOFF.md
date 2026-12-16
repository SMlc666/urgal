# A01 terminal → A02 first story wait (original route component)

An eventual #51 Story/SR17 capture must reach story episode A02 along the
ordinary route, not by injecting state or starting Free Play. The authored
port route in `tests/test_hy_first_rhythm_live.gd` confirms the first rhythm
handoff is A02 PC7314, selector 217, Story SR17 `Event2.pak` (not the
`Song.pak` used by Free Play). A01's last dialogue wait is PC3544; the next
settled dialogue wait is A02 PC3486. This component covers only that boundary.

Use `observe_a01_to_a02(window, native, checkpoint)` from the controller of
the existing pinned, authenticated Wine original. The caller must reach the
terminal A01 wait through the ordinary route and retain window/process
ownership. This is not a launcher, a generic offset CLI, or a workflow mode.
It puts the pointer at the already allowed story target. It will only
approve a single X RECORD-verified down/up pair after the exact,
independently stable A01 wait has appeared, checks that state again just
before down, and waits for settled A02. It rejects a black image and
scope/frame loss; image liveness is not optical scene identification
nor hardware presentation. Silent timeout does not trigger another click.

The fixed reader checks the known PE32 TAVG slot and class references,
TAVG construction/ready flag, VM pointer, alias, ID, CRC, signed snapshot PC,
native next PC, script byte length, and full code-section digest. It brackets
the hash with repeated identical state and code identity. For the distinct
A02 handoff it also requires native mode 4, pending flag 1, and operand 217.
A shared CRC or a correct operand alone is not proof. The reader returns a
fixed label, not memory or media. Receipt of that handoff does not prove
Musicu rendered or the note/audio/judgment loop started.

Generated route and memory tests:

```sh
PYTHONPATH=tools/sr_runtime_observer python3 -B -m unittest discover \
  -s tools/sr_runtime_observer -p 'test_*story*.py'
```

The authored port route is separate, opt-in and requires an existing local
valid game directory with both SR17 packs:

```sh
URGAL_SR_DIR=/absolute/local/game godot --headless --audio-driver Dummy \
  --script tests/test_hy_first_rhythm_live.gd
```

The A01 terminal-to-A02 component is not dispatched by the hosted
workflow below. Native terminal handoff, later A02 natural routing, and
original hit/no-hit display comparison all remain NOT_RUN.

## Earlier executable prefix

`opening_story_prefix.receipt` is a callback for a still-running owned
original after the existing verified visual/VM first-pause capture. It
rechecks the captured prefix and authenticates the actual live process and
focus. Each normal click requires settled (minimum 80 ms) script/visual
brackets and revalidation immediately before its owned down/up pair. The
next wait is independently settled. It refuses a skipped known wait, torn
VM bracket, absent wait marker, stale input, or timeout without retry.
The bounded prefix 134 → 174 → 210 → 230 → 272 → 302 → 322 → 342 has seven
clicks and no click at the last checkpoint. It does not use Ctrl, fast
forward, forced reveals, or any shortcut. The protected Main/owner dispatch mode `story-prefix-virtual` requires both
`cache_only=true` and `diagnostic_nosync=true`. It runs native calibration
and one fresh original capture from the authenticated existing cache; no
port role, comparison, Drive locator, original fetch, cache save or
artifact upload. A refusal before the callback uses the existing fixed
opening-stage receipts. A bounded callback returns
`OPENING_STORY_PREFIX={"status":"OBSERVED","stage":"a01_prefix_through_342"}`
only after all eight waits. A guarded refusal emits a fixed NOT_RUN stage and, for step-specific
refusals, an expected PC from the eight-value prefix allowlist.
Either way this original-only mode prints `ORIGINAL_PAIR=NOT_RUN` and
returns 2, never an overall parity result. No hosted observation is claimed
until the exact protected job runs.

An optional fresh production Urgal software test drives the same seven
ordinary mouse gestures with complete text, using authored files:

```sh
URGAL_SR_DIR=/absolute/local/game godot --headless --audio-driver Dummy \
  --script tests/kogado_hy/test_hy_opening_story_prefix_live.gd
```

To extend this prefix, admit each next wait only with pinned code and an
audited VM cursor, independently visible ordinary/Novel control and a valid
pair, while enforcing maximum elapsed time and a fixed upper action budget.
An unknown/repeated wait, choice, cancellation, focus loss, or quiet timeout
is a stop, not permission to click again. Do not use a port-derived count as
a count of original waits. At the opening movie, stop until an independently
typed media state and visible owned movie frame are available. Only then
permit the normal authored movie-dismiss gesture on its authenticated
receiver, with no other key sent; resume only after stable owned AVG has
returned. Stop at the typed A01 terminal wait and hand off to
`observe_a01_to_a02`; stop again at first A02. Later, use analogous guarded
waits through the exact SR17 selector handoff, and do not credit actual rhythm
until the correct native owned surface shows distinguishable Story playfield
pixels. No live original movie, handoff, A02 or rhythm path is asserted here.
