# SR01 first-L final-frame trace

The same small transport works for the pinned Hy original and the Godot port.
The caller must already identify the first chart row and prove that the sample
belongs to that producer's final game canvas. A Godot software submit is not
proof of physical display scanout. Neither a native row value nor a changing
staff rectangle identifies the intended note. Only emit `note_dy` when the
profile-local visual matcher independently identified the glyph, in signed
logical-client pixels relative to its baseline lane.

JSONL starts with this header (use `godot` for the other side):

```json
{"schema":1,"profile":"hy_sr01_first_l","source":"original","surface":"final_game_canvas","clock":"monotonic_us"}
```

Records in producer timestamp order:

- `{"kind":"frame","seq":0,"t_us":130000,"note_dy":0}`: zero-based
  frame sequence starts at 0 and advances once per independently observed
  frame. Do not renumber across a dropped frame; the gap matters. Omit
  `note_dy` when unmatched. Zero means a matched note at baseline, not absence.
- `{"kind":"anchor","name":"input_received","t_us":131000,"action_id":"first_l"}`:
  ordinary input was received, not merely requested. Omitted for the intentional
  no-note control.
- `{"kind":"anchor","name":"judgment","t_us":140000,"action_id":"first_l","score_delta":35}`:
  independent native/engine score receipt belongs to the same chart row.
- `{"kind":"anchor","name":"window_end","t_us":361000,"action_id":"first_l"}`:
  end of actually observed producer window, neither a fabricated deadline nor
  a host receipt-arrival clock.
- `{"kind":"gap","t_us":160000}`: producer explicitly could not account for
  the interval. Visual comparison is inconclusive.

A one-line JSON packet with the header fields and a `records` array can be
used instead. An optional `HY_COMPOSITE_TRACE=` prefix is accepted for that
packet; pass the trace packet only, not mixed runner logs.

```sh
python3 tools/runtime_compare/compare_hy_first_l_frames.py original.jsonl godot.trace
```

Clocks are independent. Comparison subtracts each producer's own semantic
anchor; it never shifts animation to align the first change, interpolates
missing frames, or imposes Godot's displacement steps on the original.
Report both input→judgment and judgment→visible change; a positive
excursion and return require uninterrupted note matches through a fresh
sample following recovery. An unmatched tail is explicitly reported and
does not erase that prefix, nor is motion inferred in the unmatched tail.
The absence claim
`observed_flat` describes only recognized samples: it requires follow-up
through 175 ms after judgment, no unrecognized sample in the analyzed window,
and at most 50 ms between observations including the end. These are evidence
budgets, not parity tolerances or proof against unseen short transients.
Natural score 0 can be recorded even with a shorter visual window, without
asserting that the animation was flat. A no-input score receipt by itself
does not prove that a missing key event was not dropped by its producer.

For the owner-only keyed **observation**, the generated Windows x86
marked-pair phase control
motivates a separate clock relation: a fresh buffered pair can precede
the WinMM empty-poll reading while both edges share a measured coarse
GetTickCount bucket. The new advisory requires the existing independently
verified clean poll sequence, exact consumed down copy, release and closing
drain, plus stable original coarse samples and the full host submission's
before/after coarse readings equal to the empty bucket. Both DI edge times
must equal that exact bucket; the consuming poll must follow the host return
within the unchanged QPC and native scope checks. This does not identify a
specific sender: a different event could share that bucket. Report
`coarse_bucket_unattributed` with `host_attributed=false` only from a
closed original worker. Both ordinary and coarse clock observations require
natural EOF, the receipt-unverified terminal phase, normal observational
exit 2 and a validated same-layer packet to report observed flat/bounce.
A closed hit with an unavailable or contradictory packet remains motion
unverified. The strict key receipt and timing gates are unchanged.

Raw observed timestamp deltas are always preserved. Visual timing differences
are resolved only when the last/first-observed change brackets are disjoint
on the same semantic anchor and the sampled difference clears the 1 ms
reporting floor, also used for native input→judgment. A one-microsecond shift
in observation time is not by itself a visual timing regression.
Brackets show sampling uncertainty, not exact display submit time.
The owner-only sealed keyed reader additionally reports `timing_bounds_us`
when both sealed, validated gap-free +35 traces have verified excursion and
return. Independent closure is established by the producing run's observation
contract, not retroactively by reading its packet. `anchor: judgment` names
the local origin; each side's
`first_change` and `return` are `[after, at_or_before]` bounds in microseconds,
limited to the one-second diagnostic range. No absolute timestamps, note
samples or media are returned. Differences between return and first-change
bounds constrain excursion duration separately from an onset phase shift.
These bounds add no strict request receipt or parity claim.

