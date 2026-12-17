# C10: decomposing Start-to-first-wait timing

This is an observer-only, private sample reducer. It is **not wired** into
#51 acceptance and sends no input, reads no original game files, and writes
no captures. The existing Start / loading / rain / letter / pause gate and
receipt are unchanged. These traces cannot establish animation parity,
audio output, Android, or input-to-display scanout.

## Why split

The historical #93 approved Xvfb observer (100 ms sampling) reported
port minus original, in milliseconds:

| Run | Rain plus HUD | Bright letter | Visible first pause |
| --- | ---: | ---: | ---: |
| 1 | −200 | −300 | −400 |
| 2 | −200 | −300 | −400 |
| 3 | −200 | −200 | −500 |

The third real pause interval was approximately −596..−393 ms: it
straddles the old 500 ms threshold. Keep the old result as reported but
do not use it as a guarantee about the underlying event. The historical
“rain” requires both bright HUD boxes, and the half-lit letter “reveal”
includes empty and partially printed frames. Generated controls insert
three otherwise identical moving sky frames before the calendar and
delay the first known ink cell without changing the legacy result.

See the *Hosted AVG waits and NovelWin opening*, *A01 opening ownership
and natural NovelWin completion*, and *Cold A01 calendar geometry at
supervisor handoff* sections of the engine evidence dossier. The original
Wait departure snapshots the prepared AVG panel tree after its first
dispatch (420979 → 41F908 → 4DB168), whereas current Start departure
uses a black target explicitly. That is an ownership mismatch, **not**
proof that the original's initial pixels are nonblack or that the port
should change this target. The existing Wait-exit observer intentionally
models a dark body during fading; on its own it cannot establish the
native snapshot content. Previous patches already separated Stage
terminal paint from VM unlock, preserved authored 5,000/3,000 ms timers
and held-zero behavior, and implemented NovelWin panel and dispatch
boundaries. Do not add a fixed delay to improve the aggregate.

## Reducer and no-credit cases

* `rain_body`: first sample with matching grayscale scene art against
  its own subsequently HUD-qualified rain image, independent of the HUD,
  with ordered bounded samples and an adjacent distributed motion witness.
  It is not “any early rain pixel.” A partly blended or unmatched frame
  immediately before the first match is inconclusive, not a negative.
* `rain_hud`: original rain/HUD optical predicate. With a qualified
  body-only preceding sample, the calendar can now be separated from rain.
* `letter_bright`: existing full-bright letter optical fit, independent of ink.
* `first_ink_cell`: optional. An authored/independently calibrated first
  cell rectangle and that role's own dim blank and settled text templates
  must be available. Require an adjacent dim blank, two adjacent
  first-cell-only positive crops matching settled white strokes, no new
  later-cell strokes and stable controls. Do not guess a rectangle from
  the brighter paper, cursor, old book, or a changed pixel elsewhere.
* `visible_pause`: existing optical text plus book criterion and stable
  cohort. It is separate from typed A01 PC134, which requires the native
  wait bracket (or a same-role port state witness) before claiming VM wait.

Call `observe` with one fresh, owned role's read intervals in one
monotonic domain relative to that role's Start release. A future launcher
must verify the receiver/application scope without perforating the
capture and supply that fact upstream, not infer it here from the images.
The legacy post-grab manifest stamp cannot be promoted to a real
acquisition bracket. Acquisitions may last at most 35 ms, and the two
bracket samples must fit within 130 ms. Unknowns, dropped frames, read
overlap, and missing positive controls yield no credit. Brackets are
rounded outward and are not estimates of exact first-onset timestamps.
Measure each phase within a role first; then subtract paired role
intervals, preserving bounds. A threshold crossed by an interval is
indeterminate.

## Next evidence (no runtime edit implied)

1. In a fresh matched NoSync pair, use an independently verified single
   Start release and one owned 640×480 viewport per role. Start with
   a shadow reducer; preserve the old verdict. Do not enable CFG audio or
   publish raw frames. Capture windows should cover Wait departure, rain
   and HUD, letter at full brightness, dim blank, first cell, and book.
2. For the supervisor hypothesis, add a separate private source/draw
   probe: bracket the authored first Stage wait and the pre-/post-active
   AVG delivery while comparing fixed body/control apertures before and
   after Wait header decay. Stable body contribution before the first
   eligible AVG Stage delivery would falsify the port's black-target
   assumption. Dark BODY alone with missing binding is inconclusive.
   The held-zero timer/natural reveal chronology requires independent
   awaited PCs and the live controller count, not a save snapshot kind
   alone. The existing PC134 visual calibration and later-letter PC250
   reader do not supply these early typed brackets.
3. For text, record dim-blank versus first cell under normal, identical
   script and raw text-speed settings. If rain/HUD and paper/dim match but
   first ink moves, investigate Novel visibility/paint pacing. If first
   ink matches but wait does not, investigate terminal text → click wait
   and marker rather than altering the first-glyph delay. If both roles
   have only phase transitions that cannot be bracketed at this cadence,
   retain unobserved instead of claiming that a missing phase is a game
   defect. Repeat at least three independent pairs before evaluating
   the residual lead; tiny differences inside acquisition bounds are
   indeterminate. Report fixed labels/intervals only.

Generated control:
`python -m unittest test_opening_c10_phase test_opening_pair test_opening_preroll`
from this observer directory, without game data.
