# Hy generic AVG logical-effect update

Reference: exact 2,248,704-byte SR.exe, SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
VAs below are for that PE32 (base 0x400000). These are static observations
of the executable's normal instructions, types and fields. No assets, game
scripts, audio, image contents, particle coordinates or dialogue were read.
These facts are not a successful stock runtime observation.

## One update, independent from a game route

The existing owned Hypatia pump `4167E4` is reached in the common
blocking worker. It accounts delivered logical ticks at
`416886..4168B5`, calls `41B5F8` at `4168D7`, and normally dispatches
registered method `Hypatia+480` with receiver `+484` at `41B6A5`.
At that call EAX is the registered receiver, EDX the same elapsed tick
argument; return VA `41B6AB`. For current AVG (the existing typed
`TAvgUnit` global, registered at `4209C6`), this is **4359B8**.
Its prologue saves EDX in ESI and EAX in EDI. A zero delta returns
without the update. With no modal depth/skip, it calls:

* current `AVG+6C` StageUnit at `435A62 → 42CA28`;
* current `AVG+74` SubWinUnit at `435A86 → 4329B0`.

Both receive the exact EDX ticks, and the normal skip flag in CL is zero.
This occurs for the ordinary input-wait controller regardless of script ID
or instruction position. Mode 3's scheduled release test at
`435FF7..436039` is distinct: persistent auto `+83`, skip flags, and
negative counter `+AC` can leave the wait. None of those is a passive
normal-mode comparison.

Live owner binding is the same read-only `hySrStoryWaitProfile.readScope`
already used by the normal manual input proof. The StageUnit published VMT
is `5868A0`, object extent `8B8` bytes, and SubWinUnit is `5875EC`,
extent `738`. `434745 → 428F7C` binds StagePanel `Stage+50` to current
AVGPanel `AVG+50`; `4348CF → 432510` similarly binds TimeWin `SubWin+CC`.
Publish only on the existing owner/thread/window/root with a stable
ordinary wait (mode 3, snapshot kind 1, current yielded VM, no input,
skip/auto, or modal state). Do not project a known first-letter PC.
The current AVG Stage pointer remains part of the stable root/lifetime
witness, but its published type is required only for the dependent
weather and actor reads. The separately scheduled typed SubWin clock
can prove its own actual closed delivery even when the stage type is
absent or unverified; stage-dependent facets then stay unknown, not
missing. Replacing the AVG Stage field between the actual pump/update
boundaries still retires the shared window.

## Source-driven logical fields

**Clock separator**: `432BE4..432C0A` accumulates current delivered ticks
in `SubWin+5EC` modulo 30. Both branches `432C0E/432C1D` modify the same
published TimeSep field `SubWin+D8` through `4D5070`; that setter compares
`+25` visibility. Show when phase < 15. TimeWin must be visible and
settled (`SubWin+5D9 == 1`; `432D57..432E08`), and TimeSep must still
be an actual member of that TimeWin. TimeSep itself may be hidden. This
proves its logical flag only, not the pixel becoming visible on screen.

**Weather**: `42CA4B` tests Normal display-effects mode
`005FD114 == 0`; `42CA60` calls `42C57C` for bank zero. Bank-one
scheduling at `42CA82` has a separate retained selector/gate and is not
admitted here. `429044` identifies settled Stage `+A1 == 1`. Each
weather record is `Stage+1C4+bank*22C` (current bank zero). Type is
`+C`, counter `+10`; active allocation byte `+0` is initialized
at `429191` and cleared at `429385`, and type 5 draw uses the live
mask object `+8` at `42DD52`. Only pointer presence is observed.
For type 5, `42C5C2..42C618` adds elapsed ticks, and every delivered
update reaching at least two resets the counter to zero, regenerates
the particle array once, then invalidates the back weather layer.
It discards excess ticks on reset; it does not perform one regeneration
per two ticks of an arbitrarily large delivery. Other types are unverified
by this initial projection. The current bank-zero back painter is
published WeatherBack `Stage+70`, method `42E340`; alternate WeatherBack2
`Stage+90`, method `42E6B0`, uses live selector `Stage+880`. Its bank
must be zero. Both require the actual live OnDraw code/data pair at
panel `+140/+144`, with receiver equal to this exact StageUnit, a live
parent path under StagePanel and an intersecting visible clip. No
particle positions or mask contents are sampled.

