# Free Play SR01: authored top plane and first visible note

Select the explicit protected sibling `free-play-first-note-virtual` on
reviewed owner/main with both `cache_only=true` and `diagnostic_nosync=true`.
The existing `free-play-selector-virtual` worker still stops before PLAY.
The sibling uses a separate worker scope, requires the exact verified
cached original ZIP without fallback, and restores independent fresh stock
Normal/manual NoSync roles on exact 640×480 owned X11 drawables. It never
uses a Drive locator, gdown, a prepared alternate save, or a previous role's
writable game tree. The protected worker calls the same-session
`opening_free_play_first_note.route` with `continuation=True`.
The mode reports only nested selector/first-note statuses for each role as
`OPENING_FREE_PLAY_FIRST_NOTE`. No raw evidence leaves the private
runner, and `ORIGINAL_PAIR=NOT_RUN` remains separate and unchanged.

## What identifies the target and note

- This first drives and verifies **Title Free Play → Windmill → settled
  SR01** on the exact same owned window. It reacquires the current neutral
  SR01 card and then requires independently checked card/title/info/context
  plus enabled PLAY art (neutral or one of the three authored focus cells).
  The existing default X RECORD allowlist excludes the new button.
- The pinned TSongSelectMenu DFM/stretched atlas resolves
  `BtnPlay` to `Rect(271,432,100,27)`, callback `BtnPlayClick` at
  `44924C`. Center `(321,445)` is the **only** new permitted coordinate,
  and only with the explicit continuation argument. At `4492A9..4492BF`
  the current filtered choice is copied to the payload; `4492D4..4492D6`
  posts the rhythm action. Existing Window focus, hierarchy, X RECORD
  client/receiver, exact state/geometry and pre-down freshness remain
  necessary. There is no second PLAY attempt, keyboard input, pointer
  movement after PLAY, or escape action from the observer.
- PLAY uses a different native leg from Title Windmill:
  Wait → supervisor selector 20 Swirl (`421D9B → 41F908`) → the
  distinct Musicu curtain (`421E11 → 43E674`). Partial transitions can
  already show the staff or its edges and do not prove gameplay.
- The pinned SR01 **Song.pak** native Init record chooses its static
  `songbg.jpg` BGPIC. The extractor checks the exact section shape and
  byte identity with the bare `songbg` lookup. Story/Event2 assets and
  sequenced BGANIM are not part of this fixture. Native `BGPanelDraw`
  copies the 640×300 plane at `440317`; the matcher only samples
  image regions away from frame borders, cursor and lyric panel.
- The first chart row's note at source coordinate 869395 is raw O,
  projected to L in stock Normal (`43E658..43E673` ASCII table,
  `43C4ED..43C50F` reduction); the extractor checks this directly from the
  pinned chart and executable, not the port chart code. Another L follows
  much later in the chart. The independent stem and letter colors are from
  `SongNote` and `SongAlphabet` in SR.pak (native SheetPDraw
  `43F21F..43F542`, coordinate/row code `441308`, `441681`,
  `4416D9`, `441761`). No live or port pixel is used to create a
  reference. Software-decoded asset/color-key references are not on
  their own evidence of native rendering.

## How to read outcomes

The scorer needs consecutive acquisitions of authored staff texture and a
clean right-edge cohort before the first foreground. Staff pixels exposed
while Swirl still covers the edge do not count. The next foreground must be
the exact clipped fringe or a unique simultaneous stem/glyph fit against
the authored background, and then advance left across three distinct
positions. Unrelated foreground, blank after arming, static/wrong-direction
note, absent note and unverified clock/order cannot pass. A briefly visible
clipped fragment by itself is insufficient. The coarse pre-staff gap budget
cannot be used to bridge to or through a visible staff sample.

`authored_top_and_first_note_observed` is the sole positive combined
label. Correct note motion can independently coexist with flat top art,
the excluded song's top art, or an unresolved top: those have separate
labels. No verified staff, no verified first note, and unverified first
foreground order are also distinct failures. The wait is finite (27
seconds), and only fixed results should leave the private role. A missing
appearance means unobserved in that run, not that zero intervening frames
were ever displayed. Successful observation does not establish game logic,
actual onset latency, sound, score, clef animation, hit response, general
chart parity, frame pacing, hardware output, or Android behavior.

## Reproducing private references and tests

```sh
python3 -B -m unittest discover -s tools/sr_runtime_observer \
  -p 'test_opening_free_play*.py'
# Use only already approved pinned inputs. Keep the resulting images out of git.
export SR_FREE_PLAY_APPROVED=1 SR_FREE_PLAY_CONTINUATION=1
export SR_FREE_PLAY_GAME=/absolute/verified/game
export SR_FREE_PLAY_ANCHORS="$(mktemp -d)"
godot --headless --editor --import --quit
godot --headless --audio-driver Dummy \
  --script tools/sr_runtime_observer/extract_free_play_first_note.gd
```

Generated unit fixtures do not run the game. A separate pinned port-only
headless/software witness with Title and PLAY input observed the note move
at x629 → x616 → x603, with the expected top art. Quantizing that software
stream to RGB565 is a simulated-capture control, not native rendering.
Replacing only its top plane with a flat fill or the excluded song's
picture changed the top result, not the first-note result. The continuation
has not yet run on the original's authenticated live window.
