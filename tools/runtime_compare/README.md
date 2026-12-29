# Runtime profile comparison v1

One comparator, separate game/build profiles. `profiles/` contains **generated**
Hy and Entis examples with different route decisions. They show the protocol,
not results from either original game. On the capture side, an adapter
for a permitted process can normalize its read-only observations into
the same records as Urgal's engine hooks without sharing addresses or script
IDs. The comparator does not launch games, open process memory, or use pictures.

Run both examples from the repository root:

```sh
out="$(mktemp -d)"
python3 tools/runtime_compare/demo.py "$out"
for id in hy_sr_generated entis_yosuga_generated; do
  python3 tools/runtime_compare/compare.py \
    "tools/runtime_compare/profiles/$id.json" \
    "$out/$id.left.jsonl" "$out/$id.right.jsonl"
done
python3 -m unittest discover -s tools/runtime_compare
```

Each profile specifies `schema`, `id`, the two approved `adapter` /
`fingerprint` pairs, an `events` field/type allowlist, and its ordered `route`.
A step's `expect` names a normalized event. Optional `where` pins selected
field values, and optional `then` names a logical adapter action. Actions and
field maps are not shared templates. Build fingerprints are exact labels:
the launcher/adapter must verify the real executable or source tree before
claiming a label. No addresses, paths, eval, or commands belong in a profile.

Strict UTF-8 JSONL trace from an adapter, with each row newline-terminated:

```json
{"schema":1,"adapter":"hy_port_v1","fingerprint":"urgal-hy-fixture-1","status":"ready"}
{"event":"scene.ready","t_us":0,"fields":{"scene":"title"}}
{"event":"dialogue.waiting","t_us":381000,"fields":{"style":"letter"}}
{"end":true}
```

Events carry only declared `bool`, signed 64-bit `int`, or short identifier
`str` fields, not copied text or media. `t_us` is an integer non-decreasing
offset from the first event in each trace; equal timestamps retain file order.
When an event's profile entry has `max_delta_us`, compare the two relative
times against that limit. Otherwise ignore timing. If an adapter cannot
observe, it writes a single header with status `unavailable` and no more
records. A ready trace with no terminal row is incomplete, even if all
recorded waypoints happen to match. A completed short trace is a missing
event, not an unavailable adapter.

The CLI prints counts and the first actionable discrepancy. Exit codes:
`0` pass; `1` observed mismatch (missing, out of order, wrong payload, late);
`2` unavailable, incomplete or invalid evidence. Matching only proves the
declared checkpoints. A timing miss says which side was later relative to its
own first event, not why. The report does not copy payload values.

`replay(profile, side, stream, actions)` is the small API for a trusted
launcher. Its adapter supplies the live stream and a code-registered table of
no-argument actions. An unknown action rejects the entire route before any
input. A wrong or missing waypoint stops immediately without dispatching that
step's action. Process ownership, timeouts, safe action semantics, and terminal
emission are the adapter's responsibility. The comparison CLI never executes
an action, even if its profile names one.

## Reference-led exploration

`explore(profile, start_left, start_right)` is a Python API for a trusted
test harness. Unlike the fixed-route CLI, it discovers enabled semantic
actions from the reference's observed state and follows them breadth-first
by default.
The launcher supplies fresh sessions for each branch. An empty catalog
must attest a terminal state or explicitly mark the nonterminal catalog
as incomplete in the opt-in mode below. The adapters verify their
builds and map engine-specific observations independently. The comparator
never launches or inspects a game; only registered adapter callbacks issue
supported input.

Each callback yields a closed v1 action window beginning with its own
`action.accepted` receipt at zero. The window includes the typed
intermediate events through the next stable state; its final typed row
must match a fresh readiness observation. A missing event in a
closed, attributable pair may be a difference; a missing receipt or a
truncated window is not. A completed difference need not hide later
differences: both sides must have accepted the exact action and still
independently report the same next state and terminal status. Replay
must reproduce both sides' settled views (including offers), the same
ordered typed window evidence and the reported discrepancy. The explorer
compares relative event times using the profile's tolerances, never
wall-clock time or raw timestamp equality on replay. When the typed sequences
match, replay also preserves each timed occurrence's within/outside-tolerance
classification and direction, even after an earlier timing discrepancy.
Multiple aligned timing discrepancies appear together in a bounded
`timing_diffs` list (up to eight occurrences); clocks are
not matched by position after an insertion, deletion, or payload change.
Unverified or
divergent settlements cannot lead to further actions. Unsupported
actions, a blocked subtree and
depth/edge limits are reported separately as uncovered frontier. Results
are limited to admitted reference branches and declared signals, not all
possible paths, renderer parity or real-time cadence. Port-only actions
are not independently explored.

The optional `fair_branches` scheduler favors actions without closed
evidence for the exact observed typed source state and enabled offer
catalogs. Partial observations keep independently unverified domains
eligible for earlier coverage. Within that priority, prefer fewer
closed windows, then shorter paths and parent rotation. Every fourth
action slot falls back to breadth and parent rotation so new scopes do
not crowd out shallower repeat contexts. The shared scheduler never
deduplicates an action, calls an unsupported offer, or certifies an
unvisited path. Identical source views may still
hide different effects or successors, so each attempted path has its
own strict replay, action comparison, and teardown. A bounded tuple of
prior `frontier_hints` prioritizes only paths and prefixes freshly
discovered by this run: it supplies no new offer, prior acceptance,
command, state, or trusted replay checkpoint. Existing
strict prefix replay and retained close checks still apply. The existing
owner-only main `hy-sr-title-explore` private-Release expanded dispatch
can supply a completed prior public scalar run ID through
`hy_sealed_logs_run_id` (default 0 is fresh exploration). The original
sealed evidence reader keeps that input's previous meaning in its own lane.
The helper selects up to sixteen previously unvisited bounded paths from
that run's typed frontier; new action identities are favored, then diverse
contexts. Prior blocked, unsupported, unqualified, invalid or out-of-depth
entries are not promoted to hints. It does not fetch sealed evidence,
game resources, or change the comparison budget. Each selected path still
must be newly offered, replayed and independently closed. An optional
monotonic `time_budget_seconds` stops new pairs and ordinary replay or
retained actions after the budget, finishing the current operation and
teardown without certifying an interrupted replay. Unvisited paths are
reported as `time_limit`, not pass. This is a start budget, not a process
timeout; leave separate time for bounded adapter operations and cleanup.

Trusted harnesses may opt in with `report_event_counts=True`. For a fully
closed differing action with both sides independently ready at the same
settled state, the additional `event_count_diffs` lists up to eight unequal
interior event-type totals (reference `left`, port `right`). It does not
replace the strict first difference, align occurrences, or turn equal
counts into equivalence. Unavailable or incomplete edges have no table.

Separately, `aligned_payload_keys={"rhythm.note": ("ordinal",)}` asks for
additional payload discrepancies by position, beside the unchanged strict
first result. The harness binds occurrence keys that its adapters already
verify. Both closed windows must have the same event-type sequence and
fresh settled state and terminal status. Repeated types need equal unique
keys; an empty map permits only unique types. An insertion, different order, unbound repeat
or changed identity leaves only the original report. The additional
`aligned_payload_diffs` lists event names, changed field names and positions
only, up to eight, with total and omitted occurrence counts. It does not
alter action discovery, attest missing events or export values.

A trusted harness can separately declare `unverified_payload_fields` for
untimed string fields of an already bound occurrence. On closed windows
with the same settlement and ordered unique identities, a field marked
`unverified` on either side is excluded from payload comparison; known
fields still differ normally. If everything known agrees, the edge is
`not_run`, not a pass. `payload_coverage` lists the affected field names
and sides, up to eight occurrences. Different proved event counts or type
order remain structural differences, without aligning their payloads or
clocks. This is not a way to tolerate an unclosed window, unknown identity,
or missing action acceptance. It does not merge independent media clocks.

`report_extra_actions=True` adds a read-only availability check at the
initial and reached matching settled views. Both sessions must independently
report `catalog_complete: true` for the entire enabled-action catalog in the
comparison's scope and attest `terminal` as a genuine end of the compared
flow, not the end of a one-action measurement window. Only qualified
catalogs can prove terminal inequality or an extra port-only offer; both
adapters must bind any reported extra action. Extra names are sorted,
bounded by the offer limit, and never dispatched.

