# Native SR01 first manual L: offline reconciliation

`opening_native_first_l_offline.py` accepts **generated** receipts and
independent images. It cannot open a process, read live memory, install
breakpoints, send an input, dispatch a job, or attest that a receipt came
from the original. It deliberately returns `offline_fixture_consistent`
rather than a native pass. The earlier protected first-note job stopped
before pressing L. Real original first-hit coverage remains **NOT_RUN**.

## Pinned source and identity

- The verified SR01 Free Play `Song.pak` chart decodes to 252 parsed rows.
  The first is row **0**, not the first playable row after ignored
  lyric records: there are zero preceding records. Its authored
  coordinate is 869395; native Normal projects raw O to lane 6 (L).
  Row 1 at 888294 projects I to lane 5 (K), used as a neighboring identity
  and no-collateral-judgment check. The binary and decoded chart are
  separately pinned; original bytes are neither written by the checker
  nor stored in this repo. `43C295` stores the row clock;
  `43C358..43C36A` handles lyrics;
  `43C4E3..43C50F` supplies the normal key projection;
  `43C6BA..43C6C3` zeros draw state, advances count, and advances 28 bytes.
- `421DC8..421DEA` resolves the Musicu object from the global indirection
  at `5DC750` and registers callback `43E6C4` with it as the receiver.
  `43E7AA..43E7BA` dispatches unit byte `+0x135`. Perform is 3
  (`43E93E` sets it), and `43E9C3` calls the judge from its Perform
  branch. Admit only stock Normal (`+0x224=0`), manual
  (`+0x225=0`), and the independently verified fresh Free Play role.
  A rank/phase check or role token alone does not prove that the
  original reached the identical chart.
- `44155C` tests the buffered DirectInput low-byte down bit;
  `441561..44157A` reads the scan code and native table
  `57DC7C[0x26]` gives lane 6 (neighbors 5 and 7);
  `4415A4..4415CD` checks rank and calls `44183C`. The optional
  immediate key-state edge path `44161A..44162A` is different and
  **not accepted** by this diagnostic. Which path the protected original
  actually uses has not been observed.
- At the buffered call boundary, lane tables `+0x1C14+6*4`
  and `+0x1C8C+6*4` identify exact candidate index 0 and its tier.
  `441385..4413A6` uses the previous cursor from `+0xBF0`
  and current outer update local `[ebp-0x30]`; for offsets at or
  behind the previous cursor it adds **one**, otherwise it uses the
  distance to the current cursor, or zero when crossed.
  `441460..441487` compares inclusive 1764/7056/14112.
  The outer local is **not** the stale previous-cursor field and
  cannot be reconstructed from a screen pixel or scheduler timestamp.
- `44183C..44189F` resolves the table entry and writes row
  `+0x18=5`. GOOD/GREAT call independent score/gauge functions;
  `44115F` increments score `+0x2018`.
  A fresh score/gauge/streak of 0/20/0 becomes 8/20/0 or 35/21/1.
  `441983` clears the **tier** back to -1; `44198E` is the
  normalized post-consume stop, before the outer callback updates
  previous cursor at `44181C`. Neither a row later found in draw
  state 1 nor elapsed cursor motion proves a manual judgment.

## What an eventual live observer would have to verify

A new scoped observer, separate from X RECORD transport, would need to
authenticate the exact module, process, thread, owned window and
same supervisor-to-unit-to-chart identity across the cleaned Title →
Windmill → settled SR01 selector → PLAY → Perform route. Its in-process
or instruction-boundary trace would have to bind one eligible L down/up
to the buffered dispatch boundary at `4415CD` and the **same**
`44183C` invocation through `44198E`, checking the pinned PCs/call
frame and both relevant cursor values. Those volatile table and stack
fields cannot be reconstructed by parallel polling of process memory
while the callback continues, by a later screenshot, or by observing
the painted score. A future reader must also demonstrate that its
capture/instrumentation does not make input or the native playback
unrepresentative. No such reader, timing calibration, breakpoint
transport, or native acquisition is supplied here.

The prior real optical entry proves a moving L entering the right edge,
not a valid input opportunity. The separately authored first-hit optical
analyzer can verify its approach at the judgment line. Its sampled bin
is only an interval of rendered chart cursor; it does not predict the
callback cursor or establish key delivery. Nearest-cursor math belongs
to the native receipt, not X or host time. All timestamp limits here
are conservative **fixture admission bounds**, not measured timings or
instructions for automated scheduling. Any wrong or ambiguous stage,
uncorrelated key, repeated key, overlapping capture, or replaced role
fails closed.

The combined result reports native award consistency and optical
visibility **separately**. Native award plus scored note unobserved,
native award plus flat motion, and native award plus a visible ordered
bounce are three different outcomes. A correct motion sequence without
the native receipt or the matching independent score pixels is not
proof. A later positive score cannot be credited to an earlier optical
bounce observed before the modeled native commit.

## Local validation

```sh
python3 -B -m unittest discover -s tools/sr_runtime_observer \
  -p 'test_opening_native_first_l_offline.py'
```

The source-pin checks were exercised with the verified executable and the
decoded SR01 chart in disposable private storage, and one-byte changes
were refused. Tests combine generated native receipts and separate
generated optics. The preceding passive observer's original-resource
port-only Window test is still separate evidence; no original process
or native key was used. Neither the score procedure nor the current
native-frame-rate and audio paths are tested generically by this probe.

The generated Godot rhythm playback suite also checks the port-side
callback on SR01 coordinates in an invented O/I/L chart and a controlled
mix head, with no original files. A modeled Window key traverses
`KogadoHyMainPlayer._input → HyFormInput.route → tick(0.0) →
handle_musicu_key`. The test-only listener observes entry and return of
the same request and controller; judgment reads the dispatch-time
`_judgment_start`/current interval. It checks 0→35 and 0→8 on the first
projected L, distinguishes a 35-point neighboring K, and follows the
same row's modeled logical draw offsets. Release/echo, a wrong key,
and a late event cannot supply a first-L commit.

This is a CPU-side port fixture, not a physical input receipt, native
judge call, scanout, or cross-end score/bounce result. Neither the port
test nor the generated C callback reader supplies the independent
owned X RECORD packet and same real native call-frame receipt still
needed by the potential live route.
