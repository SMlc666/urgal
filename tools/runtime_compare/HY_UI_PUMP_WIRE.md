# Hy inline input-pump readiness, SR exact build

This is a second typed source beside the generic VM dispatch collector, not a
new method per route. It does not create input, scan memory, hold the game,
or claim that pixels reached the screen. Load it only after the existing
owned-process launcher checks the disk EXE SHA-256. The probe independently
checks x86 Windows, main module path/base/size and the exact code anchors.

For disk build `2acc9a82…`, `0x4167e4` is the common UI pump. At its entry,
`0x41f11e` / return `0x41f123` identifies the native blocking UI wrapper. It
supplies the global Hypatia renderer in EAX, and the waiting supervisor in
EDX (copied from EBX). `0x41f0f5` clears the completion byte `+0x34`.
The supervisor global
`[0x5dc744] → 0x583954` is bound at `0x4158aa..0x4158b5` to the constructor's
type (`0x584824`), and dispatch through `0x41eec0` uses that same instance.
That global must agree with both owner registers, and the renderer global
must agree with EAX. At `0x41f123` the wrapper loops only when
`+0x0c` and `+0x34` remain clear.

For the first enabled surface, its direct wrapper caller return
`0x41fed0` is after init, transition, panel attachment and input setup, not
during startup. This call site is evidence for the component state, not
an admission requirement: one common pump can serve several surfaces.
`0x41febe` clears the supervisor's title-close byte `+0x39`. The global at `0x5dc75c` binds the typed TTitleMenu
(`0x58a4e4`); its initialized byte at `+0xa4` and copied button pointer
`+0xac` come from `0x442c6c`. Its RTTI field table at `0x58a520` names
the outer TitleMenuPanel at `+0x50`, inner TitleMenu at `+0x54`,
and BtnStart at `+0x58`. The outer panel was attached
to Hypatia's `+0x4d8` root through `0x41bb98 → 0x4d4e4c` and the native
component parent slot is `+0x2c`. The embedded DFM declares
`TitleMenuPanel → TitleMenu → BtnStart`, not a direct button child.
Both panels and the button must be enabled and visible (component `+0x24/+0x25`). Two consecutive matching identity
and validity samples reject torn readiness.

A single first admitted callback per launched process reports
`{"schema":1,"event":"hy.ui.pump","fields":{"surface":"title","start_ready":true}}`.
A different immediate caller than the common blocking wrapper, a
pending/closing owner, a detached or hidden/disabled component, or a
changed binding gives no admission. An unreadable admitted context emits one fixed
`context_unavailable`; host decoder rejects other shapes, injected data,
and untyped values. Addresses and samples never cross the callback wire.
The adapter offers a host receipt timestamp only. More surfaces may add
fixed typed bindings at this same pump; profile data may not supply hook
addresses, pointers, process IDs, or commands.

## Passive title candidate pair

On the same exact Windows game/cache staging (and Frida version), run
`py -3.12 -B tools/runtime_compare/capture_hy_inline.py GAME --title-census`
instead of providing a port tree or a route. This uses only the existing
UI pump; it never sends input, changes options, or starts the VM observer.
A successful bounded result is
`{"status":"candidate_pair","controls":["start","free_play"]}`.
A refusal is `unavailable` with a fixed reason, never an empty menu.

The worker ID (`owner+8`) must agree with the common pump. In that same
pump invocation, the entry and return must see the same current Title,
root, live `+34..+38` child membership, button bindings and clipped layout.
The typed Title fields `+58` and `+68` identify Start and Free Play; each
must belong to the same inner menu, with its own `+b0/+b4` OnClick code
and Title receiver (`442EA8` / `443070`). `+6c` Rank is not Free Play.
Refuse an active capture, nonidle input, broken membership, replaced
objects, or a possible higher-priority overlap. The launcher separately
requires its owned 640×480 foreground window when accepting the result.
No addresses, coordinates, marks, or raw tree are emitted.

These are only two live candidate controls, not a complete title inventory
or evidence of hover, input consumption, presentation, or audio. The
generated Gum test exercises both native brackets, including replacement
at the same geometry; it does not establish any stock-run result.

## Opt-in title Free Play observation (native receipt, not sender attribution)

A caller with an approved disposable stock fixture may explicitly choose
`capture(game, None, title_action="free_play")`. This is not enabled in the
passive workflow or default CLI. A fresh launch only: observe its live
Title offer first; the scoped action implementation currently supports
Free Play, not Start. Derive a point from the same live clipped button,
require a newer actual 4D839D hover path and recheck the owned HWND.
No fixed click coordinate or second action.

After the single ordinary down, accept only the exact native captured
path and the button's down byte (+51h, 4D87BE). The normal unretried up
is released even on an insufficient held witness, but cleanup does not
earn a receipt. The exact build's common pump must then contain the
single type-2 release at that point under the same capture and own
worker. Only the observed entry and normal return of its real
`BtnFreePlayClick` (443070), on the same Title owner and inside that
pump's release bracket, followed by queue drain, yields a native
observation. Revalidate the current typed Title, Free Play button and
its method/receiver at callback entry; the same receiver register from
an old binding is not enough. Do not re-require the pressed flag or
capture links at OnClick. The hook does not invoke any game method.