A partial, ambiguous, or unsupported catalog is unverified, not parity.
An explicit `catalog_complete: false` permits a nonterminal view with
no known offers to retain a closed action window on the observed scene.
Nonpassing availability checks appear in `extra_action_check`; when the
catalog is unverified after a closed action, `action_window_status` retains
the window verdict and any existing first event difference takes precedence.
Unregistered names are not reported. A missing offer is not inferred from
an incomplete catalog. A reference branch can still proceed if both adapters
explicitly offer its unique bound action and replay reproduces the settled
evidence. Existing authored Hy and Entis adapters do not opt in.

`python3 -m unittest discover -s tools/runtime_compare -p test_compare.py`
exercises a generated route not encoded in the profile. One walk detects
an omitted visual event and a deeper omitted audio event, even though each
edge has equal independently ready state. Truncation and replay drift
remain blocked; the first difference stays recorded. A matching prefix must
reproduce its ordered typed action window too: a different transition that
ends at the same scene and offers cannot certify its descendants. Timing
variation within the declared tolerances still permits replay.
This fixture does not connect either live original or prove a full game
route; live adapters must first attest each side's readiness, ownership and
contiguous action window.


Trusted harness code can opt into `continuous=True` for a pair supporting
multiple closed actions per session. The current pair may continue only
through its sole freshly verified successor and only when the existing
frontier order would pick that action next. Even a higher-priority hint
cannot supply an action; FIFO ties intentionally require a restart.
Coverage and periodic breadth still participate, and different contexts
with identical public fields are never merged. Actual restarts still
verify each prefix with the same proof. Every
window is independently accepted and settled; nothing from a retained
segment is reported before both contexts close cleanly. If its teardown
fails, only its entry is reported as blocked. Before publishing new retained
action checkpoints, the owned adapter verifies a successful close: reaping a
broken child is not a close receipt for its earlier windows. If that close
proof fails after cleanup, no unsealed prefix is reported or explored, but a
separately observed terminal action verdict without a checkpoint survives as
a blocked branch. A typed coverage gap can still close normally and keep the
already verified prefix. This measures
contiguous behavior, not repeatability across launches. Live original
launchers and provided recordings retain isolated replay by default; the
recording API currently admits this opt-in only for generated fixtures.

The existing owner-dispatched Hy natural observation is a separate retained
advisory. After a fresh matching selector and scoped original pointer-pair
submission, the ordinary Godot Play request runs while the host reads the
independent native phase-3 receipt. Submission is not consumption; either
accepted observation may be absent. Only closed owners yield per-side
`capture_validity` (counts, fixed analysis reasons and sampled coverage
relative to each actual judgment). Host receipt envelopes describe signed
arrival skew, spans and gaps only when both are verified; they are not a
frame rate or simultaneous physical presentation. No resolved visual
comparison is reported without the existing same-layer and overlap
requirements. Neither time nor note identity is inferred from the dispatch.

The retained no-key port continues to a real CPU canvas submission at least
200 ms after the first judgment, as the original handoff observer does.
Crossing a later row does not change the target score or match another glyph:
a competing row's projected bounds can refuse the crop, never prove motion.
The two per-side optics summaries distinguish capture geometry from a pixel
match. Unmatched, possibly occluded, clipped, and overlapping samples do not
establish absence or count toward the existing 175 ms identified-flat gate.

### Ordinary Siglus port scope

`adapters.siglus_port.start_siglus_authored_port` runs the ordinary launcher
on an independently admitted compatible game directory. For real resources
the trusted caller verifies the independently selected production resource
policy and any legitimately supplied required configuration. The adapter
does not select a decoder policy and never obtains or invents resource
configuration. The existing owned wire discovers native
hard-decide, fully revealed native MESSAGE_KEY_WAIT, and SELBTN actions,
including actual sparse slot IDs. Message waits expose only native Enter
until a message-specific pointer target is independently established. Native input
consumption and a fresh stable CPU submission (with authored resolution and
normal process timing) are independently observed in a fresh ordinary installation
save sandbox; local wait generations and
pointer coordinates are not shared state identities. Unobserved successors
and incomplete catalogs never imply equality. No original Siglus executable,
title identification, physical audio, pixel/GPU parity or full coverage is
admitted by this port adapter. Generated live tests run two independent
ordinary launchers on the same shared explorer, including non-fixed geometry,
a real timed wait, repeated raw-slot leases and missing-action refusal.

If an independently observed original profile admits only input semantics,
the same authored adapter supports the exact semantic-only event projection.
The real native consumption, fresh frame and cleanup checks remain required;
the local frame evidence is retained but not compared against non-comparable
original pixels. Visual/audio coverage remains unverified, and an incomplete
catalog never becomes a complete comparison.

### Generated Siglus port frontier

The [Siglus fixture](SIGLUS_GENERATED_FRONTIER.md) uses its own scoped action
mapping and the shared owned walker. It admits only generated native
file-backed waits, and never supplies an original reference.

### Generated Hy and Entis runs

The [Hy](test_hy_generated_explorer.py) and [Entis](test_entis_generated_explorer.py)
fixtures share the explorer, not the profiles or the state and action
catalogs. Independent generated references discover offers rather than
replay a route list. Each fixture takes two consecutive actions in one
live Godot instance: Hy reaches and operates the song selector; Entis
observes CSX command and modal input consumption, with Cancel leading
to Title or a popup. A port-only offer is never clicked.

Hy checks for an intermediate submitted CPU frame in a wipe versus a
direct cut to the same scene. Entis separately checks a freshly composed
native-window CPU preview versus an omitted preview with identical final
popup pixels; coalesced redraw revisions leave that window unverified.
A separate paced Entis fixture keeps the same phase and final pixels but
delays the preview by five authored 100 ms checkpoints. It compares
first observed CPU-composite onset against a fixed generated reference
and distinguishes a late event from a missing observation.
Both engines check cue presence and order in their own software PCM.
The Hy Free Play activation check runs independent Godot reference and
candidate children. The reference must hear the authored brief cue after
the matched release, with the same Title loop still mixing on a separate
channel. Measured quiet therefore cannot stand in for a healthy reference.
A verified omission at the same selector does not prevent bounded replay
from discovering Back, Next or Exit; those actions are checked only for
receipt and settlement. Hover is not an extra action in this scope; the
separate generated Title/Album fixture below observes it in its own stage.
A complete quiet candidate window can show a missing expected cue; a
capture gap or unavailable tap is instead `not_run`. These scopes are not GPU
presentation, waveform or playback-timing equivalence, physical display
or audible output. They do not run either original or establish parity.

The generated Hy idle-actor scope starts independent Godot reference and
candidate children. Ordinary Title offers lead to Free Play siblings and
a fresh Story WAIT; only the accepted Advance closes the CPU eye/feather
episode. The real reference must also satisfy the independently known
authored pose order. Frozen eye or feather phases differ with the same
settled view, while a lost CPU submission remains an unverified branch,
not missing animation or a complete engine catalog.

The same generated passive Story path also exercises a file-backed wet
room and clock. After a fresh accepted Advance, independent CPU regions
show two masked rain intervals and a complete separator flash, alongside
the same eye and feather tracks. An authored no-lift pane or transparent
separator removes only its own visible phases, despite the same exact
settled canvas. A missed producer delivery is not missing weather. The
bounded logical delivery checks order and presence, not absolute timing
between processes, display presentation, or original-game behavior.

A separate generated wet-room opt-in compares phase delivery positions.
Each position is captured at the actual framebuffer submit inside a
declared local logical delivery, not inferred from wall microseconds or
submission sequence. For the same independently proven rain origin the
route compares raw delivery positions. The separator compares offsets
against an independently declared 15-on/15-off schedule for its proven
starting phase and two-tick delivery grid, never by matching observed first
edges. A different unqualified clock origin makes only clock delivery
unverified; independently observed order and known rain delivery still
compare. This does not change the default phase-only projection or assert
original, real-time, or GPU cadence.

The generated Hy Album-return scope also uses independent actual Godot
children, with ordinary Title offers leading to Album and Free Play siblings.
An accepted Album Exit must deliver the album, dim, marked Loading, directional
erasure and exact restored Title sequence. A blank Loading or a uniform or
reversed erasure differs even when both finish at the same Title. A gap in
CPU submissions does not establish a missing phase. The reference must also
satisfy the known authored phase order; timing and original pixels are not
claimed.

The [generated Entis story-choice scope](test_entis_owned_choice.py) starts
two independently running CSX layouts at ordinary Title. It discovers
dialogue advance, an outer choice, a nested choice, and a return to a fresh
occurrence of the outer choice from the actual left-side offers. A canonical
site is admitted only for the known authored caller, its live select poll,
receiver and projected rows. Labels can coincide and positions can differ;
per-occurrence local leases never become cross-session identifiers. A
branch may compare its actual VM result and CPU paint even when the same
ordinal was selected. A disabled, foreign or stale offer is not dispatched
or taken as proof of a missing action; the whole catalog stays incomplete.
This separate profile tests generated story only, not the local diagnostic
wire, a stock game's choice grammar, or an original adapter.

