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

Raw observed timestamp deltas are always preserved. Visual timing differences
are resolved only when the last/first-observed change brackets are disjoint
on the same semantic anchor and the sampled difference clears the 1 ms
reporting floor, also used for native input→judgment. A one-microsecond shift
in observation time is not by itself a visual timing regression.
Brackets show sampling uncertainty, not exact display submit time.

Exit 0: no structural or resolved timing difference observed. Exit 1: a
structural or measured timing difference. Exit 2: invalid or inconclusive
visual evidence; the report still separates any independently verified
score. There is no whole-game parity result.
