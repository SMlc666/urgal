# Musicu top-plane choreography (D10)

Native reference: original Symphonic Rain SR.exe SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
This documents static and bounded instruction observations, not a live
original or handset display comparison. D08's static above-staff art
and D10's choreography are separate.

## Root of the current port gap

The authored `TMusicUnit.BGPanel` names `BGPanelDraw`, published at
`44028C`. It copies the current 640×300 panel image (`440317`) and
then draws up to four active 64×96 character tiles. The port's same
callback in `hy_musicu_renderer.gd` blits one static `song_bg_surface`;
it does not consume `Anime.txt`. This can match the first image
without matching later authored movement in packs that specify it.

## Pinned original pack inventory

The original archive pinned by `tools/sr_runtime_observer/hosted_opening_pins.json`
contains **37** rhythm packs selected by these five name variants. A read-only
census used `HyPackArchive` to enumerate the packs, resolve `Anime.txt` (both
bare and qualified lookup), and decode those entries with CRC checking enabled.

| Pack variant | Packs inspected | Packs with Anime.txt |
| --- | ---: | ---: |
| Song.pak | 17 | 17 |
| Event.pak | 11 | 11 |
| Event2.pak | 5 | 5 |
| Event3.pak | 3 | 3 |
| Event4.pak | 1 | 1 |
| **Total** | **37** | **37** |

Every script has one `[Load]` BGPIC and one `[Init]` BGPIC selection. The
selected picture resolves to the **same archive entry** as the port's
`songbg` lookup in all 37 packs, not merely an image with similar pixels.
After stripping comments and whitespace, `[Before]`, `[Perform]` and
`[After]` contain no records. There are no BGANIM, CHAR, CERR, POS or WAVE
records in these scripts.

This establishes the asset inventory for this particular pinned edition,
not live rendering or the behavior of other releases. These packs cannot
demonstrate that the `MusicAnime` setting controls timed layers. Use
generated dynamic packs to test the setting and a native observation
from an edition or pack that actually exercises it before claiming parity.
Other rhythm differences (clef, note feedback and staff) are separate.

## Archive, phase, and setting

- `421D27..421D3E` sets the story archive selector from the VM's
  authored mode plus one. `43A9F4..43AC11` selects the song's
  Song/Event/Event2/Event3/Event4 pack; the same chosen pack supplies
  art and choreography. The common SR.pak and Script.pak in this
  evidence run contained no Anime.txt or per-song samples.
- The parser at `43CD48` opens `Anime.txt`. The ordered section
  markers are `[Load]`, `[Init]`, `[Before]`, `[Perform]`, and
  `[After]` (`43CFEC..43D14A`). The load dispatch has BGPIC (picture
  IDs 0–31), BGANIM (sequence IDs 0–7, up to eight frame references),
  CHAR (four slots, normal strip IDs 0–31), CERR (alternate strip),
  and WAVE. These are the mapped sections and record semantics, not
  a claim of complete textual grammar or error handling.
- `43B818` dispatches Init records. `441B83`, `441800`, and
  `441C03` run Before, Perform, and After respectively. They use the
  current phase's command range and a timestamp comparison against
  the phase's playback cursor, not presentation frame count.
  Before/After take the system millisecond accumulator through
  `441B3C`/`441BBC`. For Perform, use the playback cursor and its
  timing mode rather than a separate wall-clock timer.
- Config On/Off (`448008` / `448020`) uses `4473A8` to write the
  MusicAnime flag. Native shared rhythm entry (`421C92..421CB3`)
  copies it into the unit's two gates: CHAR at +0x227; background
  pictures/sequences at +0x228. On the four visual record kinds in
  `4419AC`, OFF suppresses execution at runtime state 3 (Perform)
  only and skips those records rather than holding them for another
  phase (`441B0E` still advances the record). WAVE at `441AD6..441AF8`
  is independent. The separate tick gates `43E77F..43E7AA` and
  `43EE37..43EE63` also require nonzero runtime state and positive ticks:
  during Perform, OFF keeps the existing top plane and pauses its
  active CHAR/BG animation steps.
- Non-Perform visual commands still dispatch. OFF makes a selected
  BGPIC/BGANIM change cut rather than crossfade (`43F5CD`); a POS
  change of an active CHAR snaps rather than interpolating (`43FBEE`).
  The flag also prevents the **top-plane CERR strip** from reacting to
  eligible judgments (`4414DA`, `4418F4`, `44192C` guard the
  `43FA98` call). Those branches do not gate the separate clef and
  scoring calls immediately before them, or the note's draw-state
  countdown and bounce (`4416E3`). Do not wire this setting to staff,
  clef, note bounce, lyrics, score, or keyboard audio.