The independent sequel checks the newly attached, active
TSongSelectMenu's own idle input route (422168, 4D66D0, panel key owner
449390) on a later pump. It neither clicks Play nor selects a chart. A
native callback can be observed without adequate sequel evidence;
`selector_ready=false` is not parity. Neither SendInput's return,
a native press alone, nor the next screen proves the sender of the
native event. The result deliberately retains `host_attributed=false`.
A [Win32 mouse event tag](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-mouseinput)
can identify delivery only at the corresponding GUI message. The existing
samples do not bind that message to the exact engine FIFO record later
consumed by the worker. A reused queue slot, matching coordinates, or close
timestamps cannot substitute. No audio, frame, timing equivalence or route
completeness is claimed.
No new protected run is enabled by this adapter.

## Cold original replay settings

The raw explorer uses the existing verified disposable `RUNNER_TEMP/run/game`
original. Each fresh pair must start with exactly the staged `SR.ini` bytes
and the pinned executable/manifest; the original is allowed to change its
settings normally during the pair. The ordinary Config repertoire includes
persisted frame-mode writes (`FPSMode=Full`, `30`, or `NoSync`). A later
cold-pair verification of a reused changed INI would otherwise reject the
same original as an unsupported build. The earlier expanded real run #712
reached the FPS30 control and then failed its pre-provider verification for
remaining pairs; the actual changed file was not reported in that run.

Retain the exact authenticated initial INI in memory. Only after the
existing owned original child reports successful closure and its RPC waiter
is reaped, recheck the owned directory identities, regular single-link
bounded INI, unchanged regular executable identity and digest, and manifest.
If the INI changed, atomically replace that one file with the exact staged
bytes and re-verify. The next pair's right and left admissions both require
the original baseline. An unclosed child or refused ownership/integrity
check retires this replay scope; it cannot trigger another launch or a reset
of foreign paths. No system/save file, other setting source, original media,
or executable is reset. The scalar `cold_ini_outcomes` records only bounded
unchanged/restored/refused/not-closed counts. Generated FPS writes reproduce
the previous strict-pin refusal and verify the closed restore, but the stock
cause is not confirmed until the next actual original run.

## Owner-only live original-led diagnostic

Select `hy-sr-title-explore` and `hy_rhythm_source=cache` in the existing
native-profile workflow, leaving other inputs at their defaults. It uses
only the exact existing portable fixture and the shared continuous explorer:
retain one original and one ordinary Godot pointer-channel child from the
scoped Title discovery through the sole supported Free Play edge. The
retained profile has the pointer adapter's distinct scene/selection fields;
the source Title has no selection. Unknown Start coverage is explicit; the
rest of the original Title is outside this scope. The common explorer's
catalog check classifies this partial root as unknown, even if both ready
endpoint labels match. An unobserved counterpart offer in a partial catalog
does not become a missing-action difference; a positive jointly offered
action can still proceed, never an unobserved port-only control.

The diagnostic reports any captured native Free Play callback and
independently input-ready selector. It withholds the stricter comparative
action window: the generic explorer does not credit the action or send a
corresponding right gesture from an unproved left acceptance. Exit 3 still
means a complete native observation with that deliberate comparison
refusal, not a test pass.
If the release queue was sampled empty, a separate optional `native_only`
result can show that the exact Title callback entered and returned once in
that same owned pump, with the freshly rechecked hold at entry and an idle
queue when that pump returned. A later, distinct owned pump must attest the
same ready selector binding at entry and return, with the host window still
owned and foreground. The check uses the existing native-result budget.
The first empty sample cannot identify a type-2 record consumed inside the
pump. This is only a native callback and sequel observation; it preserves
`callback_outside`, `host_attributed=false`, the strict comparison refusal
and exit 2. Unreadable, duplicate, changed, unclosed or late evidence cannot
earn readiness. Do not infer sender identity from the Windmill or selector.

The same existing owner-dispatched lane can separately report a non-gating
`semantic_observation` after a newly observed exact Free Play callback and
independently closed active selector (including a qualified native-only
observation) in that attempt. The original remains alive; a new bounded
RPC on the **existing** UI pump checks the same private selector binding
at a newly entered and closed pump. It cannot use the already latched
action result or an already-open pump. The ordinary retained right port
rechecks its independently authenticated Title offer, performs one real
pointer action and requires its own dispatch receipt and newer CPU-settled
destination. While that right child remains parked, a second distinct
fresh native selector observation and right parked-view check qualify
the two semantic endpoints. Only successful cleanup of both owners seals
the advisory. No old public receipt causes a host action. Both strict and
render comparison remain `not_run`, original host attribution remains
false, both catalogs remain incomplete, and no descendant action is sent.
These are fresh semantic endpoints in retained processes, **not**
simultaneous frames, continuous scope or elapsed-time equivalence. The
original and right transition windows have not been compared.

