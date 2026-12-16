# Music Action lyrics: Normal, Hi-Quality, Off

This setting is independent of Music Action Animation. The Windows
reference here is SR.exe SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
These are static instruction findings and software port regressions, not
native/GDI pixel equality or Android frame-time measurements.

## Source landmarks

- `447FC0 / 447FD8 / 447FF0 → 44735C` writes Normal=1, High=2, Off=0.
  Shared Musicu entry `421C85 → 438668` stores the value at +0x226.
  `441385..4413DC` looks for the current delivery over the preceding
  and current chart cursors; an eligible lyric row calls `4404B8` from
  `441412..44144E`. Off returns at `4404EB..44050F`; it does not change
  chart progression, judging, or the selected audio clock.
- `4398ED..43994D` chooses MS Gothic and font height -24 vs -48.
  Normal uses a green-keyed single-resolution panel with edge processing
  (`4408EE..440B4C`). High allocates a 2× alpha plane
  (`43978A..4397AB`) and paints with GDI `TextOutA`, transparent
  background, X = panel width − 12 × CP932 byte count + 2 and Y = 2
  in the doubled plane (`44055A..4405EA`).
- High converts each 2×2 block to an integer mean (floor, e.g. 63
  for one fully white sample; `44065F..4406A7`, parallel BGR24 loop
  at `440753..4407A2`). Four additive copies of the one-pixel-inset
  source form a saturating cardinal shadow (`440839/440870/4408AA/4408E4`).
  High-only `WordPDraw` (`440BAA`) restricts the horizontal area to
  the nominal text bounds plus four pixels, then subtracts the shadow
  and adds the foreground by channel (`440C9B / 440CBA`). This is
  not an alpha blend or a blur of the completed Normal image.

## Port scope and reproducible proof

The previously shipped port retained and persisted all three values but
treated both enabled states as a single Boolean and the same raster.
The new High branch follows the source plane operations with the port's
selected font stack at 48 logical pixels, centered CP932 cells, and
clipped shadow/ink. The Normal renderer is unmodified. GDI and Godot
font hints, metrics/baselines, raster colors and native window output
are not asserted identical. The expensive preparation is reused per
word, bounds and font revision; composition is reused only when the
actual underlying rectangle is unchanged.

An optional private port-only run starts stock Free Play SR01 by actual
Title Option and Config controls, persists each mode, starts the
owned song, and uses controlled Timer deliveries 1,675,799 → 1,675,800
(the first authored lyric, 19 chart seconds at 88,200 units/s). The
known edition has 37/37 song/event packs with nonempty lyric rows, and
17 in this SR01 chart. Before the change, Normal and High produced
identical lyric pixels. On the candidate, only High changes; Normal,
Off, staff, score and prepared key bank remain identical. No lyric
text or original imagery is needed in the repo.

In the asset-free suite, the actual Config controls open the same
generated Free Play chart for all three modes. It checks independent
2× reduction, four-way shadow and clipping, a live D-key GREAT with
sound voice and visual feedback, exact lyric appearance, second line
replacement and a batched cross-two-rows delivery. Off must preserve
the background; the other modes must differ only in the lyric area.
This does not stand in for a live Original or an audio-device test.