The retained paired observation may also report `hit_phase_observation`:
original delivered logical tick bucket (0–3 or 4_plus) and actual same-row
post-Perform draw state (1–5), read only at the already verified Frame
callback; original `row_paint` remains unverified. Godot may report elapsed
visual-tick credit in microseconds (0–33333) only from the actual same-row
+35 commit whose first retained CPU submission has matching, unambiguous
row layout and visible 16-pixel displacement without an intervening tick.
These diagnostics remain optional, scoped to independently closed bounce
observations. They do not equate tick clocks or prove a native row-to-paint
join, and they change neither judgments nor animation.

The original observed-only keyed trial can additionally retain
`original_perform_tail` in the existing motion observation. It records
the verified hit Perform (ordinal 0, exact delivered EDX, state 0 to the
actual post-Perform state), then complete follow-up Performs for the same
worker, typed unit, chart, tag and row until the existing canvas window
closes. Each `frames` pair is a handoff sequence number and the ordered
list of completed `[ordinal, delivered_ticks, state_before, state_after]`
since its preceding handoff; a handoff may follow zero or several
updates. The sealed original packet includes the corresponding optional
`perform_tail` list on each post-judgment frame. Invalid role, identity,
uncompleted update, missing verified handoff, gap, discontinuity or
overflow (64 Performs including the hit) makes the optional chain
unavailable; ordinary optical capture and terminal receipt are unchanged.
The terminal input, score, poll and judgment observers stay closed. This
records delivered ticks and actual row-state reads, **not** proof of tick
consumption, corresponding row paint, animation rate or parity.

The same observed-only original packet may additionally carry a sparse
`row_paint: [perform_ordinal, pre_decrement_draw_state]` on a frame.
This candidate is emitted only after an exact native count-clear,
completed row/slot list, both full target stem and letter blits into the
same owned scratch, and complete successful dirty-copy coverage of
that target in the existing handoff. See HY_RHYTHM_WIRE.md for ABI
and refusal details. It must name the last completed Perform in this
handoff, with the expected pre-decrement state (5 on the hit, then the
previous native row-state), verified state transition, and a matching
independent full-glyph/stem optical displacement. The host strips
unmatched or malformed candidates rather than removing the independent
optics or otherwise valid Perform tail. A forged sealed candidate is
refused. A successful candidate is not an assertion that every frame
was qualified, or that both input edges were the same physical event.

The existing `original_perform_tail` keeps `row_paint: unverified`
when no candidates qualify; otherwise it reports `verified_frames`
and sparse `paint_frames` rows
`[handoff_seq, perform_ordinal, draw_state, judgment_relative_us,
cumulative_delivered_ticks_before_perform]`. No raw geometry, absolute
time, pointers or pixels are exported. This is a same-original-process
paint attribution, not proof of cross-engine timing or actual physical
presentation. In particular, the first *observed* baseline-composed
frame need not be the first physical baseline. Existing motion and
strict comparison status are untouched. A complete actual stock witness
and corresponding Godot paint intervals remain required to close #688. The earlier actual run 51937995332 observed
34 completed native Performs with state 5→4→3→2→1: positive EDX=1
at ordinals 1, 6, 12 and 17 decrement the row; three later positive
deliveries (22, 28, 33) clamp at 1. The two actual optical return
brackets overlap in that run, unlike the prior observed later Godot
return. No native row paint had been linked then. Godot's 20 Hz
`musicu_anim_tick` updates the lamp counter only; production CPU
submission is outside that branch. The actual generated strict
trajectory still submits all five 16/12/8/4/0 poses through the
normal player at one logical tick per delivery. No animation-rate
correction is justified by these independent samples.

When first change and return do not resolve a difference, equal ordered
displacement changes still need a timing check at the interior phases.
Two qualified traces can traverse the same steps but hold an intermediate
position for different lengths of time. Compare their matched interior
change brackets after each side's own judgment, with the same disjoint
bracket and 1 ms floor. The result reports `intermediate_displacement_phase`
without turning unequal samplers or repeated samples of unchanged content
into stutter. It needs no exact common instant for this bracketed timing
claim; an aligned displacement discrepancy still needs common samples.
Capture holes and unobserved intervals remain unverified.

A difference between the sampled shapes (including motion versus flat) is
a resolved displacement difference only if qualified samples disagree at
an exact shared elapsed time after judgment. Different sampling cadences
can otherwise explain the mismatch; the per-side peak and changes are
reported, but the sampler neither interpolates nor assumes an unseen
shape. This limits what an unaligned pair can conclude, without weakening
the separately bracketed timing comparison.

Exit 0: no resolved difference observed within a qualified visual window.
An unobserved tail or two scored-but-flat traces cannot produce exit 0.
A completed excursion prefix remains in the report; an aligned discrepancy
already observed in that prefix can still produce exit 1. Exit 1 is a
resolved difference. Exit 2 is invalid or inconclusive visual evidence; the
report still separates any independently verified score. There is no
whole-game parity result.