The separate generated Entis story audio profile consumes ordinary
Title and story advance offers from two independently running CSX sessions.
File-backed generated MIO uses the ordinary archive, codec and player paths.
Bounded receiver-anchored software PCM on separate music, voice and effect
buses distinguishes an omitted voice or effect while the same BGM transport
continues and the settled dialogue state is unchanged. Incomplete capture,
an unavailable bus, or a new playback outside the bounded window is not a
missing cue. For the known story advance with prior music, a real stop, a
new playback of the same source, and a switch to the other admitted source
are distinct from retaining the original playback. They require the complete
receiver PCM prefix and a separately marked post-settlement mixer window.
That later window must be quiet for a stop or contain the known active source
signature for a replacement. Muted playback or lingering samples are not a
verified stop. Independently matching intentional changes compare equal.
The two windows are not a continuous alignment or a transition-timing
measurement. This is not original-game, choice, or hardware-output evidence.

The Entis Story fade profile uses the same ordinary Start and advance
offers between two independently running generated CSX sessions. The authored
sprite DrawImage copies the outgoing pixels; a real blending-envelope
activation exposes the next sprite underneath. Known phases come from fresh
logical CPU native-window composition after the real projection callback.
The generated crop has exact old/new endpoints and the source copy must
match. Skipping the animation or showing both bands backwards is detectable
with the same settled Story state. A coalesced redraw or unproven source is
unverified, not a cut. The existing generated replay tick API prevents
wall time spent waiting for the next pipe request from consuming a visible
phase. This compares order only, not actual framebuffer pixels, original
execution, or run-time cadence.

The generated Hy menu fixture also closes ordered cue windows while the same
Title BGM playback remains active. The same ordinary viewport covers entering
a button, holding it, activating it, and returning; release cue acquisition
anchors to the matched input receiver. The existing asset-free run passes
only typed cue identities and complete stages to v1 event comparison, never
peaks or PCM. Missing hover or click, the wrong return cue, and a real capture
gap are separate results even when final pixels and BGM agree. This is a
generated owned scope (not an original-game adapter, audio latency result or
test of physical speakers); the legacy single-cue action wire is unchanged.

That same fixture separately compares the retained Title loop through
Title→Album→Title. It qualifies music independently of the cue channel:
an observed silent loop, a loop not started from the known supplied source,
an early stop, and a replacement of the same retained transport are distinct
from capture loss or an unavailable source. Normal loop wrapping is not a
replacement. The current fixture's seek rebuilds playback and is witnessed
only as a replacement; it does not prove an in-place playhead jump. A menu
or scene expected to change music needs its own observation scope.

The separate owned Hy rhythm occurrence scope follows two adjacent safely
projected manual notes within the same ordinary Play. Each selected input
requires its own accepted key, great timing aperture, actual judge/score
increment, CPU glyph motion and isolated software keysound PCM. The existing
asset-free job compares those ordered rows and catches second-note-only
motion or keysound faults despite identical old first-note receipts and
final scores. Missing coverage or an ambiguous later row is not a missing
event, and a later row is not silently substituted. This is not a whole
song, original runtime, physical audio, or latency comparison.
In the generated continuation check, independent live Godot reference and
candidate sessions also expose their own DFM offers to shared exploration.
The same uninterrupted Play action observes these rows, a natural result
and the fresh selector; the next ordinary selector action can be compared.
The accepted Play window has no playable pipe action inside it. A measured
gap is not a row difference and closes the branch without input retry.
A positive result's sole generated rank save must also read back exactly
before the temporary profile is removed. No original adapter is enabled.
For the explicit generated visual scope, the same ordered Play rows
independently compare clef motion and above-staff pixels. Both sessions are
authored with the same chart and art. A stationary clef requires visible
neutral source ink and all submitted ages in the bounded window. A moving
clef requires an attributable actual prefix and return, not exact cadence or
every intermediate pose. The upper-art field compares qualified pre-key CPU
samples with the known loaded opaque source, not every pixel or an inference
that any mismatch is a missing image. Hidden/partial or interrupted evidence
does not become a missing effect. The default pair schema remains unchanged.
The opt-in partial visual profile keeps independently proved note motion,
score and keysound evidence when only the clef or upper-art field is
unverified. The hidden-clef and quiet-second-key control catches the real
keysound difference and can still observe a fresh Exit. A whole-note paint
or input gap retains the stricter incomplete-window result.

A separate bounded generated scope qualifies every manual row of a short
three- or four-note chart against its authored PCM position, chart key,
projected key, and keysound identity. The running chart supplies the number
and order of eligible inputs; each still requires fresh CPU pixels and its
own real receiver, judge, and isolated software cue. The latter retains the
contiguous receiver prefix through the verified new matching playing slot
and at least 3072 covered mixer frames after that submission. A delayed
submission, unavailable slot, or discarded prefix cannot be reported as
quiet merely because the first receiver-relative frames were silent.
This is an untimed software-mix observation, not latency measurement.
The comparer requires
the exact profile count, not a prefix. Overlap is refused before input,
without trying a later candidate. The late-note control leaves the preceding
rows, score, and natural selector return intact while changing only the
last note's motion and key mix. This is not coverage of dense charts, other
song content, the original runtime, or output-device timing.

In a separate generated opaque-sheet scope, a uniquely visible note can
also be absent from its expected stem/letter footprint after a verified
hit. Five uninterrupted actual CPU samples must equal the independently
known opaque sheet in that entire unclipped area, without another note or
a later panel covering it. An authored panel painted over a real note can
leave those same backing pixels; the real cover control remains unverified
rather than becoming absence. The default note-motion scope never treats
a failed glyph match as disappearance.

After importing the prepared project and building the native extension,
run the legacy one-action checks and the multi-action suites:

```sh
URGAL_SR_DIR='' KOGADO_SR_DIR='' YOSUGA_GAME_DIR='' \
URGAL_GENERATED_CHANNEL_GODOT="$(command -v godot)" PYTHONPATH=tools/runtime_compare \
  python3 -B -m unittest -v \
    test_compare.EntisGeneratedPortChannelTests test_compare.HyGeneratedPortChannelTests \
    test_hy_generated_explorer test_entis_generated_explorer
```

The separately scoped Hy Album adapter discovers the entry, unselected
Page 1/2 and Exit from the ordinary DFM and current submitted canvas. Its
independent generated reference revisits Title after the real Noise endpoint,
replays through six accepted action windows without a fixed route, and keeps
the overall catalog incomplete. Modal previews, selected/disabled controls
and stale composition projections do not become executable offers.

Trusted code can enable both existing capabilities on the same untimed Hy
pointer session (`diagnostic=True, album_entry=True, rhythm_entry=True`).
The same Hy profile and wire carry only the current scene's evidenced
offers; no new profile or scripted route is needed. The mixed catalog
cannot use acceptance timing, dialogue timing or either dedicated rhythm
window. Generated tests use one authored title layout with Album and Free
Play, follow independently offered Album/page and Free Play/Play siblings
through the shared explorer, and verify a clean close for each owned
session. Disabled, selected and other-scene controls remain nonexecutable.
These are owned Godot tests, not original-game coverage or full parity.
The same mixed session also discovers authored Title Config/Load, their
local close controls, and currently enabled BGM step arrows. Config is
settled only after its ordinary CPU submission (the wipe terminal when
present); a BGM receipt requires the actual changed, applied gain target.
Load does not activate any saved slot, and all configuration writes stay
inside the one disposable save sandbox. Other settings, save actions,
Ranking and unknown owners remain incomplete in the fixed legacy wire. Generated tests follow
an independent catalog and refuse disabled controls, with and without
the optional event extension.

