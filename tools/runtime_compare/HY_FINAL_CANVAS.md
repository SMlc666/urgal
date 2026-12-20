# Hy SR01 original composed canvas

This profile observes an original **game-owned presentation source**, not
a desktop image, submitted draw list, or a physical present. The first scope
is windowed SR01 Free Play on the pinned PE32 build SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
The existing host verifies the original executable, authored SR01 chart
and fresh session. This is a Hy profile, not an Entis callback or profile.

## Why this is the game canvas

| Verified static edge in the pinned executable | Role |
| --- | --- |
| `4168D7 → 41B5F8`, then `4168EF → 419EAC` | The normal game worker finishes the update and enters its separately bracketed dirty render. The first call is not a rendering signal. |
| `41A21E → 4DB194`, followed by cursor work through `41A7C2` | Dirty panel composition can write a different scratch surface (form +31Ch). This is not the handoff. |
| `41A805`, then `41AB0B → 4CD314` | The engine locks the actual `TDDraw+5Ch` surface and copies each dirty rectangle from the completed scratch, including the cursor. The caller does not check the copy result; the observer does. |
| `41AB53 → 4ABDA8` | Last unlock of this batch on `TDSurface` (`5C2480`). The original `4ABC88` lock stored the actual pointer (+48h) and pitch (+4Ch); the original unlock clears +43h/+44h but can leave the stale address. Copy only while that existing lock and depth one are live, before unlock. |
| `41AC9F → 4AEA48`, then `4AEB51/4AEB94` | In windowed double-buffer software mode, the actual presentation input is `TDDraw+58h`, equal to +5Ch per `4AD244–4AD265`. Require the same draw/target before publishing a capture. This happens before DirectDraw Blt/Flip execution, so no compositor or scanout claim follows. |

Ignore full repaint (`419880`), the separate transition delegate,
other game modes and post-composition sprite overlays. A bad or missing
copy in an otherwise attributed handoff yields a frame **without** a
usable crop. A fresh crop means a new read of that handoff's canvas, not
necessarily a new write within the ROI: dirty writes beside it legitimately
retain the earlier pixels. Invalidating a panel, synchronously drawing the staff
(`43F17C`), updating the score or preparing an offscreen surface do
not qualify by themselves. The fixed half-open staff ROI is
`(190, 345, 118, 82)` (x=190, y=345, width=118, height=82).
The native pixel-format byte and bytes per pixel are validated together.
Read rows with their original pitch and pack only the ROI; RGB565, RGB555
and BGR/BGRx retain their channel layout. There is no forced paint,
extra surface lock, screenshot, or graphics API substitution.

## Transport and current limits

Use `hy_observe_final_canvas=true` only on the existing owner-dispatched
main workflow with `hy-sr-rhythm-natural` and source `cache`. Its exact
cache rules already apply, and the passive key-window and WGC controls
are mutually exclusive with this option. The underlying local Windows
`capture_hy_rhythm_natural.py --observe-final-canvas` uses the same owned
stock route and no rhythm input. Default invocations do not install the
additional observer.
The existing protected canvas lane builds the optional in-process reference
bridge and passes it through `--canvas-reference-reader`; compiling Urgal
normally does not build the bridge. The Python reader checks the stock
`SR.pak` pin, decodes only `SongAlphabet.bmp`, `SongNote.bmp` and
`SongSheet.bmp` through the maintained HyPack library, and verifies the
three decoded asset pins. No decoded image is written to disk.

The first note's authored clock is 869395. Native `441308` and `441681`
divide the two clocks by 441 separately; `44181C` commits the cursor.
This supplies only the expected horizontal origin, not a Y coordinate or
visibility. The local matcher requires both the authored L glyph
(27×23 at atlas 162,0) and its distinct stem (pattern 6), with discriminating
support and transparent cells matching the authored staff. It rejects
duplicate marks, missing strokes, covered or changed staff, incompatible
formats, and stale pixels not at the bound chart X. The crop admits full
cells from Y345 through Y361; a lower top coordinate, larger shift, or
clipping is unknown, never flat. A changed pixel, game row state, or
a score never stands in for optical recognition.

The printed result contains only scalar handoff, valid crop and identified
frame counts. The in-memory packet includes monotonic time/sequence,
independent judgment anchors and a `note_dy` on uniquely matched frames
only. No raw colors, buffered crop, chart cursor, or reference images enter
the packet or the logs. The optional judgment adapter also understands a
verified buffered keyboard judgment; the stock CLI above does not send L.
A bounded interval ends at a fresh handoff timestamp at least 200 ms after
the validated score operation. Missing frames, unreadable crops, or a
buffer overrun are not evidence of a stationary note.

Generated tests exercise the one-frame asymmetric red/blue/red marker,
retained pixels under an adjacent dirty write, pitch, encoding, ownership
and drops. Separate optical controls cover RGB565, RGB555, BGR24 and BGRx32,
including a partial letter, lost stem, duplicate marks, and changed staff.
Do not modify a frame in the original just to test the marker. No live
Windows stock frame or keyed original
result has been collected with this adapter, and the original timing cost
of the bounded ROI copy is unmeasured. The WGC title prerequisite is not
used by this profile.
