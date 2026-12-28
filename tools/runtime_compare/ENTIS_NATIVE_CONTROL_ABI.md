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

The live EButton base constructor chain `0xc6410 -> 0xb80f0 ->
0x58490` installs **`0x129708`** at Sprite+0x12c (`0x5849a`),
then clears pointer/length/capacity. Form XML assignment calls the
same normal setter at `0xbee12`; script SetSpriteID uses it at
`0x8d687`. `0x586c0` reads the live descriptor +0x0 and invokes its
allocator slot +0x10 at `0x58710`. That exact slot in `0x129708`
points to `0x39e0`, which allocates/resizes the UTF-16 storage and
writes the +4 data pointer and +0xc capacity, not the descriptor
vtable. `0x129518` is a distinct temporary script string (e.g. stack
assignment at `0x8d639` with allocator `0xd470`); a live Sprite's
destructor instead transitions to `0x1294e8` and `0x1294c0`. None
of these other types qualifies as the live Sprite ID. The wrong
lexical type check made the original-led #736 modal census reject
every native EButton before it could offer an action. The corrected
generated fixture uses the actual constructor type, not a shared
string stand-in.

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

The exact ordinary command string construction is more specific than
a generic qualified name. The actual original-led [#742 run](https://github.com/SMlc666/urgal/actions/runs/52135640707)
independently consumed two ordinary Config button commands on both
engines and reported `entis.command` mismatches solely on
`full_id_sha256`. This motivates the product correction below, not
a comparison rule that treats mismatched hashes as equivalent.
The corrected product has not yet been accepted by another commercial
original run. In the verified executable, Q first copies
the sender's `+0x12c` descriptor through `0x45b5c1` / `0x40bc10`.
The walk starts at that **same sender**, not the parent. For each
nonempty descriptor before Q, `0x45b5fe` calls `0x45ca50`
to append one UTF16 backslash (literal `0x549c78`), then
`0x45b614` / `0x45c8e0` concatenates the current full string
and `0x45b623` / `0x413560` assigns it. The sender ID thus
appears twice. The normal parent traversal is `0x45b673`; Q
itself is not a path component. `0x45b6e9` calls
`0x45c890`, deriving strID after the last slash or backslash
without normalizing strFullID.

The IDs used by this algorithm are the live authored instance IDs.
In the native form constructor `0x4beda0`, the XML `id`
attribute (`0x552608`) is applied to the page's Sprite at
`0x4bee12` / `0x4586c0`. The ordinary child creation
`0x4bf100` reads its own XML `id` (`0x5526b8`) at
`0x4bf26d` and `0x4bf27e` calls `0x45a060`, assigning
the child's `+0x12c` and attaching the actual child to the parent.
A nested instance's item ID therefore supersedes its template page ID.

The port's ordinary named-button command uses its own live reciprocal
HostSprite ancestry and actual attached HostWindow to build both
fields, instead of treating a preassigned page-specific alias as
strFullID. An incomplete parent chain is not a native command.
The legacy alias metadata and direct explicit command submission
are not changed by this ordinary pointer path. A generated actual
Godot viewport click on a nested form and on a separate ordinary
page reproduced two old failures; with this construction their
exact sender ancestry, duplicate sender, basename and zero ordinary
notification/parameter are correct, and the hosted suite stays
successful. This is a source-backed product correction with a
generated input receipt, not live commercial-title acceptance.
No normalization is applied to compare two independently received
command strings.

The actual ECSString `IsMatchUsage` entry is selected by the native
method table (`0x499fb0`, slot 18, `0x52c938`), entering `0x49c090`.
It calls `0x425ba0`, which compiles pattern nodes via `0x427850`,
then matches via `0x426f20`. A successful node reaches `0x427513`;
after advancing the last node at `0x42752a`, `0x427534`/`0x42753a`
finishes without comparing the subject cursor against the end of the
subject. The scanner consumes a prefix from the current position.
The original wrapper also has an optional consumed-position output
at `0x49c32b` / `0x49c32f`, which the port does not implement here.
The ordinary escape branch `0x427c19` consumes the next pattern
unit; quoted literals do the same at `0x427fd2`--`0x427fe9`,
including an escaped quote delimiter or backslash. This explains
how original consumers match a prefix containing the first sender
ID without demanding that the repeated sender be absent. A doubled
backslash in usage syntax matches one actual backslash, not two.

The port keeps the existing narrow digit-capture / `%s` subset and
literal matching, without a fake end-of-input anchor. A generated
actual Godot pointer command, consumed through the typed WndSpriteCmd,
now exercises both an anchored-owner prefix and the existing wildcard
prefix with a zero-padded authored numeric slot. Wrong owner, path
separator, doubled raw separator, and nonnumeric slot are rejected;
escaped quote and ordinary escape are verified separately. The old
matcher fails four of these checks. The generated hosted suite passes
with the correction. This is not a full native usage grammar (other
syntax and consumed-position output are unimplemented) or actual
commercial Save/Load/Appreciation acceptance; the latter still needs
independent runtime verification.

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

## Generic Story wait after a native title command

The existing authored technical command inventory identifies the remaining
fresh-title button IDs as `ID_START` and `ID_EXITGAME` (see
[CSX runtime notes](../../apps/entis/godot_port/docs/csx-notes.md) and
`native_form_page_smoke.gd`). These are not assumed to be the two unmapped
live buttons in any particular original run. The earlier independent
original Start trace observed the actual `ScenarioLoop` call commit at
`0x8f83` with continuation `0x251eb` (Windows run 8, recorded in
[the native anchor notes](ENTIS_NATIVE_ANCHOR.md#reusable-inline-event-families)).
Neither proves that the present live tree contains the expected IDs.

The original-led profile now discovers `new_game` only from the actual
qualified EButtonSprite `ID_START` in its current native tree, and requires
the nearest actual named live `Starting` frame beneath `Title` (Title return
`0x25196`) as an additional lease. Ordinary pointer hit, down, release,
matching producer/consumer IDs, real low-byte queue pop, copyback and
callback closure are unchanged. `ID_EXITGAME` has no independently
qualified confirmation/termination successor, so it stays unmapped.
The existing two-command legacy diagnostic remains unchanged.

The previous first-dialogue observer hard-coded one scenario, one
Hitret callsite, and a fixed first-page context. This candidate uses the
source-backed native frame semantics rather than the port's adjacent
logical frame assumptions. The reusable source
relation is instead the native Window.GetCommand helper already hooked,
whose actual caller is the authored `AdvScreen::hitret` polling wrapper
at continuation `0x14c9d`. Its direct `Hitret`→`AdvScreen::hitret`
continuation is `0x28345`. The *current* Hitret frame's typed saved
continuation must follow a mode-5 one-argument call to Hitret (the same
technical opcode/name signature documented at `0xbb5594` in the historical
anchor). The exact retained `Starting` frame must now own an active
nearest named `ScenarioLoop` above it, with fresh-Start return `0x251eb`
and the actual preceding call encoding. The bounded native lexical walker
described above skips only genuine empty-name scope frames, whose depths
are not saved return addresses. Named scenario/helper frames have real
typed strictly ordered saved continuations; their active caller ancestry
does not require a scene name, known dialogue site, or specific script
callee. The native Leave entry must actually retire the accepted Title
frame after command consumption. That legitimate Title return is not a
modal lineage failure; a Story transfer separately requires the same
Starting frame to remain live. Retiring the Starting frame or any already
bound persistent ScenarioLoop/Hitret/helper wait identity invalidates its
lease even if the same numeric allocation address reappears.
No scenario arguments or dialogue buffer are read or published.

Reuse the actual same-`AdvScreen`/`MessageFrame`/`MessageSprite` ownership
and the native reveal-vector counters +0x738/+0x74c from
[the compiled source relation](ENTIS_NATIVE_ANCHOR.md#candidate-first-authored-manual-dialogue-wait),
not a screenshot or wall-clock delay. Same-instance positive
pending→fully revealed on closed idle helpers remains a proof.
Alternatively, a *fresh native output* may finish before the first
closed empty idle helper. The normal `OutputMessage` wrapper calls
MessageSprite vtable +0xb0 (`0x48273b` → `0x47f560`) with the real VM and
receiver. Its call and return must see the same typed active Story
owner, independent of the temporary GetCommand wrapper, before the
prompt is raised. The callback must both grow the input descriptor
header (`0x4800ae`) and add positive glyph-vector entries (`0x4802ab`),
without exposing text. This is not merely a request to output.

The later closed empty idle helper must show that same positive output
as fully revealed with the prompt raised. Verify at least one *new*
visible typed glyph with nonempty backing-image dimensions, attached to
the actual Sprite canvas (`MessageSprite+0x118` at `0x480071`) under the
reciprocally owned native W/Q. Recheck the page and its visibility on
the independently fresh mutex-locked empty view. `ClearMessage`
(`0x480fb0`), native destruction (`0x483440`) or a persistent frame
retirement discard the receipt even if objects reappear at the same
numeric addresses. This admits no first already-raised latch without
a separately witnessed output, zero glyph, hidden glyph/canvas, stale
generation, or wrong receiver. It does not claim that pixels reached
the screen. The historical empty original latch remains unqualified.

Windows original-led run 700 still rejected Start with the collapsed
`successor_story_unready` reason; the Config/Load windows independently
matched, but no Story wait was accepted. That run did not determine
whether the glyph vector was still empty or a positive new native
output lacked a visibility witness. The existing receipt now retains
the fixed cause of the last closed typed idle helper: empty latch
(input header unreadable, empty, or nonempty), or a same-generation
closed OutputMessage that grew the input header and still left the
glyph vector empty before and after that callback. A positive fully
revealed idle without a matching output witness, an unavailable
optional output observer, and an unverified visible new glyph
remain distinct refusals. These are existing native eligibility facts,
not displayed pixels or additional capture hooks. Only the closed
failure vocabulary leaves the process, no counts, text, object
addresses or raw buffer bytes. A Clear, destruction or persistent
frame retirement invalidates the input-growth witness just as it
invalidates a positive page. No new reason accepts a dialogue.
The empty-output receipt can also distinguish the actual embedded
font producer from the later MessageSprite glyph conversion. The
renderer at `MessageSprite+0x6d0` has vtable `0x52d100`; its
slot `+0x10` calls `0x4b21f0` from the ordinary producer
`0x4801d0` at `0x48025d`, returning to `0x480260`. The caller
then reads the temporary candidate count through `0x4b3290`,
consumes entries at `0x480283..0x4802d4` through `0x4b32a0`
and `0x480300`, and clears the temporary vector with `0x4b32c0`.
The closed producer on that exact embedded receiver may prove
its initially empty typed vector (`renderer+0x0c`, vtable
`0x52d0e8`) remained empty or became positive. Require the
same native thread, exact caller, same live OutputMessage witness
and vector identity, bounded headers, and a matching normal return.
Do not read vector entries or character/glyph data. Empty producer
output is distinguishable from positive temporary glyph candidates
whose later conversion/retention left the MessageSprite empty.
The invalid, unclosed, wrong-owner, stale or unavailable optional
producer never replaces the generic empty-after-output refusal,
and never vetoes an independently proven positive Story output.
These are source-proven stages, not a claim that either failure
occurred in the original run or that the font itself is absent.
Existing modal title lineage checks remain independent; a live poll,
not the selected action, classifies a Story or Config/Load successor.

Windows original-led run 715 (52111249409) proved that the named,
closed Story OutputMessage increased its input-header length but both
the temporary font-layout vector and final MessageSprite vector stayed
empty: `successor_story_empty_font_layout`. The two ordinary modal
action windows remained independently matched. This is not yet proof
of the reason the font-layout function emitted nothing.

The same verified native renderer selects `GetGlyphOutlineW/A` in
the constructor (`0x4b1d69..0x4b1da1`, member `+0x50`).
`0x4b2335` obtains the compatible DC; `0x4b2346` selects its font
and `0x4b2360` calls `GetTextMetricsA`. Those two native return
sites and the already-normalized length at `0x4b2387` provide
bounded structural facts, not characters or font names. The ordinary
per-unit gray size query at `0x4b23ed` or actual mono fallback at
`0x4b2410` joins at `0x4b2413`. The separate terminator's query
is not a text-unit measurement. The real layout loop admits rows at
`0x4b24ed` only after the signed horizontal cursor/bottom comparison
at `0x4b24d5` or vertical cursor-plus-step comparison at
`0x4b24e7`. A rejected first row with zero consumption, closed
cleanup, no buffer calls and a nonempty normalized length is a
geometry-limit refusal, never a claim of a missing font.

The actual buffered gray request (`0x4b280d`) falls back to
monochrome on GDI_ERROR; the latter request (`0x4b295a`) skips
the actual candidate insertion on its own GDI_ERROR. Observe their
exact returns, not their glyph arguments or memory. The normal
`0x4b2afe` virtual call enters `0x4b3260`, increasing the
same temporary vector length by one; its closed return is an
independent insertion witness. The existing producer return still
owns the final typed vector. A closed empty producer may therefore
distinguish empty normalized input, initial geometry limit, missing
DC, failed font selection, failed text metrics, all observed buffered
GDI requests failing, non-error requests without insertion, or only
nonpositive size queries. Mixed, incomplete, stale, contradictory or
unavailable optional evidence leaves the existing generic empty-layout
refusal intact. The extra sites share the same OutputMessage/producer
and thread/frame identity, and all must match the pinned code. No new
acceptance criterion, font substitution, renderer modification,
font-name, character, image or glyph capture is introduced.

The existing named port profile includes its separately witnessed
ordinary Start and current Story wait projection, and accepts those
same bounded state fields. Its authored input-filter advance offer
is not proof of a corresponding native original input offer. The
original catalog conservatively exposes only an independently qualified
Story keyboard advance from the real live input-filter reception and
consuming predicate below. Modal cancel is likewise not an EButton
command; do not label an Escape key as accepted solely from re-entry.
The common explorer traverses only the left's discovered actions and
keeps unknown catalogs partial. A paired `story_wait` would establish
only semantic readiness, not text equality, pixels, frame pacing,
audio, general dialogue advance, or complete game parity.

Generated native-hook controls use non-opening scenario/caller returns,
optional intervening helpers, same and different native successors,
wrong Starting/ScenarioLoop/Hitret/receiver/owner and stale or empty
reveal negatives. The existing real generated Godot fixture exercises
ordinary Start with a healthy and an unready Story under the same named
profile. These are generated/source checks; actual original coverage
requires a real subsequent owner/main run.

## Native input-filter source: keyboard and manual-wait acceptance

The exact pinned executable was re-admitted via bounded ZIP64 directory
and sole executable-member HTTP 206 ranges, not a full game download.
The connected file metadata retained the admitted archive size and SHA;
only 646,104 bytes of directory/local-member metadata and compressed
executable data were read (including the two initial 22-byte end
records). The 1,445,944-byte expanded executable matched the independently
pinned SHA and member CRC. No other archive member was opened, and the
executable was removed after this static instruction walk. The facts
below concern technical runtime methods only. They are not actual
original keyboard delivery or script/renderer parity.

### Receiver, mapping, and ordinary Win32 event path

| Compiled site (RVA, not an object offset) | Exact technical relation |
| --- | --- |
| `0x148430`, `0x129908`, `0x157820`, `0x50350`, `0x50720–0x50822` | InputFilter method-name array and registration/dispatch: callback table starts `0x157828`, each row {code, this adjustment} at stride eight. GetJoyButtonPushed index 9 → `0x51310`, FlushJoyButtonPushed index 10 → `0x513c0`; both have zero this adjustment. OpenFilter index 2 → `0x509e0`, CloseFilter index 3 → `0x50b20`. |
| `0x50129–0x5019f` | Script InputFilter F is 0x564 bytes with complete class vtable `0x12b270`; embedded native filter N=F+0x1c has vtable `0x12b248`. F+0x504 is a typed reference `0x129c68`, tag 1, payload F+0x520. |
| `0x50a71–0x50ac5`, `0x970b0`, `0x46d30` | OpenFilter binds the actual Window script object (W) in F+0x520 through the typed reference setter; the validated Window accessor returns W+0x55c (Q). F+0x55c is open mode 1 or 2. Q's secondary facet +0x18 (`0x7b30`) reads its +4 pointer, i.e. Q+0x170=Win32 wrapper R. |
| `0x5be0–0x5c20`, `0x59f0` | Ordinary mode 1 clears Q+0x1b4 and attaches N to R: R+8=N; N+4=R via N virtual +0x14. For a qualified ordinary owner require the reciprocal links; do not treat the old N address alone as enough. |
| `0x5c30–0x5c90`, `0x5b020` | Direct mode 2 additionally sets N+8=Q and Q+0x1b4=N, under Q's real mutex. R+8 and N+4 still reciprocate. Mixed or unqualified mode/owner relationships must remain unknown. |
| `0x42c0–0x431c` | Actual Win32 wrapper R (vtable `0x129664`, +0x10 callback `0x42c0`) enters the wrapper critical section R+0x14, builds the normal event record {HWND, msg, wparam, lparam, ...}, and calls R+8 filter's virtual +0x10. N virtual +0x10 is `0x4c90`. This route occurs **before** Q's existing `0x5b050` message hook and can consume the event without reaching it. Do not try to prove keyboard events by the existing EButton/Q hit receipt. |
| `0x4e24–0x4eb6`, `0x4ed8–0x4f54` | The native filter builds the technical input triple (type 0, device 0, Win32 virtual key with modifier flags) for WM_KEYDOWN/UP and WM_SYSKEYDOWN/UP. It calls `0x5710` with the actual down flag. N+0x4cc stores modifier state; a no-modifier keyboard action must not silently select a chord mapping. |
| `0x6910–0x6b05`, `0x24620`, `0x25440–0x25647`, `0x25860` | Normal input XML resolves `device` through the keyboard/mouse/joystick table (types 0/1/2), reads `device_n` and `key`, and writes the numeric `code` value at record +8. The parser handles decimal and `H`/`h` hexadecimal suffixes. `0x636c/0x6379` parse input/output and `0x63eb` inserts the pair into the normal map. |
| `0x514c–0x515f`, `0x5164–0x5183`, `0x5188–0x51a7`, `0x521a–0x524a` | The same native Window input callback supplies type 1, device 0 and **mouse code 1/2/4** for ordinary left/right/middle, followed by the same native mapper `0x5710`. Wheel is the separate momentary press/release of code `0x26/0x28` for negative/positive wheel delta. The port decodes these ordinary values to Godot MouseButton explicitly: the numeric value 4 is *not* a Godot wheel-up button. Unknown physical codes are not translated to an unrelated platform button. This fixes normal authored filters; it does not assert that an unknown original scene offers a mouse action. |
| `0x4a57`, `0x5774`, `0xc600–0xc6b0`, `0xba10–0xba74` | The sorted mapping vector starts N+0x14 (vtable `0x1296d8`), array N+0x18, length N+0x1c; row keys are signed numeric {type, device, code} at +0/+4/+8 plus wide descriptor +0xc. Match only the verified empty descriptor for ordinary keys. The actual output pointer is row+0x1c, with the same record layout. No unbounded string or other mapping contents need to be read out. The native lookup under N+0x4d0 follows remappings in `0x5799–0x57d0` at most 16 times. A simple direct keyboard→logical button mapping is qualified only if unique and the output is not another alias key. |
| `0x588e–0x58d1`, `0x5b87–0x5bc0` | Final logical button record has type 2, bank/device +4 and button index +8 in 0..35. Native N+0x2c/+0x30 is a vector of 0x90-byte banks (36 dwords each); the event writes the exact bank/index at `0x58d1`. Down increments the low 31-bit press count and ORs bit31 (held), Up clears only bit31. This is actual receipt when tied to the same ordinary R/HWND event, N/filter generation, selected bank/index and prior state (unheld count zero), not an inferred key from an observed script outcome. |
| `0x5fc0–0x646e`, `0x5850–0x5906`, `0x6f10–0x710a`, `0x7110–0x7291` | Real map load detaches first, clears/rebuilds sorted rows under actual N critical section and returns 0 on success at `0x6487`; the delete path detaches and clears. AddFilter/RemoveFilter dispatch `0x517c0`/`0x51aa0` to the real mutation routines `0x6f10`/`0x7110`, with N+0x4d0 critical-section entry `0x6f3d`/`0x7139`, leave `0x70f0`/`0x727b`. Cache only a completely observed map generation from actual detached load completion or a locked mutation, not arbitrary concurrent reads. A mutation, delete/close, or owner destruction retires a previously bound offer. |
| `0x50b20–0x50b55`, `0x5ca0–0x5d1a`, `0x4b00–0x4b63`, `0x4fd30` | CloseFilter clears the F+0x504 reference, detaches N/R, clears F+0x55c; the complete F destructor enters `0x4fd30`, called by its deleting wrapper `0x56ed0`. Do not infer that an address surviving CloseFilter has a fresh empty counter. A retired filter cannot supply a new input lease without independent reopened lifetime/map/idle evidence. |

### A pressed-count read is not a command consumption

`OpenFilter` can also succeed before its W owns a Q. At `0x450ac7` it
parks F in `W+0x588` instead of attaching it. Native Window creation
later takes that pending F and calls `0x405be0` or `0x405c30`
(`0x446a20/0x446a31` and `0x446bcf/0x446bef`), then clears the pending
slot. No second script Open callback is required. The pinned path
uses the earlier successful typed Open and its exact completed map
generation, the expected native create-to-attach call/return, and
the completed reciprocal W/Q/R/N binding. A real HWND is required
at the later live getter, not presumed at attachment entry. The
actual W must have consumed the pending F by that time.

An object with only a loaded map, a never-returned attach, a wrong
receiver, missing W/Q links or a still-pending pointer is not a
keyboard receiver. Native replacement/detach, Window teardown,
CloseFilter, destruction and map changes retire the deferred
generation even if the same addresses appear again. This branch
does not use arbitrary other native attachment APIs. The ordinary
matching Win32 key down/up, native positive conditional and flush,
and independent successor all remain required below. No actual
original Cancel has been claimed from this source branch.

`GetJoyButtonPushed` (`0x51310`) validates one or two explicit Int
arguments. ECX is F and the first native stack argument is the
interpreter (saved EDI); `0x5135c–0x51369` passes the requested index,
then device/bank (default 0) to `0x7950` with ECX=N. This native helper
only reads the current slot and masks `0x7fffffff` at `0x7975`.
It has **no side effects**. The callback writes exactly this result
into a typed VM Int (vtable `0x129da0`, tag 4, payload +0x1c) at
`0x5139d`, and pushes it at `0x513a0 → 0x19340 → 0xa3510`.
The actual stack push stores the allocated object at value-stack
array/count (`ctx+0x30/+0x34`), not the native return EAX. Require a
successful callback close and the actual top typed value/depth/frame;
no source read or synthetic event can certify consumption by itself.

A genuine subsequent **script predicate consumption** can be witnessed
without a fixed script callsite. The VM's opcode dispatcher `0x1906e`
uses handler table `0x129eb0`; opcode 7 selects `0x1c5d0`. The dispatcher
has already advanced the cursor over the opcode byte. The conditional
handler `0x1c5d6–0x1c5ef` reads condition byte and signed relative
branch target, advances the cursor over those five bytes, then pops
actual VM value at `0x1c5f5 → 0xa3540`. The native typed truth helper
`0x406d0` returns 0 for nonzero Int, 6 for zero. The true condition
branch (`condition != 0`) or false condition branch (`condition == 0`)
updates the live VM cursor at `0x1c634` when the actual comparison
selects it. The primitive must verify that the exact previously
pushed Int is on top of the same current interpreter frame, that the
actual opcode 7 immediately consumes it, that the stack count drops
by one, and that the real handler returns normally with the actual
selected continuation. Read at most the technical opcode/operand,
never game strings. If the actual script stores, transforms or passes
this value through another function before a branch, that is a different
unverified path, not a reason to forge immediate predicate consumption.

The project's preserved original-runtime input note in
`apps/entis/godot_port/scripts/csx_host.gd` explicitly records the ordinary
`GetJoyButtonPushed(...) > 0` test. The independent authored CSX decoder
uses opcode 2, mode 0, Int tag 4 for an immediate integer and opcode 14,
operand 4 for greater-than. The original profile must not refuse this
normal form simply because the getter is not immediately followed by
opcode 7. The exact pinned native dispatcher table `0x129eb0` has the
independently known Enter and branch targets at slots 4 and 7; its actual
current slots 2 and 14 identify the native handlers, not guessed RVAs.
Both targets must be distinct executable, non-writable mapped addresses
inside the verified original module, and the dispatcher entries must
still agree on every observed callback. Failure to install this optional
pair does not veto the established direct getter/branch path.

The same live getter receipt must first retain its exact typed Int
object, stack depth and current context/frame across the actual closed
zero-literal load (`02 00 04 00 00 00 00`). The next exact native
comparison (`0e 04`) must pop that getter object and newly loaded zero,
close normally and leave a typed Int with the correct *native truth*
(zero for observed count zero, nonzero for count one). The proven
`0x406d0` native truth primitive does not require the port's `-1`
encoding. Preserve the exact observed Int object and its raw value;
the direct conditional handler independently proves consumption of
**that result**, the actual cursor branch, and restored stack depth. Both
callbacks recheck the same attached owner, receiver, scope, thread and
real technical cursor. No game string, expression source, or protected
content is exported. Different comparison, nonzero operand, wrong or
replaced stack value, an open/failed callback, retired scope, or any
intervening unproved instruction remains unknown. The predicate form
is part of the local lease; an observed zero comparison followed by a
different direct positive predicate does not close that lease.

The generated native callbacks reproduce the old empty-font-layout
Story refusal with this ordinary compare form and then prove two real
closed semantic Story waits through physical down/up, positive count,
comparison, branch, script flush and genuine native Leave. They cover both `0xffffffff` and `1` as generated positive Int
returns and refuse a wrong truth or a substituted object even with
identical numeric value. They also prove ordinary modal navigation
and the failure cases above. Independent
file-backed, generated Godot CSX executes `> 0` with the normal Window
and direct InputFilter receivers and advances two fresh waits in each.
This source-based gap has not yet established that original run 762
actually executed this comparison, or that the missing native glyphs
have been repaired. A subsequent normal original-led run is required.

`FlushJoyButtonPushed` (`0x513c0`) is independent: its optional second
argument defaults to -1 at `0x513f8`. At `0x5140d–0x5141a` the native
helper `0x7990` receives bank first and index second, unlike Get's
argument order. It clears the low31 press count but preserves held
bit31; an unsigned index >=36 includes wildcard all-bank-slots.
Observe the exact target slot before/after this actual script-driven
flush, tied to the previously accepted count and real predicate, never
invoke the guest helper or clear counters on the assistant's behalf.
A native read+later arbitrary reset is not sufficient without the exact
current typed predicate/owner and independent fresh semantic successor.
The host's normal release may race the consuming predicate/flush;
require either the actual same-filter key-up clearing held state, or
an independently understood actual close/lifetime path that cannot
leak stale press counts into a future offer. Do not assume a detached
filter's counter or held bit became zero.

This establishes a direct successor strategy for native Config/Load
cancel and Story advance in the same Entis profile: bind an ordinary
keyboard mapping to the actual live filter attached to the owned
Window, require a zero idle query/typed waiting context, real matched
keypress count and typed positive predicate consumption, real
script-driven flush or verified retirement, and a newly settled native
successor (Title re-entry, actually classified different modal, or a
fresh Story wait/frame/reveal generation). Do not map a native getter
alone to a command, prescribe a destination or invent a physical
key from the scene name. Original-led run 706 had no qualified modal
keyboard offer; the prior profile restricted modal candidates to Esc
and Story candidates to Enter/Space. Historical authored input
evidence is not uniform (see [runtime UI audit](../../apps/entis/godot_port/docs/runtime-ui-differential-audit.md)
and the independent port Story witness). The original profile now
enumerates its own complete detached numeric map, not a per-scene
physical-key list. Only unmodified ordinary numeric keyboard rows
with empty descriptors and unique direct logical terminal bank/index
qualify; modifier/system keys and non-direct alias chains remain
unknown. Multiple physical keys targeting one exact terminal may
nominate one ordinary key deterministically by numeric VK, not a
different logical slot. A live map mutation, filter/window retirement,
or unsupported mapping makes the corresponding offer unavailable.

A current same-owner/same-modal zero getter and its closed direct or
explicit zero-comparison typed conditional nominate a navigation request. The next independently
closed same-scope Window poll settles that observed interval; a locked
view alone cannot promote a just-observed getter. Multiple distinct
qualified slots, receivers or consuming branches in one interval
remain ambiguous and yield no request. A later fresh closed interval
can independently qualify again. Offer generation and ordinary
physical receipt must both bind the chosen map, actual getter and
native lifetime; the shared explorer sees only the semantic
`cancel_request` or `advance`, never the physical key or live map.
The optional filter hook group is independent of the existing EButton
path; installation failure leaves that action unknown.

The host sends the existing ordinary owned key pair only for
the exact generation lease, with no modifier or selected key held.
A canonical, bounded technical key token stays inside the original
profile's process/host transport. The right profile maps its own
independently observed semantic request and is not evidence of the
original's physical mapping.
The independent port input decoder previously interpreted every
keyboard `code:` as hexadecimal and only mapped Tab, Enter, Shift,
Ctrl, Esc and F1–F12. That disagreed with the native numeric XML
parser above: `code:13` (decimal Enter), `code:37` (decimal Left),
`code:20H` (Space), `code:41H` (A), and `code:25h` (Left) could be
silently dropped or misread. The pure `host_input_mapping.gd` now
owns XML code conversion outside the stateful `CsxHost`. It preserves
the existing joystick direction/numbered-output namespace and mouse
conversion, parses only bounded decimal or H/h-suffixed ordinary VKs,
and maps the established keyboard specials, ASCII digits and letters,
and F1–F12 to their corresponding Godot keys. Invalid or out-of-range
values do not alias a physical key. This does not add unsupported
device banks, modifiers or guessed native mappings.

Generated file-backed XML and ordinary Godot `InputEventKey` delivery
to the actual CSX Window.GetJoyButtonPushed/FlushJoyButtonPushed path
reproduced the old failure for eleven of twelve valid numeric spellings
and subsequently consumed two separate presses in all twelve. Invalid
and unrelated physical keys did not consume a wait; the existing six
mouse-code cases remain independently tested. This is a product parser
correction, not evidence that a commercial original scene currently
offers any of those keys.

The actual owned wrapper/filter callbacks must produce the matched
logical count, close both down and up, and the same modal must read
that positive count, execute the proven direct or zero-comparison
conditional branch and flush it through the real script/native method. A fresh
Title view under the original retained script/frame lineage, plus
the actual native Leave retirement of the modal frame, is independently
required; neither a consumed predicate nor a zeroed count alone
predicts a destination. The actual current native getter/conditional
scope can include empty lexical frames beneath or above the named
modal. Only the named frames' boundaries are read as return PCs;
the exact current top frame and boundary remain in-process for the
getter, direct conditional branch, and flush callback closures.
A real Leave of any in-flight predicate frame retires that pending
receipt, even if its address is reused. Retiring the modal too early
or the accepted Title at any time refuses the input lease. A filter retiring before the
release/flush receipt, any other transformed predicate, non-direct mapping,
or separately unknown successor remains partial. The generated
production-hook fixtures exercise this complete narrow closure and
negative gates; no real title Exit, native modal Cancel, or Story
Advance acceptance has yet been established.

### A subsequent Story wait requires a genuine new native lifetime

The same source-bound InputFilter bridge admits `advance` only
when a *live* map and the independently settled Story wait qualify a
unique direct ordinary keyboard request by the same real getter,
closed direct or zero-comparison typed conditional, and completed Window poll
interval. It does not presume an authored physical key. The current Story getter must
retain the actual named Starting/ScenarioLoop/scenario/Hitret/
AdvScreen::hitret identities and typed saved boundaries of the
previous independently observed wait. Above that wait only native
empty-name lexical scopes are recognized; an unrelated named overlay
or helper remains unverified. The current native MessageFrame and
MessageSprite owner and complete prompt remain necessary before the
input predicate. A physical alias mapping or keyboard-only input
from an unrelated window cannot become an offer.

The same ordinary owned host key-pair helper sends only the actual
leased physical key, with no held selected key or modifier. The
actual matched wrapper/filter/translation must commit the native
press counter and close down and up. The actual current script must
read that positive count, consume the exact typed Int or independently
closed zero-comparison result in its conditional handler, and clear the
native count through its own closed flush. Any other transformed
predicate or unproved close-before-release
remains unknown.

Advance is **not** proven by a second identical ready scene or by a
successful key input. After the matched native translator has committed the press and the
actual script predicate/flush has closed, the existing native Leave
hook must witness retirement of the old AdvScreen::hitret wait frame.
The native script can perform these operations before the UI thread
finishes its ordinary key callback or receives physical KeyUp. That
ordering may arm the independent next pending wait; no action is
accepted until both of the same actual ordinary down/up callbacks
have closed, including the flush-preserved held bit clearing on up.
A detached filter before that release still remains unverified. The same Starting and ScenarioLoop
must remain live. The successor is then independently classified
from a new actual typed GetCommand poll and named wait ancestry,
with a fresh positive pending-to-fully-revealed native prompt and
fresh locked empty owned Window. It has a new local wait generation
derived from that real old-frame retirement; reused numeric frame,
message or caller addresses alone cannot certify it. A genuinely
different reciprocal Window/queue may qualify; half-reused or
retired same-owner pairs, a retired replacement wait, an already
raised/empty prompt, changed reveal count or missing lock cannot.
No subsequent key becomes eligible until another actual live zero
query proves the new wait's offer.

Generated production callbacks cover two consecutive complete Story
advances on the same owned session, dynamically selected Enter,
Space and other ordinary mappings (including generated letter/Q/Z
and arrow examples), same or independent native receivers, native anonymous scope ancestry,
identical recycled frame addresses with real wait retirement, real
different and refused retired/recycled native Window pairs. They
cover script consumption/Leave while the ordinary key is still held
and the independently observed later physical release, and reject
foreign named query scope, unavailable or aliased mapping, other physical key, stale in-flight lexical predicate, absent
release/flush/old Leave, retiring Starting or the new wait, and
already-ready replacement. An actual generated Godot named-modal
session independently follows the same common explorer through Start
and two successive advances; these generated fixtures are not proof
that the original runtime exposes a particular physical key or accepts a
Story advance. They reject multiple current slots/callsites, unclosed
polls, duplicate/modified/descriptorful mappings, invalid host key
tokens and a different physical input from the selected lease.
Any missing mapping, scope, lifetime or successor
in the actual original remains partial.


## Separate the closed Story wait from its glyph projection

The native script can be waiting for ordinary input even when the
MessageSprite has no usable glyphs. The existing native typed
Window/GetCommand idle callback closes the real `AdvScreen::hitret`
wait beneath its retained Starting/ScenarioLoop lineage. That alone,
including an already-raised `isShowBlinkHit`, is **not** permission
to advance. The alternate semantic proof is limited to an ordinary
same-generation closed OutputMessage, grew input-header count,
qualified empty embedded producer vector and empty final/revealed
vectors. The adapter retains that proof internally, without publishing
a visible-text-ready observation or an action from the empty latch.

Only the independently owned InputFilter's real mapped slot, normal
zero getter (`0x51310`/`0x7950`), direct or proven `> 0` native conditional
(`0x1c5d0`) and subsequent closed same-context idle/locked Window
poll qualifies an ordinary input offer for such a wait. There is no
assumed keyboard alias. After a real down/up, positive getter and
condition, closed flush and old wait's genuine Leave, the next wait
has to prove its own independent owner and mapped slot. A missing or
ambiguous binding, wrong receiver, retired or reused typed wait,
unclosed callback, or stale empty-output witness remains refused.
Normal positive render proofs are unchanged. The old named recording
profile does not enable this alternate path.

With the explicit `entis.glyph_coverage` domain in the existing
original-led named profile, both adapters emit their own structural
`entis.glyph_presence` only on a proven Story successor. Native
absent means the above closed same-generation glyph vector was zero;
present needs the live visible emitted glyph facet and positive image
header. The independently owned Godot right uses its real attached
AuthoredGlyphs projection, qualifying draw placements, usable RID,
visibility, modulation and fade. It does not claim glyph presence
from the text buffer, a logical paint request or a hidden layout.
When no projection can be attested, the domain is unverified; a
proven ordinary semantic wait can still offer an independent key.
Non-Story actions have a known empty glyph domain. Both adapters
declare exactly one optional marker per closed action in the existing
shared comparison stream, using the same ordinary owned channel.
Unknown glyph or other optional media cannot certify equality or
mask a known glyph difference. This is glyph projection presence,
not text, raster/animation equality, audio or complete parity.

Generated native production-hook tests independently verify two
successive empty-layout waits with real normal Enter or Space
down/up, positive consuming branch and flush, native Leave, and a
fresh mapped key. Cases with absent/foreign map, missing branch,
cleared output or stale receiver remain refused. A separate generated
ordinary Godot launch follows three actual script actions: known
missing left glyph versus actual right projection differs even
with independent unknown audio; an unknown glyph domain leaves its
window not_run, and the next known matching projection can still
settle. Another authored generated real Godot style makes both
foreground and shadow transparent and keeps all three ordinary
semantic receipts; all three observed glyph presences are false.
No commercial runtime or whole visual parity is inferred from these
fixtures, and no glyph data is logged.


## Discover ordinary owned modal EButton commands

Actual original-led Config and Load runs observed dozens of live
enabled typed EButtons that were excluded solely by the old Title
alias list. A named modal is already independently classified from its
actual retained interpreter lineage and reciprocal Window/queue. Its
current locked ESprite traversal can now nominate any visible enabled
native EButton whose bounded technical leaf descriptor is unique
within that owned tree and whose actual hit dimensions give a valid
interior point. A bounded SHA-256 technical identity, encoded as
`b.` plus 62 hex characters, fits the existing common action-name limit.
The full raw leaf remains local. Duplicate identities (even when one
candidate has no verified point), unverified facets, invalid projection
and catalog overflow remain unsupported; no arbitrary duplicate or
unverified leaf can authorize a gesture.

The ordinary pointer receiver still requires the true native hover,
hit, committed held-state-six down and matched normal release.
Its current modal action lease is independent of the already
accepted Title ancestry. The actual `0x5b718` producer record must match
the selected bounded leaf and same owned queue, and its full typed
command record must survive actual `0x5bebb` pop, the original
`0x48663` copyback and the native outer callback return. The real
notification and parameter are not presumed to be zero. A fresh
locked empty named-modal view after the actual callback may remain
in the same independently observed modal, or a genuine old modal
Leave may re-enter the same retained Title. Missing copyback, retired
or wrong owner, stale generation, guessed nested modal or other
unverified successor never grants a completed command trace.

The independent named Godot profile uses the same authored modal
surface/projection helper as its earlier passive catalog. It derives
the opaque action identity from its own current live technical
sprite leaf, sends the ordinary viewport pointer event, and binds
the exact owned queue sequence, source Sprite, current GetCommand
frame and typed consumed output. A fresh normal projected successor
is independently required. The original producer does not supply
the port's action IDs or coordinates. Both sides compare the
actual consumed `entis.command` record (leaf SHA-256, full ID SHA-256,
signed native notification and parameter), never raw IDs or memory.
The dynamically parked catalog already used by the Hy/Siglus
profiles supplies bounded ordinals through the common transport.
Historical named semantic recordings retain their existing two
event profile and cannot dispatch a new dynamic action without a
corresponding technical receipt.

Asset-free original Gum callbacks exercise two consecutive ordinary
dynamic commands in both Config and Load and both same/distinct
native Window owners, with actual producer/pop/copyback and normal
held/release, plus duplicate, wrong leaf/full/parameter/notification,
unobserved callback closure, old modal/Title retirement and stale
lease negatives. Independently generated real Godot 4.7 Config/Load
forms expose their two new actual buttons, consume both through the
normal viewport, and return the real typed command records. A
duplicated raw ID is absent while its unrelated uniquely owned
button remains usable. These are generated/source proofs, not a
claim of acceptance or setting-value, rendering, timing or media
parity in the commercial original.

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
The original profile originally mapped two technical IDs (`ID_CONFIG`
and `ID_CONTINUE`); `ID_START` is independently admitted only with
the stronger Story lineage described above. Live tree-derived candidate geometry and a
true native hit/down/up gate. Full command ID is matched between the
actual producer and consumer internally; neither the string nor memory
addresses/geometry/handles appear in comparison output. The next
existing typed title/modal poll is classified independently of the
action, after the native callback and copyback close. A failure or
unknown state cannot produce a completed action trace.

The right named profile now qualifies the existing independently observed
Start/Story wait. The prospective native modal keyboard path above
and prospective native Story advance require all their independent
receipt gates; Exit confirmation remains unqualified, so these are deliberately not guessed. Partial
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
The ordinary default remains seven edges at depth three. The owner's
existing private-release original-led dispatch can opt into
`owned_extended_continuation`, using the common explorer's fair traversal,
64 edges/depth eight and a 20-minute start budget. It prioritizes actual
independently observed branch signatures without treating convergent
paths as proven or changing any receipt/close requirement. The same
bounded scalar catalog/lifecycle evidence is retained for the expanded
sessions. No Hy-specific frontier hint/run ID or alternate archive route
is admitted; a new Entis frontier remains an independently unverified
set of candidates until actual traversal. These bounds and the option
are asset-free verified, not proof of expanded commercial coverage.

The existing owned installer and session return only bounded fixed
`left_lifecycle` stage enums when native startup or a hook is refused;
actual original frame/catalog/action acceptance remains independently
qualified. The failure stage does not disclose paths, exception strings,
addresses, guest memory, or script/media output.


## Attached modal identities without collapsing repeated form instances

A native button's local Sprite ID alone does not identify a current owned
control when repeated attached instances legitimately contain the same
leaf. A full-path-only catalog, however, prevented independently observed
unique controls from meeting when the actual attached paths differed (#772).
Each side first counts the eligible, independently observed authored leaves
of its current owned view, including rows without an available pointer sample.
For a unique single-component leaf with verified attached ancestry, use its
leaf digest as the action identity. If that leaf repeats, use each qualified
complete attached path. An ambiguous identical path, missing ancestry,
unprojectable control or unobserved subtree remains partial, not a guessed
input. The raw actual command FullID stays an independent compared field. The exact native `Q` command producer at `0x5b580` receives its
ordinary sender as the first argument and `Q` as receiver; `0x5b5aa` loads
that sender and `0x5b5b6` its bounded Sprite ID. The native concatenation
walk starts from that same sender, prefixes each attached nonempty Sprite
ID separated by one backslash, ends before `Q`, and thus duplicates the
sender component. Use the same independent technical path to select a
current control, not the eventual command output. In the port use its actual
reciprocal `HostSprite` attachments/current authored instance IDs; a nested
form item ID rather than its template page ID identifies the attached
instance. Never use legacy `full_btn_id` metadata to discover this path.

The named path-aware live event schema adds only `control_sha256` to the
existing `entis.command`. The action token is derived from the independently
observed eligible unique leaf or true repeated leaf's attached path, not
from the command output. Each action retains verified attached ancestry in
its lease, even when the chosen identity is its unique leaf. A changed path
invalidates the old lease. `id_sha256`, `full_id_sha256`, signed notification
and parameter still come from the actual consumed command. Older named
dynamic records retain their original leaf-only event schema/offer meaning.
The current original-led explorer enables the path-aware identity together
with the independent glyph-presence domain above; the earlier leaf,
glyph-only and path-only event schemas remain admitted independently.
Neither switch certifies the other: a genuine raw command mismatch remains
a difference even if glyph coverage is unverified, and a real Story advance
is not a modal button command.
Equal full paths,
invalid ancestry, missing projection or disallowed actual hit never select
an arbitrary sibling. Original `0x5b580` sender/Q entry and normal callback
return are required within the same locked release and actual append site
`0x5b718`, then ordinary pop/copy-back and fresh owned successor must close.
The right requires its own normal pointer hit, fresh lease and actual
source sprite/sequence/scope queue receipt. A difference in the actual
FullID field is not overwritten by the known control identity.
