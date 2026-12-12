# Runtime differential acceptance

A replay inside the port checks determinism. An original/port differential
checks compatibility. They are separate gates; neither game output artifacts
nor captures containing authored text or profile contents belong in Git.

Compare ordered, normalized public checkpoints captured using an identical
input recipe and equivalent starting state. Bind each run to the SHA-256 of
a recipe specifying the game build, initial-state identity, input sequence,
client area and output sampling, audio configuration, and the observation
protocol. Record the exact engine build separately. Use paths outside the
repository and original install for all output. The original build is the
game executable, not the SDK build probe.

    python3 -B godot_port/tools/compare_runtime_observations.py plan.json original.json port.json

A plan holds `schema: 1`, `case`, `input_sha256`, and ordered `required`
entries of `checkpoint`, `channel`, `metric`, and integer `tolerance`.
Each capture uses the same schema/case/input digest, `engine` (`original`
or `port`), `build`, `complete`, and ordered `observations`. Each
observation replaces the plan entry's `tolerance` with a `value`:
integer in documented units, boolean, or a short technical identifier.
Use a new checkpoint identifier for repeated actions. No wall-clock or
frame-number equality by default. Establish tolerances from multiple
reference runs before examining candidate output. Do not rebase expected
behavior to a port result. A successful comparison does not authenticate the
capturer; preserve acquisition commands and input hashes in the run receipt.

Exit 0 means every planned observation matched, 1 means an observed value
differs (the tool reports the earliest differing entry), and 2 means the
capture is missing, invalid, out of order, or incomplete. Do not treat a
successful synthetic comparator test as game compatibility evidence.

## First three recipes

| Case | Matched observations to record | Existing evidence and limits |
|---|---|---|
| Sky → train | pre-scene crop, first nonterminal composite, elapsed transition range, post-scene crop, resume-input event | Endpoints and crossfade mode independently observed. Font/full-window regions and exact duration not a verified reference. |
| Story → Config → Voice Details → Story | focus/acceptance, parent wave appearance before and during modal, cancel target, first accepted Story input | Original modal case observed; port has deterministic replay. Raw VM events must not be inferred from screenshots. |
| Cold continue | checkpoint identity, restored scene and cursor, independently decoded save and progression after restore | Cross-process port and original save interoperability have run records. They are not one paired timeline. |

This change provides the comparator and synthetic qualification, not a
complete original and port collector pair for these recipes. Keep their status open until both
captures are collected with one agreed recipe. Disjoint observations and
unobservable internals remain evidence separately, not invented matching data.

The port-side behavior-only modal adapter can be exercised separately:

    godot --headless --path godot_port --script res://tests/native_modal_focus_smoke.gd -- /abs/read-only-game --story-only > port-modal.log
    python3 -B godot_port/tools/capture_port_modal_observations.py port-modal.log recipe.json --commit <full-commit> > port-modal.json

Use a disposable checkout, imported codec, and isolated user-data directory.
Describe the exact run in `recipe.json`. Only use the result with a
reference collected using that recipe and the same observation meaning.
`item_interactive` and `slider_editable` are port probe states, not native
engine internals; the reference must observe actual accepted inputs rather
than assuming that internal flags match. The smoke's synthetic probes and
native user input are not yet one shared input driver. The adapter emits only
the behavior subset; it does not produce any visual or audio acceptance.