- The port accepts the Animation controls and persists `MusicAnime`
  but has no playback reader for it and no timed top-plane consumer.
  This is a capability gap, not a demonstrated stock-corpus gameplay
  bug: the 37 pinned packs do not exercise those timed layers.
- `421DD1..421DEA` registers `43E6C4` with the supervisor. The native
  10 ms timer (`4132FB` / `41399D`) supplies animation ticks after
  callbacks 3, 6 and 10; the 5 ms alternative (`41583D`) uses 6, 13
  and 20 (`4195A0..419641`). Each is three logical ticks per 100 ms.
  `416880..4168D7` and `41B6A5` pass the accumulated unprocessed
  delta. Do not reuse the port's existing 20 Hz lamp counter for this.

The port's independent Timer chart clock is measured in 88,200 integer PCM
units per elapsed second. Rounding each host delivery separately biased that
clock at regular rates such as 144 Hz. The port now retains the signed
sub-unit rounding remainder until the next Timer delivery, resets it at a
fresh chart or a direct sample seek, and discards it when an absolute Wave
sample owns the cursor. Wave still advances only the positive exact integer
sample difference, uses the existing exclusive previous scoring interval,
and does not rewind on an old sample. Visual 30 Hz and lamp 20 Hz phases
are separate and unchanged.

`test_hy_timer_partition.gd` drives the ordinary generated launcher, silent
PCM, an independently authored note and actual Window key input at exactly
2s of Timer delivery (single, 60 Hz, 144 Hz including overlay pause). The
previous 144 Hz cursor was 176,544 instead of 176,400, yielding GREAT rather
than GOOD at the generated threshold. The corrected chart cursor, score and
full submitted CPU frames agree. This is an elapsed-time port correction,
not proof of original Timer hardware scheduling or native/handset parity.

## Character input shapes

The native token splitter at `40EFE8` takes the next comma-delimited
field; the line parser strips a `//` suffix. The forms below describe
the statically located parser branches, using `ss` for a two-character
slot number. They are generated examples, not lines taken from a song.

| Section | Field layout | Native branch |
| --- | --- | --- |
| Load | `CHARss,strip_id,filename,mode,delay_0,...` | `43D6A5..43D828 → 43CB04` |
| Load | `CERRss,filename,mode,delay_0,...` | `43D83F..43D99E → 43CB04` |
| Init, Before, Perform, After | `time,CHARss,strip_id` | `43E0A0..43E1AC` creates kind 3 |
| Init, Before, Perform, After | `time,POSss,x,y,duration` | `43E22C..43E3CC` creates kind 4 |

The Init parser consumes the first field but stores time 0; later
sections pass that field to the timestamp parser at `40E370`. A blank
POS duration defaults to zero. The slot assignment and position commands
are separate, so loading a strip or changing the background alone cannot
make a character visible. The bounded witness also checked 864
generated CHAR/POS decoded records, substituting just the text-helper
calls at their native call boundaries. Full-file syntax compatibility,
asset filenames, picture formats, and archive read errors still need
an original-resource test.

## Small, testable behavior slices

1. **CHAR first.** Assignment `43F9E8` resets a normal strip's
   frame and timer; `43FB00` places or clears a slot. An ID outside
   0–3 is ignored, and an anchor outside 0 ≤ X < 576 or
   0 ≤ Y < 204 clears an active slot. A new slot snaps to its
   position. An active slot with a positive duration and animation
   enabled interpolates signed integer position with truncation
   toward zero (`43FDCC`); otherwise it snaps.
2. **Atlas and order.** `43CB88` derives the atlas cell count from
   height / 96, capped at 16. `43FCC0` consumes authored per-cell
   delays and repeat states; a zero delay spends one tick.
   Off / Turn / default / Round are stored as modes 0 / 1 / 2 / 3.
   `43FA98` restarts the alternate CERR strip in the judgment
   paths; while the alternate strip is active it supplies the
   displayed frame in place of normal CHAR. `43F009..43F106` paints active slots in
   increasing Y order, stable on ties. In the draw callback,
   `4403E6..440494` intersects each cell's 64×96 destination with
   the damaged rectangle before calling the native sprite blitter.