A separate opt-in raw-control adapter (`hy_port_control_identity`) uses
the same owned mixed session and shared explorer with canonical lower-case
`DFM form.class + "." + component.name` action IDs. It pins the independently
known executable SHA-256; duplicate DFM forms or component identities,
unmatched aliases, absent or obscured controls and unverified source
provenance are not executable offers. The child independently joins the
actual component tree, current CPU projection and ordinary matched release
to the existing product command. No callback address or requested
coordinate crosses the wire; nonce, step and the ordinal of the current
sorted offer select one leased gesture. Old semantic profiles retain their
fixed wire. Config enumerates command-bound release buttons, including
volume and non-volume settings: generated tests exercise 43 local authored
buttons, leaving the two host display switches, drag tracks, save-slot
actions and other unverified gestures outside this scope. An independently
witnessed manual story WAIT uses the existing semantic `advance` action
in the same dynamic catalog rather than pretending its SubWin handler is
a DFM component. The current ordinal is scoped to that WAIT; both sides
must establish the normal input and fresh next state, not merely a
`story_wait` scene label. A stale, unpainted, revealing, auto/skip or
unverified wait remains unavailable. These local
config-value and applied-gain receipts do not establish original settings
parity. The raw catalog also opens and leaves the actual local Ranking
form, whose typed selection carries API difficulty, current page and
opening page count. Its independently painted component tree uses the
same release/settlement path: selected-tab no-op and disabled page arrows
are not command offers. Generated native wire and fresh-save Godot match
Entry/Exit, and a distinct populated generated save exercises both page
directions and difficulty changes, including the native opening-count
quirk. No existing user save or Internet Ranking is touched. The raw
native catalog uses the same exact form.field IDs from
its live RTTI binding rather than mapping field names to semantic aliases.
The existing shared explorer requires a unique independently offered action
and callable on both sides before either gesture; native-only unknown fields
are never dispatched by the explorer. The live Hy catalog also records a
known unmatched current action on the unsupported frontier without reopening
a pair simply to refuse that action. The plan is checked again on replay,
and partial offers never imply a missing product action. Generated native-wire plus real Godot
tests discover the full ordinary local Config button set, refuse unmatched
field aliases, and keep both catalogs partial. On a future actual owned run
the same CLI/explorer can select --control-identities; its independently
pinned native executable hash binds the right DFM source. No stock raw
comparison or original media parity has been established by these tests.
After real stock raw identity traversal passes, use it for ordinary control
catalog traversal instead of _CONTROL_NAMES and the fixed Hy action-code
tables. They remain temporary compatibility for existing tested semantic,
recorded-reference, story handler and dedicated rhythm measurement callers;
Manual story continuation already uses its independent semantic action
in the dynamic catalog; further drag/rhythm occurrence semantics must
migrate independently, not by renaming them to pretend DFM buttons.

An independent opt-in `--control-identities --control-drags` extension
admits current THyRGBPanel track fields with the verified paired native
and authored handler bindings. It uses each side's own current geometry
and the ordinary held press/motion/release path. The existing explorer
compares actual stored before/down/held-motion values, range and inverse
orientation; it never substitutes requested coordinates for readback.
The same profile compares the independently read nine numeric Config
track values before/after any closed Config action, so ordinary arrows
and Reset can reveal a setting-value difference without a button map.
Unknown values are marked unverified rather than filled from the peer;
other Config settings, sound, pixels and persistence are not attested
by this vector. The `--control-identities-audio --control-drags` invocation
adds independent START-only audio observation to the same actual action
without duplicating its catalog or treating unknown audio as equality. Unknown panels stay unsupported, and the ordinary default
workflow does not enable this extension; the existing owner-only
private-Release expanded opt-in does. See
[native track evidence](HY_CONFIG_DRAG_WIRE.md).
Generated native-wire plus actual Godot tests do not establish stock
drag or setting-value parity.

An opt-in event extension on that same mixed Hy catalog (`action_events=True`)
uses the existing owned action window and shared explorer. It records only
qualified local BGM/System-SE playback submissions, the current BGM slot
before/after the gesture, the final actual CPU RGBA8 submission digest, page,
stage, title-entry/return and performance-wait states seen at submission and three distinct submitted frames
while a transition is active, plus actual AVG projection counts for new text.
Pre-consume hover cues retain order and phase (zero time), not invented elapsed
timing; post-consume observations are relative to the verified receiver. Text
counts do not prove visible glyph ink. Transition flags and changed pixels do
not prove a specific effect operator or completion. BGM slot is not its fading
peer or audible device output. Digests must compare the same CPU layer and
format, not WGC/GPU/presented frames. The event schema and observation option
are trusted code-bound and must be selected only with an independently admitted
matching reference projection. Ordinary semantic profiles remain unchanged and
do not compare unobserved media. A missing/unqualified reference or exceeded
event budget cannot produce a comparable empty window. Generated dual-session
tests verify actual omitted/extra cues and a missing BGM slot with the same
semantic successors; a long text capture refuses instead of claiming absence.
No original-side event projection or idle animation coverage has been admitted
by this test. The owned wire parks the player, so passive rain, blinking and
post-settlement motion require a separately qualified live observation period.