**Eyes and feathers**: `42CA95..42CAD3` iterates all three current
stage slots and calls `42C844` and `42C9A4` respectively once per
nonzero normal **delivery**, not once per elapsed tick. A bank-one
retained record has an independent gate and is left unverified.
The object-size arithmetic gives record
`Stage+61C+bank*CC+slot*44`. Slot indices are discovered from the typed
stage owner fields, not from any named story/actor. The current and
alternate painter fields/methods are:

| Slot | Current Stage field / code | Alternate Stage field / code / bank selector |
|---|---|---|
| 0 (left) | +58 / 42D4A8 | +84 / 42E47C / +884 |
| 1 (center) | +60 / 42D550 | +88 / 42E538 / +888 |
| 2 (right) | +5C / 42D5F8 | +8C / 42E5F4 / +88C |

The current painters pass their actual slot record to body painter
`42D050`, then to eye painter `42D148` for signed record+0C >= 0,
and feather painter `42D2F8` for signed record+28 >= 0 (see the
conditional calls in `42D4E7..42D543`). Body art presence is record
+4. Eye color/alpha pointers are +14/+18 and its mode +1C;
feather color/alpha +30/+34 and mode +38; in both cases actual color
must exist, and alpha must exist in the nonzero mode. A zero frame can
legitimately skip part of the paint in the zero mode. Do not infer the
existence of a drawable effect from a counter alone, and do not read
those pointed-to image bytes. A visible and bound actual painter,
independent capability fields and known normal mode are required.

The eye schedule at `42C876..42C99D` decrements its counter +20; zero
chooses 1014..1073, 1000 chooses 2090, 2000 chooses 3014..3073, and
3000 chooses 90. At even post-decrement countdown values no greater than 1014 (first
blink phase) or **3006** (single blink phase, comparison immediate
0xBBE at 42C933), it updates frame +24 to the indexed 0/1/2/1/0/1/2/1 pattern
and invalidates the slot (`42C998`). Its random dwell choice is not
predicted; only its native allowed range is checked. Feather counter
+3C increments per delivery, resets from eight to zero; only even
counter values update frame +40 to 0/1/2/1
(`42C9D3..42CA1E`). Both are logical frame states, not a measured
display duration.

## Independent profile primitive, not a new workflow

`native/hy_sr_motion.js` shares the existing story/owner scope with
the generic Hy profile. Its intended private call sites in the existing
owned UI pump are:

1. begin lease on the actual existing admitted pump entry;
2. on the natural AVG update entry (one hook at 4359B8), require exact
   return site 41B6AB, EAX receiver, EDX delivered ticks and currently
   live owner/wait;
3. normal return of that exact invocation, then normal close of the
   same owned pump; late, repeated, interrupted or stale callbacks
   cannot publish. The driver must invalidate on abandoned/reentered
   pump or lost owner, not invent a missing callback.

