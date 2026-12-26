# Hy startup opening: ordinary movie dismissal contract

Static analysis of only the exact pinned SR.exe (2,248,704 bytes,
SHA-256 `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`).
The executable was not launched, and no movie, music, script, image or
other authentic game asset was opened or extracted. This establishes
an ordinary input route in the executable, not an observed skip result.

## Why fresh title replay is expensive

The actual original-led raw run #656 used seven independently closed
original/Godot pairs. Its normal original title readiness took about
193–194 seconds per pair; the Godot peer offered its title in about
2.7–3.0 seconds. This matches the existing [opening evidence](HY_UI_PUMP_WIRE.md):
the normal original startup thread invokes the 188.95-second opening at
`41FBE0`, then dispatches the title at `41FBFC`.
The extra roughly 100 seconds in the fifth pair was a separate
successor wait, not a download or movie-length change.
Never remove/truncate the film, patch the executable, set a game flag,
jump to the title or count an unobserved film as verified.

## Actual authored ordinary dismissal

The startup call `41FBE0 -> 421424` passes ECX=0 (the ordinary
non-AVG movie path), with return address `41FBE5`. That routine
creates the actual TMovieUnit, stores the receiver through the native
global slot `5DC758 -> 589EA4` at `42146E/421473`, initializes and
attaches its MoviePanel at `421495..4214F3`, and starts playback via
`421541 -> 442978`. The receiver's +5C mode is the ECX argument
written at `44207B`; it is zero for this startup path. Playback
initialization +60 is checked, and `442982` sets the active flag +8C.

Independent compiler metadata:
- TMovieUnit VMT `589FD8`, self slot `589F8C`, instance size 0x90;
  published field table `58A014` has precisely MoviePanel at +50.
  Field class table `58A077 -> 5C9CD4 -> 5C9D20` identifies
  THyRGBPanel, whose +48 virtual slot is `4D4BF0`.
- Published method table `58A02B` has PanelCreate `4422FC`,
  PanelRelease `44235C`, and MoviePanelMouseDown `442B28`.
- The exact named TMovieUnit RCDATA resource (raw `1FD2F8`, 166
  bytes) structurally binds THyRGBPanel MoviePanel, SizeX=640,
  SizeY=480, OnMouseDown=MoviePanelMouseDown. There is no authored
  OnMouseUp or OnClick. Designer Left/Top are not live coordinates.
  Panel defaults set logical origin +68/+6C zero, dimensions
  +70/+74 640x480, visibility +25, mouse +27 and no transparent mouse
  mask +28. `44208A -> 4D520C -> 4D50F4` activates +24 at
  `4D5125`; `4214F3 -> 41BB98 -> 4D4E4C` attaches the panel
  to Hypatia's current root +4D8.

The native movie loop `421574..4215A7` checks the owner exit byte
+0C and the movie +8C playing flag. It dispatches ordinary input
through `421590 -> 41B5F8 -> 416B80`. That native queue worker uses
the same standard left-down dispatch `416D89 -> 4D8408`, capture
leaf `4D87E0` (virtual +48), and THyRGBPanel ordinary TMethod
bridge `4D4BF0` with OnMouseDown Code/Data at +E0/+E4.
The bridge calls the actually bound method at `4D4C19`, with return
`4D4C1F`.

**MoviePanelMouseDown** at `442B28` tests receiver +8C, and on
nonzero calls `4429D8` at `442B35`. The latter stops the stream
through its normal interface, clears +8C at `4429F7`, and calls
`41EEC0` at `442A00`. The live playback loop then leaves naturally
through its normal post-loop cleanup, unregisters the ordinary
callback, detaches the movie panel, releases the movie resources
at `42162C..421649`, and restores Hypatia +500. At outer
`41FCA2..41FCA7` only a still-running owner returns to the regular
title dispatch `41FBFA -> 41FBFC`. This is not a direct invocation,
memory mutation or synthetic EOF. The handler itself does not
distinguish a button enum; a single ordinary left press is enough.

## Optional implementation boundary

