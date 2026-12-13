# Sampled transition pairs (advisory)

Use this standalone comparator to check whether a profiled visual feature was
sampled on both runs and expose unknown evidence. It is not a native clock,
an input-delivery probe, a capture driver, or an extra acceptance-matrix row.
Synthetic runs verify the comparator and do not add real coverage.

    python3 tools/sr_runtime_observer/transition_pair.py \
      --profile /private/contract.json --profile-sha256 <independently-reviewed-profile-sha256> \
      --original /private/native/manifest.json --port /private/port/manifest.json \
      --route-capture /private/route.json --route-capture-sha256 <reviewed-route-sha256>

Keep the profile, manifests and all captures outside Git. Use independently
recorded runs at the same aligned window size. Archive the review provenance
for the profile, canonical builds, capture processes and gesture separately.
The comparator checks hashes/inodes and role metadata; it cannot authenticate
a fabricated producer, timestamps or pixels. The only accepted producer labels
are `synthetic-fixture` for synthetic records and `unattested-window-replay`
for declared sampled-window replays. The latter reports `evidence=unattested`,
not live provenance. Every result has `coverage_credit=NONE`,
`provenance=UNATTESTED` and `matrix=NOT_RUN`; none can grant native credits.
If captures are missing or uncorroborated, do not claim real parity.

A contract object has kind sr-transition-profile-v1 and:

- identity: profile_id, source_id, control_id, gesture (e.g. left-release),
  destination_id; matching the discovery inventory keys.
- evidence: synthetic or sampled-window; builds: map original and port to
  distinct pinned 40/64-hex IDs (binary/revision as appropriate).
- size: [width,height]; regions: names to half-open [left,top,right,bottom]
  aligned RGB areas, which can include the whole frame. Record why anything
  important is outside these ROIs; this version has no implicit font/cursor mask.
- source, destination: separate arrays of independent evidence-derived
  palette coverage predicates. A predicate is
  [roi,[red,green,blue],channel_tolerance,min_permille,max_permille]; all
  predicates must hold. Use distinct source and destination landmarks. These
  are not learned from the candidate frames and are not a global MAE threshold.
- phase_regions: the named regions whose changing decoded bytes witness visual
  progression. interior_required: true for a sampled transition, false only
  when comparing explicitly profiled cuts or endpoints. transients: named
  lists of the same predicates (e.g. loading lettering, dim region, two-color
  dither occupancy, hover glyph); empty is valid and does not assert features.
  Numbers in a native enum, disassembly or effect title alone are not visual
  witnesses. Set gap_ms to the independently reviewed maximum capture
  uncertainty, not an engine timing tolerance.
- Optional `spatial` maps a named transient to a reviewed two-color witness:
  `roi`, two `colors`, `tolerance`, `tiles` [columns, rows],
  `min_per_color_permille` in every tile, and `min_neighbor_changes_permille`
  across four-connected horizontal/vertical neighbors. Both colors must
  alternate locally and occupy coarse regions; equal global palette counts
  alone do not witness spatial distribution. There is no built-in native
  dither threshold: calibrate against genuine captures and document the
  contract; thresholds in test fixtures are synthetic only. Without a spatial
  rule, palette occupancy is not evidence of spatial topology.
- Optional `order` lists pairs [first_feature, second_feature] whose sustained
  onsets must be strictly ordered in both roles. Overlapping onset intervals
  yield unresolved evidence, not an inferred order.
- Optional `mode: excursion` explicitly allows identical visual landmarks at
  both ends. It requires the same semantic state, identical source/destination
  predicates, native departure in the declared phase ROI, one contiguous
  excursion and two observed baseline samples on return. A still run on the
  port only counts as a sampled discrepancy given sufficient coverage of the
  native excursion window. Positive, already sustained witnesses with valid
  returns do not need identical end times or artificial capture padding. Default `transition` keeps distinct visual
  endpoints and monotonic phases.
- Required for sampled-window replays: `binding` with fixture_sha256 and
  source_assets, a map from original/port to independently reviewed 64-hex
  digests. Pin the route recording on the CLI as above. A paired observed
  outcome must bind the fixture, all five identity fields, role binary,
  source asset, distinct role input-event digests and raw frame manifest
  bytes. For an explicit excursion only, matching same-state identities with
  the original effect observed and the port explicitly observed to be a no-op
  may also be compared. A missing observation or a port deviation that
  contradicts the no-op recording blocks comparison. This cross-reference
  is consistency, not a live recorder signature.
  Synthetic standalone tests may omit binding or exercise it explicitly.