The primitive is installed only by the explicitly selected raw
`--control-identities --logical-motion` option in the existing
owner-bound explorer. The ordinary raw and legacy profiles are
unchanged. The same raw identity session can compose this option with
Config/drag and audio START observations: the closed input/audio packet
is retrieved before passive story motion, and independent coverage
cannot hide a known Config or motion difference. The hook is `4359B8`, and the catalog's one bounded passive
request is bound to the current fresh manual story WAIT offer; a stale,
abandoned or unsettled owner never authorizes a new click or produces a
motion result. It checks short source anchors in the exact
binary. The existing optional installation's actual returned boolean is
retained as bounded `motion_observer_install_outcomes` available/unavailable
owned-child counts. An available observer is not an active effect,
a closed delivery or a rendered frame; unavailable is not absent art.
Neither outcome changes admission, timeout or comparison. The existing
story motion request/result and the right ordinary before/after delivery
also retain finite per-window counts: `observer_unavailable`,
`admission_refused`, `window_unobserved`, `closed_unqualified` or
`closed_observed`. The right count is recorded only after ordinary owned
close; a legacy wire lacking the delivery marker is `unclassified`.
These codes distinguish a closed ordinary update with no eligible facet
from an unavailable observer or a window that never produced a qualified
closed receipt. They are not comparison events, evidence of absent visual
content, or authority to extend the original bounded deadline. The observer
returns one bounded `hy.motion.update` record at the closed
pump with a fresh ordinal, delivered ticks, independently observed clock,
type-5 weather and per-slot eye/feather phase changes, and a separate
qualified clock paint result (below). The ordinal is an observer pump occurrence
number, not a native global unwrapped clock. Aborted/unknown pump
entries leave gaps, and unseen intervals are not interpolated.

Before/after binding and state are re-evaluated at the callback and
pump close. A hidden/absent/non-Normal/retained-bank or unsupported
effect, invalid state equation, replaced image reference, or changed
painter binding has `status: "unverified"` for that facet, not missing
effect or parity. A wrong live owner, modal/reveal/input/auto state or
unclosed invocation refuses the whole record. Pointers and script
positions remain private; the result contains no asset IDs, image,
audio, script data or raw memory. Weather regeneration and frame
numbers are applied logical observations, not an actual visual render,
composition, physical display or timing receipt.

Generated controls in `test_hy_sr_motion.py` run the actual two profile
functions on an independent synthetic owned heap and exercise the
private pump/AVG callback sequence. They include different delivered
elapsed ticks, nested actual child membership, current and alternate
painters, dormant and retained effects, wrong callback/owner/thread,
stale/unclosed/duplicate leases, non-Normal display, independent missing
image-reference gates, wrong source bytes, changed state and phase
visibility. `test_hy_sr_ui_pump.py` also installs the actual source
catalog, establishes a generated fresh story offer via ordinary
callback, runs the actual AVG hook in the existing pump callback, and
refuses stale generations, wrong callback/thread and unclosed return.

On the right, the ordinary MainPlayer update passes a private optional
delivery record to the existing StageActors, window weather, and
separator updates. These functions record the actual consumed integer
ticks only when the owned observer is enabled. The observers do not
advance or freeze a clock, issue input, seed PRNG, modify resources or
render a new frame. A fresh ordinary settled story offer must stay in
the same WAIT while the independent sample is observed. Actor data
requires an actual live resting body/layer painter and non-clipped
atlas; clock requires the visible settled TimeWin; weather requires
the actual active type-5 window mask/painter and no retained bank.
The right and left may consume different delivered tick counts:
clock/weather use their own actual elapsed counts, actors once per
nonzero delivery. On the port the first actual closed delivery binds the
independent candidate identities; one accumulator can deliver before
another. Each candidate keeps its first qualified closed observation
within the same bounded WAIT. A later delivery cannot overwrite it or
supply a replaced/missing owner, and unresolved candidates stay unknown.
This does not require same-frame delivery or extend the deadline.

A first completely unknown delivery can occur while a currently bound,
already visible TimeWin is still clipped in its normal diagonal show.
`4327A4` starts the show clipped at `(640,-height)`; the existing
`432D57..432E08` positive ordinary delivery moves it toward the known
settled `(640-width,0)` (`HY_ENGINE_EVIDENCE_DOSSIER.md`). The time enable
flag `5E13D7` is independent of Novel/hidden gates. On the right the
ordinary outer AVG callback samples the separator before `tick_calendar`
and its following CPU submission. The old first-sample rule could close
before that very same visible calendar became eligible on both sides.

