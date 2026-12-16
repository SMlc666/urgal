# SR01 first-hit optical proof, passive only

The protected `free-play-first-note-virtual` job stops at the first visible
moving note. This separate, optional proof has **no actuator or hosted mode**.
It distinguishes a first L that visibly bounces after scoring from a
missing, flat, or frozen note. Do not arm a key from these results. An owned
LIVE press receipt plus reliable optical-to-dispatch timing remain
unverified, so the original-vs-port first hit is **NOT_RUN**.

## Native source and chart

- The same pinned native executable, stock Normal/manual configuration and
  SR01 Song.pak used by the first-note observer produce the authored first
  L at chart coordinate 869395. The next displayed L is 1379692 chart
  units later. Do not substitute Story assets, another selected song,
  Auto, or a preloaded save.
- `441308..441314` and `441681..441691` divide the two coordinates by
  441 **before** subtracting and add 84. The SheetP origin x154 puts the
  first note's glyph origin at x238 when its integer clock reaches the
  target; x251 is its center, not the glyph origin. A visible x238
  narrows the rendered chart cursor to **869211–869651**, not one PCM
  position. At x241 the entire bin is still within the nominal GREAT
  window; at x242 it straddles the GREAT boundary.
- `441385..4413A6` uses the **previous and current** chart position to
  find nearest delivery distance (including the prior-cursor +1
  boundary). `441460..441487` uses inclusive limits 1764/7056/14112
  for GREAT/GOOD/BAD. The optical `visible_window` only classifies the
  *sampled* bin. The chart may advance, a frame may be held, and X RECORD
  does not acknowledge the judge. In particular, this cannot turn a frame
  timestamp plus a delay into an authorized key schedule.
- On a judged manual hit, `44189F` stores draw state 5.
  `4416E3..4416F2` adds `4*(state−1)` for states above 1: 16, 12, 8,
  4 and 0 logical pixels at the same independently scrolling x
  coordinate. A passed result requires a high positive sample, a
  smaller positive sample, and zero on the same changing-x stencil.
  It does not require observing every intermediate frame, or claim
  exact dwell time. `43EE74..43EF74` separately changes the clef size;
  its possible opaque footprints are excluded, not counted as bounce
  ink or accepted as evidence that the clef animated.
- `4410E8..441176` updates score independently and
  `441190..4411E2` draws decimal cells. Starting at zero with the normal
  opening gauge, the first successful press gives 35 (GREAT) or 8
  (GOOD). The comparator requires the actual authored zero-to-one-award
  digits, checks the empty leading tile, and never takes a game's
  internal judgment, score variable, or text as optical proof.

## Scope and result

The pure scorer consumes a verified first-note entry cohort, a short
zero-score approach near the judgment line, an externally supplied
one-L down-delivery interval, and a short bounded set of acquired
frames. Both the glyph and stem must fit independent pixels from the
pinned atlases. Nonmonotonic movement, missing acquisition, frozen x,
only a fixed downshift, a wrong score, or unexplained scene coverage
cannot pass. Score plus no resolved note is reported as **unobserved
note**, not proof that it was removed. A continuing note with no
sampled y change has its own result. The protected runner has no path
to this scorer, no path to press L, and no new artifacts.

Only the runtime observation itself can substantiate post-hit parity.
The included tests simulate captures without launching either game.
Optional local reference generation uses the pinned original files
only, does not launch them, and produces three more disposable private
anchors (score frame, score atlas, clef atlas):

```sh
python3 -B -m unittest discover -s tools/sr_runtime_observer \
  -p 'test_opening_free_play_first_hit.py'
export SR_FREE_PLAY_APPROVED=1 SR_FREE_PLAY_CONTINUATION=1 SR_FREE_PLAY_HIT_PROBE=1
export SR_FREE_PLAY_GAME=/absolute/verified/game
export SR_FREE_PLAY_ANCHORS="$(mktemp -d)"
godot --headless --editor --import --quit
godot --headless --audio-driver Dummy \
  --script tools/sr_runtime_observer/extract_free_play_first_hit.gd
```

One private Godot 4.7 headless/software run with the verified assets drove
the real port Window input path once for L. The passive reader found
score 0 → 35 and y offsets 16 → 12 → 8 → 8 → 4 → 0 while x advanced
from 235 to 211, followed by continued unshifted movement. Replacing only
the note pixels in the same captures produced the absent-note and
flat-note results; quantized RGB565 copies retained the positive software
result. The last pre-hit pixels identified a GOOD-only bin, yet the
subsequent in-process fixture scored GREAT. The fixture triggers from
the local chart cursor; it is deliberately **not** an X RECORD scheduling
test or an original executable run.
