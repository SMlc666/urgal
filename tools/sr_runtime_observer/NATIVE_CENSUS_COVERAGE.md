# Native static census coverage (advisory)

This data-only inventory lists 52 grouped menu/modal families audited for the
pinned original. It contains no game files, native symbol names/addresses,
DFM geometry, script opcodes, scripts, screenshots, saves or private paths.
It categorizes declared routes and reports what has not been tried. It is
not a runtime pilot, a complete story graph, a completeness denominator, or
a replacement for the current acceptance matrix. Canonical v1 validates
the exact canonical roster digest and expected original image. An alternate
roster is rejected without official counts or pair output, even when its
case pins and graph agree. To review an alternate roster's shape, do not
pass it off as this pinned census.

    python3 tools/sr_runtime_observer/sr_native_census_coverage.py \
      tools/sr_runtime_observer/NATIVE_CENSUS_ROSTER.json
    python3 -B -m unittest discover -s tools/sr_runtime_observer \
      -p test_sr_native_census_coverage.py

With private independent #51 route records and an independently reviewed set
of case anchors, optionally add --graph CAPTURE.json --pins PINS.json
[--max-probes 256]. These are optional local inputs; never commit either one.
The normal report is CENSUS_ONLY with native_live=0, matrix=NOT_RUN,
coverage_credit=NONE and denominator_complete=false. It gives no way to
mint live credit by declaring a graph recorded, supplying screenshots,
passing a producer name or claiming an image was native. Supplying a graph and
pins cannot reduce the separate native-unverified count: all 15 seeded
variants still lack verified native runtime evidence. The legacy
unpaired_or_unverified_actions count describes only advisory pairing,
not the remaining native coverage.

## Exactly what gets counted

- **52 family groups:** 32 declared local, 10 declared conditional, 5 partial
  static, 3 known native routes with a port gap, 1 hidden in the initial
  reviewed state and 1 network-blocked. These are declarations, not 52
  exposed buttons, proven runtime paths, or obligations to execute a network
  path. A static hidden or network node cannot create a runnable binding.
- **Binding inventory:** 234 principal authored input bindings were classified,
  out of 897 total authored event bindings. Those include many passive hooks
  and are not added to route or coverage counts. This JSON does not include
  the original binding rows or infer what was not publicly enumerated.
- **15 seeded action variants across 12 families:** registry aliases we can
  map to the bounded graph; the other 40 groups are explicitly unexpanded.
  The variants do not enumerate each state/flag/mouse/keyboard case.
  There are 44 declared condition slots in 31 groups, but all 52 groups
  have an open condition set. No cleared graph can imply that every flag or
  alternative was mapped, tried, or covered.
- **Independent selector namespaces:** 15 kernel, 30 supervisor and 29
  scene-stage static entries, with permitted sparse family associations.
  The same number in two namespaces is not the same effect. Unassociated
  selectors/other direct rules are not erased, counted as exercised or
  mapped to an unrelated numeric alias. No timing, mask shape or presentation
  is claimed even if a route ends on both expected screens.

## Review pins before joining

Pins schema sr-native-census-case-pins-v1 requires census_sha256 (SHA-256 of
the sorted compact canonical roster JSON) and a cases array. Each sealed
case references family_id and variant_id, profile_id, fixture_sha256,
condition_tags and role_pins. role_pins contains original and port, each
with binary_sha256, source_asset_sha256, calibration_sha256,
evidence_sha256 and event_sha256. In this v1 join the original role's
binary_sha256 must equal the roster's exact native_image_sha256; coordinated
foreign graph and case pins are rejected. Port pins are separate. A prepared
build-manifest digest is not a native image digest and cannot replace it.
Before using a capture format that separates image and build hashes, define
an explicit versioned adapter exposing the actual native image field; the
existing graph's legacy field cannot silently attest a digest it does not
record. Bind only independently reviewed role capsules; this tool checks
declared identities and prevents an evidence/event
digest from being reused across roles or seeded cases, including an alias
in a separate, unbound input graph profile. It does not open
the original media, authenticate the producer, prove that a supplied digest
came from an independent observer, or pass a phase from a screenshot.