Only an entirely unknown first closed delivery may therefore retain this
particular private calendar binding within the same existing deadline.
The original rechecks the actual typed parent/child membership, stable
owner, geometry and enable flag at each owned pump and only permits
inward movement across a real closed delivery. No new native state enum
or draw is inferred. The port rechecks its actual positive slide,
presented state, tree/build revision and same child geometry from its
normal renderer lifecycle. Only the existing actual new framebuffer
sequence/input projection following a closed positive ordinary delivery
can advance the retained pose; an unsubmitted or zero-delta drift is
refused, and the next observer entry must agree with that closed pose.
A reversed, disabled, hidden, rebuilt,
foreign, unclosed or retired binding stays unknown. A later genuinely
settled positive clock delivery may supply the clock only; no unrelated
late facet or earlier positive counter is replaced, and no different
elapsed-tick samples are merged. Paint still needs two independently
owned opposite visible/hidden compositions. Generated native and real
Godot ordinary AVG fixtures reproduce the previous premature close and
the corrected same-owner observation, including negative lifetime and
prior active-facet controls. This is not attribution of a stock run's
unknown first WAIT to its calendar or proof of full show-animation
timing.

The same actual outer ordinary AVG callback independently supplies the
positive finite process delta. For only already qualified stable active
facets, the exact production helpers consume that delta through separate
30Hz fractions (clock tick_time_separator, Normal live actor
advance, and Normal current bank-zero window-weather
advance_window_weather). These match the native normal update cadence,
not a global performance timeout. A whole missing helper must not turn
into silent unknown merely because its internal tick recorder is absent.
Consecutive genuinely closed short scheduler deliveries that prove
unchanged accumulator where normal accumulation would differ, or
unchanged logical counter where a due normal delivery must change it,
can establish delivery:omitted only after two tick periods. The
typed bounded receipt normalizes to violates_update without asserting
any consumed tick count. A valid fractional progression or valid actual
tick receipt, moved/replaced/dormant/hidden/disabled facet, unclosed or
lost scope and an ambiguous type-5 regeneration that could legitimately
retain zero remain unknown for this omission proof. Absolute process
delta and fractions stay private. This catches a whole absent update
call, not a claim about physical frame rate. A fixed facet key aligns the relation to those
real ticks, not wall time, absolute phase, frame number or RNG seed.

The native motion observer is optional. Attach and flush its verified
AVG update listener before enabling it; anchor, attach, or flush failure
leaves it disabled and detaches any partial listener. Even a failed detach
remains inert. The ordinary semantic story catalog and input receipts do
not depend on observing motion; unsupported facets remain unverified.

The bounded rows in the actual ordinary `compare.explore` action
window use `hy.motion.effect(facet, update)`. A qualified field is
`applied` or `violates_update`; an unsupported or dormant field is
`unverified`. Unknown fields are excluded only under existing
independent aligned-payload coverage, and a known wrong update
remains a difference even when other facets are unknown. No frame,
duration, timing-cadence or whole-game claim follows from these logical rows. Absolute
logical state/counter values and private object references do not
leave the local normalization step. Only a story-wait successor emits
these rows; non-story branches use their existing semantic window.

The generated authored raw fixture stages ordinary text, then normal
date/time, wet room, actor, and dialogue commands through the product
VM. Actual Godot 4.7 Start and Advance demonstrated four qualified
facets (clock, type-5 rain, center-eye, center-feather) after the
second WAIT; dormant outer slots stayed unknown. The shared explorer
test joins this actual generated port with the independent generated
native callback projection and checks a test-only corrupted qualified
receipt. Four temporary isolated source mutations independently froze the
actual product separator phase, window-rain counter, eye update,
and feather counter. In each real Godot generated traversal, the
shared explorer reported `wrong_payload` on `hy.motion.effect` at
the exact relevant field (comparison steps 1, 2, 5 and 6 respectively).
The source was restored byte-for-byte after each verification.
These are logical update failures, not proof of missing art or
pixel-level capture. The checked-in suite's
independent qualified facet expectations will fail if the same
product progression regresses; no mutant is committed or selected
by the production driver. These are generated runs, not a stock
game success. No new workflow, per-story route, injected input or
media-acquisition mechanism is introduced.


