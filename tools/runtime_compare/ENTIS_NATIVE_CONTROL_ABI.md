# Entis native control discovery: pinned compiled ABI

This is the native **Entis-specific** input/command profile for the Yosuga
PE32 executable (1,445,944 bytes, SHA-256
`dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf`).
The exact connected archive was authenticated and only the executable
staged by the existing static-only path. A decoded x86 instruction walk
and file-backed method/vtable tables established the relations below.
No game was launched, no script or media was inspected, and no live
control census or comparison was performed. Use **module-relative RVAs**;
object-field offsets are separate. The compiled owner and lock relations
resolve the earlier static uncertainty in [the native anchor notes](ENTIS_NATIVE_ANCHOR.md#native-input-owner-next-read-only-qualification);
they do not replace the runtime identity checks.

## A real Window owns the dispatch tree and the command queue

| Compiled site (RVA) | Relation |
| --- | --- |
| `0x466e4–0x46728` | Script Window object W has primary vtable `0x12ae60`, script-facing native Sprite facet W+0x118 (vtable `0x12ad50`), and queue reference W+0x55c. |
| `0x46f60–0x46fb3` | Factory creates a 0x1c4-byte native queue/window object Q with primary vtable `0x12ac08` and secondary facet Q+0x16c (vtable `0x12abbc`). |
| `0x46aec`, `0x469db–0x469e3`, `0x46b88–0x46b90` | W stores Q at +0x55c; Q+0x1b8 points back to W; primary virtual +0x3c attaches W+0x118 to Q with priority zero. |
| `0x46c10`, `0x46c6e–0x46c90` | Complete Window teardown enters with ECX=W; W primary vtable +0xb4 points to `0x46c10`, and the destructor directly calls that entry at `0x467b8`. The routine saves W in ESI, reads Q from W+0x55c, releases Q, then clears the owner reference. Pointer identity alone cannot survive this lifetime. |
| `0x484a0–0x484c6`, `0x485c3–0x485d5`, `0x48600–0x48615` | Window.GetCommand enters with ECX=W (saved in EBP), its first stack argument (entry ESP+4) is the interpreter saved in EDI. Both accepted native branches load Q from that W+0x55c and call the real queue helper `0x5bcc0`. Check that the helper's current ECX=Q and EDI=interpreter agree with its actual enclosing callback's W and first argument, including the reciprocal Q+0x1b8 owner. |
| secondary vtable `0x12abbc+0x1c`, `0x462f4` | The compiled window-message method at `0x46240` calls the common native handler `0x5b050`. |
| `0x5b0a5–0x5b0b4` | Common handler derives Q as secondary facet (EBX) minus 0x16c in ESI, and loads the supplied window wrapper's HWND at +4. |
| `0x5b0d2`, `0x5b0d8` | Calls Q primary virtual +0xf4 then enters the locked message path. At post-call site ESI is Q, EBX is its secondary facet, EBP is the Win32 message. |

Q is not a guessed UIA window or a handle inferred from a title.
Its actual mouse dispatch and its queue both operate on this same
native receiver. Confirm the reciprocal W↔Q identity, vtables and
owned HWND in the running process before reading a control tree.

### Lock and lifetime

Q+0x180 stores the mutex created at `0x5ad8c–0x5ad9d`. Its primary
vtable slots +0xf4/+0xf8 are `0x5c040` and `0x5c0c0`.
The two actual WaitForSingleObject returns inside the lock are
`0x5c077` and `0x5c0a5`. Require an observed `WAIT_OBJECT_0`
(0) for this exact mutex, Q, thread and enclosing lock invocation:
the native wrapper maps non-timeout failures to zero as well, so a
zero wrapper return is **not** proof. The separate paint/timer event
wait at `0x5b08a` is not this mutex. The queue peek/pop path
`0x5bdf0` similarly takes this lock at `0x5be29` and enters locked
work at `0x5be2f`, but can return on event timeout before taking the
lock. Never walk a tree at arbitrary GetCommand entry or after unlock.

Start with the message-side post-lock seam, a bounded read-only
snapshot that expires on owner/tree mutation or a fresh observation.
No arbitrary native method invocation, mutation, command injection,
or global UI lock guess is needed. Runtime hook capability remains
unqualified until the lock return and owner relationship are observed
in the actual build.

The actual owner/main run [#650](https://github.com/SMlc666/urgal/actions/runs/51955124933)
authenticated the private asset and loaded the original process's
Frida script, but refused the previous midpoint hook at `0x46c7c`
before resuming the original. That is the two-byte indirect virtual
call that releases Q, directly before the conditional branch's join
at `0x46c7e`, not the Window routine entry. The exact executable
was re-admitted and disassembled statically. The same independently
qualified lifetime is now observed at `0x46c10`, with its six-byte
straight-line prologue and W primary virtual slot +0xb4 validated
before attaching. ECX is W at entry, unlike the Q receiver of the
former midpoint call. Retire that W's cached poll, pending helper
invocation, and offer generation; an unconsumed command lease cannot
survive owner retirement. A genuinely closed consumption remains
evidence of the input/queue receipt even after retirement. The current
Title-owned modal contract cannot qualify the retired title lifetime
as a fresh successor merely because numeric addresses were reused.
A legitimate transition to a distinct new owner would need its own
source-proven lineage before qualifying that view. Generated
fixtures reject the old midpoint attachment and verify these
lifetime distinctions. No claim of successful original startup
or live comparison follows until the corrected hook actually runs.

## Live Sprite offers and real input

The script Sprite method-name array at `0x14dd48`, descriptor
`0x1298d8`, initializer `0x836cb–0x83b52` and dispatch
`0x86770–0x867b3` resolve to an eight-byte
{callback, this adjustment} table at `0x157bd8`. This is an independent
compiled check of control operations, not a fixed game route:

| Method | Callback RVA |
| --- | --- |
| IsVisible / GetRectangle | `0x8a050` / `0x8a220` |
| AddSprite / DetachSprite / DetachAllSprite | `0x8bf10` / `0x8c0d0` / `0x8c200` |
| GetSpriteID / SetSpriteID | `0x8d4c0` / `0x8d5d0` |
| Enable / IsEnabled | `0x8d720` / `0x8da60` |
| IsHitSprite / GetSpriteAtPoint | `0x8ea50` / `0x8ed90` |
| SendCommand | `0x90a80` |

The underlying native child accessors `0xb6180` / `0xb6190` read
Sprite+0xdc (count), Sprite+0xd8 (array of pointers to eight-byte
records), each record +0 (priority), +4 (child). Add at `0xb62b0`
updates the child+8 parent pointer and child+4 priority;
detach at `0xb6320` clears both the link and parent. The separate
named index at Sprite+0x154/+0x158 is **not** the ordered live
tree. Sprite ID descriptor +0x12c is returned by `0x5cbd0`.
SetSpriteID's underlying setter `0x586c0` establishes data
+0x130, length +0x134, capacity +0x138; the enable setter
`0x58740` writes +0x140. A fresh static instruction walk
confirmed that these two setters and both child mutation functions
above are complete x86 entries with ordinary relocatable prologues
and ECX as the actual subject/parent facet. Only bounded validated
technical control IDs are needed; no arbitrary script strings.

For the first admitted classes, native Q and W facets have the
above vtables. EButtonSprite constructor `0xc6532` sets
`0x12daa8`; its +4 class getter is `0xc6390`.
EScrollBarSprite has `0x12dbc8` and class getter `0xc7ea0`;
it is a distinct control family, not an ordinary clickable button.
On these known facets virtual +0x10 = `0xb4310`, which checks
the visibility byte +0xc and opacity-related value +0x48 < 256;
virtual +0x60 = `0x58780`, which reads enabled byte +0x140.
The native picker also converts raw child pointers to the required
ESprite interface through `0x5cea0`. Do not treat every raw child
or unknown vtable as the qualified facet above. Unknown types,
unverified casts, bad bounds, ambiguous IDs, or inconsistent
parent links leave the relevant offer/catalog unknown.

Actual normal input routes through Q (not an authored script call):
WM_MOUSEMOVE, WM_LBUTTONDOWN, WM_LBUTTONUP call primary virtual
+0x74/+0x84/+0x88 at `0x5b1c7`, `0x5b273`,
`0x5b282` respectively. Their functions are `0x58890`,
`0x58ab0`, `0x58b50`. They use captured/hover target fields
+0x14c/+0x148 or call native picker virtual +0xe8 = `0x59650`.
The picker walks the actual ordered children and calls virtual
visibility +0x10, enabled +0x60 when requested, hit +0x70.
EButtonSprite hit +0x70 = `0xc6920` chooses its hit mask from
+0x228 or ordinary image from +0x20c, with local dimensions
at the selected image +0x18/+0x1c; the alternate +0x14 image
applies only to the source-proven fallback styles 3/4 or +0x230
bit 0. It tests true local bounds and alpha, not the cached
render rectangle. The actual normal mouse path at `0x588b9`,
`0x58ad8`, and `0x58b78`, as well as the EButton hit at
`0xc6952`, uses the common inverse point transform `0xb46b0`.
That x86 routine subtracts translation +0x20/+0x24, inverts
the four f32 coefficients +0xa0/+0xa4/+0xa8/+0xac, rounds with
the x87 integer conversion at `0x108280`, and adds the origin
+0x28/+0x2c. Consequently a local point maps to its parent as
tx + a(x-ox) + c(y-oy), ty + b(x-ox) + d(y-oy). Use the
native hit extent center and the full leaf-to-root transform
chain to nominate an integer candidate, checking the inverse
chain and rejecting singular, nonfinite, out-of-bounds, or
non-interior results. The candidate is not a hit receipt:
no image pixels are read and the actual native alpha test and
normal callback must still confirm the intended enabled leaf.
A real down/up, matching consume and fresh owner generation
remain mandatory. Do not use static screen coordinates or call
SendCommand to bypass real dispatch.

## Acceptance is real consumption, not a button callback

Ordinary EButtonSprite down virtual +0x84 (`0xc6b70`)
checks enabled and calls the actual state setter `0xc76e0` with
state six. That setter does not write +0x238 until `0xc779b`.
The Frida host can query progress during the native call;
its entry is not a committed held state. Require the same
owned, still-locked native message and enabled receiver on the
callback's successful low-byte return, and actual state six.
The ordinary eligible release virtual +0x88 (`0xc6c00`)
also checks enabled and state +0x238 == 6 before its ordinary
branch `0xc6c87–0xc6ca4` restores prior state and sends the
native leaf, notification 0 and parameter 0 through +0xa4.
A release after a canceled hold cannot certify. Require an
actual successful same-message release callback return in
addition to the already-required queue and copyback receipt.
Other styles have other branches.
Base +0xa4 = `0x58ed0` forwards through actual parent;
Q overrides +0xa4 = `0x5b580`, can forward upstream depending
on its +0x198 state, or builds leaf ID and ancestor-qualified ID
(`0x5b673–0x5b683`) and queues a WndSpriteCmd under its lock
(`0x5b6c1–0x5b729`). Confirm actual queue/owner:
forwarded, filtered, held or canceled input is not acceptance.

WndSpriteCmd vtable is `0x12af20`. It contains two embedded
wide-string descriptors at +4 and +0x14 (data pointers +8/+0x18,
lengths +0xc/+0x1c, capacities +0x10/+0x20), notification +0x24,
parameter +0x28. The real queue helper `0x5bcc0` copies a successful
record to the caller; its underlying `0x5bdf0` only pops on the
consume flag (branch `0x5beb1`, removal call `0x5bebb`).
Accepted caller `0x4861b–0x4865e` then copies into the native
script fields named strID, strFullID, nNotification, nParameter.
The caller at `0x485c9` and `0x48606` writes only DL with
SETNE, then pushes all of EDX; the queue helper checks only the
low byte at `0x5bead–0x5beb3`. The full u32 value is not a
boolean; require the native low byte to be nonzero. Observe
success, actual consuming branch, matching actual leaf/full ID,
notification/parameter and the resumed typed interpreter state.
A queue peek, timeout, callback or unrelated poll cannot certify.
Do not force checkbox or scrollbar notifications into ordinary
button acceptance; qualify their actual separate routing first.

The actual owner/main run [#653](https://github.com/SMlc666/urgal/actions/runs/51959802025)
reached the native title catalog in three independently launched
original sessions: two mapped and two unmapped buttons, three
other leaves, zero unverified subtrees. The common explorer chose
both original candidates, but each timed out awaiting an action
receipt; neither edge was accepted. Re-admitting the exact
executable for static-only inspection revealed the two native
ABI mismatches described above: translation-only cached-rectangle
coordinates and a full-word consume boolean. The corrected
profile uses native hit-space geometry and the low-byte flag.
Generated controls cover skew/rotation/scale/origin, nested
transforms, mask dimensions, rounding, stale bounds, degenerate
or nonfinite transforms, and dirty upper consume bits including
a zero low-byte negative. The existing host wait timeout now
identifies snapshot/hover/held/accepted separately. No specific
old timeout cause or real action success is asserted until the
corrected original-led rerun.

The next actual owner/main [#657](https://github.com/SMlc666/urgal/actions/runs/51964932844)
again observed the same live native title catalog in all three
owned original launches. Both explored actions passed the
existing hover/held gates and ordinary host pointer submission,
then timed out only in the 45-second accepted wait. Neither
command closure nor a successor was proved. The preceding
static instruction walk establishes a concrete gap in the
previous held gate: it published held at callback entry, before
the real state-six commit and return. The corrected gate now
requires the actual native return/state described above. The
existing receipt result also distinguishes release not entered,
release still open, release closed without a producer, producer
without a consuming copyback, and consumed without a fresh
successor. These are finite states of the same callback/queue
chain, not independent probes. Generated negative controls
cover entry-only, late state writes, disabled/wrong owner and
wrong receiver, interrupted hold, missing release/producer/
consume and invalid return. Only the existing fully closed
sequence can yield an accepted trace. The reason for the old
actual accepted timeout is not asserted until a corrected run.

The real owner/main [#663](https://github.com/SMlc666/urgal/actions/runs/51970267265)
again reached each live native title catalog; Continue now returned
`native_wait_successor_timeout`. The existing finite result
can report consumed only after native release callback closure,
matched producer, consuming pop, native copyback and outer
callback closure. This proves the original Continue command
closed, but not a settled Load view or a paired edge. Config
separately failed at a native RPC error; no Config acceptance
or underlying RPC cause was established.

There is a source-grounded timing mismatch in the previous
idle-view publisher. The outer native Window.GetCommand callback
(`0x484a0`) branches at `0x48593` for timeout arguments >=1000ms
and repeatedly calls the same queue helper with a 10ms wait
at `0x485d0`, until the requested timeout or successful result
(`0x485d5–0x485f4`). The helper has already returned an actual
closed empty wait result 4 after `WAIT_TIMEOUT` at `0x5be11–0x5be20`,
even when the outer callback continues to wait. The old
implementation delayed every idle helper observation until
outer return, then assigned that potentially old observation
a new timestamp. Publish only an idle helper's actual close
(result 4, no pop, same typed context/owner before and after,
same enclosing native callback), and never refresh it on a
later outer callback return. A successful queue result retires
earlier idle qualification immediately, with actual consuming
copyback and outer callback close still required to record
consumed.

After consumption, the independently typed LoadSaveWindow
GetCommand continuation `0x33cba` and its immediate Title
parent return `0x27233` (or the independently decoded Config
modal) must retain the **stored accepted Title script lineage**:
interpreter, owning Title frame and typed boundary.
Do not derive a new expected key from the modal under test.
Keep its native callback/queue identity separate from that
persistent script lineage, as described below. Old Title
re-observation, unqualified retired owner, a logical modal
poll without a matching fresh locked catalog, or a locked
view whose queue is nonempty cannot certify the successor.
The existing receipt status distinguishes those cases on timeout.
Generated fixtures exercise the actual Continue/Load caller
shape while the outer GetCommand callback stays open, subsequent
callback copyback/closure, stale idle timestamps, changed Title
frame/context/owner even with matching class names or recycled
addresses, wrong Load parent continuation, no successful mutex
lock, false idle-pop and nonempty queue. The modal type is
read from the live typed continuation, never predicted from
the action name. This source correction does not establish
which final condition failed in #663 until a corrected actual run.

The next real [#668](https://github.com/SMlc666/urgal/actions/runs/51979205185)
observed the same title catalog in three owned launches. Both
Config and Continue now reached `native_wait_successor_timeout`,
which denotes fully closed native release, matching producer,
consuming queue pop, copyback and outer callback closure, but
no qualified fresh modal successor. Config no longer had the
previous generic RPC error. This is real consumption of both
original commands, not two paired transitions.

The old same-queue Title diagnostic used a compound key
[interpreter, Q, Title frame, typed boundary]. It is not the
native owner ABI of a potentially separate modal Window:
`0x484a0` saves the actual callback's ECX Window receiver W
in EBP (`0x484c6`), and the first stack argument saved in EDI
at `0x484c0` is the interpreter. Both verified helper calls
load the queue from that actual W+0x55c; the queue's +0x1b8
backpointer and W's reciprocal link qualify its ownership.
The shared script frame decoder now separates persistent
Title lineage from the native receiver key without changing
the legacy same-queue diagnostic. For this independent control
profile each modal helper must match its own actual callback
W and interpreter argument, and its separately decoded modal
caller must retain the previously accepted Title frame.
The native W/Q may be the same still-live pair or an entirely
distinct, independently qualified pair; neither a partial
address reuse nor the previously retired title pair qualifies.
The first closed modal helper binds its precise modal frame
and receiver pair; retirement or substitution of that
bound modal does not resurrect a successor at recycled addresses.
A successful consume is still required before any modal binding,
and a fresh locked empty catalog must belong to that exact
new modal receiver. This uses the existing callback and helper
hooks, not a native method invocation or a title route guess.
Generated positives cover both Config and Load with distinct
modal W/Q and owned HWND, including retired title owner;
negatives cover wrong callback receiver/argument/interpreter,
unrelated Title or wrong Load parent, old/mixed/recycled modal
owner and a locked message from the wrong native Window.
The bounded timeout states distinguish unqualified callback,
script lineage or receiver pair. No claim that #668's actual
modal receiver differed, or that a real paired transition is
now accepted, follows from these static/generated checks.

## Native lexical scopes are not the port's logical call stack

Real owner/main [#676](https://github.com/SMlc666/urgal/actions/runs/51985319845)
authenticated the private Release and reached the same three original
Title catalogs (2 mapped, 2 unmapped, 3 other leaves, 0 unverified
subtrees). Both Config and Continue completed their actual command
consumption but failed with `native_wait_successor_lineage_unverified_timeout`.
This does not establish a modal receiver, exact failing frame, or paired
successor.

Static inspection of the same fingerprint-qualified executable resolves
one real source mismatch in that decoder. In the Cotopha opcode table
`0x129eb0`, opcode 4 selects `0x1bf40`. The Enter handler decodes the
actual technical frame name at `0x1bf88`, then unconditionally invokes
`0x1bfab -> 0xa3080`, before its formal-local processing. The native
constructor allocates a 0x48-byte object and installs frame vtable
`0x12cc54` at `0xa30ea`. It initializes the wide descriptor at +0x2c
(`0xa30cf–0xa30e1`) and copies the Enter operand's actual name at
`0xa30f2–0xa315e`, including the empty-name case. The actual frame
push at `0xa3165–0xa318e` sets +0x3c from the live value-stack depth,
increments the native frame count and installs the pointer in the
active frame array. It does not special-case an empty scope name.

In contrast the project's independent logical CSX stack merges a
non-call empty-name Enter into its enclosing frame's block locals.
The old native decoder assumed that collapsed arrangement when it
required exactly the immediate `depth-2` modal and `depth-3` Title.
That is not the actual native ABI. A native lexical frame is a real
frame with an empty name, and its saved boundary is a value-stack depth,
not a saved script return PC. A nested empty block may even have the
same depth as its own enclosing block.

The independent original-led decoder now traverses only those actual
empty-name native frames between its separately proven GetCommand
wrapper, nearest matching named modal and retained exact accepted Title.
Every traversed frame has the verified native type and ordered boundary;
no duplicate pointer, unrelated named method, invalid lexical depth,
or unverified typed saved continuation is accepted. Named call children
must have their own saved return value above the underlying lexical
depth. The actual Config/Load GetCommand caller remains mandatory.
For Load, the real named modal's saved parent must still be the exact
`0x27233` Title return, including the existing create/run instruction
qualification, not merely a similarly named modal or an anonymous
frame's stack slot. The accepted interpreter, Title frame identity and
boundary, native reciprocal Window/queue, consumed original receipt
and fresh locked empty view remain independent mandatory gates.

The matching native opcode 5 Leave (`0x1c510 -> 0x1c54d -> 0xa31a0`)
and script return/tail-unwind paths all call the same frame retirement
routine. Its entry ECX is the embedded interpreter stack at
`ctx+0x10`; `0xa31a4–0xa31b6` decreases the exact active count and
loads its retiring top. The verified relocatable entry begins
`51 56 8b f1 8b 46 54`. The existing owned hook group now retires only
its own observed/accepted Title or bound modal frame on that real
lifetime boundary, including a frame retired before an idle helper
closes. Unrelated interpreter contexts and ordinary anonymous block
leaves cannot end the lease. An old named frame's numeric address being
reused cannot resurrect an accepted lineage. The existing finite
successor phase also distinguishes an unqualified actual modal poll
from an unqualified named modal parent; no additional guest data are
emitted.

Generated production-native callbacks exercise both Config and Load
with actual separate native receiver pairs and nested empty frames
before the modal, before the wrapper, and in both places, including
equal boundaries and non-return lexical stack slots. They reject an
inserted unrelated named function, duplicate frame, invalid depth/type,
invalid actual Load parent, unrelated accepted Title, and native
retirement followed by same-address reuse. The legacy diagnostic
continues to use its previous strict same-queue profile. These source
and generated checks do not prove that the anonymous frame shape was
the exact reason for #676's actual timeout; that requires a corrected
ordinary original-led run.

## Real paired modal depth distinguishes the Title base from live scopes

Actual owner/main [#682](https://github.com/SMlc666/urgal/actions/runs/51991260019)
authenticated the private fixture and independently closed both original
Config and Continue commands, the new native Config/Load polls and fresh
locked empty owned views. The common explorer reported a real compared
`scene.ready.modal_depth` payload difference on both edges rather than
the earlier unqualified native successor. The original catalogs also
observed Config 32 unmapped buttons / 11 other leaves / 7 unverified
subtrees and Load 6 / 32 / 1. They are not complete action catalogs.

The two profile depth definitions were different. The original direct
named modal is one layer above its actual Title base, which is always
reported as depth zero. The Godot named input wire formerly reused the
generic whole-interpreter `native_modal_frames(false).size()`.
The engine method skips only the first frame of the entire stack and
counts each genuine new attached form scope. Its own title observer
explicitly allows a nested Title frame to own an actual attached form.
Consequently an attached Title beneath Config or Load is included in
the whole-stack count even though it was depth zero in the named
semantic profile. Earlier generated fixtures detached all Title sprites
before opening either modal, hiding this difference.

An independently generated Godot 4.7 regression keeps that actual Title
form attached beneath each normal Config and Load successor. Before the
fix both ordinary consumed actions produced a real named front modal
with depth **2**, whereas the original profile's relative depth is 1;
both old detached-Title controls produced 1. This is a measurement
definition mismatch, not yet evidence of an extra original-vs-port
modal UI. The independent named Godot profile now remembers its actual
previously observed Title frame identity, verifies that frame is still
live in the current stack under the independently verified front modal,
and counts the actual ordered, attached native modal scopes strictly
above that frame. It does not hard-code 1 or blindly subtract a number.
It also carries this relative depth in its same leased successor view;
the generic whole-stack depth for other profiles is unchanged.

The generated additional ConfigOverlay scope really attaches its own
separate form above the retained Title and underneath the verified
front ConfigWindow. It must still produce relative depth 2, and the
same original-led explorer must identify the precise depth payload
difference from the independent generated direct Config reference.
A lost Title lineage, unverified front type or unsupported nested
return remains unqualified, not silently flattened. The corrected
actual original/port run remains required before declaring either real
edge equal.

## Use the common original-led explorer without a common engine ABI

The independent Entis profile can implement the existing generic
`compare.explore` contract without changing the shared explorer:
1. Start an owned fingerprint-qualified original. Expose adapter header
   only after native owner/context qualification.
2. At the verified locked seam collect bounded live known-class candidates
   and fresh native context/offer generation, mapping qualified native
   IDs to this profile's semantics only. Observe the current typed
   Window/VM state and candidate enabled actions; keep
   `catalog_complete: false` until actual coverage is established.
3. Lease each action to its current owner/tree generation. Use a normal
   owned input action; qualify the true hit and release leaf, matched
   consuming queue receipt and typed copyback; otherwise no accepted
   action. Establish the next fresh settled interpreter/Window view,
   using the existing script-context/frame relationship, not a fixed
   title continuation. The port independently supplies its own action
   and corresponding states.
4. Use the generic explorer's closed trace and fresh observation to
   compare actions; unknown semantics remain incomplete, not equal
   and not terminal. Do not share the Hy or Siglus layout or profile.

This resolves a compiled source chain from native registration and
control tree to input, queue and script receipt. Actual original-led
title discovery and both Config and Continue queue consumption
above are verified; a complete native catalog, closed successor
and paired comparison remain unverified.

## First original-led implementation

The owned Windows `compare_entis_owned.py --route original_led` lane
accepts the authenticated Entis ZIP (not a loose game directory). It
reuses the existing private-Release owner/main workflow, exact archive
staging, Frida-owned suspended process, Win32 normal pointer helper,
codec preparation and independent named-modal Godot session. The
shared `compare.explore` selects the original's current offers, not a
scenario list; the first bounded run explores title and up to two
observed ordinary button edges. There is no fixed title click point.
The original profile knows two existing technical IDs (`ID_CONFIG`
and `ID_CONTINUE`), with live tree-derived candidate geometry and a
true native hit/down/up gate. Full command ID is matched between the
actual producer and consumer internally; neither the string nor memory
addresses/geometry/handles appear in comparison output. The next
existing typed title/modal poll is classified independently of the
action, after the native callback and copyback close. A failure or
unknown state cannot produce a completed action trace.

The current right named-modal session does not qualify source-driven
Start/Story advance, so these are deliberately not guessed. Partial
catalog observations from the closed original session separate
unmapped eligible buttons, unverified subtrees, and other visible
enabled structural leaves (not asserted to be controls). These
counts are not fake actions or a complete census. In generated
tests, the actual production hook callbacks drive the shared
adapter's acceptance gates and a separate common-explorer test
selects only the left offer. The tests use generated memory and
normal-wire fixtures; they do not establish the x86 inline
relocation, real game tree geometry, runtime receipt, rendering or
original/port parity. Those require the actual admitted Windows run.
The existing owned installer and session return only bounded fixed
`left_lifecycle` stage enums when native startup or a hook is refused;
actual original frame/catalog/action acceptance remains independently
qualified. The failure stage does not disclose paths, exception strings,
addresses, guest memory, or script/media output.