A declared variant's known preconditions must be present; an unknown
condition tag or other profile/corpus/build/source/calibration is not an
eligible bound pair. Tags must be unique. Reject mutually exclusive pairs
for the Title side selector, empty versus seeded saves, Album pages one
versus two, and aborted versus finished performance. A tag does not prove
an actual state: preconditions that need fixture, state, authorization, or
outcome evidence stay NOT_RUN, even when the capture and pins agree on their
labels. This includes additional context labels such as clean-profile.

Of the 44 condition slots, two require the exact declared integer fps 30,
five require an explicit normalized effects setting, and 37 are not
configuration slots. Matching native/port authored settings must be
normalized by a suitable producer rather than guessed from case labels or
legacy enum/string values. For example the original SimpleDisplay=OFF or
port effect_mode=0 denotes Normal effects; neither may stand in for the
normalized bool in a capture.

There is a narrow opt-in **declaration** contract for the seeded Option
settings case. The graph profile's settings must contain exactly these
typed entries:

    {"condition_contract": "sr-census-declared-option-settings-v1",
     "fps": 30, "effects_enabled": true}

Use an independently reviewed case pin with an optional condition_profile
object containing schema=sr-census-declared-option-settings-v1, graph_kind
(equal to the graph's synthetic or recorded declaration), and settings_sha256.
The latter is the sorted compact canonical JSON SHA-256 of this projection
(the helper declared_settings_digest implements it):

* schema (same contract string), graph_kind, profile_id, fixture_sha256;
* condition_tags (the profile's sorted preconditions without duplicates);
* settings (the exact mapping above).

An absent setting or unrecognized producer contract does not bind. An
explicit incompatible type/value, a stale pin, unexpected setting fields or
a relabeled graph conflicts with the required declaration. Neither the
projection digest nor the normalized values prove how settings were
acquired, authenticate per-role configuration, or authorize native
coverage. No live producer is included. Only the two seeded Option cases
can currently meet these configuration-only prerequisites; all other
seeded variants need separate fixture/state evidence before binding.

Observatory key and native target must match the declared variant; a
structurally different port target is an advisory difference, not an
acceptance claim. An expected action not tried, absent peer or exhausted
budget remains NOT_RUN/NOT_TRIED. Actual visual validation
must use the independent phase comparator on paired, legitimately captured
route evidence. A real unverified legacy bundle with missing fixture/event
identities cannot be re-labeled as bound. Synthetic tests show the pairing
and negative cases; SYNTHETIC_BOUND denotes logical metadata reconciliation.
A matching graph merely labeled recorded is DECLARED_RECORDED_UNVERIFIED
even with correct original identity. archive_confirmed_pairs is always zero
because this tool does not verify archive acquisition. No caller label or
digest can expand the claimed live denominator or change an acceptance gate.

## Reading the V01 evidence ledger

The axes in `evidence_ledger` overlap; do not add them or mix their units.
`static` reports canonical families and seeded variants. Only the latter are
the unit of the other fields. `condition_bound_declarations` counts variants
with two pinned role events and supported declared settings, including an
advisory target mismatch. It is not a measurement of the real settings.
`synthetic_structure` separates matching from different synthetic outcomes;
`recorded_unverified` counts eligible recorded claims, never verified
pairs. Neither includes target mismatches classified as ADVISORY.
No v1 record attests acquisition. Thus `native` always has zero observed,
compared, matched and different, and all 15 seeded variants not run. The
other 40 unexpanded families do not silently become 40 individual tests.

The census accepts only documented graph fields. Roles are keyed by the
runs map, settings and preconditions belong to the profile, and no nested
field can independently override them. A repeated run ID across profiles
is ambiguous even with new event hashes. These restrictions apply only to
this reconciler, not to exploratory graph discovery.
