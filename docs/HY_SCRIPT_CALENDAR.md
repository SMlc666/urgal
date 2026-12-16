# Script-owned date and time in SR01

The AVG clock is authored story state. It is not the rendering, scheduler,
audio or real clock. In Symphonic Rain's pinned native program:

- TEXT enters 42613C and stages the shaped source string. When the panel
  actually commits a segment, 427530 appends that segment; 427549–4275E8
  uses floor(CP932 byte count / 2) times floor(30000 / script speed).
  A zero script speed or segment starting with CP932 8179 is instant.
  This calculation does not use the user's visible TEXT-speed setting,
  fast-skip delivery or whether the renderer painted a frame.
- 424FC0 removes single-byte formatting whitespace; 405E58 bounds the
  staged byte buffer without splitting a CP932 pair. 427324 handles
  literal backslash-n / backslash-p in the staged string. They contribute
  no cells, and the length of each non-instant segment rounds separately.
- TIMER at 42628C adds its signed millisecond operand at 4262A3, before
  436944 parks the game's independent timer. Delay expiration, loading
  and skipping that pause never add it again.
- 405708 holds fractional minutes at snapshot +0x94C; signed carries
  at 60000 update the native hour/minute and date. Absolute TIME (0x72,
  426988 → 4057F8) clears that fraction and validates hour/minute
  independently. For example, the authored dl10 start HHMM=9030
  inherits the hour but sets minute 30. DATE does not clear the
  fraction; relative days
  and minutes use their own existing operations and retain the fraction
  unless capped.
- The four previously unused bytes of each Script/Scene entry are
  packed limit MMDD/HHMM at +0x10/+0x12 (424296–4242D3).
  The live snapshot stores that optional cap at +0x954–0x957. A zero
  month disables it; 4052F8 compares dates in November–October order.
  Crossing the cap clamps the calendar and clears the fraction.

The port retains timing units derived from each original loaded string
alongside its script image. A translated display string is not fed back
into timing, and changing a decoded row does not change its authored
cost. A deferred Novel prompt keeps the one-shot charge until its text
commits; resuming the already committed reveal or waiting for input does
not charge again. Native SR10 and Urgal portable saves use the proven
native fields for remainder and limit, not a new companion schema.
Legacy zero/default metadata is accepted; old saves do not retrospectively
recover time that earlier builds never credited.

The static clock does not yet model native dynamic percent substitutions
from 424FC0 (variable/register/string substitutions); those rows do not
take credit from an invented translated length. Internal native segment
presentation remains distinct from the ledger: the current port charges
the combined authored segment cost when its dialogue append commits.

## Reproduction

The asset-free suite includes `test_hy_script_calendar.gd`; its negative
controls cover substitute translated length, non-commands at the CP932
trail byte, premature/doubled Novel charge, fast timer skip, exact cap
and year edges, and saving/reloading an already committed reveal.

The opt-in authored fixture `test_hy_script_calendar_live.gd` hashes the
installed original archive, presses Start and advances through ordinary
Player inputs from A01 to an untouched PC1162. Its separate count from
the authored CP932 strings and TIMER operands is 560 × 500 + 515 × 150 +
17,500 = 374,750 ms. The expected display is 11/27 18:06 with 14,750 ms
carried into the next minute. It uses software Godot frames with Dummy
audio; this does not verify native display delivery or device latency.
