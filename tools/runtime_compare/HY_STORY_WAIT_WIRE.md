# Hy original-led story WAIT and native advance

Reference SR.exe: 2,248,704 bytes, SHA-256
`2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
All addresses here are VAs of the pinned PE32 (RVA = VA minus `0x400000`).
These are instruction and published-method/field observations from the
original executable, not an original runtime traversal. No script text,
assets, or audio data were needed.

## The actual current wait and committed cursor

- Both normal story entry and restored controller flow reach the same AVG
  worker (`42075C`, `4207E0`, and `42088C` all call `4208C0`).
  `42099F → 41BB98` attaches the `TAvgUnit+50` AVGPanel to the
  existing Hypatia root. `4209C6 → 41974C` registers the `4359B8` AVG update
  and its self on Hypatia `+480/+484`; `41B6A5` calls the registered
  pair. The story supervisor then uses the already maintained common
  blocking wrapper (`4209F9 → 41F0E0 → 4167E4`), not a new story-specific
  poll or screen search. `5DC74C → 587AB8` identifies the actual typed AVG
  (`588204`). Its live `+68` VM and `+74` SubWin are bound to that worker.
- The actual 12-byte-entry opcode table at `584844` binds `0x49` to
  `4262C0`. Its handler clears script protection (`5E13D9`), calls
  `436A48`, writes snapshot kind 1 (`404F20` at `4262DD`), then sets the
  VM dispatcher-yield byte `+64`. With neither Skip nor held Ctrl,
  `436A48` requests the active message/novel marker (`431608` or
  `4320B0`), prepares the configured auto counter and enters controller
  mode 3 (`436AC3 → 4352D4`). A timed wait (`0x48`, mode 2) and
  presentation/reveal yield (mode 5) are different. Confirm may set `+81`
  for those modes without consuming an explicit next click wait.
- The VM dispatcher's true normal indirect opcode call is `424C3A`,
  with the decoded opcode in SI. Its returned next instruction cursor
  is VM `+68`, copied to global `5E0DA0` at `424C40`. This is exactly
  `SNAP+0xDAC`, which the existing `hy_sr_dispatch` collector reads on
  normal return from `424B14`. Thus a stable mode-3/kind-1 wait's PC is
  the committed **next** instruction, not the address of the old wait
  opcode. Script ID and CRC are the neighboring `SNAP+DA4/DA8` fields.
  `VM+44` is the current script span already used by `424B55` for bounds.
  The marker and wait-kind byte do not themselves prove a later dispatch.
- A genuine new advance can go through mode 1 directly, or through a
  stage delay (mode 2/4) before execution resumes. The running branch
  `435F89 → 424A10` clears the old snapshot kind at `424A47 → 404F20`
  and resets VM `+64` before calling dispatcher `424B14` at `424A68`.
  The first new call must therefore have kind 0 and the old committed
  next cursor. A subsequent normal return with kind 1, mode 3, yielded
  and the actual committed cursor identifies a new WAIT barrier. A script
  loop may revisit the same ID/CRC/PC; a new observed execution and
  closed wait, not PC inequality, distinguish the occurrence.

## One native manual down boundary, both presentations

`FormMouseDown` (`416FE4`) queues type 1 (`416FFD`, `417026`). The worker
uses `416D89 → 4D8408`: children are selected from their live membership,
not authored coordinates; left sets pressed `Sender+51` (`4D87BE`),
then `4D87E0` dispatches VMT `+48`, the actual `MouseDown` for the panel.
`4D4BF0` invokes its registered `+E0/+E4` method/receiver with EAX receiver,
EDX Sender and CL native button. The published SubWin method accepts
CL=0 (left):

| Actual presentation | Live Sender and callback | Left confirmation registered to AVG |
|---|---|---|
| Message | MesWin `SubWin+78`, `431B54`; +E4 = same SubWin | `SubWin+208/20C` = `4377E8` / AVG, bound via `43496D → 431170` |
| Novel | NovelWin `SubWin+A8`, `4323BC`; +E4 = same SubWin | `SubWin+5B8/5BC` = `437798` / AVG, bound via `434A00 → 431C90` |

Both call `4369C4`. With zero modal depth (`AVG+88`) and mode 3, this
clears persistent Skip/Auto and calls `436ACC` directly at `436A37`.
The same release routine is also reached independently by the scheduled
wait branch at `436039`; an observation of `436ACC` alone cannot qualify
an ordinary input. Keyboard confirmations enter `4369C4` from different
callers; they are not admitted as a mouse-advance receipt.

The exact x86 stack at `436ACC` entry, before its prologue (ordinary
`THyRGBPanel` left-down method chain), has these immutable call-shape
and live-binding witnesses:

| Stack | Message | Novel |
|---|---|---|
| immediate return | `436A3C` | `436A3C` |
| +04 | current SubWin (saved EBX) | same |
| +08 | `4377F6` | `4377A6` |
| +0C | `431B74` | `4323DC` |
| +10 | actual MesWin Sender (saved EBX) | actual NovelWin Sender |
| +18 | `4D4C1F` | `4D4C1F` |
| +34 | `4D87E3` | `4D87E3` |

This stack distinction follows the actual prologues and return addresses,
not a guessed time relation. The last row is the original return of
`THyRGBPanel` Down at `4D4BF0`. When the existing optional slider observer
wraps this common panel method, Frida Gum 17.25.2 runs its entry listener
before replacing that raw return slot with the onLeave trampoline.
See [Gum's invocation implementation](https://github.com/frida/frida-gum/blob/17.25.2/gum/guminterceptor.c#L2195-L2222)
and [original caller accessor](https://github.com/frida/frida-gum/blob/17.25.2/gum/guminvocationcontext.c#L41-L45):
the caller remains in Gum's invocation frame until the leave listener
finishes. Thus the existing observer records the exact original return
both through the entry accessor and the pre-rewrite raw slot, for the
same prior certified Story hover, active pump, thread, left button and
pressed Sender. The nested release must reach that same stack slot,
`leaf ESP == release ESP + 34h`. Its matching original caller proof
replaces only the now instrumented final raw row, never using a
trampoline address as an original caller. The same leaf must actually
return normally after the qualified nested release and before the outer
pump closes. With the optional observer absent, the original raw check
remains mandatory. This does not create a hook, a new input, an
alternate route, or a new successful receipt from a changed frame.

`436ACC` stops the current wait (marker
request `SubWin+1F8` or `+5A4` goes to zero and marker is hidden), then
sets mode 1 or starts the held stage/delay path (`436B5D` or `436B64`,
which reaches mode 4 or 2). A normal return with the same old committed
cursor, owned binding, marker cleared, and mode 1/2/4 qualifies the
**native** consumption of that wait. It is not a subsequent line, first
ink, or physical delivery from the test host.

## Current read-only HUD discovery

A strict normal story WAIT is still the sole admitted manual-advance
action. The same generic native RTTI control-tree walker also checks the
actual live front and published Sender/receiver of visible enabled
ordinary buttons. Only fields bound to this exact SubWin instance under
the current AVGPanel are identified as read-only HUD candidates. Unknown
or foreign controls, clipped/hidden/disabled fields and incomplete
generic trees are not fabricated into actions. The closed HUD receipt is
checked for stable identities on the same offer/refresh, independently
from the already established manual WAIT/dispatcher lease. An optional
unverified HUD subtree preserves the strict manual offer and leaves the
catalog incomplete. The ordinary native watch explicitly rejects a
HUD-only candidate; the host exposes it only as unsupported in the
same original-led frontier until a genuine action and independently
verified successor exist. No button-name route or new input mechanism
is introduced, and this is not yet a hide/Auto/Skip/overlay acceptance.

## Independent profile primitive

`native/hy_sr_story_wait.js` is a candidate for the existing owned native
pump/dispatcher, not a new launcher or a route script. Initial qualification
is the existing exact disk executable and owned Windows x86 module, plus
`codeMatches() === true` on its 12 reviewed short code anchors.

- `readWait`/`sealWait`: same-owner closed pump samples of live mode 3,
  snapshot kind 1, no pending/halt/reveal latch, no Auto/Skip/Ctrl, no
  modal or protection, and actual attached AVGPanel/MesWin or NovelWin.
  The live finished/visible text and marker structure and registered
  mouse-down callback must survive both samples. The candidate center
  comes from clipped live text geometry; that does not prove a hit.
  A cursor at or beyond the script span does not offer this continuation.
  After arming, the same private watch checks two exact idle WAIT samples
  with unchanged root membership, clipped point, marker and native binding.
  It does not walk the unrelated optional read-only HUD tree between those
  samples. A pending queue continues to require the existing prior closed
  hit and exact same-WAIT route; it cannot create a public grant.
  The ordinary host must separately confirm the native hit route and own
  foreground client before placing its input. A transparent center may
  remain unknown; do not guess an alternate route or claim absence.
  An already delivered point and independently certified closed native
  hover may survive an ordinary pending GUI queue count before its real
  MouseDown, only while the same complete manual WAIT, owner, cursor,
  marker, clipped point and selected route still validate through the
  existing private no-capture `readMoveWait` projection. This merely
  retains the earlier private hit; the pending pump cannot create a
  hit or return a public idle grant. A wrong move, changed owner/WAIT
  or capture revokes it even if restored before the actual callback.
  The subsequent `436ACC` and fresh dispatch/closed successor proof
  remain mandatory.
- `releaseEntry`/`releaseExit`: one pending same-occurrence native action
  bracket on `436ACC` using the stack above, exact sender, receiver and
  pressed byte. The existing owned parent must close the enclosing UI
  pump on the same thread, reject intervening/conflicting actions, and
  retire the occurrence on any unknown or torn observation. This is a
  native down rather than a release-triggered GUI button click.
- `firstDispatch`: attach to the **first** actual existing `424B14`
  onEnter after that receipt, before the current barrier-only filter.
  Use the same local monotonic dispatcher ordinal. Do not skip a refused
  first dispatch and later try another PC. The source must bind its
  normally returned typed barrier to this private first-dispatch object
  without serializing pointers or adding a new remote wire field.
- `successor`: only a new, independently closed owned wait with a matching
  normally returned existing `hy.vm.dispatch` barrier can corroborate
  the next semantic state. The caller still rejects missing/conflicting
  trace windows and invalid cleanup. The old snapshot or same-looking
  static PC alone cannot satisfy this condition.
- The normal host finishes its physical tap (including Up) before
  reading the result. Native story Down may already have dispatched
  and independently closed the **next** WAIT by then. A subsequent
  exact one-record type-2 FIFO at `HYP+388/+360` is allowed only as
  cleanup of that previously certified action: same preceding client
  point, current owner/window/root/member chain and complete next-WAIT
  witness, no new capture or competing native edge/dispatch. The
  existing `416DAA → 4D8800` root observer (return `416DAF`) must
  independently bracket that exact ordinary Up (either normal boolean return);
  the record may already have been popped by its native worker.
  Recheck the same WAIT and any remaining exact record at entry and
  return, then require a genuinely closed idle WAIT with the same
  witness. No public point/hit/action or fresh offer is admitted
  inside this private pump, and a requested successor still needs its
  own later independent closed pump. The cleanup is one-shot within
  the existing dispatch lifetime; an already observed Up, unrelated
  input, changed owner/WAIT/queue or unreturned scope cannot reuse it.
  Generated exact-native-ABI controls reproduce a formerly lost
  already closed receipt and its strict negatives; the timeout seen
  in actual run #753 has not yet been attributed to this ordering.

- A failed already-delivered Story occurrence uses the existing
  `controlClickResult(true)` failed receipt with only its exact generation,
  discovered identity and first finite `story_…` predicate. The old
  unqualified read before physical press still sees no failed receipt.
  This distinguishes an unowned/missing native release, the current WAIT
  and exact return-stack/receiver gates, the release's mode/cursor/marker
  transition, the first dispatch and its own normal return/barrier,
  the next WAIT's unchanged owner/closure, and the exact Up cleanup.
  If the existing lease deadline expires before one of these predicates
  closed, report which already-owned phase was pending, never invent a
  failure at a later unobserved stage. No new hook, native field read,
  deadline, action or successful receipt is introduced. Raw pointers,
  cursor values and stack data remain private. The host strictly validates
  the finite failed receipt and counts it as refused, never a successor.
  Actual #773 repeated the two Story timeouts after the prior cleanup
  candidate; this change does not attribute either timeout to a guessed
  source condition.

The primitive never initiates input, calls a game method, alters a game
file, or installs/dispatches a hook in its unreviewed standalone form.
It exposes no script text or image/audio content. `host_attributed=false`
remains mandatory, and `dialogue_emitted=unverified`: another WAIT is not
necessarily a newly emitted line. Logical advancement, host input receipt,
new text, frame cadence, and physical presentation are separate claims.
Unknown modes, partially revealed text, timed waits, hidden panels, choices,
map waits and other controllers are not treated as an equal/terminal view.

## Extend event comparison without new route functions

The same decoded-opcode and committed-return boundary is a useful typed
source for action windows: the actual table includes text request `0x40`
(`42613C`), timed/click wait `0x48/49`, voice request `0x4B`
(`42632C → 43654C`), system voice/script sound request `0x54`
(`426520 → 43670C`), BGM requests/stop `0x8A..8D`
(`426F86/426FD9 → 436510 → 417670`, stop through `436528`), and
additional environment operations `0x8E/8F` (`42703A → 436804`,
`427089 → 4368AC`). The staged-effect commit `4278A8` calls `436B64`
at `427911` and sets VM yield at `427925`. The normal dirty-render route
separately follows the update (`4168D7 → 41B5F8`, `4168EF → 419EAC`)
to the final handoff `41AC9F → 4AEA48`. These are shared request and
state/hand-off boundaries, not proof that an audio buffer played or an
animation was visible. The generic pending-text processor separately
calls `436178` at `4275A4`: EAX is AVG, EDX is the input string reference
(do not read it), ECX is delay. The same function branches through
`43623A → 431DFC` for Novel and `436256 → 43136C` for Message, entering
reveal mode 5 only if the append helper reports pending work. Thus neither
an opcode request, mode-5 exit nor a new WAIT attests newly painted text.
No string or operand inspection is required for a bounded request count.
A future bounded event window may collect just
already-decoded opcode categories at `424C3A` and qualify actual normal
return/commit, not read script operands/content or log each instruction.

Generated tests in `test_hy_sr_story_wait.py` use only unrelated fake
memory and two presentation shapes. They cover arbitrary script IDs/PCs,
a genuine new occurrence revisiting the same static cursor, stale latch,
wrong caller/worker/Sender, timed/reveal/auto/hidden paths, and changed
pump/commit evidence. All twelve `codeMatches` anchors were independently
checked against the actual hash-pinned PE on a read-only static stage.
No original process or gameplay, port parity, visuals, audio or timing
was measured by these tests.