The title's existing pump hook recognizes `4167E4` returning to
`41F123`; the startup movie does not use this outer wrapper.
The opt-in **startup-only** observer watches the already-existing
ordinary movie input queue `416B80` with exact direct return
`41B619` at the original `41B614` call. Independently require
the live startup wrapper stack `421595` (the after-call address
at `421590`) and `41FBE5`, owner/thread identity and not exiting,
mode=0 and playing +8C=1, exact live movie global/typed receiver,
actual published panel/Code/Data, current active front parent
membership and independently clipped interior geometry, no held
capture. Verify the wrapper frames rather than merely guessing
that a MovieUnit means startup; narrative movies use the same
receiver. A normal mouse move must establish the exact current
native hit before one balanced ordinary left press/release. Read
the real MouseDown receiver/selected Sender/left button and
callback return, then the actual playing flag transition 1->0 and
normal fresh typed title successor. If any evidence is unavailable
or stale, do not send the click or claim it was accepted. Never
substitute a code address call or a write. Do not count the skipped
movie's frames or audio as checked. The current ordinary and
natural-movie runs are unaffected unless the optional shortcut is
explicitly chosen.

The source candidate exposes `--control-identities --dismiss-startup-opening`
only as an explicit optional CLI combination in the existing profile.
It uses the ordinary native pointer transport and a single finite
startup lease; an unavailable offer supplies no input and waits for
the usual title. A pre-existing dismissal, outstanding RPC, malformed
grant or callback, lost owner or incomplete physical input pair is
refused. A bounded unsuccessful hover without a down, or an already
completed ordinary host down/up with no observed native stop receipt,
may fall back to the **natural** title wait only when the same owned
foreground window and session remain live, no further physical input
is outstanding, and no RPC is still pending. No second click or native
stop is performed. The diagnostic preserves the finite operation
outcome (offer, hover, host pair, callback and fallback) independently;
it counts a dismissal only after the actual native stop receipt and
independently fresh normal title. Fallback also requires an independent
fresh normal title and does not prove skip, callback authenticity,
opening movie presentation or audio. The first raw original run
#672 refused before a catalog was observed; the exact failed startup
operation was not distinguishable in that version.

The existing authenticated right-port abort close is used by both raw
and legacy Hy factories. If the prepared port is parked and the
original peer refuses, normal non-action close/EOF is requested instead
of killing a Windows console wrapper and assuming the actual child
exited. A generated POSIX wrapper launching a real Godot 4.7 child
reproduces the old direct raw abort leaving its actual child alive and
verifies ordinary close exits both processes, retaining the original
refusal. The deliberate generated leak is immediately cleaned up by
its exact process identity. This does not yet establish Windows DLL
cleanup or actual original opening success; those require a new
owned original run.
Generated native and host tests exercise the closed callback, wrong
owner/mode/stack, wrong and stale binding, changed geometry, absent
or unclosed callback, malformed/absent offer, prior receipt and
missing title successor. The default loader does not install the
optional hook. The existing owner-main private-release Hy raw title
explorer explicitly opts in at its existing command invocation; the
legacy/cache title lane and other profiles keep normal startup. No
additional workflow or dispatch input is introduced. No original
process was run in this investigation; an actual skip is still
required for dynamic acceptance.

## Queued mouse input, independent of the hidden movie cursor

The exact same original startup path deliberately hides the software
cursor: `4214D6` sets EDX=-1 and `4214DB` calls `419668`.
The movie loop processes the real input queue at `421590` and calls
its alternate presentation routine via `42159D -> 41B480`; an
ordinary cursor-rendered position is not guaranteed here. Hypatia
+32C/+330 are cursor-draw origins (see shared
[ordinary queue contract](HY_UI_PUMP_WIRE.md)), not the mouse-event
payload. The previously required rendered cursor coordinate therefore
does not establish opening-panel hit validity. In #680 all seven real
startup offers were observed but all seven hover checks timed out;
the unchanged natural fallback reached fresh Title in every visit.

The startup-only lease now receives the same ordinary type-zero
queued root move as the generic menu path: `416D68 -> 4D82E4`, exact
return `416D6D`, actual root/thread/client coordinates and boolean
return, current front MoviePanel/owner binding at both exact move
entry and return, actual +58 selection, and the
closed startup queue. A bounded wait resolves at that queue closure,
not an arbitrary inter-pump polling gap. The current bound MoviePanel
mouse-down receiver, actual ordinary callback/playing 1->0,
mandatory physical up and independent fresh Title remain unchanged.
Wrong coordinates, withheld/unconsumed move, stale geometry or an
expired/unclosed wait do not authorize a click. No cursor-field write,
alternate game route, video skip by memory mutation or content
inspection. These conditions are source and generated-fixture
verified; the actual #680 hover failures are not yet proven fixed.