## Clock visibility is not clock paint

The read-only logical phase above does not prove that an image appeared.
For the current live TimeSep leaf, this opt-in profile also observes the
ordinary software-composition path already used by the Hy canvas
observer (see [HY_FINAL_CANVAS.md](HY_FINAL_CANVAS.md)). It does not
redraw a panel, capture the desktop, acquire a new asset, or use a
narrative checkpoint/coordinate.

* The existing pinned dirty-draw call `4168EF → 419EAC`, same owner and
  thread, supplies the actual scratch canvas. Within its
  `41A21E → 4DB194` compose invocation, the generic panel draw calls
  `4DB113 → 4DA13C` and `4DB507 → 4DA13C` have exact return and
  runtime-register guards. Only EAX equal to the current typed TimeSep
  member and EDX equal to this same scratch canvas are admitted.
  TimeSep must be a simple allocated regular backing leaf with no
  OnDraw, a stable actual owner and a complete small unclipped
  destination. `paintScope` obtains that bounded region from live
  authored geometry; no fixed colon coordinate is used.
* Compare private before/after contents of that region during the
  selected actual panel draw. For a visible state, it must change and
  the same contents must survive the complete outer compose. For the
  opposite hidden state, no change by the panel is permitted. A
  complete successful actual dirty-copy union (`4CD314`), captured
  locked target prior to last `4ABDA8` unlock, and matching
  `4AEA48` handoff must agree with the composed region. A later
  unrelated overlay, partial copy, failed/late handoff, torn owner or
  different underlay cannot certify the paint.
* Both observations require the existing closed actual AVG update and
  an opposite observed visibility state within the same stable owner.
  The region's storage layout must agree, the hidden complete region
  must equal the visible panel's before region, and the visible draw
  must actually differ. A positive pair may produce `changed`.
  Native absence of a qualified painter or pair remains `unverified`;
  it does not claim `stationary`. These hooks are optional and
  all-or-none; unavailable paint must not veto a successful native menu
  or previously closed logical receipt. Deadline expiry keeps an
  independently closed logical sample without supplying missing
  paint evidence. A later qualified opposite-state paint augments the
  **first** independently closed logical sample, never replaces its other
  facet and clock receipts with a later tick window. The existing local row/dirty-copy observer is reused;
  dynamic region raw pixels and addresses never enter the transport.
* The port observes the actual current `SubWin.draw_calendar` branch
  before and after the TimeSep paint using its already-cached authored
  backing, dynamic unclipped region, actual `canvas_submitted` texture
  update and corresponding `avg_cpu_submitted` projection. The
  complete ROI must survive later draw work and the two distinct
  logical states must have equal before contents on the same stable
  owner. An actual unchanged pair is `stationary`; a changed pair is
  `changed`. Unknown state, backing or later occlusion remains
  `unverified`. No pixel bytes leave the local observer.

The independently aligned row `hy.motion.paint(facet=clock, change)`
is in the same generic explorer action window as the logical updates.
A qualified original `changed` and qualified port `stationary` is a
real difference even if other facets are unknown. Equality only
establishes this change relation, not pixel equality, timing,
presentation or whole-game parity. In particular the existing
logical weather/eye/feather rows do not imply their actual render
changed.

Asset-free generated controls run the actual native catalog/pump,
composition, panel, dirty-copy, unlock and handoff hook functions.
A matched opposite clock pair succeeds; wrong caller, partial copy,
late overlay, interrupted/expired frame window, and optional
attachment/flush failures preserve only valid independent logical
evidence. The actual Godot 4.7 generated authored fixture traverses
the normal Title → story wait → advance path through the shared
explorer and independently obtains its clock paint. Reversible
isolated source mutations removed the actual port colon paint,
occluded it afterwards, or changed its pre-paint underlay.
Only the first is a qualified stationary result; the latter two
correctly remain unknown. This is generated source/callback evidence,
not a stock-original observation or captured commercial frame.
