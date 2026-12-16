# A01 terminal → A02 first story wait (original route component)

An eventual #51 Story/SR17 capture must reach story episode A02 along the
ordinary route, not by injecting state or starting Free Play. The authored
port route in `tests/test_hy_first_rhythm_live.gd` confirms the first rhythm
handoff is A02 PC7314, selector 217, Story SR17 `Event2.pak` (not the
`Song.pak` used by Free Play). A01's last dialogue wait is PC3544; the next
settled dialogue wait is A02 PC3486. This component covers only that boundary.

Use `observe_a01_to_a02(window, native, checkpoint)` from the controller of
the existing pinned, authenticated Wine original. The caller must reach the
terminal A01 wait through the ordinary route and retain window/process
ownership. This is not a launcher, a generic offset CLI, or a workflow mode.
It puts the pointer at the already allowed story target. It will only
approve a single X RECORD-verified down/up pair after the exact,
independently stable A01 wait has appeared, checks that state again just
before down, and waits for settled A02. It rejects a black image and
scope/frame loss; image liveness is not optical scene identification
nor hardware presentation. Silent timeout does not trigger another click.

The fixed reader checks the known PE32 TAVG slot and class references,
TAVG construction/ready flag, VM pointer, alias, ID, CRC, signed snapshot PC,
native next PC, script byte length, and full code-section digest. It brackets
the hash with repeated identical state and code identity. For the distinct
A02 handoff it also requires native mode 4, pending flag 1, and operand 217.
A shared CRC or a correct operand alone is not proof. The reader returns a
fixed label, not memory or media. Receipt of that handoff does not prove
Musicu rendered or the note/audio/judgment loop started.

Generated route and memory tests:

```sh
PYTHONPATH=tools/sr_runtime_observer python3 -B -m unittest discover \
  -s tools/sr_runtime_observer -p 'test_*story*.py'
```

The authored port route is separate, opt-in and requires an existing local
valid game directory with both SR17 packs:

```sh
URGAL_SR_DIR=/absolute/local/game godot --headless --audio-driver Dummy \
  --script tests/test_hy_first_rhythm_live.gd
```

The A01 terminal-to-A02 component is not dispatched by the hosted
workflow below. Native terminal handoff, later A02 natural routing, and
original hit/no-hit display comparison all remain NOT_RUN.

## Earlier executable prefix

`opening_story_prefix.receipt` is a callback for a still-running owned
original after the existing verified visual/VM first-pause capture. It
rechecks the captured prefix and authenticates the actual live process and
focus. Each normal click requires settled (minimum 80 ms) script/visual
brackets and revalidation immediately before its owned down/up pair. The
next wait is independently settled. It refuses a skipped known wait, torn
VM bracket, absent wait marker, stale input, or timeout without retry.
The bounded prefix 134 → 174 → 210 → 230 → 272 → 302 → 322 → 342 has seven
clicks and no click at the last checkpoint. It does not use Ctrl, fast
forward, forced reveals, or any shortcut. The protected Main/owner dispatch mode `story-prefix-virtual` requires both
`cache_only=true` and `diagnostic_nosync=true`. It runs native calibration
and one fresh original capture from the authenticated existing cache; no
port role, comparison, Drive locator, original fetch, cache save or
artifact upload. A refusal before the callback uses the existing fixed
opening-stage receipts. A bounded callback returns
`OPENING_STORY_PREFIX={"status":"OBSERVED","stage":"a01_prefix_through_342"}`
only after all eight waits. A guarded refusal emits a fixed NOT_RUN stage and, for step-specific
refusals, an expected PC from the eight-value prefix allowlist.
Either way this original-only mode prints `ORIGINAL_PAIR=NOT_RUN` and
returns 2, never an overall parity result. No hosted observation is claimed
until the exact protected job runs.

An optional fresh production Urgal software test drives the same seven
ordinary mouse gestures with complete text, using authored files:

```sh
URGAL_SR_DIR=/absolute/local/game godot --headless --audio-driver Dummy \
  --script tests/kogado_hy/test_hy_opening_story_prefix_live.gd
```

To extend this prefix, admit each next wait only with pinned code and an
audited VM cursor, independently visible ordinary/Novel control and a valid
pair, while enforcing maximum elapsed time and a fixed upper action budget.
An unknown/repeated wait, choice, cancellation, focus loss, or quiet timeout
is a stop, not permission to click again. Do not use a port-derived count as
a count of original waits. At the opening movie, stop until an independently
typed media state and visible owned movie frame are available. Only then
permit the normal authored movie-dismiss gesture on its authenticated
receiver, with no other key sent; resume only after stable owned AVG has
returned. Stop at the typed A01 terminal wait and hand off to
`observe_a01_to_a02`; stop again at first A02. Later, use analogous guarded
waits through the exact SR17 selector handoff, and do not credit actual rhythm
until the correct native owned surface shows distinguishable Story playfield
pixels. No live original movie, handoff, A02 or rhythm path is asserted here.