The original runs are separate. [Hy #423](https://github.com/SMlc666/urgal/actions/runs/50945236507/job/157271105281)
observed an input-ready song selector, but did not attribute the callback
to the test's input or pair it with a port action.
[Entis #426](https://github.com/SMlc666/urgal/actions/runs/50951235776/job/157290966574)
found an installed window procedure candidate, not live enabled controls
or an accepted action.

### Bounded replay of a provided semantic recording

`reference_replay.replay_recorded_reference` bridges a previously admitted
recording to the existing generic explorer. The caller supplies the profile,
a byte stream, the independently pinned SHA-256 and trusted provenance label
(`provided_reference` or `generated_fixture`), a code-supplied scoped state
validator, and the existing owned right session factory. The recording never
selects a process, executable or adapter callback. The envelope is bounded
to 32 KiB and eight steps. It has schema 1, a v1 left header, an independently
exported initial ready/catalog view, and for every explicitly offered action
a closed v1 accepted-to-ready event window plus an independently exported
successor view; it ends with `end: true`. Each view carries `state`,
`enabled`, `terminal` and `catalog_complete`. All steps are preflighted
before the owned session opens.

Trusted local code can use
`replay_owned_semantic_reference(engine, stream, reference_identity=..., source=...,
expected_sha256=..., godot=..., game=..., project=..., port_tree=...)` to bind
the ordinary owned Godot launcher, without loading a profile or executable
from the recording. The caller independently admits the left identity and
pin and verifies the staged game, imported project, executable and tree.
Hy uses its own `scene`/`selection` schema and pointer/session observer;
Entis uses `scene`/`modal_depth` and the command/input-filter observer. Both
start at Title, admit story successors, and retain an incomplete action
catalog. A recording from another starting scene is refused before boot.
`recorded_path_status: "pass"` means every recorded action window closed
and matched, not that the overall catalog or original matched. A closed
accepted action with a different ready payload is a `diff`; unavailable
offers on an incomplete right are unverified. Both live Godot fixture
tests include a matching and a deliberately divergent ready expectation
from an independent generated reference, not an original trace.

Trusted Entis callers can additionally select `entis_named_modal=True`
for the narrower Title/Config/Load scope. The separate typed profile
adds `modal_kind` to `scene.ready`: one of `config` or `load` on the
current settled modal, `none` on Title. The owned adapter independently
requires the active Yosuga continuation, typed receiver, the corresponding
live GetCommand poll and that frame's correct, visible authored form
at the committed projection. Kind cannot come from the triggering
choice or from modal depth. An attached but unverified modal, Save rather
than Load, or a mismatched page gets no settled window. The mode does not
infer controls where no action can be proven, nor enable timing, story, or
extended continuations. The ordinary depth-only profile is unchanged.
The generated file-backed test catches accepted Config going to Load at
the same depth. No original named-modal recording was used.

The separate opt-in Entis Story Config profile follows a positive quick-menu
offer from a settled Story wait. It requires a live typed empty `GetCommand`
poll, the unique input-ready projected `ID_CONFIG` control, matching typed
copyback from an ordinary GUI gesture, and the actual projected Config form.
Escape is offered only for that modal's observed author-bound request. Story
return requires its consumed scoped input, retirement of the Config surface,
and a freshly projected idle cycle of the same Story message. This does not
enumerate Save/Load or settings controls, infer a global Escape shortcut, or
claim original-game parity.

The additional Entis Story BGM profile offers only the two evidenced
directions to precise quarter steps on the current BGM rail. It discovers
the projected local control and consuming modal poll, then requires an
ordinary gesture, exact typed tracking copyback, a matching projected thumb
and model, and the same playback owner at its new gain before emitting
`entis.bgm_applied`. An unachievable target, disabled/duplicate control,
peek-only poll, or thumb/model-only change is not a successful setting.
Generated comparisons include real codec playback; this does not compare the
original's mixer or persist real settings.

The default bridge supports only typed `scene.ready` and `action.accepted`
events, with no timing or media tolerance. For `generated_fixture` only,
`mode="audio"` or `mode="visual"` admits a single media domain with the exact
Hy scene or Entis window schema. Each edge supplies a typed observed `media`
receipt (or null for an explicitly admitted semantic-only edge). A trusted
code-supplied `admit_media` independently admits coverage, boundary and cue;
the existing packet normalizer must reproduce the recorded media rows, and
the owned adapter must attest the same binding before dispatch. An observed
quiet/cut can differ from a complete observed cue/mix; a missing receipt,
gap, wrong boundary or unsupported domain cannot be treated as absence.
These modes compare typed presence/order, not timing or raw media.

Trusted code can instead choose `mode="visual_timing"` for an independently
admitted generated or provided native-window CPU recording. Its visual
receipt must include the scoped `clock: "entis_typed_filter_consumed_monotonic_us"`
and a verified intermediate `mixed_us` in the closed window. The trusted
admission supplies the matching basis, which the owned adapter must
independently attest before any timed action. The digest and label alone
prove neither the source nor the time basis. Each lane measures its own
elapsed microseconds from matched typed filter consumption to the first
mixed CPU composite; no absolute clock is shared. Only
`visual.transition` gets the profile's `max_delta_us`. Ready, gap, and audio
presence bits never substitute for timing evidence, and no physical
presentation, sound latency, full cadence or original parity is inferred.
The generated native-window test compares normal and deliberately held
intermediates with identical final pixels, plus an unverified revision gap.

A matching digest is not proof of the recording's origin or gameplay.
Only supplied action windows can lead the
comparison, and uncovered offers remain `recorded_offer_without_window`.
Even a fully matching recorded path does not report overall parity. Tests
use independently authored generated fixtures, not an original-game export.

An untimed semantic replay can opt in to `hy_rhythm_entry=True` in trusted
local code. The ordinary Hy Free Play selector then offers Play only for a
freshly submitted, enabled authored target bound to the selected song.
Play settles as `rhythm_ready` only after the matching release and request
start the owned track and chart, followed by their normal CPU canvas
submission. Pending Wait/curtain, failed loads and displaced selections
cannot settle. The successor is nonterminal with an incomplete catalog;
this records no hits, audio output, animation timing, or original parity.

For generated development only, the in-process Hy rhythm window can run
inside its ordinary Play return, without parking the scene thread. The
optional trusted in-process consumer does not change the existing public
rhythm flag or wire. It seeks one isolated projected chart note, including
after a long quiet lead-in, within absolute wall, chart progress, and
stall limits. Structurally overlapping notes and unregistered glyphs are
skipped before any binding; after a glyph is bound, a stale owner or
changed/judged projection can never be retargeted. A later fresh paint
must still show that exact note before the ordinary viewport key. The
receiver and matching judgment must occur inside that key's dispatch,
and the next owned Musicu CPU submission seals the hit. Glyph
registration subtracts the live horizontal scroll before evaluating its
vertical motion; ambiguous or missing frames remain unverified. The same
clock guard covers submitted post-hit frames; a rewind, stall, or no
advancing CPU sample cannot be treated as measured output. Separate fields describe clef-area changes, sampled authored background pixels,
keysound voice start and a pre-key software stereo mix prefix. The latter
two do not identify the keysound in the mix or measure physical playback.
The typed admission projects only independently observed domains, never
an unverified or contaminated packet as a difference. The generated
`test_hy_launcher.gd -- --test-owned-rhythm-window bounced` opts into the
real-clock check; `next_note` exercises long leads, overlapping and
obscured notes, progress refusal, and normally consumed stale input.
`post_hit` distinguishes a later natural miss after a completed note
trace from interference before the trace has settled. A later miss
cannot alter already rendered note poses. It invalidates full clef
attribution; a separate `animated_prefix` requires an actual neutral,
raised, and first decay pose with five consecutive submitted hit ticks
and unoccluded authored clef colors before the miss. It never certifies
the tail. Extra inputs, ambiguous commits, owner loss, and cadence gaps
still refuse the window. The ordinary launcher suite checks only
deterministic admission and limits.
No chart IDs, times, pixels, or samples leave the witness. The protected
opt-in runner can admit the same bounded scalar witness, never an
original-game or media-comparison result.

### Generated Hy natural Free Play return

The asset-free owned explorer can exercise a different `play`
window with no additional input. This generated-only scope does not park
at the proved rhythm-ready entry. It requires the exact playing chart's
terminal Musicu CPU submission, the ordinary non-aborted result
(including its score), retirement of precisely that transport request,
and the matching freshly submitted selector when the result is
delivered. Only then can the same explorer take a newly offered
selector operation. The fixture checks both immediate and authored
curtain returns. Aborts, early audio ends, owner changes, missing
result/score, or a later redraw after a stale selector do not close
the window.

This is automatic traversal over short generated charts, not a
manual wait/click action, an original comparison, story/AVG handoff
or long-song coverage. The clock stays live for at most 7.5 seconds
after Play readiness and admits at most six seconds of remaining
chart time. The existing media and public rhythm-entry lanes are
unchanged; this probe exports no score or chart data beyond the
existing semantic selector label.

### Authored Hy port title-entry window

The legacy one-shot/generated entry can use `adapters.hy_port.start_hy_authored_title_port`
as the right session factory for `explore`. Supply the prepared Godot binary
and imported project, a verified staged game directory, and the verified
project tree as `port_tree`. The separate Hy profile's right adapter is
`hy_port_title` and its fingerprint is that tree. Verification and staging
remain with the caller; this adapter downloads nothing and does not run
the original executable.

The child boots the ordinary launcher with an empty temporary save
root, parks at the real title offer, accepts one normal viewport gesture
and requires its matched release plus a current CPU submission. For
Free Play's page wipe, the terminal CPU submission must be observed
before the later input unlock. There is no prescribed Start/Free Play
order or expected destination per action. The generated Hy test exercises
both delayed production paths using generated assets through the same
entry point and factory.

Limit the profile to one title action per fresh branch and the next stable
`story_wait` or `song_select` output. These are terminal for this window,
not for the whole game. Other controls and deeper branches are not
covered. This port entry alone is not an authored pair result and reports
no pixel, sound, frame-cadence, timing or hardware equivalence.

### Opt-in authored Hy pointer session

The retained original-led title explorer uses `adapters.hy_port.start_hy_authored_pointer_port`,
which boots through the same ordinary launcher and keeps its owned child alive
for up to eight actions. It takes the same prepared project and staged game
arguments, with adapter `hy_port_pointer` and the verified tree fingerprint.
Use `report_extra_actions=True` when exploring: this scoped adapter does not
attest a complete catalog or a terminal game state.

The semantic-only profile declares `action.accepted` with `name: str` and
`scene.ready` with `scene: str, selection: str`, and no media or timing
tolerances. The selection is an active `SR01` through `SR20` identifier
in `song_select` or `none` for `title` and `story_wait`. The live port
independently offers matched title `start`/`free_play` and selector
`back`/`next`/`exit` only where the current projection supports them.
The basic pointer-only scope never dispatches selection by guessed index,
advances story, or offers song playback. Explicit continuation/rhythm
scopes below have separate receipts. Known readiness without a scoped action
remains nonterminal and incomplete, not negative availability evidence. Visual/audio/timing
profiles are refused rather than scoring unobserved media as missing.

Each receipt requires the matching viewport release, distinct ordinary
command dispatch, and current CPU submission through the later input
unlock when a wipe runs. An independent ready offer is projected before the
next action. The generated staged-game test runs four ordinary gestures,
including selector movement and return to title without reopening the
child or seeding unlocks. This is port-side qualification, not a stock
reference adapter, actual original traversal, or media parity. The v1
single-action title factory and its callers remain unchanged.

The existing **Native runtime profile** can qualify this side alone:
select `hy-sr-port-authored-smoke`, `hy_rhythm_source=cache`, and the
default-off `hy_port_continuous=true` with all other options left at their
defaults. Only the owner's dispatch on main with the existing exact Hy
cache qualifies. A miss stops rather than requesting a Drive download,
warming a cache, or falling back to the fixed smoke cases. The staged game
runs through Godot only, using the bounded shared owned-session walker
and Hy-specific scene/offer checks. After accepted action receipts, fresh
settlements and private cleanup, `HY_PORT_CONTINUOUS` reports only the
number of verified steps and the frontier; it never reports original
execution or a parity verdict. A failure releases no partial count.
Its allow-listed phase distinguishes staged identity, tree, preparation,
editor import, and DLL installation from the owned launch, boot, offer,
dispatch, settled state, and close. Dispatch and settlement refusals from
the child require the matching nonce, step, EOF, and owned nonzero exit;
an unclassified action response stays at `port_response`.

In that same exact-cache Hy continuous mode, `hy_port_rhythm_entry=true`
(or local CLI `--owned-rhythm-entry`) requests the untimed, eight-action
rhythm diagnostic. It prefers Play only when freshly offered; otherwise
the same least-exercised offer walker chooses. After normal Play readiness
one owned next-note window runs continuously before the pipe can park.
Only this Play reply has a raised deadline (65 + 18 seconds), with no
change to startup, other actions, and close. Public `rhythm_ready:true`
and the separate `rhythm_window` appear only after strict validation and
private cleanup. The window has finite output labels or a finite refusal,
never raw evidence, chart IDs, or input keys. A known refusal or unverified
note motion reports independent readiness and a finite reason but exits 2.
A missing, malformed, timed-out, or unclosed reply reports no verified
prefix. Readiness leaves the catalog incomplete and neither receipt says
anything about the original or parity. Do not combine this option with
acceptance timing, extended continuation, or an Entis profile.

The continuous launcher starts with a fresh save directory allocated by
Python, not the user's profile. Normal authored dialogue can write its
read ledger when the game stops. After the owned child exits, the parent
checks the single installation directory and accepts only regular owned
read-ledger or system-save files, never links, reparse points, or unknown
entries. It reports no steps unless the temporary tree and copied DLL
have been removed. Failure labels distinguish launcher shutdown
(`port_game_close`), terminal pipe/exit (`port_child_exit`), host process
release (`port_process_cleanup`), unexpected saves (`port_save_scope`),
and private temporary/DLL removal (`port_temp_cleanup`, `port_codec_cleanup`).
No validated single Python result is `public_receipt`. The workflow's
own cleanup failure replaces the entire result with `private_cleanup`.
Neither stage prints exception text, file paths, raw child logs, or media.
The default fixed smoke keeps its existing behavior.

### Opt-in authored Entis input session

`adapters.entis_port.start_entis_authored_input_port` uses the same trusted local
subprocess transport, with the independent `entis_port_input` adapter and the
verified tree fingerprint. This factory uses the ordinary launcher and
keeps the owned Godot child alive for up to eight actions. It does not replace
the title-only pinned Entis driver or require its game-specific return
addresses. Both use disposable saves and refuse patched sessions.

Declare `action.accepted` with `name: str` and `scene.ready` with
`scene: str, modal_depth: int`, without timing tolerances or media. The
owner classes are `title` (depth zero) and `front_modal` (the count of
attached native modal scopes). This only compares the observed kind of
input owner and scope nesting, not equal form content or per-game scenes.
Available actions are read from the current projection, restricted to
`config` and `continue` on Title, and `cancel_request` only on a front modal
whose exact authored filter accepts Escape. The reported catalog is
incomplete, never terminal. Use `report_extra_actions=True` when exploring.
A consumed action with no independently settled successor remains
unverified. A cancel request can open another modal instead of closing one.

The generated disk-only fixture goes through normal CSX, resource and
input XML loading and exercises both Title branches, a return to Title,
and a cancel request that opens a nested modal. This qualifies the owned
player path, not the stock game, media, timing, or parity.

For a local owned-only diagnostic with the pinned source already available,
run `python3 tools/runtime_compare/compare_entis_owned.py PINNED_ZIP GODOT EMPTY_RUN_DIR --route port_title --port-continuous`
(include the verified `--windows-codec` on Windows). The continuous option
requires the exact existing archive instead of a loose game directory. The
existing stager verifies the archive and includes `system/input.xml` along
with the other pinned members; no data is fetched and no stock executable
is run. The older staged-game command and hosted `entis-yosuga-port-title`
default still take one action.

On the canonical owner's `main`, the same hosted profile accepts
`entis_config_source=cache` and the default-off `entis_port_continuous=true`;
leave every other input at its default. It restores the existing exact
encrypted cache, with no Drive fallback, then passes the authenticated ZIP
directly to that diagnostic. Only the bounded `ENTIS_PORT_CONTINUOUS` receipt
is emitted after private cleanup. A green job means the right-only receipt
closed; `original` and `comparison` remain `not_run`.

The probe samples at most eight actions from fresh live offers, preferring
less-exercised offers rather than a prescribed route. Every counted step
must pass its exact accepted-action and settled owner checks. After a clean
child exit and stage removal, it reports only the step count, maximum
observed modal depth and an explicitly incomplete frontier. An unverified
receipt or cleanup emits no certified prefix. An observed right response
still exits 3 with both `status` and `original` set to `not_run`; it is not an
original-led run, a unique route count or a parity verdict.

### Optional deeper owned story pass

For either exact-cache continuous profile above, opt in to
`owned_extended_continuation=true` (locally: `--owned-extended-continuation`)
to walk up to sixteen admitted actions instead of eight. Leave
`owned_acceptance_timing` off: that separate title/modal timing lane
retains its eight-action contract, and Hy still verifies its individual
dialogue timing receipts in the deeper story lane.

The active offer still chooses each action, with the same signed-in owner
dispatch and exact-cache requirements, engine-owned input and settlement
receipts, normal child close and private cleanup. The extended child has
a 240-second wall deadline in addition to the existing per-reply and
wire limits; timeout yields no observed prefix. The verifier accepts a
count only within the requested limit, and `action_limit` requires
reaching that exact limit. A deeper run does not expand the original-led
explorer's depth or authorize any original execution.

### Optional owned-action duration

For local diagnostics, add `--owned-acceptance-timing` to either
`run_hy_port_authored_smoke.py --continuous-pointer` or
`compare_entis_owned.py --route port_title --port-continuous`, with the
same required paths and existing exact-game checks. The flag does not
change the tested actions or the hosted defaults. Trusted local Python
callers can opt in via `acceptance_timing=True` on the corresponding
factory and read `port.acceptance_timings` only after the owned context
exits successfully, including process, save-scope and temporary cleanup.

On the canonical owner's `main` dispatch, `owned_acceptance_timing=true`
can accompany either existing continuous exact-cache profile above, with
all other inputs left at their specified defaults. It never enables its
own game mode. The public continuous receipt adds only the validated
`acceptance_timing` array and its fixed engine-specific `timing_boundary`
after private cleanup. A malformed or partial result, cache miss, or
failed cleanup publishes no timing.

The local right-only receipt adds `right.acceptance_timing`: one entry per
verified action, in action order. Each entry names the action and reports
`observed` with a positive integer `duration_us` (at most 60,000,000), or
`unobserved` if either timing boundary is missing or the interval is
unresolvable/out of bounds. Unsettled actions and incomplete sessions
do not produce a certified receipt. No raw clock, pixels, or PCM leave
the owned player.

The Hy span starts at the matched viewport release and ends when the
fresh CPU submission and next input owner satisfy the existing settle
checks. Entis starts at the matching typed command/filter consumption
and ends at the independently revalidated native-window projection
and owner. Each span uses only that child's monotonic clock; it is not
host round-trip time, GPU presentation, or handset latency. These are
different engine-specific boundaries, not comparable clocks. Ordered
traces retain the same two semantic rows at `t_us=0`. No timing thresholds
or original-side/parity verdict are implied.

The timed Hy diagnostic can additionally report `start_phases` for the
matched Start into `story_wait`, with exactly the same release and ready
anchors as `duration_us`. It records offsets to accepted dispatch, first
non-title CPU submission, and first AVG CPU submission; none is a visible
pixel or scanout guarantee, and CPU submission may precede the dispatch
acknowledgement. The eight named phases credit elapsed wall time only
between adjacent delivered process callbacks with the same observed phase.
Zero means no credited interval, not proof of phase absence. Cross-phase,
skipped and unknown intervals plus unobserved endpoints are unattributed:
the wall entries and unattributed span sum to the accepted duration.
The maximum callback gap is not CPU usage. A separate nullable synchronous
Wait preparation interval may overlap those spans; never add it to that
partition. When phase proof is inadequate, `start_phases.status` is
`unobserved`. No new workflow mode or original-side claim; Entis timing is unchanged.
The phase extension follows the same private
close, save-scope, temporary and codec cleanup checks as existing timing.

### Continuous Hy story successor

The existing protected **untimed** Hy continuous diagnostic can also follow one
owned AVG dialogue advance repeatedly, up to the same eight-action limit.
The offer comes from the current fully revealed text window, actual background
hit test, delivered CPU projection and true VM click-wait generation. The
normal input route consumes AVG on mouse-down, not release: exactly one
matching wait-consumed event and a balanced mouse-up are required. Reveal
completion alone is not acceptance. The next wait must be newer, with newly
emitted nonempty text and a corresponding complete CPU submission; identical
text at a repeated script location or normal same-VM scene reload is allowed.
A blank, stale, unsupported or incomplete successor is not permission to
advance again. No extra render pass. A nonzero bounded
`verified_story_advances` scalar may be published only after the existing
child, save and temporary cleanup. The timed title/song diagnostic retains
its former release boundary and never enables AVG advances. This is real
owned port continuity; neither original equivalence, glyph pixel parity,
handset latency nor ambient-media equality is inferred.

For an actual verified AVG advance the untimed-title diagnostic additionally
publishes a separate `dialogue_timing` array, one bounded sample per verified
advance, only after the owned close and save cleanup. Offsets use the
ordinary viewport down immediately before dispatch: true wait consume,
first nonempty dialogue emission, first fresh CPU submission carrying
newly revealed text state, and strict ready. The append prefix, emitted
text and CPU projection are checked locally and never leave the child.
A missing or replaced first submission is explicitly unobserved rather than
crediting a later redraw. If the player has no other performance probe,
the same owned action also attaches the existing optional native runtime
callbacks. The nested scalar `detail` distinguishes input return, first
logical text reveal, configured reveal interval (units per cell; nominal
rate 3000 units/s), pre-text synchronous voice calls/returned streams and
their wall time, first fresh frame composition and texture-update call.
An unavailable detail leaves the independently proven basic timing intact.
The `pre_text_wait` subreceipt partitions actual consume-to-authored-text
wall time into lower bounds for consecutive equal-phase script timer,
panel transition, and stage transition callbacks, plus unattributed time.
Skipped deliveries and phase boundaries do not acquire a cause merely from
elapsed time. These wall times may overlap other detail fields; do not sum
them or infer GPU time, glyph ink, audible output, handset latency or
original parity. Title timing and mobile
probe behavior remain unchanged.

### Continuous Entis Start successor

The protected untimed Entis continuous diagnostic can discover the real
projected `ID_START` title command. The normal typed WndSpriteCmd receiver,
same owned CSX window, actual committed input idle in the current
AdvScreen/MessageFrame and a fresh complete native message projection
must agree; a later ordinary frame revalidates that projection. A single
observed `verified_new_game:1` can be reported after cleanup. No stock executable
is launched, and no PC, text, or raw capture is exported. The independently
observed story wait may offer a single ordinary advance when the actual
idle poll's Window or InputFilter receiver has a mapped, unambiguous
keyboard source. The next wait is accepted only when that same receiver
consumes the new edge, a real OutputMessage produces a new paint revision,
and a distinct settled message wait in the same scenario is projected.
Repeated identical text is permitted. No mapped source, missing new
message output or lost projection never becomes a verified advance. The
optional closed-only `story_frontier` is a finite diagnostic reason (for
example, unbound window filter, missing/ambiguous keyboard mapping or an
unobserved idle poll). It is not a semantic event or a complete catalog;
it is validated against the final observed view and withheld on invalid
close or private cleanup failure. Neither this traversal nor the timed
modal diagnostic asserts a complete catalog,
original parity, GPU scanout or device latency.

## Authored checkpoint: Entis/Yosuga

[`entis_yosuga_title_r1.json`](profiles/entis_yosuga_title_r1.json) binds
the original executable and the exact Godot tree used for the first
authored checkpoint. It is not a synthetic example and does not set
a timing tolerance. The [native Windows run](https://github.com/SMlc666/urgal/actions/runs/50071956350)
reported one title event while observing the original game process. The
headless Godot run on the same original resource build reported one title
event through the opt-in engine hook. Both traces had a terminal record.
Running this comparator over those two semantic traces produced:

```json
{"counts":{"compared":1,"expected":1,"left":1,"right":1},"first":null,"profile":"entis_yosuga_title_r1","status":"pass"}
```

The result covers readiness at the title, not frame output, audio, timing,
route completion, or a real non-title control. Use paths to your private
traces with `compare.py`; do not put original resources in the repository.
When deliberately testing a new port build, bind a copy of the profile's
right-side fingerprint to that verified build tree. Do not copy a
fingerprint from an unverified trace.

The separate `entis-yosuga-config` manual Windows profile runs generated
codec smoke before fetching the owned resource fixture, then compares
Title → Config within one Windows job. Each side sends a single ordinary
click only at its authored title checkpoint. The port locates the enabled
projected Config control by ID and passes a press/release through the viewport;
its VM, not the driver, attests Config readiness. A pass covers the two
logical checkpoints, not pixel parity, audio, timing, or Start Game. The
existing `entis-yosuga` title profile and original-only probes remain separate.

The [cached Config run](https://github.com/SMlc666/urgal/actions/runs/50223972879)
verified an exact encrypted cache hit on Windows, authenticated and unpacked
the owned archive, and compared 2 of 2 logical events from the original and
the port in the same job. That run did not contact Drive. Cache restoration
and source verification are separate from codec startup and comparison:
a cache hit by itself does not prove either game started. A run needs
`ENTIS_CACHE=AUTHENTICATED`, `ENTIS_SOURCE=VERIFIED`, and a successful Config
comparison. The encrypted cache can be evicted. Select `cache` to restore
only; an exact miss stops before launching the pair and does not contact
Drive. Use the separate `warm-cache` option to explicitly seed from the
approved source. This result does not cover operating a setting or
returning to the title.

Current title capture uses the same inline driver as the other
native Entis routes (the [Native runtime profile CI](../../.github/workflows/native-runtime-profile.yml)
title lane). The previous title-only hardware-breakpoint recorder and its
backend-specific tests are archived in Git; see the
[historical probe disposition](../../docs/CI.md#historical-tool-disposition).
The old title receipt remains evidence for the recorded run and method,
not pixel/audio or gameplay coverage.

### Same-run Windows evidence

| Entis route | Verified scope |
| --- | --- |
| [Title → Config → ESC → Title](https://github.com/SMlc666/urgal/actions/runs/50230652685) | 3/3 logical checkpoints |
| [Title → normal Start → `00_Z000`](https://github.com/SMlc666/urgal/actions/runs/50253246973) | 2/2; scene entry only, not the first dialogue |
| [Title → Continue → Load menu](https://github.com/SMlc666/urgal/actions/runs/50258763837) | 2/2; no slot loaded |
| [First dialogue wait](https://github.com/SMlc666/urgal/actions/runs/50708160863/job/156472447548) | **0/3 checkpoints compared.** Original Start and result flush were observed. Its first matching latch had a nonempty text-input descriptor but zero glyph entries. Godot reached an independent logical wait and its same-owner CPU text layer contained ink. The original sample did not establish the first page's identity, visible text, or readiness. |

These use the existing encrypted cache and verify the original archive.
Only logical events are scored. The first-page CPU result is port-only;
it is not a comparison, a composited screen, or an appearance-time
measurement. An empty original latch is not a confirmed gameplay
mismatch or evidence that the authored calls did not execute. [Source and failure boundaries](ENTIS_NATIVE_ANCHOR.md)
separate script submission, the text pipeline, and advance readiness.

## Authored checkpoint: Hy/Symphonic Rain Free Play

The [Hy rhythm profiles](HY_RHYTHM_PORT.md) first compared the authored SR01
note's natural timeout across separate original and port takes.
Two later same-run timeouts ([first](https://github.com/SMlc666/urgal/actions/runs/50606883382/job/156154153433),
[repeat](https://github.com/SMlc666/urgal/actions/runs/50612931891/job/156175120545))
recorded score 0 on both sides. The original's unrecognized or out-of-aperture
samples and the port's short tail cannot establish the note's disappearance
or a matched stationary trace.

The [stock first-L observation](https://github.com/SMlc666/urgal/actions/runs/50664298072)
observed an original buffered L-down joined to the scoped GREAT +35. This
observation-only route does not certify that it was the specific host-submitted
press. [Offline comparison of that run's sealed traces](https://github.com/SMlc666/urgal/actions/runs/50667091202)
observed excursion and return on both sides, with overlapping observation
brackets for first change and return. Exact displacement remained
incomparable because the samples did not align. This is an optical diagnostic,
not a verified keyed pair or a full rhythm, physical display, or audible
output comparison. A separate port control removes only the drawing offset:
it still scores, but the first submitted CPU glyph remains stationary.
The [generated clef return regression](https://github.com/SMlc666/urgal/pull/510)
checks full GREAT/BAD recovery in port CPU submissions separately from note
bounce; it does not establish a native clef trajectory.

The [authored Hy port smoke](https://github.com/SMlc666/urgal/actions/runs/50277014523)
tests hover/click audio, room animation, dialogue panel close/reopen, and
skip/release behavior on the port. The [authored Auto test](https://github.com/SMlc666/urgal/pull/451)
distinguishes CPU texture submissions under regular and coalesced
logical ticks. These are not evidence of native-original rendering,
physical output, timing parity, or Android performance.

## Scoped Hy desktop and Android checks

The [cache-only NoSync Escape pair](https://github.com/SMlc666/urgal/actions/runs/50693807403)
observed the story panel's first row 25–42 ms after the verified Escape
delivery on the port, versus 49–66 ms on the original; stable-row intervals
overlapped. Both had dense
samples and neither showed a sampled repeat spanning 75 ms. This is one
instrumented desktop transition, not physical display cadence or absence
of stalls on other devices. The same run's five opening landmarks do not
measure the true first glyph or settle C10 phase timing. Generated port
controls distinguish the [Wait fade and first Stage submission](https://github.com/SMlc666/urgal/pull/514)
and [blank, first-glyph, full-line, and wait-marker texture submissions](https://github.com/SMlc666/urgal/pull/519).
They do not measure the authored opening's original final frame.

The [Japanese desktop letter continuation](https://github.com/SMlc666/urgal/actions/runs/49730745988)
observed down-to-first-ink at 214–229 ms on the original and 164–180 ms on
the port. It does not reproduce or diagnose the reported Android Simplified
Chinese delay. The [separate Android diagnostic](https://github.com/SMlc666/urgal/pull/508)
separates input and logical glyph timing from synchronous voice/CPU
submission work, without proving pixels on a phone or a performance fix.

The [generated Option Return control](https://github.com/SMlc666/urgal/pull/509)
rejects starting the wipe clock before preparation and submitting the target
prematurely. It does not settle the original/port onset or input-unlock timing.

The [Album and story return regression](https://github.com/SMlc666/urgal/pull/529)
checks the port's actual input-to-CPU-texture path through release, the
Loading heartbeat, the first Noise wipe frame, and the terminal frame.
The [Ctrl suspend fix](https://github.com/SMlc666/urgal/pull/530) clears a
lost hold without changing the Skip latch or unread policy. The
[mobile rhythm suspend fix](https://github.com/SMlc666/urgal/pull/531)
preserves the same track and observes one GREAT (+35) on a fresh touch
after resume. These are port-side software checks, not original or handset
parity.

### What still needs a run

- **Hy Free Play first L:** Qualify input attribution on the same runner image
  before repeating the original chart. Require a host press joined to actual
  original input consumption and judgment-relative frames at equivalent output
  boundaries. A score and visible bounce alone cannot identify the input.
- **Hy opening and title return:** On the same authored route, observe the
  original and port at equivalent completed frame boundaries. Separate actual
  input release, the last outgoing frame, the first change, and the settled
  frame; use a first-glyph witness for the opening. Window capture is only a
  cross-check if final composition disagrees.
- **Entis first dialogue:** Identify the same output owner at authored output
  entry, normal return, and the wait. Compare glyph/ink only after both sides
  identify the page; an empty original latch alone is still unverified.
- **Android letter continuation:** Run the [compatible-text diagnostic](../../docs/HY_ANDROID_PERF_PROBE.md)
  on a handset at the same Simplified Chinese letter wait. Separate accepted
  input, voice loading, logical reveal, and CPU submission. Measure visible
  ink separately before claiming on-screen delay.

In [#51](https://github.com/SMlc666/urgal/issues/51), keep comparisons,
port-only control tests, and unverified outcomes separate. An automatic
comparison is not a finished end-to-end route just because one checkpoint
or the cache step succeeds.

## Map engine observations to game checkpoints

An optional state's mapping is scoped to one side of a game profile. In
the profile's state_maps, a side declares its source event types under
sources. Its rules name a source event, where conditions on scalar fields,
the normalized event to emit, and which values to copy or set. For example,
the same VM dispatch observer can report two authored waits. Changing
the tested wait only changes the profile's predicate and route, not
the original process hook. A malformed source row or overlapping rules
fails explicitly instead of choosing an arbitrary match.

The adapter calls normalize_state with its typed source row. The output
is the same existing normalized event and the comparator still accepts
only normalized traces. The mapping never refers to a native function,
address, file path or command, and never accesses the original process.
The bounded original observer belongs to the fixed engine/build adapter;
the selection and comparison belong to the independently authored game
profile. An entirely new signal family, such as audio commands, may still
require one additional shared observer on that engine.

### Native Hy control exploration

The existing `hy-sr-title-explore` Windows owner/main dispatch now uses the same shared `explore` interface for live Hy native controls and the retained Godot Album/selector/session catalog. The live catalog selects canonical raw control identities by default for the exact verified Hy private Release source; the prior exact-cache invocation retains its legacy reference-reader diagnostic. No Drive fallback; other title/census and measurement profiles retain their existing source restrictions. The ordinary dispatch uses an eight-edge, depth-three shared explorer budget, not a fixed route. The same owner/main private Release lane may set the existing `owned_extended_continuation=true` switch to explore up to 64 edges and eight levels with fair parent breadth and a 20-minute exploration start budget inside the existing 55-minute job. Its default and earlier exact-cache Godot-only continuation mode are unchanged. All remaining routes stay explicit in the frontier; no selected game control or additional capture workflow is introduced. The Hy-specific projector recognizes only currently attached typed front forms and independent state fields. Candidate IDs derive from the live native tree and published field bindings, not fixed coordinates or a chosen menu route. Each callback lease is current-generation only, requires fresh native hit and observed ordinary release/click, and closes on a fresh independently projected successor. Unpaired resolved field IDs remain explicitly unsupported on the frontier, while live buttons with unresolved or ambiguous native bindings are not individually enumerated yet; the catalog remains incomplete. Quit and external ranking are never automatically activated. An unknown successor is not a pass. The ordinary lane compares semantic action and state only; the existing private-Release expanded opt-in additionally compares independent Config values/gestures and START-only UI/BGM evidence. Physical host attribution, wider media/timing and complete catalog parity remain unverified.


The explicit independent `--control-identities-audio` scope uses the same
raw DFM identity / semantic manual WAIT explorer and owned input session. It compares only the existing `hy.audio.started` rows in the
common UI system-cue and numbered BGM-track START families, not all audio.
The native exact-build source and its ordinary action closure are in
[HY_AUDIO_TRANSPORT_WIRE.md](HY_AUDIO_TRANSPORT_WIRE.md). Generated tests
use independent symbolic native expectations and actual Godot raw field
or WAIT actions, detect missing/extra system cue and missing numeric
BGM START on a generated manual WAIT, and report unknown source families
as unverified only after the action closes. This domain can be combined
with `--control-drags`; independently observed Config or audio differences
remain differences despite the other domain being unknown. Invalid
owner/consume/successor receipts still refuse. The default owner/main
dispatch remains semantic-only; its existing private-Release expanded
opt-in selects Config values/gestures and START-only audio together. No physical output, timing, STOP,
current BGM state, text, frame/transition or complete game parity is
inferred from this START domain.

### Actual Siglus paired semantic run

The existing owner/main-only **Verify private encrypted Release bundle** workflow
accepts explicit `siglus_paired_run` (mutually exclusive with direct-original,
port-only and metadata-only modes). It reuses the normal production Windows build
and the verified private installation. The existing owned Windows Job gates one
paired worker before either player starts. The two real players receive separate
writable local copies of the same authenticated baseline, including on replay;
never share a mutable install or saves. Both independent copies finish before
either process launches. The normal factories start concurrently, then qualify
their native-ready state independently even when the peer cannot qualify.
`both_owned_live=1` means simultaneous owned-process liveness was separately
verified, not that either scope, media, or action was admitted. An unavailable
peer leaves the comparison `not_run`, with the other observed scope preserved;
there is no input or guessed comparison session. `compare.explore` chooses each action from
the fresh original catalog; the normal authored right adapter independently
consumes the matching native action and submits a fresh CPU frame. Semantic-only
projection does not align unrelated render layers or audio. Reports contain only
finite initial scope/categories, bounded native-only last-closed-session observations,
existing factory progress categories (even if native admission fails) and action-window counts, with
`visual=not_run audio=not_run`; incomplete catalogs remain `semantic=not_run`.
`closed` counts only sealed comparable windows, not an unsupported or ambiguous
action. Copies and both processes are retired before results are admitted; no
private member bytes, configuration contents, audio or images are exported.