For example, [run 423](https://github.com/SMlc666/urgal/actions/runs/50945236507/job/157271105281)
reported `same_empty_pump_returned` and `selector: ready`, with
`host_attributed: false` and completed owned cleanup. It remains a real
historical original-only semantic observation, not a host acceptance or a
paired result; no further right gesture was issued in that run.
[Run 543](https://github.com/SMlc666/urgal/actions/runs/51568494938/job/159381168477)
subsequently observed the same native-only original and an actual ordinary
right action reaching the CPU-settled song selector **after** original
cleanup, with strict/render comparison still not_run. The new retained
lifecycle and fresh endpoint checks have generated provider and independent
two-child protocol/cleanup controls, not a new original execution.

No Drive fallback, save-slot operations, WGC, or raw artifacts are added.
The passive title-census profile remains read-only and unchanged.

## Hosted route

The shared Native runtime profile workflow selects Hy or Entis, each
with its own pinned original, rules and input/observation adapter. The
Hy route stages a fresh copy of the verified archive, changes only
the disposable window-mode setting, and uses the proved menu-pump
state to admit one ordinary click on the owned 640×480 game window.
The original stops at the selected VM wait; the Godot side runs the
same authored asset set independently through its real input path.
It needs the Hy codec on Windows as well as Linux. The summary exposes
only the logical checkpoint comparison and fixed failure reasons.

For diagnosis only, the host may read `progress()` before owned-process
cleanup, displaying only one fixed stage name from `hy_sr_ui_pump.PROGRESS`.
It reports the furthest proof reached: `no_pump`, `pump_seen`, `common_wait`,
`wait_context` (live owner and renderer arguments at the common wait),
`owner_verified`
(global and state checks), `title_verified`, `panel_verified` (outer), `menu_verified` (inner),
`start_verified` (one full sample), or `ready` (second matching sample).
No intermediate stage authorizes input. The accessor reads no game
memory, exposes no native values, and sends no extra callback messages.

The pinned SR executable enters the SROP.mpg playback routine from
`0x41fbe0` before dispatching the title at `0x41fbfc`. The pinned
asset's MPEG-1 video stream lasts 188.95 seconds. Leave it unmodified and
allow 230 seconds for title readiness; the 100-second VM wait starts
only after the normal Start click. Timeout still never authorizes input.

## Authored title hover: what input and playback attest

Run `tests/kogado_hy/test_hy_ui_sounds.gd` with Godot, `--headless
--audio-driver Dummy`, and `URGAL_SR_DIR` pointing to a privately staged
authored SR fixture. Leave `KOGADO_SR_DIR` unset so the isolated host does
not launch before the fixture is ready. Without the resource variable this
entry point still runs the asset-free UI and channel tests.

The authored test sends an ordinary buttonless viewport motion into Start
after an off-control motion. It verifies one named sound request, nonzero
decoded 44.1 kHz PCM, and the dedicated software player and configured
gain. A stationary pointer cannot retrigger it. Zero volume must still
decode and start transport but leave it at -100 dB. Removing only the
title-hover request or only the transport Play call yields separate
`request_missing` and `playback_missing` results.

In the pinned original build, the title mouse-enter handler (0x442e30)
requests the named system sound before writing the focus tag. The shared
system-sound routine (0x419280) can report success when its audio owner is
absent, and it can publish the sample key after a failed buffer Play.
Neither focus, a named buffer, nor the sample key is playback evidence.
The existing UI-pump observation therefore cannot make this an original
audio comparison. The port test does not measure the output waveform,
speaker playback, timing, or Android.

### Title music and Load release: captured software mixer frames

Use the same fixture with an isolated Godot project:

```bash
env -u KOGADO_SR_DIR godot --headless --audio-driver Dummy --path . \
  --script tools/runtime_compare/drivers/hy_title_mix.gd -- "$URGAL_SR_DIR"
```

The driver taps separate software mixer buses for the title BGM and system
UI sound. It requires actual finite mixer frames for both active and quiet
controls: title music with no click, music muted, no activation on Load
button down, a live system cue on matching release with continuous music,
and a muted click whose transport still starts. No slot is selected. The
driver reports fixed phase labels only, not the captured audio.

In authored runs the probe passed repeatedly. Rerouting only the live title
music or only the still-playing Load release cue away from its expected
bus produced separate missing-signal results. This does not establish
original native playback, output at a speaker, Android behavior, or
waveform or timing parity.

### Re-run these checks from the existing Hy cache

Select `hy-sr-port-authored-smoke` in **Native runtime profile** on main.
The opt-in path restores only the existing verified encrypted Hy cache; a
miss stops without a Drive request. It runs the Godot port, never the
original executable. The cases include authored viewport hover,
independent title music and release-audio mixing, and room effects in
Normal and Simple, six intermediate phases each for closing and reopening
the dialogue box, and the A01 Ctrl-release and read-only Skip behavior. The room driver checks separate eye, wing, rain and
clock regions in submitted pixels. Omitting only the eye or wing renderer
was detected while the respective logical timers and other effects
continued; Simple intentionally leaves just the clock active in those
regions. It does not measure live display cadence, device audio or
cross-implementation agreement.

The A01 Skip case reaches the same authored room wait as the calendar
regression through Title and ordinary viewport controls. It separates release
of held Ctrl from the toolbar latch: key-up discards a partly charged wait,
while a continuously selected toolbar traverses two actually completed
operands after reloading the saved read ledger and stops at the first unseen
operand. This is a port-only software-input check, not a measurement of
physical keyboard delivery or original live timing.


### Retained natural selector continuation

The optional `hy_title_explore.py --natural-reference-reader` lane uses the
same two owned children and the same incomplete title profile. It does not
replay the original title or start a separate rhythm launcher. The helper
must be the existing local build in this run; the original chart and local
reference reader are authenticated by the existing SR01 natural profile.
The ordinary title-only path remains available without this option.

A later, distinct closed selector pump uses the existing typed Free Play
probe to witness the actual single chart row and enabled Play callback
binding. The host gets one private Play candidate for the same worker and
window. The current actual hover path and the existing normal pointer gate
must still admit the ordinary click. No other song, changed selector, key
input, or presumed chart from a title result is eligible. No new native
hook address is used. The already existing Musicu observer now supplies a
separate typed first *closed* phase-3 Perform return in this opt-in lane;
the native worker must match the selector worker, and the subsequent
existing natural timeout receipt belongs to that same fresh chart/session.
The original gesture is still not host-attributed.

Only after the original actual Perform return does the retained port
receive its own currently offered ordinary Play. Both independently
observed natural judgments are collected from the same living pair,
then the existing owned child close/save/EOF checks finish before
publication. No note key is submitted in this lane. The optional
natural source can fail before resume with a fixed functional installation
stage (UI, session/Perform/key/score, canvas clock/draw/copy/unlock/handoff,
attach/flush). In that case the same title-only observation may continue
only after the failed optional script's actual destruction; otherwise
the original launch fails closed. This is not a retry of the source gate.

The existing final-canvas comparator remains scoped to the first-L
normal-dirty composed-note ROI, not title, full frame, transition or
display scanout. Native and port clocks remain independently anchored.
Concurrent ROI comparison additionally needs a positive overlap of the
two independently received actual capture windows, as in the existing
paired natural lane. Missing optical samples or overlap remain unknown,
even if actual natural judgments agree. Only scalar relation, local motion
classification and overlap duration leave the host. No frame bytes,
local worker/window, coordinates, timestamps or trace records are printed.
The original title and Play gestures do not become accepted left actions;
strict explorer result remains `not_run`.

### Explicit Frida RPC mode arguments

Frida 17.25.2's [Gum message dispatcher](https://github.com/frida/frida-gum/blob/17.25.2/bindings/gumjs/runtime/message-dispatcher.js)
appends its binary data argument to every export call. An ordinary
Python RPC sends null data, so omitting the final mode argument does
not reliably produce the JavaScript default. In actual owner/main
run #570 the four-argument paired navigation install refused at mode
scope before resume. The host supplies every declared mode boolean
for navigation and rhythm installation, including false flags.
JSON null represents only the optional absent chart; a paired or
Space navigation still requires its chart and all mode flags must
be booleans. Plain readiness, passive census and retained title
installation use the same explicit navigation call. The separate
one-argument VM install is unchanged. Generated controls exercise
the trailing null behavior and malformed explicit modes; a real
Windows rerun is still required to establish original runtime progress.

## Shared control catalog and native release witness

Static review used only the 2,248,704-byte PE32 with SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
Addresses below are VAs for this build (RVA = VA − `0x400000`). No original
process or asset recording was needed for this review.

- `4D4E4C` binds a visual parent at `+2c` and registers the child via
  `4D929C`. The live vector is `[parent+34,parent+38)`, not the DFM lexical
  hierarchy. The common pump's Hypatia root is `+4d8`. `4D7B6C` scans
  children from the end; `4D7F30` gates enabled routing/visibility and
  half-open geometry. The published fields include `Visible +25`,
  `MouseControl +27`, `MouseTrans +28`, and `Parent +2c`. `4D7E9C` applies
  transparency. `4D839D` writes the actual next hit child at `+58`.
  The distinct button `Enabled +148` property is proved by its published
  setter `4DBED0`; it is not the base routing gate `+24`.
- The exact PE has 19 embedded DFM forms. Joining ordinary DFM OnClick
  declarations to typed receiver field slots and published executable
  methods found 123 named button bindings across 12 forms, including 13
  title/modal, 45 Config, 4 Album, 4 Song Select and 14 SubWin controls.
  These are **declarations**, not current offers. Both the title form and
  an inner panel are named `TitleMenu` in actual compiled metadata;
  lexical name alone does not resolve a runtime parent. Runtime identity is
  the live Sender, typed receiver, published field slot pointing to Sender,
  actual method pair, and current parent membership. Delphi VMT `−4c`
  is self, `−2c` class-name string, `−28` instance size, `−38` field-table
  pointer and `−34` published-method table. The observed field class refs
  are indirect; method records are size-prefixed executable addresses and
  names. Map uses the **same** callback (`42FEBC`) for 10 different controls
  and MenuWin the same `433DF4` for 9. Both read Sender's `Tag +c` and put
  it in form state; callback address cannot identify an action.
- The UI worker's release branch calls `4D8800` at `416DAA`. That release
  routine saves and clears pressed state, checks routing and bounds, then
  calls VMT slot `+30` in either its held (`4D88D0`) or alternate
  (`4D8D6F`) release leg with EAX = Sender. Button VMT `5C9E94` binds
  this slot to `4DC0B4`; after its `+148` check, it calls the common bridge
  `4D4B20` without changing ESP. At the bridge EAX is still Sender and
  `[ESP+4]` is the release leg's return (`4D88D3` or `4D8D72`), after
  the immediate wrapper return `4DC0C3`. The bridge calls Sender's
  method `+b0`, with EAX = receiver `+b4` and EDX = Sender. The exact
  outer return discriminates this pointer dispatch from calling Click
  from another context. This implementation covers buttons only; the
  base panels also have other published mouse/keyboard handlers.
- `41EEC0 → 41F204` places the event on the supervisor (`+30`) and sets
  its `+34` latch. `41F0E0` clears `+34` before entering the common pump
  and checks it on return. The integer is not a global scene ID: title
  Start and Album Exit both post 0, whereas BGM volume arrows do not post
  a scene event at all. A successor must be a fresh closed stable view;
  an in-place option needs an independently verified value. For example,
  actual Album attaches its `+50` panel (`4230E5 → 41BB98`) and its three
  page callbacks feed `452D28`, which stores the zero-based page at
  `+6c8`. Selector Back/Next write index `+7c` modulo the current list
  count, and `TStringList.Get` (`51C334`) reads the string of an eight-byte
  row at `[list+0c] + index*8`, bounded by count `+10`.

The optional `owned_hy_child(..., ui_only=True, control_catalog=True)`
loads this producer in the existing authenticated pump, under the exact
module/owned thread and fixed instruction anchors. Default drivers and
workflow dispatches are unchanged. It uses one common click bridge, not
an attachment at each game's published method. A view is requested and
sealed across entry/return of one owned idle pump. Reobservation of an
existing menu generation requires the same typed scene, selection, owner,
root, offered identities and their typed ancestor chains in another closed
pump. Every complete walk still validates visibility, bounds, membership
and routing; an unrelated changing ornament or another moving button does
not retire this semantic lease. Candidate points are taken from the latest
closed view. The watch consumes its generation and only yields a **private
pointer candidate** after a new same-binding closed pump with the exact selected point stable
across its entry and return. Before the pointer is delivered, that new
closed arm view may update a center that moved since the preceding
offer; the old location is never sent. A later observed selected-center change retires that
armed pointer even if its center subsequently returns; a new view, not
an old hit, is needed. The story/VM witness below remains unchanged. A clipped
center is not a hit. A fresh ordinary queued root move of the same
generation must carry the granted client point, complete normally, and
establish the actual native hit route in a closed idle pump. The exact
selected binding, point and independent catalog remain current: an
already-hovered button or a previously rendered cursor cannot establish
the new receipt without that ordinary move. A held input, recursive
child dispatch, wrong point/owner/thread, later different move or
unclosed callback cannot authorize the gesture. No method is called
or input submitted by this producer. Only the requested distinct
Sender/receiver/field/method on the ordinary release stack with closed
bridge and pump yields `native_click_observed`.

A real down and its unretried up can occur in distinct native pumps. A
closed held pump is neither a fresh hover nor an idle miss. Preserve only
an already certified same-generation hover internally while its selected
path remains complete: either the established child-by-child `+54`
capture with empty leaf, or the established all-selected-path-links-to-
leaf flat capture, with the actual leaf's pressed byte `+51` set, the
same `+58` selected path and typed binding. The separate story WAIT's
ordinary MouseDown/VM receipt is unchanged. A partial, mixed, foreign,
changed or ended capture without its release
bridge revokes the internal hit. A later differing root move still
revokes it. `controlHit` remains false during the hold; a hold cannot
create a new hit or authorize another press. Recheck an observed held
shape at the next pump entry, permitting the pending up record; a foreign
shape restored before the bridge is not admitted. Normal release can clear
the pressed/capture fields before entering the existing exact native click
bridge; its entry, return, selected sender and enclosing close remain
mandatory. The real #687 run skipped all seven openings but reported six
button receipt timeouts. The former clearing of an established hover
when the route returned the held (`null`) sentinel reproduces this
failure in the generated native pump harness with a separately closed
Down, held pumps, and a normal later Release in both capture layouts.
The actual game requires a fresh rerun of this correction.

The **existing** `controlPoint(generation[,waitMs])` returns null while the current
arm is pending, the unchanged point/window grant on a closed valid arm,
or just `{generation, refused}` if the native gate **retired that exact
watch before delivering its point**. Finite refusal enums are
`arm_entry_view`, `arm_entry_candidate`, `arm_entry_changed`,
`arm_close_view`, `arm_close_candidate`, `arm_close_changed`,
`arm_point_moved`, `scope_lost`, `pump_unclosed`,
`armed_binding_lost`, `watch_expired`, `arm_close_read_error`.
They describe the gate that actually failed, not why the game changed
or a general root-cause diagnosis. An entry read exception that the
existing pending arm can recover from, an outstanding unclosed pump,
and an expired host-side waiting deadline without a native terminal
proof are **not** promoted to one of these reasons. A consumed generation
cannot regain a point, newer requests clear the old refusal, and a
delivered point is not retargeted. No raw pointer or source-data output;
no alteration of selected binding, point-stability or ordinary callback
receipt.

### Ordinary queued root move and bounded native closure

Static analysis of that same exact pinned executable establishes
TGameForm's published FormMouseMove `416F9C`: it copies the client X/Y
arguments into a type-zero event and calls `416A44`. This normal queue
copies the event fields into the 24-byte record array at +358/count
+388. The ordinary `416B80` queue drain uses the type-zero branch
`416D55–416D6D`: root from Hypatia+4D8 in EAX, original client X in ECX,
client Y at stack+4 when calling `4D82E4` at `416D68`. The native picker
`4D7B6C` and subsequent actual +58 selection write (`4D839D`) establish
the real hit path; the enclosing root routine returns its boolean
result in AL. Recursive child invocations have different direct return
sites (`4D83DA`, `4D8373`), not the root return `416D6D`. One inline
observer on the pinned normal routine uses that exact direct caller,
owner, root, thread, point and selected binding both at exact move
entry and return, then the existing closed owner pump. A move can
begin before its hit path is selected, but a changed sender/receiver
or WAIT that restores the old value before return is not this
generation's move. No artificial move or private method call. The
queue may still contain other normal events during root dispatch.
The private story move projection admits that in-flight queue,
retaining its full WAIT/binding/no-capture witness; a new public
view or hover still requires empty-queue closure. The same projection
may privately recheck an already certified closed story hover through
an ordinary pending count before its actual MouseDown. It cannot issue
a new point/hit, ignore a changed selected route or WAIT, or replace
the genuine native MouseDown/VM successor proof.

Hypatia+32C/+330 are **drawn cursor origins**, not queued mouse
coordinates: `419CDA` GetCursorPos, `419CEC` ScreenToClient and the
cursor drawing path `419680` adjust those fields by -15 for cursor
index +328 >=4. Startup movie explicitly hides the cursor (see
[opening contract](HY_STARTUP_DISMISS_WIRE.md)); its ordinary queue
still receives real mouse coordinates. The common observer therefore
does not infer a hit from those drawn fields, or require rendering to
continue. Its genuine input receipt is independent of cursor drawing.

The normal supervisor `41F0E0–41F12F` repeatedly invokes the pump
`4167E4` at `41F11E`. The pump may wait in WaitForSingleObject(100 ms)
(`41682D`) or Sleep(3 ms) (`416836`) while handling ordinary work.
Polling the private point/hit RPC only between pumps can miss these
short gaps repeatedly. The existing opt-in raw point/hit requests
can now wait up to a bounded 1500 ms for the exact generation at native
closure, using the same Promise-at-close mechanism as the existing
legacy title waiting. The host keeps its previous 1.5-second deadline
and passes a smaller bounded wait, rather than widening acceptance.
An expired waiter does not deliver or retarget a point; no result can
be published while the underlying owner pump is unclosed. The earlier
actual run #680 recorded five point and one hit timeouts and seven
opening hover refusals; this source explains the flawed observation
mechanisms, not which dynamic failure occurred on every visit.
Generated fixtures test an RPC issued inside the active pump, expired
waiters, wrong/old/recursive/unreturned moves and stale rendered cursor
values. Actual ordinary native callback and successor validation
remain required.

These are partial typed pointer candidates and a passive native callback
receipt (`host_attributed=false`, `successor=unobserved`), not input
authorization, exact sender attribution, a complete action catalog, or
parity. The port must independently bind its own semantic action and
settlement; a native hit or stale generation cannot be converted into a
shared explorer acceptance. Generated controls exercise two unrelated
form types, a shared handler, hidden/disabled/replaced controls, an
occluded or transparent center, stale tags, wrong stacks or workers,
and duplicate/unclosed callbacks. No stock run is added by these tests.

### Local title-origin Load/Close

The same pinned SR executable (SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`)
has a published `TSaveMenu` receiver (VMT `58AC94`, size `10F8`,
global `5DC760 -> 58A8A8`). Title's supervisor constructs it and
sets its completion TMethod at `41FE59–41FE72`: code `4438A0`, data
the current global `TTitleMenu`. It calls `443D2C` with EDX=1 at
`420097`, storing DWORD mode at receiver `+F4` (`443D4C`).
Mode zero instead prepares Save; the distinct mode-one branch controls
the Load button, and `443E54` initializes selected slot `+10F4` to
-1. `4200AF` attaches the actual receiver's published root `+50`.
A front typed view of that root with mode 1, title-origin completion
and selected -1 is `load/none`, not a guessed save/load display
label or a route inferred from clicking title's Load button.

The published RTTI field `CloseButton` is at `+E4`; its actual
method is `4447F4`. It requests the ordinary local UI effect, writes
-1 to selection at `444842`, then calls the bound completion
`+F8/+FC` at `44485C`. The title completion checks that selection
and posts cancellation (-1) at `4438BC–4438BF`; the supervisor
detaches the Load root at `4200EB` and takes the return-to-title
branch at `420113–420117`, rather than the slot-loading branch.
These are executable-only static instructions and published field
metadata, not save contents or resource files.

The existing catalog/ordinary input path admits only the actual
`tsavemenu.closebutton` in this verified mode. It independently
rechecks the exact mutable completion, mode and no-selection state
at selected binding/hit/callback entry, as well as the common
owner/Sender/ancestry/closed-pump proof. No saved slot, load/save
operation, scroll or unknown button is dispatched. The independent
port must still report its own live Load and Close binding and a
fresh title successor. Generated negative controls cover wrong
owner, mode, completion data/code, selected slot, callback/field,
disabled and stale entry; the generated shared explorer drives
the actual port through Load and Close without selecting a slot.
No commercial-original runtime or file persistence is proven here.

### Ordinary story continuation in the same owner

The same control-catalog session also projects a stable, independently typed
`story_wait/none` with the one applicable native SubWin mouse-down callback
(`advance`). The independent [story profile](HY_STORY_WAIT_WIRE.md) supplies
the actual AVG/VM/marker/parent chain and the common confirm/dispatcher ABI.
The clipped candidate must reach the native idle hit route; the shared
ordinary input attempt has the same owner/window checks as a button.

A mouse callback alone does not authorize an advance. The existing dispatch-one
provider is reused in-process (the legacy standalone schema-5 observer stays
unchanged). Its private first-occurrence and normal-return callbacks observe
the first eligible dispatch at the old next PC and a later fresh wait barrier.
A subsequent closed owned pump must independently confirm that barrier before
the existing result can publish `native_advance_observed`, `successor=observed`
and `host_attributed=false`. The new independently observed view still
requires a fresh generation. A real loop may revisit the same static PC;
a stale latch cannot stand in for execution. No script names or text escape
this private join, and the private dispatch path does not require alias reads.
Reveal-only, auto/skip, unknown hover routes, missing/competing dispatcher
closure, changed owner, or a successor that is not a verified manual wait
leave that edge unverified. This is semantic wait progression, not evidence of
new text, physical-input attribution, timing, animation, audio or pixel parity.

Generated native pump/dispatch tests exercise Start -> manual wait -> advance,
same-PC loop, reveal/auto and stale/unclosed dispatches; the same production
Python explorer then follows a typed generated original wire into a real
asset-free Godot port and its independently emitted story wait. Neither test
is a commercial-original runtime run.

The first stock title-catalog run observed eight buttons but attempted
Album, Free Play and Start all stopped before a native callback. This does
not determine which pre-action RPC failed. Separate generated typed-title
controls reproduce two flaws of the older full-tree-equality gate: a
non-clickable changing decoration retires an unchanged semantic view;
another moving control or decoration revokes an otherwise identical
selected pointer candidate. The scoped lease accepts those cases while
selected motion, binding changes, missing controls and wrong native
hit paths still refuse. A further stock run must establish whether
this defect explains the actual observed failure.

The subsequent stock title run closed one independently matched Album
action and fresh successor, but still recorded three control-point
timeouts and one native-hit timeout. The generated already-hovered
selected-button control demonstrates a separate false refusal in the
old mandatory hover-transition rule; the new rule requires a fresh
closed idle hit, even when that exact native route is already present.
It still rejects a held input, wrong route or stale identity and needs
the ordinary click bridge. Whether this is the particular stock
hit timeout must be tested, not assumed.

A further generated typed-title control moves only the selected center
between the preceding semantic view and the next arm pump, where it is
stable across both samples. The old arm discarded the lease even though
no pointer had been delivered. The new arm returns only the newly closed
point; a change *within* the arm pump, a changed catalog/binding, or
movement after arming still retires the candidate. The stock UI's common
geometry recursion at `4D7844` adds the actual `+68/+6c` and follows
`+2c`; `4D7F30` checks half-open `+70/+74` bounds and invokes the
transparency test at `4D7E9C`. Title-specific hover callbacks `442E30`
and `442E9C` update the form's focus tag at `+d0`, not the geometry.
This evidence supports runtime geometry and the closed native hit,
rather than guessed title coordinates or a claim that stock controls
are known to move at the observed timeout.

### Closing an ordinary control refusal at the original input source

The fresh closed-capture correction was supported by the stock #693 run
(52094236386): eight native button receipts and fresh successors, but the
title's Start and Load windows still timed out waiting for a click. The
pinned executable's published Start slot `+58 -> 442EA8` and Load slot
`+5c -> 442F38` are ordinary buttons using the same method bridge as the
successful title controls. Start posts supervisor event 0 or 3 (based on
the ordinary flag check); Load posts 1. Both return through the same
`41EEC0 -> 41F204` event latch. A timeout alone does not establish that
either published method was called or requires its own hook.

The same native worker drains type 1 (Down) at `416D89 -> 4D8408`
and type 2 (Up) at `416DAA -> 4D8800`. For those two root calls,
EAX is the owned root, DL the mouse button (0 left), `[ESP+8]` the
client X and `[ESP+4]` the client Y. Exact immediate returns
`416D8E/416DAF` distinguish them from recursion. Down sets the leaf
`+51` and actual capture through `4D87C8 -> 4D7884`. Up clears the
capture/pressed latch and checks bounds before the existing Click bridge.
The routine returning AL=1 is consumption, not proof of the selected
callback.

The existing control result optionally reports one fixed, generation- and
identity-bound refused input phase: terminal reason, root Down, captured
shape, root Up, matching ordinary bridge. It never publishes coordinates,
memory, or arbitrary target strings, and the host keeps at most 96 distinct
refusal counts. The phase is not a new click acceptance condition: only
the existing exact Sender/binding normal-return and closed-pump proof
can produce a receipt. If either optional root hook cannot be attached or
its anchor does not match, both root phases remain explicitly unavailable;
the existing common bridge and its receipt remain unchanged. Story WAIT uses its existing separate source.
The generated native input control distinguishes a missing Up from an Up
that returned without Click, wrong or recursive root calls, foreign
Sender, and an unreturned bridge. A later stock run is required to
determine which explains the two residual title failures.

The selected Album page's own button is a native semantic no-op:
`452F50` (PageBtn1) returns without calling `452D28` when `+6c8=0`;
`452F64` (PageBtn2) does so when `+6c8=1`. The port's ordinary selected-page
release dispatches the existing same-page command without forcing a repaint.
When no fresh canvas is submitted, an owned semantic no-op can close only
on the same independently rebound current input projection at its matched
release and subsequent settlement; unbound repaint, stale ownership and
duplicate release are refused. The START-only audio window may close
against that retained projection, but full fresh-frame media profiles
still require a fresh frame. These offers do not establish native
press/hover visual equivalence or a stock parity result.

### Pending ordinary input is not a changed native capture

The stock expanded #702 run (52101046310) produced both
`armed_binding_lost/not_seen/not_seen/not_seen/not_seen` and
`armed_binding_lost/consumed/changed/consumed/lease_refused` across
ordinary menus, while other occurrences of the same buttons settled.
The worker's +388 count is the separately enqueued normal GUI record
count, not a member of the native +54 capture or +51 pressed lifetime.
Generated exact worker controls reproduce both terminal phases on the
former production code: the queue acquires Down after the certified
idle hover, or acquires Up after an authentic captured Down has returned
but before the enclosing pump closes. The typed binding, capture and
pressed fields did not change. A different input queue state alone
must not invalidate that already proved private lease.

The same owned worker still rechecks the exact full menu catalog and
selected binding/point at its closed sample, even with pending records;
this private check does not publish a view or a fresh idle hit. A
not-yet-delivered point stays pending until a genuinely idle closed
sample. An already certified hover can retain its private receipt
through the queued normal gesture; public hit remains false while a
record is pending or capture is held. The native captured shape must
still be complete (chain or flat), pressed, and on the same selected
route and owner at both its held sample and following pump entry.
Only the already pinned ordinary bridge and actual callback/pump
normal return can close the click. A new move still requires its own
fresh idle proof; an incomplete capture, stale catalog or changed
selected route is not repaired by restoration before the callback.
The independently qualified story WAIT path remains strict. A redundant
ordinary root Move at the **same already certified client point** can also
be delivered during a previously closed button hold. Its normal
`416D68 → 4D82E4` root callback is not a new hover. Preserve no hit
unless the earlier closed private hit, exact selected complete chain or
flat capture, pressed state, typed binding, point, native owner/thread
and deadline are all current at entry and the actual ordinary return.
A different point, capture shape, geometry, owner, selected route,
unreturned/overlapping move or late return cannot regenerate that hit.
The enclosing pump still independently checks the held shape and the
public idle hit remains false; only the actual ordinary Click and its
separate fresh successor can close the action.

Actual expanded run #763 closed first AnimeOn and ASkipBtnL action
windows, then refused their repeated same-control occurrences with
`watch_expired/consumed/flat/consumed/lease_refused` and
`armed_binding_lost/consumed/flat/consumed/lease_refused`, respectively.
A generated dynamically bound TConfigMenu control fixture reproduces
both exact old refusal receipts after an additional ordinary same-point
held root Move; the selected radio no-op preserves its catalog, while
the separately simulated preceding ASkip stored value changes. Removing
only that Move closes both already-closed ordinary callback paths.
The private retention correction passes that generated sequence and
strict negatives without adding hooks, native fields or new action
routes. The stock scalar does not independently identify a redundant
Move; a further actual run is needed to attribute these two refusals.

Generated negative controls distinguish these invalid cases from merely queued
Down/Up. A further stock run must determine which of the observed
#702 failures this explains; no original pass is inferred from a fixture.