### PC230 → PC272 timing and refusal

The first original prefix attempt
([run 49771209731](https://github.com/SMlc666/urgal/actions/runs/49771209731))
advanced through the previous waits but reported PC272 unobserved. That
receipt establishes neither stalled input nor a missing on-screen marker.

The pinned A01 code after the old click wait at opcode PC228 runs newline
PC230/232, voice dispatch PC240, and TEXT at PC248/258/268, with 25, 25 and
3 Japanese printable cells and no speed change. The next WAIT opcode is
PC270; its parked cursor is 272. The code and lengths were checked with the
original-resource codec without running the Windows original. The archived
profile uses `UserTextSpeed=100`. With speed 60, the
[native timing rule](../../docs/HY_MESSAGE_TIMING_EVIDENCE.md) gives 500
units per cell and 100 units per nominal 30 Hz logical tick: 265 logical
ticks (about 8.833 s) for the three text segments alone, before dispatch and
the independently stable wait cohort. In the production authored port
software route the release-to-settled interval was 539 delivered 60 Hz
ticks (about 8.983 s); from down it was 543 ticks including four held
ticks (9.05 s). These are not native wall-clock measurements.

The old 8.5 s PC272 budget is below that nominal route. Use 10 s only
for PC272, retain the global 64 s ceiling and all other budgets, and do not
alter game speed, hold, retries, or optical acceptance. Generated tests
show the 8.5 s budget rejects the source-timed fixture after four inputs,
10 s completes with exactly seven, and a valid-looking marker too near
the end to settle is still refused. This fixes an invalid observer budget,
not a proven original-runtime issue or a guarantee the next run succeeds.

If PC272 is still unobserved, the same owned sampling loop may report a
fixed optional `pc272_probe`: a set of categories seen and the last sampled
category, not timestamps, frames, memory contents or actual cursor values.
Up to 18 sparse diagnostic observations distinguish a previous confirmed
click wait, known between-wait/text boundaries, an unexpected typed cursor
or mode, and target readiness that lacks verified geometry, visible marker,
or a completed stable visual cohort. Diagnostic-only typed states never
authorize input or validate the route. In particular a TEXT boundary does
not prove glyphs drew, a previous-wait sample does not prove the click was
ignored, and an absence of a category is not evidence of absence.

### Opt-in next four Novel waits

The verified `story-prefix-virtual` mode still stops at PC342. The separately
selected `story-prefix-next-virtual` uses the same authorized cache-only,
original-only NoSync policy and original prefix. It may admit four more
ordinary gestures in that same process, each with the same typed/pixel
and owned-pair gates, and stops at the settled PC444 wait without clicking.
A success receipt is `a01_prefix_through_444`; the original opening-pair
result is still NOT_RUN. The default/extended publishers do not accept
one another's success labels.

The next pinned script segments are:

| From → waiting cursor | TEXT PCs | Printable cells | Nominal typewriter at S60/P100 | Guard |
| --- | --- | ---: | ---: | ---: |
| 342 → 372 | 358, 368 | 25+9 | 5.667 s | 7.0 s |
| 372 → 402 | 388, 398 | 25+5 | 5.000 s | 6.5 s |
| 402 → 424 | 420 | 21 | 3.500 s | 5.0 s |
| 424 → 444 | 440 | 12 | 2.000 s | 3.5 s |

These are source-derived text-only floors with bounded observational slack,
not measured original times. In a production authored Urgal software run
the next four release-to-settled intervals were 346, 307, 214 and 124
delivered 60 Hz ticks, respectively. The extended route has its own 90 s
ceiling; no changes to the prior 64 s mode. Its optional authored port test
uses the same entry point as above plus `-- --extend`.

All four new checkpoints are typed A01 click waits in Novel mode, not a
film or choice. The marker's actual native geometry and independent window
pixels must still pass; the port marker positions are not copied into
the native classifier. Source PC444 starts a page-clear opcode (`0x42`) after
the wait, so the extended route does not erase that page. The much later
authored movie boundary PC2472 is a different owner/mode/optical gate.
A future extension must prove an actual typed native media mode with its
live owned decoded frame before permitting one normal movie dismissal;
a script cursor or black frame alone authorizes no input. No film, A02,
or original runtime observation is attributed to this new scope yet.

### Opt-in first page erase and next three waits

`story-prefix-clear-virtual` is a third, separate original-only mode.
The first two stops and clocks are unchanged. The new mode requires the
same owner/main protected cache-only and diagnostic NoSync profile, and
reuses the normal twelve-wait route before the single additional owned
PC444 gesture. Source opcode 0x42 at PC444 follows 4261E8 → 427650 →
40633C/4362A4: it clears the existing message without another click
wait. This is not a movie or a verified renderer present event.

The pre-down frame must have both its normal typed/visible wait and
sufficient bright old lower-page text. The sampler freezes those
coordinates from this owned run only. It checks independent disjoint
margin regions for unchanged art and requires most old ink to be erased
on two suitably separated captures with authenticated A01 code/cursors
in the immediate new-page window (446/452/454/460/462). These are observed
control regions, not certification of the entire background. It
refuses changed art, black/old ink, stale acquisitions or a torn typed
bracket. No authored Urgal pixels are used as native anchors. The receipt
contains bounded first qualifying **sample** intervals relative to both
owned mouse edges and labels it held, release-bracket or after-release.
The sampled frame is not necessarily the earliest rendered/physical
frame, and pre/post sampling that misses the effect does not prove it's
absent. Only after this independent erase gate is satisfied can the
same run proceed through the three later waits:

| From → waiting cursor | TEXT PCs | Printable cells | Nominal at S60/P100 | Guard |
| --- | --- | ---: | ---: | ---: |
| 444 → 484 | 460, 470, 480 | 25+25+5 | 9.167 s | 10.7 s |
| 484 → 504 | 500 | 22 | 3.667 s | 5.0 s |
| 504 → 536 | 522, 532 | 25+11 | 6.0 s | 7.5 s |

The separate 115 s overall ceiling covers this tranche. There are no
retries; a stop or missing optical evidence fails closed at the fixed
stage. PC536 is settled but not clicked: its next command is another
page clear. A valid emitted stage is `a01_prefix_through_536` with the
bounded erase receipt; `ORIGINAL_PAIR` remains NOT_RUN. These are original-
only stage observations in a protected run, not whole-game or paired
parity results.

The authored software test is the same entry point with `-- --clear`.
In its pinned run the immediate normal down at PC444 removed all 645
eligible old ink pixels with both margin images unchanged; the cursor was
462. The next release-to-settled intervals were 557/224/367 delivered
60 Hz ticks. These are Urgal/Godot software observations, not original
timings. The authored movie at PC2472 remains a separate, unexecuted gate.

### Matched desktop NoSync: outgoing Novel page at PC444

`story-clear-pair-virtual` is a separate owner/main, cache-only NoSync
diagnostic. It does not change any original-only Story prefix modes. Each role
must first produce its own valid, fresh opening capture. Wine original and
Godot run in separate owned 640×480 displays in one invocation, with a
verified restore and disposable NoSync INI before each role. Godot additionally
refuses the typed witness unless it actually loaded NoSync and text speed 100.
The only terminal gesture is the existing XRecord-verified Button1 pair at
PC444, after 12 consecutive authored waits in order. It does not visit the
PC484 wait. There is no export, cache write, fallback download, or broad
`ORIGINAL_PAIR` verdict.

Wine retains its pinned source state reader. Godot's sidecar is a fixed
read-only state projection emitted after the normal application's draw
callback. The private projection binds a fresh per-role nonce, bounded
heartbeat, increasing sequence, pinned script/CRC, actual settled marker
geometry and the immediate post-clear cursor window only. A PC444 wait is
not a valid clear state: the sequence of the bracketed clear must advance
past the final typed wait. Both sides still need the same independent optical
proof: outgoing lower-page ink, two unchanged art controls, and two
eligible erased acquisitions in the typed clear window. Proof fails closed on
unowned, stale or out-of-order events, lost state, or missing pixels. The
port projection does not establish what X11 has presented; the independent
owned screen acquisition remains mandatory.

`OPENING_STORY_CLEAR_PAIR` publishes both validated side results, plus
`down_sample_order` and `up_sample_order` only when both sides observed
the clear. Each order is strictly separated or overlap (including touching
bounds). These are relative acquisition intervals for the first confirmed
samples, **not exact erase onset, presentation latency, parity, or a fix**.
Each role can independently return NOT_RUN; the combined report then has no
ordering. No pixels, event clocks, raw state, or nonce are included.
The fixed deadline/optical apertures from the original-only PC444 probe
are unchanged; a later page such as PC718 requires an independent optical
aperture and ownership/mode transition evidence rather than reusing PC444's
old-ink thresholds blindly.

Local authored software-only control, after the regular Godot editor import,
with a disposable pinned asset copy configured NoSync:
`URGAL_SR_DIR=/local/disposable/game godot --headless --audio-driver Dummy --script tests/kogado_hy/test_hy_opening_story_prefix_live.gd -- --clear-projection`.
It exercises the same typed projector and confirms normal port clear pixels,
but not the X server or Wine. The regular observer Python suite covers the
bounded route, acquisition failure cases, receipt publishing, handshake,
and cache-only role orchestration with generated data.

### Original-only end of open letter, PC536 → PC718

`story-last-letter-virtual` is an independent owner/main, verified-cache-only
NoSync diagnostic. It reuses the complete original-only PC536 validated
prefix, then follows this fixed `scr0001` continuation on the same owned
window. It never launches the port, bypasses a wait, or clicks at PC718.
Terminal PC718 is deliberately before the next panel-hide/ordinary-mode
room handoff. It says nothing about that handoff, audio or parity.

| Old → next parked click wait | Timed full-width cells | Other prerequisite |
| --- | ---: | --- |
| 536 → 556 | 6 | PC536 clear; coherent cursor 538/544/546/552/554 |
| 556 → 596 | 55 | — |
| 596 → 626 | 48 | — |
| 626 → 648 | 16 | — |
| 648 → 668 | 19 | PC648 clear; coherent cursor 650/656/658/664/666 |
| 668 → 688 | 10 | — |
| 688 → 718 | 5 | PC696 literal 2000 ms timer; PC698 typed stationary cohort, no new input |

All waits need the same owned XRecord input path, pinned live script and
independent stable visible wait-book gate. Book locations are taken from
live native control geometry, not port coordinates. The two erase windows
need the existing old-ink and unchanged-art acceptance criteria with
different old-text-only apertures: `[58,120,580,144)` for PC536,
`[58,144,580,168)` for PC648. Neither intersects the new page's first
row at y48 or the outgoing book. The authored software port erased 917/917
and 1077/1077 qualifying ink pixels in those apertures, respectively;
native visibility of the same regions is unverified. The observer returns
NOT_RUN if the independent evidence is absent; it does not lower the
threshold or infer a clear from the script cursor. Cursor PC698 is observed
for at least 80 ms between distinct coherent acquisitions, not inferred
from elapsed time alone; this observes the source-pinned post-timer cursor
hold, not a measurement of its full native duration. The preceding owned
gesture's release may finish after the timer has begun; there is no new
gesture until a later independently eligible wait (PC718 is not clicked).

Budgets are derived from authored text and the separate literal timer with
bounded per-edge slack. The added route uses at most 41 seconds and is
also limited by 157 seconds from starting the original-only prefix.
The protected worker’s 420-second ceiling is unchanged. Successful output
`OPENING_STORY_LAST_LETTER` contains only the fixed status, two bounded
erase receipts and the stationary timer classification. It never reports
a broad `ORIGINAL_PAIR` pass or exports frames, cache entries or audio.

Author-resource software control, after Godot editor import, with the same
disposable NoSync configuration as described above:
`URGAL_SR_DIR=/local/disposable/game godot --headless --audio-driver Dummy --script tests/kogado_hy/test_hy_opening_story_prefix_live.gd -- --last-letter`.

### Optional matched PC444 long-hold intervention

The owner/main-only `story-clear-pair-hold-virtual` workflow mode requires
`cache_only=true` and `diagnostic_nosync=true` and retains the ordinary
`story-clear-pair-virtual` mode unchanged. Both roles take exactly the same
earlier route as the short gesture; only the PC444 click is scheduled for
a 220 ms hold. Delivered server events must authenticate the same button,
receiver and coordinates with a server-held duration of at least 200 ms
within the 290 ms budget. Ownership, focus and Button1 held state bracket
periodic independent captures. Focus loss/invalid input receives cleanup
only and cannot produce an eligible release.

The fixed receipt reports `late_held_pixels: old_ink|erased` only after a
bounded series and the last two separated late samples agree, using each
run's own settled PC444 ink plus background controls and typed state. A
qualifying clear still requires the existing repeated independent optical
proof before timing is published. A sparse/torn series, unrelated fade,
unmatched state or changed button returns a bounded refusal. Late
retention means "present in those held captures", not "proved present until
release"; held erase means "already erased in verified held captures", not
strict onset or scanout. If the held-sample gate refuses after a verified
pair, `held_reason` names the first rejecting count, timing, state or
optical gate from a fixed allowlist. No reason is attached to unverified
input or cleanup. This uses the previously gathered samples, not an
additional capture, and is not an erase observation. A separate `timing_reason`
on long-hold timing refusal identifies release preparation, immediate post-up
ordering, frame-clock checks, or final receipt consistency. A release-preparation
refusal means any release was cleanup, not an eligible input witness. A future
late-held-only report would need a fresh ownership check and a verified pair;
it must remain distinct from first-erase timing and never count as paired
latency. These reason labels disclose no timestamps or pixels. Matching results are not gameplay parity. No raw
pictures, source resources, drive fetch, or cache upload are enabled.

### Original-only room handoff, PC718 → PC790

`story-room-handoff-virtual` is a separate owner/main, verified-cache-only
NoSync mode. It reuses the successful original-only PC718 prefix in the
same owned process/window while leaving the existing PC718 mode unchanged.
Only the settled, optically corroborated PC718 gets one delivered Button1
pair. The passive observer then needs these ordered source-pinned states:

| Witness | Source interpretation and bound |
| --- | --- |
| PC720 | observed immediately after hide at PC718; not a visible-animation claim |
| PC736 | after ordinary mode PC726 and literal timer PC734; former Novel parent not both visible/enabled; two coherent samples separated by at least 80 ms |
| PC750 | observed after room commit selector 3 at PC748; not a rendered transition claim |
| PC758 | after literal timer PC756; no visible Novel parent; two coherent samples separated by at least 80 ms |
| PC790 | after speed PC764, show PC766, and 33 timed cells; exact typed click wait with Novel hidden and a stable ordinary room image |

If a transient cursor is missed, the mode explicitly refuses rather than
crediting it from a later cursor. PC790 is never clicked. The final RGB
gate uses the already known ordinary Mes window alignment (including the
text body, separate close/control regions) and disjoint coarse artwork
checks for the window, wardrobe, calendar region and upper strip. Those
art tests distinguish stale letter, black, and an ordinary panel over the
wrong/incomplete room, without requiring matching port pixels. The terminal
typed cursor, artwork and ordinary-panel failures have separate fixed
refusals. There is no audio result, broad parity result, evidence export,
download fallback or cache write. The handoff is capped at 11 seconds from
release, with the existing 420-second protected worker cap unchanged.

The optional authored software control `--room-handoff` for
`tests/kogado_hy/test_hy_opening_story_prefix_live.gd` uses pinned authored
assets and a disposable NoSync configuration. It proves only normal port
input and offscreen behavior, including the visible room-art controls;
it does not establish stable native cursor samples or native pixels.

### Ordinary room dialogue, PC790 → PC956 (before ENV12)

`story-ordinary-room-virtual` is a separate owner/main verified-cache-only
NoSync original-only mode. It follows the strict room handoff in the same
owned session, leaving the existing PC790 mode terminal untouched. It
issues eight owned natural gestures, at 790/812/834/856/868/890/912/934,
then stops at PC956, without clicking it, loading a save, enabling Skip,
or making a choice. The pinned script clears the ordinary body before
each of these eight new texts (31/40/36/23/47/42/32/46 timed full-width
cells). Speed 200 from PC764 gives 150 interval units at Config 100%; the
native 30 Hz logical update advances 100 units, nominally 50 ms per cell.
Each wait gets this source budget plus 1.5 seconds of slack, bounded by
32 seconds for the whole added route. The protected 420 s ceiling is
unchanged.

Each wait retains the typed A01/CRC and exact code pin, ordinary-mode
ownership (Novel parent not both visible/enabled), independently visible
room art and ordinary body/right controls, and an actual bright component
inside the MesWait crop (612,452,20×20). After each click, both the loss of
old bright text pixels and new bright text pixels must qualify before
another gesture. A typed cursor over a stale dialogue image cannot pass.
These are within-run text changes, not equality with port pixels or proof
of an erase-onset time. Refusals carry a fixed reason and expected
cursor; the mode publishes no screenshots, audio, or cache entries.

The next distinct boundary is **not crossed** by this mode:

- At PC956 the script would push the literal environment slot 12. PC962
  executes short-form environment play (0x8E), with immediate continuation
  cursor PC964. PC964 pushes 2000; PC970 invokes the timer, with parked
  cursor PC972. PC972 clears the ordinary body; the next wait opcode PC992
  parks at PC994.
- This is pinned bytecode evidence, not proof the original dispatched or
  played audio. A separate explicitly selected probe could own exactly one
  PC956 gesture, passively require coherent source-pinned PC964 and ordered
  PC972 timer observations, then require a visible stable PC994 without
  clicking it. A missed transient is unobserved rather than inferred;
  game audio still needs an independent owned capture and quiet control.

The authored `--ordinary-to-956` option of
`tests/kogado_hy/test_hy_opening_story_prefix_live.gd` checks the ordinary
software frames, direct controls, markers and old/new text turnover. It
also checks these ENV and timer operands directly in the pinned source
without dispatching them. Use a disposable NoSync profile alongside the
approved resource archives and pinned original executable. Godot reads the
binary's authored forms without executing it; the fixture refuses a
fallback component layout.

### ENV12 original selection, PC956 → PC994

`story-env12-selection-virtual` is a separate owner/main verified-cache-only
NoSync diagnostic. The existing ordinary room mode still stops at PC956.
This mode only receives the successful PC956 endpoint in the same
in-memory original window/process. A failed prefix never gets another
gesture. It rechecks the coherent PC956 original state, envelope of
room/body/controls/book pixels and that ENV12 was not already selected
before authorizing one normal XRecord-verified down/up pair.

The exact short-form ENV opcode at PC962 calls through 42703A to 436804,
then the native handler at 42703F stores the ID at SNAP+0xE850. At parked
PC972, repeatable coherent reads must show slot 12, not an inference from
the elapsed time or an unobserved PC964 transient. Full window ancestry
and X authority are revalidated at the continuation and owned actuation
boundaries. Each read, even without an RGB frame, is separately bracketed
by exact owned window, PID, focus and geometry checks. Finally exact PC994
must retain slot 12,
stable visible room/dialogue/book evidence and actual text turnover.
The original remains unclicked at PC994.

The fixed report describes an original-only script selection observation
or a controlled refusal. It does **not** attest decoded or audible output,
audio latency, rendered parity, or anything on port/Android. Raw frames,
scope tokens and acquisition clocks are not exported. This uses the
existing protected cache hit and worker timeout; the additional pre-action
readiness is at most 1.6 seconds and the post-pair observer at most eight
seconds. It does not restore, relaunch, re-click, or add an audio sampler
between PC956 and PC994.

### Paired room handoff to the settled first ordinary wait (PC790)

`story-room-pair-virtual` is a separate owner/main diagnostic: require both
a verified existing encrypted cache and explicit matched disposable NoSync.
It does not download an original or external reference, seed/save the
cache, seal or upload images, or capture audio. The original and port
run independently with restored inputs, separate home/display/window,
and their own verified first-wait manifests. The same owned child then
continues through the typed and optical route to PC790. Existing
original-only workflows and the PC444 short/held pair remain unchanged.

The port-side seam is `hosted_port_room_route.capture_port`. Its launcher
enables the existing state projection with a fresh nonce for only the
owned port child and then runs the normal exported player scene. The role directory must be private,
the projection must be a fresh single-link owner-only regular file, and
a replayed sequence cannot become fresh merely by touching its mtime.
One frozen generation cannot cover the required optical cohort's span.
Window ownership and optical gates are independent of projection tokens.
The host brackets every typed-only timer/handoff state with the same
exact focus, mapped 640×480 origin and PID checks as an RGB sample; a
lost window never credits that timer. The sampler uses one authenticated
X11 connection and no per-sample shell commands, retaining the existing
actuator guard. Both checks count toward the unchanged 55 ms sample
bound. An over-budget sample is a refusal, not a weaker gate.

The local driver preserves the route through PC536 and PC718 before
reusing the original observer's room transition and RGB gates. A port
ordinary token additionally requires the pinned Japanese A01 source,
normal finished click wait, authored controls, speed 200 at Config 100%,
BG1260, visible MesWin and MesWait, hidden Novel layers and the safe
background advance target. At PC790, each role independently resettles under the existing room,
ordinary panel/body and visible MesWait gates on acquired RGB pixels.
Neither role clicks PC790; the separate local `through_956=True` facility
is not used here. The private result reduces to independent typed side
receipts; `OPENING_STORY_ROOM_PAIR` has status `OBSERVED` only when both
actually reach the settled endpoint. A refused side cannot count as
pair evidence. A role refusal can still leave usable evidence for the
other independently restored side; a failed restore does not start it.
The job intentionally reports `ORIGINAL_PAIR=NOT_RUN` even for a valid
endpoint receipt because it is not the generic opening comparator.

This retains the finite 420 s worker limit rather than increasing any
per-sample or per-route budget. In the worst case bootstrap and both
routes can exhaust the total cap and yield no endpoint receipt. These
are observations of an unmodified Japanese desktop route under matched
NoSync, not frame-by-frame equality, audio, default Full, Android,
ENV12 or physical display-scanout evidence. A transient sampled cursor
and state-file timing do not establish physical presentation.

Use `--room-projection` on the existing authored software fixture to
check the new projection states, room/marker/turnover optical controls
and wrong-background/wrong-speed refusals. That fixture drives authored
offscreen frames: it is not evidence that the new same-child X11 mode
has completed the route or that instrumentation did not affect timing.

[First centered actor and passive effects](OPENING_FIRST_ACTOR.md) is a
separate opt-in source-pinned original-only continuation beyond PC994.

### ENV12 audio: private admission/audit seam (not a hosted mode)

PC962 short form requests immediate **looped** environment playback of
`srse012.wav` through 436804→4186C0. It uses a separate environment
source, not the SE buffer it shares the archive with. Native 42701B/42702A
read the pending coordinates at SNAP+0xE860/0xE864. No positional ENV
opcode appears in the source-pinned A01 prefix to PC994, but a future
live control still has to verify both coordinates are zero in each arm.
Zero placement uses front VolumeSE; positive Z would instead use
VolumeRear. Rain uses a separate Rear-master path, and BGM and voice have
their own masters (see HY_ENGINE_EVIDENCE_DOSSIER.md). Absence of an
explicit authored BGM opcode near PC962 does not prove an idle mix:
there can be carried title music or stage-derived rain on the same
application stream. A correct typed slot alone says nothing about that mix.

`opening_env12_audio_audit.py` is local plumbing only. It queries the
existing authenticated Pulse graph and stream binding of **already
running** roles; it cannot start a recorder or deliver an input.
Use the actual in-memory PC956→PC994 ActionProof and its unexportable
scope object in enabled and muted arms, and a separately verified
no-click PC956 hold in the idle arm. The recorder and actual producer
must be admitted before that owned action, on the same reciprocal
null-sink/monitor and same socket identity. Every retained poll must
continue to bind that producer/recorder and non-muted graph. Empty or
late producer/recorder, owner replacement, holes/drops, short PCM,
quiet-but-stalled writes, and uncovered lead or tail are separate
refusals, not evidence of silence.

For the initial attribution control, use three independently restored
disposable profiles of the same derivation. All three have game
VolumeBGM, VolumeVoice and VolumeRear at zero; only source-appropriate
game VolumeSE changes from 100 to zero in the muted action arm. The
selector must still be observed in the muted game. Leave the application
sink-input, sink, and monitor unmuted and compare the same producer gains
across those arms. Muting a whole Pulse application stream or its
monitor can demonstrate transport silence, but cannot isolate ENV12.
The in-game front mute is still a shared SE master: unrelated action
sounds on it can change too. The audit therefore also insists on quiet
lead, covered matched quiet controls and sustained tail energy. It
reports only action-associated monitor signal (or observed near quiet),
never waveform identity, speaker output, or port/native parity.

The retained PCM lead cut is an extent known before the delivered
gesture, not an audio timestamp. The tail must have both bounded wall
coverage through the typed terminal and subsequent frame-count growth.
A nonquiet lead or unrelated signal in either control cannot certify
ENV12. The audit always emits clock=UNMAPPED for an accepted result;
there is no PCM-to-monotonic clock mapping or audible-onset estimate.
Only fixed classifications may leave the audit; no PCM, PID, route
token, socket data, absolute times or extents are exported. No profile
writer, capture launcher or hosted mode is added here. All audio tests
use generated PCM and synthetic ownership/query evidence.

### Unwired ENV12 private capture adapter

The source-profile control and capture adapter are local library seams, not
another hosted selector. The profile helper takes the byte-pinned authored
Full INI, derives NoSync plus three matched volume vectors **in memory**,
and has no writer. Before and after a capture it checks only the authenticated
private extraction's game/SR.ini against those bytes: exact canonical keys,
owner-only directory/file, no links or replaced inode. It also independently
checks the running pinned original. TGameForm's slot and VMT are
5DC740→58155C and 583650→58369C; the four master fields are +4A8 (BGM),
+4B0 (Voice), +4B8 (SE), +4C8 (Rear). ENV's script percentage is +4C0;
the front ENV buffer reads +4B8 at 4188D4 with Z≤0. The same bracketed
read verifies both pending coordinates at SNAP+E860/E864 at PC956, then
both retained coordinates at SNAP+E858/E85C and slot 12 at PC994. Parsed
settings alone cannot attest the controls an original process is using.

The adapter requires the already-owned original null sink under its
private role, its pre-admitted producer, and the trusted compiled monitor.c
in its private run. It uses the existing session launch/cleanup and
anonymous private PCM file, and never opens a public recording path.
Private read-only graph/stream queries repeat in a bounded transport
thread on the same socket and authenticated producer/recorder identity.
The action's health callback reads a lock-protected fault flag only.
The existing XRecord action callback must invoke the native-control
approval after fresh PC956 optical approval and before the actual down
bracket, then return the same-scope ActionProof. The passive idle arm
instead repeatedly requires the exact owned optical PC956 hold and has
no action callback. Neither arm clicks PC994. A timeout, drop, missing
producer, changed graph, bad profile, or missing fresh action approval
prevents a verdict; recorders are stopped under the existing owned
session cleanup. The adapter returns only an in-memory audited verdict
and leaves no PCM in that verdict. No common sample clock is inferred.

This budgets one short recording around the endpoint (up to 13 s, on top
of the already completed prefix), not three full original playthroughs
inside 420 s. Obtain actual isolated-arm wall times before attempting a
three-arm host mode. If the total cannot fit, report one arm as one arm
or design explicitly authorized separately attested executions; do not
reuse the enabled state for the muted control, restore into PC956, or
omit the quiet controls to meet a CI timeout. The successful synthetic
fixture covers enabled/muted/no-click lifecycle and ownership; it does not
exercise actual Wine or Pulse transport or change real settings.

### Protected original monitor arms

`story-env12-monitor-virtual` (worker selector 12) requires reviewed owner/main,
cache-only, and NoSync, with no locator, export, or cache write. It installs
the same independently provisioned, self-tested monitor fixture as the title
audio tests. The pristine original calibration still uses its ordinary
NoSync profile. After calibration exits, the worker re-extracts the same
digest-verified ZIP and derives exactly one independent profile before
starting the new original role. The default `env12_arm=enabled` retains
exactly the previous behavior and receipt. Two opt-in controls are scoped
to this workflow mode only:

- `no-click`: BGM/Voice/Rear=0 and front SE=100. After the owned PC956
  prefix, there is no action callback and no injected input. A passive
  XRecord subscription to the exact client's keys/buttons stays live
  across the lead and hold, and any delivered key/button invalidates the
  trial. Repeat bracketed typed PC956 and independently visible ordinary
  room observations through a bounded hold of at least 6.5 seconds; a
  blinking book on an otherwise positively attested wait isn't a lost wait.
- `game-muted`: BGM/Voice/Rear=0 and **game master** SE=0 in the freshly
  derived profile and live native reads. Execute the same single approved
  natural click, selected parked timer and untouched PC994 optical stop.

Each invocation calibrates then re-extracts afresh. None changes the
user's or default profile, reuses a clicked instance, or mutes the Pulse
sink, monitor or stream to simulate game-layer quiet.

Both action arms require the existing optical PC956 route, fresh XRecord
approval, selected timer and ordinary PC994 terminal. Actual native gains
and zero raw position are checked before down and in the post-tail terminal,
or repeatedly at PC956 for the no-click control. The recorder has a quiet owned lead, independent bounded Pulse
polling and an owned tail. It never clicks PC994. Browser, port, or desktop
audio does not stand in for the original process. The monitor and raw PCM
remain in the disposable role; recorder/role shutdown and temp teardown
discard them. No game recorder media is exported.

The only public sidecar outcomes are fixed `env12_monitor_unverified`,
`OWNED_MONITOR_SIGNAL` or `OWNED_MONITOR_NEAR_QUIET` (observed rows always carry
`clock=UNMAPPED`). Every control result also carries its own fixed
`arm` label; neither a default receipt nor the other control's receipt can
substitute. A refusal, absent producer or selected id does not count as
quiet. No isolated arm attributes energy to ENV12, demonstrates audibility,
establishes onset, or compares either runtime with the other. A separate
correlation still requires independently admitted and comparable coverage,
with quiet results on both controls; a control that reports signal is
evidence against isolation, not a confirmation. Generated fixtures cover wrong/missing passwords via the
existing authenticated cache path, absence of source fallback/public media,
fixed manifest acceptance, staging symlinks, route and timing refusal, and
monitor cleanup. The worker ceiling remains 420 seconds; real headroom and
producer admission are not established by these fixtures.

### Paired ordinary room waits through untouched PC956

`story-ordinary-room-pair-virtual` (selector 13) is a separate owner/main,
cache-only, NoSync desktop observation. `story-room-pair-virtual` still stops
at PC790. The new mode reuses the exact calibrated original and private port
room drivers; original and port roles start separately and re-extract the
same authenticated ZIP between roles. The port VM projection needs its
own fresh nonce, monotonic records and matching window owner, independently
corroborated by live room, panel, text turnover and wait-marker pixels.
The original uses the source-pinned native cursor and independent optics.

Each role has the same bounded nine ordinary waits:
790, 812, 834, 856, 868, 890, 912, 934, and 956. There are eight owned
gestures in this tranche (32-second ceiling); the final wait is observed
without clicking it. An omitted/replayed approval, stale sample, lost role,
skipped wait or image failure cannot certify the route. The fixed public
receipt gives the first bounded refusal per role or two observed endpoints.
It exposes no frames, nonce or timestamps. This does not compare pixels,
establish visual or audio parity, select ENV12, or validate Android.

### Protected port-only ENV12 monitor sidecar

`story-port-env12-monitor-virtual` (selector 14) only accepts owner/main,
verified cache-only and NoSync. It uses the pre-existing original role
solely for private visual calibration, then restores the authenticated
ZIP and measures one new port role. It has no original measurement
result, source fallback, cache rewrite or artifact upload. The owned
port role has an exact fresh private nonce, `port_room_state` and
`port_env12_state` both enabled, and the existing scoped letter-state
driver. The Player explicitly requires the PulseAudio driver for this
projection. A normal paired PC956 invocation has neither the opt-in nor
the distinct `env12 pre` token; it continues to stop without input.

Starting from the exact re-extracted authored Full INI, the private port
copy derives NoSync, BGM/Voice/Rear=0 and front SE=100, checks the same
bytes before and after the trial, and independently checks the actual
Player settings. The live typed projection requires A01's pinned code,
the ordinary room, no preselected ENV12, and zero pending position. After
the existing single owned XRecord click, PC972 must be parked on its
timer and PC994 must settle with its ordinary text/marker transition.
Both post-action brackets require one authored ENV12 VM command, zero
active and Player placement, and the actual Player loop loaded/playing
at the front gain—not merely the selector, and never merely the monitor
classifying audio. The final wait is not clicked.

The sidecar reuses the isolated Pulse graph, admitted exact receiver and
monitor processes, quiet lead/bounded tail and disposable private PCM.
No plaintext product audio, captured metrics, nonce or time intervals
are exported. `OWNED_MONITOR_SIGNAL`/`OWNED_MONITOR_NEAR_QUIET`, if observed,
only classify this one owned port transport with `clock=UNMAPPED`; no
native equivalence, speaker output, onset, or effect attribution follows.
The authored Godot/Dummy controls `--env12-projection` and
`--env12-no-call` verify the positive route and refusal when only the
VM-to-audio-manager handler is disconnected, even though the VM still
selects the event. They do not run Pulse or prove displayed pixels.
