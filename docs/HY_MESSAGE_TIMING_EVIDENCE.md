# Symphonic Rain message panel, reveal and timing

Reference SR.exe `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.

## Typewriter and Config

- `427549` obtains the script speed S; positive S gives `floor(30000/S)`
  interval units. Leading CP932 `81 79` gives zero.
- `4361F6..436224` uses the raw `UserTextSpeed` percentage P as an interval multiplier.
  Protection bypasses this: use the authored interval. Unprotected zero P or
  zero authored interval draws immediately, otherwise use
  `max(1, floor(authored_interval * P / 100))`.
- `4317AC..4317BD` adds 100 units per 30 Hz logical update; `431528` uses
  integer quotients to advance the paint range. Config P=100, script S=100
  is nominally 10 printed cells/s, not the port's previous 160 codepoints/s.
  The same S at P=50 is nominally 20 cells/s. No hardware timing claim.
- `447A70/447A94` store +1 on left and -1 on right in the 0..100 range.
  `447AC8/447AFE` store `100 - track_projection`; paired knob rendering
  projects the same inverse back onto the track.

The port keeps its existing fractional progress/checkpoint contract, not an
assertion of native glyph widths, all CP932/control-character behavior, or
displayed first-glyph times. It samples the effective interval when the text
is appended; previously saved in-progress slots still derive their interval
from saved VM speed/protection and current Config. Raw numeric Config values
are not rewritten by this change. Previous port-generated choices and
imported SR.ini share the same Config key, so old-user intent cannot be
reliably inferred or automatically remapped; the corrected slider may now
appear at the other side for the same stored value.

An actual mouse advance requests the reveal without consuming the next
explicit `0x49`; release is inert. Another gesture can advance. Protective
dispatch ignores the reveal input, and a pending choice is selected only by an
enabled row, not by a general background click. The new synthetic test covers
these, equal elapsed time at known factors, zero and the bracket exception.

## Separate native follow-ups

- Manual MesLook: TSubWinUnit DFM `OnClick` -> `431BB8`, registration
  `43496D -> 431170` hands off to `4377F8 -> 4373FC` with the native
  overlay capability gate. Established MesWin hide uses `4312E4` state 3
  and restore `431214` state 2, countdown initialized to 5. Background and
  frame draw paths `4317CC / 43198C` crop around the vertical center using
  the half-height × countdown/5 terms of those states; text/buttons do
  not appear on the in-flight crop. Check native dispatch/shortcut/modal
  ownership and other hideable panels before replacing the port's instant
  manual flag; do not reuse the separate NovelWin tone effect.
- MesAuto DFM: seven atlas blocks, one focus, three selected, one Down,
  one disabled, `AnimeWait=3`, `batRoundtrip`. Generic native `4DC184`
  increments one subcount per animation callback. Port currently advances
  once at a 0.05-second threshold, with early exits on several dispatcher
  phases. This is a difference to measure; not evidence by itself that it
  causes visible stutter. Confirm activation/frame sequence with equal-time
  raw input capture before treating this as a display-clock fix.


The native constructor sets the raw delay percentage to 100 at `406A41`. An
absent INI key keeps it (`406EE3`); invalid and out-of-range input also use 100 (`406EE5`, `406F01`). The
native token parser (`5234C4 -> 52A3CC`) rejects trailing nonnumeric suffixes
and also accepts unsigned hexadecimal `$`, `x`, and `0x` prefixes. The Adventure Standard Settings
button independently asks for 100 at `447A36`. Existing in-range profile
values, including values written by older ports, are kept verbatim. There is
no reliable marker distinguishing old port choices from native imports, so
these are not reinterpreted, reversed, or rewritten on load.

## Settled MesText repaints (port only)

A weather, clock or wait animation may request another AVG frame while the
same complete message is waiting for input. After painting the panel and
before painting the wait icon, reuse just the last MesText result when the
font instance, full message, bounds and **all** underlying RGBA8 bytes match.
Both glyph passes are clipped there and blend against the destination; a
transparent overlay would change the shadow and antialiasing. A 520×92 box
retains two 191,360-byte pixel buffers. Reveal, NovelText and transient
atlas misses keep their normal rendering/retry paths.

The asset-free `test_hy_reveal_dirty.gd` compares fresh and reused frame
bytes, counts glyph visits and checks that the wait sprite still animates.
This is a CPU work reduction, not a change in the animation clock or proof
of device frame pacing.