Each role has a separate directory with one sr-transition-run-v1 manifest and
a PNG per row. Required manifest fields: kind, role, identity, build, evidence,
run_id (distinct 32 lowercase hex), producer, gesture_observed (must be true),
command_bracket_ms ([0, positive end], command enqueue/flush, **not** delivery)
and frames. Each row has file (simple PNG basename), start_ms, stop_ms and
sha256 (raw bytes). With a binding, the manifest also needs its role
source_asset_sha256 and event_sha256 (the exact gesture event/bracket artifact's
digest, preserved alongside the recording by the collector). Times use a single per-run monotonic timebase relative to
the command start, can be negative, and must be ordered/nonoverlapping.
Cross-command frames do not prove either side of the input. Input timer,
visible sample, and physical scanout are different boundaries.

A verified source before the command and stable destination after it require
two samples each. A reviewed interior requires at least two different
decoded phase-ROI presentations, not the same still copied to three filenames.
Endpoint uncertainty includes neighboring capture intervals and the command
bracket. The classifier matches admissible phases in order per run, not frame
index or total native duration. Routes with reversals or ambiguous landmarks
need a more specific contract; they do not pass by dropping an interval.

A caller may add `sample_schedule_ms` only in a synthetic profile. It maps
both `original` and `port` to predetermined `[start_ms, stop_ms]` windows,
pinned via the existing profile SHA-256 and compared with the manifests
without inspecting their file numbering. Derive it from the fixture's plan,
not the records that arrived. Missing or extra scheduled windows block the
sampled verdict and remain distinct from a recorded negative pixel. The
report preserves observed presence and describes schedule completeness
per role. Unscheduled comparisons say `UNDECLARED`, not complete.

A named feature requires repeated, consecutive reference samples.
The output separates presence from sustained evidence. Lower spans use
the first sampled stop to the last sampled start; upper spans include
neighboring nonmatching/endpoint uncertainty and the largest possible
hidden interval. A one-frame hit is presence only. Sustained evidence
requires bounded adjacency within both positive runs. On the reference,
the local possible hole must be shorter than the positive bracket; on the
port, both the bracket and its local holes must permit the same reference
lower span. Dropping a middle capture may leave presence observed without
supporting a sustained feature. First sampled onset intervals can indicate
a disjoint earlier/later witness relative to command-bracket start, not
that an event was missing or timing matched. Onset reporting for the
supporting sampled episodes uses the same episodes as span reporting.
If a preceding sparse episode is not the one supporting the span, the
first-episode comparison is unresolved. Episodes are observed clusters,
not proof corresponding original and port event identities.
Where the port's
longest possible witnessed or hidden span is shorter than an observed
reference lower bound it can be reported as a sampled discrepancy;
ambiguous coverage remains ENVIRONMENT_BLOCKED. These sample bounds
are not measured animation durations or a claim of timing equality.

Indistinguishable decoded **reviewed ROI** bytes in nonendpoint frames
across roles block this unsigned comparator, even after reencoding or
modifying a pixel outside the reviewed areas. Legitimate identical
intermediates also need independent provenance; identical stable endpoints
are specifically not an alias claim and alone confer no parity. This guard
cannot detect every fabricated producer or modified/masked copy.

Exit 0 is advisory PASS, 1 is a sampled feature discrepancy after a valid
reference witness, 2 means evidence blocked. Scripts must read
`verdict_basis=SAMPLED_EVIDENCE_ONLY`. Both planned and legacy v1 results
always state `continuity_credit=NONE` and `timing_credit=NONE`, including
when the declared sampling schedule is complete. Neither completeness nor
a positive bracket certifies presentation between sampled records. A feature observed in both is not
full pixel/motion parity. No role reuses the other role's source artifacts.
The acceptance matrix is always NOT_RUN by this standalone tool and its
existing twelve rows are unaffected.

## Coverage accounting

The comparator does not enumerate the route universe. For the companion
discovery inventory, count each distinct identity and documented prerequisite
or variant (fresh/unlocked, display preset, input mode, etc.), including
paths the runner cannot currently execute. Keep independently measured pairs,
untested rows, blocked rows, and rows proved unreachable under their stated
prerequisites separate. Absence of a capture is not evidence of unreachability.
Keep the authority for each declaration explicit: static discovery is not
runtime evidence, replay is not capture provenance, and a synthetic fixture
does not change any native coverage count. Reuse the schema over the finite
inventory instead of treating a handpicked set of screens as the denominator.
