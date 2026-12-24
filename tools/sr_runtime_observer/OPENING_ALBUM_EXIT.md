# Album EXIT to Title, optional #51 witness

`album-exit-virtual` uses the protected owner/main dispatch and already
authenticated original cache. Require `cache_only: true` and explicitly
matched NoSync. It runs independently of first-opening and letter
acceptance, and always leaves `ORIGINAL_PAIR=NOT_RUN`. Only the fixed
`OPENING_ALBUM_EXIT` row publishes per-side observations or a fixed
refusal stage. No pixels, hashes, audio, assets, or cache write is allowed.

The authored guide is [the port reproduced in #102](https://github.com/SMlc666/urgal/pull/102):
the return supervisor freezes the last presented source, fades to Wait0
using 32 weights of four on a 128-level blend (41F8C0), may advance the
Wait heartbeat (41F300), and then reveals Title with selector 29
(41F811 / 41F847, `FadeMask16_Noise.bmp`, kernel 14). The private extractor
uses the exact staged EXE/resources, requires authored TTitleMenu and
TAlbumMenu actions at the two fixed points, and builds independent Title,
Album, pressed artwork, Wait and Noise references. It never learns a
destination reference from the frames used to score the route.

The route checks a settled Title, the Album action's anchored hover,
an owned Button1 press/release and settled Album, then a pressed EXIT
image within the down/up bracket. Every live capture rechecks that the
known window remains focused, owned, and at the expected geometry.
The physical input edge is an X server receipt into that client, not a
native app-handler timestamp. A cursor footprint is excluded from the
pixel controls. Initial changed samples must fit a common outgoing to
Wait0 blend across independent screen cells. Loading needs the actual
Wait heading pattern, not simply a dark frame. The reveal must match
both retained and revealed cells of the authored Noise mask, plus a
stable complete Title. A cut directly to Title, non-spatial dissolve,
lost focus, missed witness, stalled sampling, stale Album image, or
malformed receipt cannot establish the full route.

Elapsed fields describe time bounds around the **first qualified sampled**
fade, loading and Noise evidence, and the stable Title interval; they
are not intended as a guarantee that the first hardware-presented
transition frame was captured. The lower bounds may be slightly
negative because the X server's bounded delivery interval overlaps
image acquisition. Roles are independent; no threshold loosening implies
parity. Native and port loading/Noise evidence remain unverified until
an actual protected run reports both role receipts. This runner is
not a Windows, handset, non-NoSync, or physical scanout measurement.

A separate, non-gating `OPENING_SAMPLED_INTERVAL_ADVISORY` may accompany the
unchanged pair row after both roles are fully `OBSERVED`. It reports only
strictly disjoint (not merely touching) qualified sampled bounds and their
minimum gap, with the run ID, X11 optical boundary and X-server release
anchor. It never changes `ORIGINAL_PAIR=NOT_RUN`, and explicitly leaves
current-build and formal comparison status `not_run`. Unknown, refused,
release-only or overlapping samples do not produce an advisory; silence
is not equality. The same reader can summarize an already admitted
historical scalar row with its observed run ID, without original binaries,
images, or re-running the game.

For example, [run 113](https://github.com/SMlc666/urgal/actions/runs/49834943252/job/153552685499)
reported Loading qualification at 68–125 ms on the original and 24–52 ms
on the port: the recorded brackets are disjoint by at least 16 ms; the
other three brackets overlap. This is a concrete historical investigation
candidate, not measured onset latency or a verified current discrepancy.
As discussed below, different source pixel formats can qualify the heading
at different blend weights; the advisory cannot determine the cause.

The independently run asset-backed Urgal software compositor qualified
its neutral, held, fade, loading, Noise, and stable-title pictures with
this classifier. That check used known virtual times and programmatic
input; it does not replace the live X11 input, original-window capture,
or hosted two-side comparison.

A clean workflow checkout must import the Godot project before attempting
the reference script. In [run 68](https://github.com/SMlc666/urgal/actions/runs/49731607087)
the Album-only branch skipped the common editor import and both roles
remained at `anchor_extract`. A cold fixture reproduced a missing
global-class parser error and emitted no anchor; the same assets passed
after the standard import. The fix keeps the existing cache/input gates
and reports `anchor_editor_import` if that prerequisite fails.

[Run 71](https://github.com/SMlc666/urgal/actions/runs/49733643652)
passed the anchor prerequisite, then stopped at `role_start`: this
Album-only sidecar had supplied an unapproved virtual role name.
Use the canonical original/port names in this dedicated worker, without
changing the shared virtual role allowlist or scoring any missed route.

[Run 73](https://github.com/SMlc666/urgal/actions/runs/49735748270)
reached both live roles: the original stopped at the held-source proof
and the port stopped at the final stable-title proof. Neither is a
game difference. The fixed refusal stages now distinguish slow/black
acquisition, wrong Album or wrong/unknown EXIT style, plus late traces
whose last qualified landmark was source, fade, loading, or Noise.
A short terminal cohort is reported separately. This changes no visual
threshold, gesture length, or acceptance criterion.

[Run 75](https://github.com/SMlc666/urgal/actions/runs/49737656176)
observed all four port landmarks, but the original had a timely, nonblack
Album image whose EXIT pixels matched neither the neutral nor the pressed
reference. To distinguish a held image that still looks hovered from an
unknown style, the extractor independently paints the DFM hover state.
A diagnostic hover match needs separable neutral/hover **and** pressed/hover
pixel masks outside the cursor footprint. If the bounded pre-down image
also matches that hover state, the stage is `held_button_remains_hover`;
otherwise it is only `held_button_matches_hover`. These remain refusals.
A missing or indistinct hover reference does not waive the pressed gate.
A held-image diagnosis is issued only after the complete, owned X11 button
pair and the acquisition order are verified. Loss of scope after the held
sample uses an uncredited cleanup release, never a second gesture. This does
not prove that the
native handler executed, the app selected a particular tile, or the
transition is missing.


[Run 77](https://github.com/SMlc666/urgal/actions/runs/49769720963)
had a verified original X11 button pair but the held image matched only
hover. To separate app state from visible output without accepting hover,
the original worker optionally reads the pinned TAlbumMenu `ExitBtn`
through the existing owned and version-verified process reader. It
validates the exact form/button types, parent, authored geometry and
properties, and checks the same object before down and on both sides of
the held pixel sample. Only a fixed `native_button` category accompanies
an otherwise refused held appearance. The `+0x51` down flag is written by
the logical button press branch before dispatch (4D87BE); the style
selector separately consults that flag and focus (4DC220/4DC316); the
current crop tile is `+0x7C`. The observed not-down state does not rule out
a brief transition between samples. A down flag and tile also do not
prove which image was presented or that the release handler executed.

The port reported a short stable-title cohort in the same run. The
collector now checks both count and elapsed span before voluntary stop.
The existing scoring, capture-gap limits, caps and true timeout are
unchanged; a genuine truncated or noncontiguous cohort remains refused.


[Run 79](https://github.com/SMlc666/urgal/actions/runs/49773046085)
reported original `down_with_pressed_tile` but an EXIT appearance
matching hover. The port qualified all four release landmarks. The
original observation alone cannot distinguish its engine's generated
output from an incorrect composed optical reference.

The optional source-atlas diagnostic does not use any composited Urgal
frame as its reference. The pinned authored EXIT is 60×14 at (469,434),
with a 60×56 `AlbumBtnExit.png` strip. The native selector chooses focus
index 1 or down index 2 (4DC32B/4DC316), the setter creates an
invalidation (4D5B34→4D63A4→4D6344), and the normal draw path computes
the tile-Y stride as source height / NumBlock × index (4DA61E–4DA67D).
That code path supplies neither a completed draw nor a present receipt.
The probe only checks pixels where **both** authored tiles have full
opacity and differ strongly; it converts source RGB to the same RGB565
format as the observable X11 picture. It neither estimates an alpha or
placement from the live frame nor assumes translucent native compositing
is equal to the port. The 552 discriminating authored cells outside
the cursor guard are fully opaque.

The original's refused row can publish `atlas_button.earlier_sample` and
`atlas_button.held_sample` as fixed labels only. The earlier capture was
already taken when budget allowed; we do not add a sample, change press
duration, or add a gesture. It needs an ordered, timely pre-release
Album image. Agreement with the independent hover tile despite app tile 2
rules against ordinary compositing or crop math in the port reference as
the *only* explanation. It does not tell whether the native engine
substituted an input surface, skipped a draw, or presented late. An
independent pressed-tile match against a composed hover refusal instead
indicates conflicting references, not parity. Missing/ambiguous optical
evidence never changes the held-source acceptance gate.

### Optional optical release only, never a pressed-style pass

[Run 82](https://github.com/SMlc666/urgal/actions/runs/49776567070)
reported both early and held authored hover pixels for the exact original
gesture, although the same owned native button was logically down with
crop index 2. The port observed all four landmarks. The pinned DFM's
normal/focus/selected/down/disabled counts are 1/1/0/1/1: focus index 1
and down index 2 are different authored cells. The [authored Exit callback](../../docs/HY_SYSTEM_UI_SOUND_EVIDENCE.md)
(`TAlbumMenu::ExitBtnClick`, 452F90) and supervisor evidence establish
the release route, not a requirement that a
pressed result already be drawn or scanned out when Button1 is released.
The missing optical press remains a real witness refusal, not an
indication that Exit itself failed or that the atlas has no press art.

Run 99
showed the same independent early/held hover and native down, but refused
as `held_button_matches_hover`: the timestamped pre-down Album frame did
not satisfy the composed before-hover mask. That does not tell us if the
opaque native hover pixels agreed before the press.

The optional original-only nested `release_only` field preserves either
top-level hover refusal verbatim. It uses no extra input. It requires the already verified same-client Button1 pair at the
approved Album Exit point, exact same authored native object showing
logical down and tile 2, and correctly ordered pre-down, early-down and
held acquisitions. All three must agree at outside-cursor transition
probe points and match the independent opaque hover-tile anchor. They
must also be byte-exact on those classified atlas cells. A missing
pre-down clock, Album page, atlas hover, or exact source continuity
receives only a fixed nested refusal; the observer does not acquire
further images on that refusal. A failure of the composed pre-down mask
alone is not an authored-atlas match.
Only then can the unchanged Fade → authored Loading → Noise → stable
Title classifier examine after-release frames using that frozen optical
source. The first frame must start after the verified release bracket.
A nested observation does not establish the pressed effect, clock or
whole-route parity. Conflicting anchors, changed backgrounds, invalid
gesture, loosened or absent evidence, lost focus, or unrelated subsequent
frames cannot supply that positive nested receipt. No new raw output,
runtime changes, workflow mode or publication path is introduced.


### Bounded port transition sampling

The held and original capture paths still use their existing guards. In
the port only, the already-verified Button1 up immediately triggers the
first after-release capture, with no new connection, wait or input at
that edge. That frame is retained as the first transition sample. The
same pre-opened X11 owner verifier brackets each subsequent capture and
requires the approved authority, exact focused mapped client, expected
PID and 640×480 origin/depth. The original capture source (root RGB) and
the final full owner check are unchanged; the entire XRecord pair must
still close successfully before scoring. No evidence is salvaged if
the owner checks or interval checks fail.

Previously each post-up sample included two shell-based window checks
(six xdotool processes). Any one of these checks, the capture itself,
or host scheduling can consume the 55ms frame or 110ms inter-frame
budget. The earlier `noncontiguous_capture` does not identify which
bound failed. The port now distinguishes fixed acquisition-width,
gap, clock-order and overall deadline refusals without widening any
bound. None is a gameplay difference or proof of a performance fix.


### Original EXIT hover preflight

In run 110 the port observed all four release landmarks. Original
native state reported logical down/tile 2 while both down-side images
looked like the authored hover tile; the earlier pre-down frame still
did not match that atlas. This run therefore did not establish the
original transition. An earlier original transition observation and
this port observation are not a paired result.

The original Album route now treats settled natural hover as an explicit
test precondition, not part of stock release latency. After the pointer
moves to the same approved EXIT coordinate, the existing recorder only
reads the no-button state, focus and exact receiver/local/root pointer.
The stable cohort needs at least two Album frames spanning 35ms with
the same verified unpressed native button and its focus tile, and exact
agreement on the independent opaque authored atlas cells outside the
cursor. It must be proven within 650ms; a blocked owner check cannot
earn a late success. A fresh framed acquisition inside
press approval must still match the cohort, and the existing guard then
rechecks target and frame age before issuing the sole down. Missing,
stale, changed or ambiguous evidence refuses the diagnostic rather than
reusing an old frame. A cohort does not grant pressed art. The up
capture, classifier thresholds, port route and normal runtime are
unchanged; failed hover does not retry a click.

### Standalone common-weight heading discriminator

The existing first-qualified Loading timestamps do not establish the
same visual phase. During release-to-Wait0, the heading classifier must
distinguish faint lit pixels from the dark hypothesis. With identical
generated draw ticks, RGB888 and RGB565 can pass that gate at different
ticks; with the pinned scalar RGB565 blend, the generated controls can
shift the first qualifying heading by two ticks. This is not a reason
to add a runtime delay, weaken the existing score, or claim that either
format alone caused a hosted sample.

`album_common_weight.classify` is an offline optical discriminator, not
wired to the observer. A candidate caller must first prove the existing
owned Album source, ordered release and actual fade acquisitions; this
helper has no ownership, input, clock, or direct presentation witness.
It fits weight using only high-contrast background points outside the
entire Wait-atlas rectangle. Each format must independently have just
one candidate weight, and the two weights must match in the conservative
early 16–48 range. A set which merely contains the other role's weight
does not qualify. Matching headings at an admitted weight do not exclude
different visibility in earlier, excluded low-weight frames. The
lit-versus-dark heading sample is separate, with
uncertainty over admitted internal RGB565 blend models, reconstructed
source bins, and a one-code range for the authored destination color.
Disagreement between admitted models gives `heading_unverified`.
A heading-absent result means that independent optical evidence matched
the dark model at that common weight. Even that would not prove why a
native pixel was absent or when scanout changed. No pixel, source
identity, weight, timestamp, or status is exported from the existing
live receipt; the standalone helper returns a fixed label only.