3. **Background loop and optional crossfade.** `43F764` selects
   BGPIC and `43F88C` selects BGANIM. `44002C` consumes delays and
   wraps to frame zero (also spends one tick on zero delay).
   `44007C` advances current and, while blending, outgoing loops
   independently. When enabled and requested, `43F5C8` uses a
   step of min(authored step, 8). At `44014D..440245` it calls the
   compositor with incoming weight `8 * floor(elapsed / step)`
   in the 0–128 range; phase 16 uses a clean incoming copy and
   retires the old backing. This is evidence of a discrete
   full-plane crossfade, not of a spatial gradient on every song.

The private bounded x86 witness executes the original routines for
timer cadence, both tick gates, four command kinds, CHAR placement,
atlas modes, stable ordering, signed interpolation, BGANIM frame
wrap, and crossfade phases. Its image/panel calls are stubs that check
the requested draws or weights. The combined witness covered 16,861
generated cases. No executable bytes,
captured frames, proprietary charts, or fabricated authored commands
belong in this repo.

## Implemented, explicitly bounded zero-time visual slice

The ordinary prepared-song path now reads the selected archive's short
CP932 Anime program, both for Free Play's worker and the Story Event
archive. It handles the known single static BGPIC Init selection and a
limited `T0` Init/Perform BGPIC/CHAR/POS program. BGPIC accepts the
documented IDs 0–31, zero requested blend step only, and ordered cuts
to declared pictures. Each decoded backing is one immutable 640×300
RGBA8 plane with no mipmaps, at most 32 independent planes; repeated
filenames share a backing. The last Init cut is the initial visible
picture. Perform picture cuts obey MusicAnime just like character
commands. Missing or duplicate picture IDs/invalid pictures explicitly
refuse; positive blend steps and nonzero time still require source proof.
Character strips are opaque single-cell 64×96, `Off` mode, and zero
(or blank/omitted POS) duration.
Character assignment and placement are independent; valid anchors,
removal outside the documented bounds, stable ascending-Y slot order
and panel clipping use the existing surface compositor. The opaque-cell
proof shares the existing exact RGBA8 helper. This does not claim that
the original transparent/keyed sprite blitter is reproduced.

The playback owner captures the MusicAnime setting at ordinary entry.
Init is applied for either setting; the Perform commands are consumed
once and are skipped when OFF. In that case the Init top plane is
retained. Score, staff/note motion, clef, and the owned audio transport
are not gated. Cancelled preparation cannot install another song's
layer, and abort/retirement releases the current one. Programs using
nonzero timestamps/durations, Before/After records, multi-cell or
transparent strips, other modes, CERR, BGANIM or other unmapped commands
explicitly refuse the choreography rather than silently reporting a
static-play success. No-animation packs and the known static authored
picture use the existing static behavior.

The generated ordinary Config and Free Play/Story Event acceptance
covers ON/OFF, ordered Init/Perform picture cuts and assigned/moved/
cleared/overlapping characters, fixed last-valid anchors, exact complete generated upper planes, unchanged
lower-plane CPU frame sequences and actual judgments on a silent
generated track. It also covers picture-only programs, alias reuse,
all 32 independently decoded picture backings, the static/absent-
program equivalence, bounded malformed programs, the existing CP932
decoder and pending-prepare cancellation. It is not an
original-game or device acceptance and does not complete MusicAnime.
The remaining source requirements are the precise nonzero timestamp
grammar/units, timed position conversion, multi-cell mode sequencing,
native sprite transparency/key rules, Before/After phase delivery,
CERR and BGANIM/audio record semantics. The current SR static pack
census does not supply a dynamic original comparison.

## Implementation and acceptance order

1. Find an approved per-song pack that actually contains a dynamic
   layer. Identify the executing story/Free Play phase and record a
   sanitized timeline of first visible CHAR, first moved position,
   first frame change and CERR judgment response when present. Keep
   authored pack files and frame material private.
2. Port the bounded parser and CHAR layer into the existing prepared
   rhythm asset path, with a generated pack for both entry roles.
   Verify authored coordinates, terminal/removal cases, overlapping
   tiles with equal-Y order, On/Off by phase, and unchanged lower staff
   and audio event stream. Leave existing static picture fallback intact.
3. Connect BGANIM loops and crossfade only for assets that use them.
   Verify initial, intermediate and terminal weights on generated art;
   require an original-resource observation before labeling a gameplay
   route equivalent. Do not count the synthetic case as native imagery.
