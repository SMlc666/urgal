# Native-led screen and gesture coverage (experimental)

This planner is independent of the 12 acceptance-matrix rows. It walks a
bounded menu/modal graph using role-specific checkpoint and control observations,
and reports where the original and port do not show the same **structure**. It
does not send input, start Wine, infer provenance, or score visual transitions.
The swappable adapter is currently a replay reader. Wire a real, private
window adapter and a phase verifier before making any live coverage claims.

    python3 -B sr_route_discovery.py private-route-run.json --max-probes 256
    python3 -B -m unittest test_sr_route_discovery

Exit 0 means a coverage report was produced, even if it contains discrepancies or
unvisited actions. An unreadable, ambiguous or invalid recording is exit 2.
There is no exit-0 visual parity conclusion: report verdict COVERAGE_ONLY, visual
parity NOT_RUN. The capture kind is a declaration, not authentication:
reports always give provenance UNATTESTED and coverage_credit NONE.
No original binary, save, sample image, addresses or credentials
are needed or included by this tool.

## Record and discover

One JSON document contains version 1, kind synthetic or recorded, and profiles.
Each profile contains profile_id, fixture_sha256, settings (e.g. fps preset,
transition-effects option or locale), preconditions (slugs, e.g. fresh/no-saves
or a known numbered save), and runs.original and optionally runs.port. Keep
empty, previously unlocked and seeded-save profiles separate, even if visibly
both show Title. A new profile never inherits observations from another.

Each run has run_id, binary_sha256 (same role binaries are rejected),
calibration_sha256 (null explicitly blocks that role), seed state ID, sources
and observations. Supply source_asset_sha256 when using the transition
manifest binding. Sources keyed by semantic
state ID each contain controls, each with control_id, gestures, origin (dfm,
observed or fixture), and optional logical rect [x,y,width,height] within
640×480. Semantic IDs include relevant modal/page/locked/app state, not raw frame
hashes. Bounds must come from the role's own calibrated logical viewport,
including effective atlas sizes, not blindly copied from the port or from an
unscaled screenshot; a declaration only makes a control an exploration
candidate. Context such as a blocked modal or disabled control must not
silently be treated as an enabled action.

An observations row keys source_id, control_id, gesture and status. OBSERVED
requires a captured destination_id and a distinct evidence_sha256 for the raw
gesture-capture manifest. When joining a transition pair, hash its exact raw
manifest bytes in this field and set event_sha256 to the digest of its distinct
role gesture event/bracket artifact. The unsigned planner does not authenticate
the original events; retain them separately with collector provenance.
For a same-state outcome it also requires an explicit
same_state_effect true/false from the observer (e.g. a hover paint, or a
verified stable no-op). NOT_RUN and ENVIRONMENT_BLOCKED rows require a reason
slug and cannot carry a destination/effect. Distinct IDs/digests prevent
accidental aliasing but are not signatures; the collector must bind role,
window/build, actual input brackets, calibrated pre/post states and enough
observed samples. Missing counterpart media is not an observed no-op or an
inferred omission. Do not insert synthetic rows into recorded profiles.

The deterministic frontier starts from each calibrated seed. It expands the
union of controls at reached semantic sources, not the catalog of unvisited
states. A newly observed destination with new controls is explored when
reached. A missing observation gives a shortest established route plan to
re-establish the source on that role, including the independently observed
intermediate destinations. The adapter never asks its peer to click at the
native rectangle. Cycles are stopped by deduplication; each profile has bounded probes and a 512-edge report cap. The report includes
observed and known-unvisited sources, queued/unvisited and omitted actions.
This is a new-edge accounting tool, not a denominator for the whole game.

* NATIVE_ONLY / PORT_ONLY: both roles witnessed the gesture, but exactly one
  produced any semantic state change or verified same-state effect.
* DESTINATION_MISMATCH: both changed but arrived at different semantic states.
* MATCHED_STRUCTURE: same structural outcome; this does not certify the same
  mask, opacity, animation, tail, pixel colors, audio or timing.
* NOT_RUN / ENVIRONMENT_BLOCKED: incomplete recording, missing original/port
  frontier, exhausted budget, missing calibration, or blocked gesture. Never
  report that case as an omission or as parity.

The comparator handoff uses the exact five identity fields profile_id,
source_id, control_id, gesture, destination_id from one fully captured role
outcome; paired structural identity must agree before asking the separate
phase checker to compare transients. An explicit same-state excursion can
also match an observed native effect and independently observed port no-op
with the same five fields; missing or mismatched observations are not paired.
A recorded join additionally
pins this complete input, the fixture, both role binaries and source asset
digests, both role input-event digests and the raw manifests. This is not
independent live attestation. The six initial gesture classes are
hover, move-away, left-down, left-release, right-release and escape.
The live adapter owns gesture implementation (a normal release probe may
include ordered motion/down/up, but cannot issue release against an unverified
source/modal or act on a personal display).

## Live wiring, not yet run

Implement collector on the existing private-window/capture guards, using DFM
and existing static callbacks as seed affordances and a screenshot/state
observer to discover dynamic controls. Before each attempt restore the recorded
shortest path using ordinary gestures and verify actual source, settings,
geometry and independent role IDs. Resolve each new control on each role,
including how to record an explicitly observed no-effect location safely.
Record hold/cancel/release brackets and bounded first-change/transition/destination
frames if there is an effect; delegate transient visual evidence to the separate
phase lane. No autosubmit/unsafe network panels or personal-profile actions.
Enable pairs on authorized fixed-width test profiles and reuse assets/prepared
environment with disk caps; raw material never enters Git.

Synthetic tests exercise two newly discovered native misses (same-page
hover and an unseen state-changing tab), an observed port-only affordance,
unreachable actions, no capture vs real inactivity, missing calibration,
false aliases, budget limits and separation between clean/seeded fixtures.
The extra tabs are deliberately imaginary fixture behaviors, **not** claims
about Album buttons in the real game.
