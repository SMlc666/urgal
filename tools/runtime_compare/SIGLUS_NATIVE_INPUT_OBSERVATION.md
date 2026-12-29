# Native Siglus decide-wait observations

This is a production port observation interface, not a reference adapter,
game automation, or a complete Siglus action catalog. It covers native
`KEYLIST.WAIT` and `KEYLIST.WAIT_FORCE` (scope 1), and the distinct
`MESSAGE_KEY_WAIT` (scope 2) only after the real `MESSAGE_WAIT` reveal
procedure pops. The ordinary R/PP/PAGE blocker is not interpreted as a
KEYLIST hard wait or available during reveal, auto-advance or skip.
Modal/edit/selection/skip or otherwise unsupported scopes do not expose
those offers. The message scope currently admits Enter only; ordinary
MWND pointer controls are not guessed. A primary-click offer
requires a separately bounded, control-free viewport context. No pixels,
scene labels, paths, script values, raw key codes, key histories, or
screenshots are returned.
The existing owned explorer consumes these scoped offers and native receipt
events through the ordinary Siglus adapter, independently from any
original-side profile.

## Boundaries

- The wait sequence is captured when a hard wait is created or the actual
  message reveal promotes to the key-wait procedure, not when an unrelated
  modal joins it. The monotonically issued sequence is
  local to the current VM instance, is not serialized, does not rewind
  on restore, and stops issuing IDs at exhaustion.
- A receipt requires an ordinary fresh down and matching up in the same
  admissible wait, not just a gameplay down/up stock flag. Repeat-only,
  duplicate held down across waits, and invalid/out-of-scope pointer
  coordinates cannot qualify. The raw and mapped points must both lie
  inside the same bounded viewport context; resize or observed scope loss
  clears the proof. The observation ledger does not change how gameplay
  handles any of these inputs.
- Enter and primary-pointer receipts originate at the ordinary release's
  actual hard-wait consumption branch, after stock down/up validation and
  after modal, editbox, skip, movie and button handlers have had priority.
  A message receipt additionally requires the exact previously offered
  generation to have genuinely left MESSAGE_KEY_WAIT at the existing
  message advance branch. An action that merely finishes reveal,
  an automatic release or an older generation cannot produce that receipt.
- The port exposes only the last successful step; a queued-but-unstepped
  input makes the previous observation unavailable. A step without a new
  consumed release carries no old receipt. Each observational call leaves
  runtime state alone.
- Input observations do not attest either the pixels submitted or the
  audible effect. The existing independently observed software-frame
  and audio channels still supply those facts.

Older cores and callers retain the unchanged `UrgalCoreApiV1` prefix,
size rules and exported entry point. The optional first tail is usable
only after base size, tail version and callback validation. The C ABI
and `UrgalCoreHost.observe_input_json()` expose only bounded numeric
signals. The empty string represents unavailable capability/evidence,
and scope zero represents no admitted wait, **not** termination. Scope 2 supplies no pointer offer.

The input record also has an optional, size-checked V1 activity tail. Its original 40-byte prefix remains valid in both directions; an old core/caller has no activity evidence. A full tail carries a bounded `runtime_activity` and the actual native `proc_generation`, not a scene name, instruction offset, or input identity. Activity comes from positive public `VmWait` state, genuine pending host procedure kind, exact native GROUP ownership, or actual VM halt. Multiple known wait facts are mixed/unknown; a private unclassified runtime poll remains unadmitted. The ordinary profile uses this only to qualify its bounded no-offer refusal. A positive wait refusal reads the current completed native step of that exact core owner even if no complete framebuffer was submitted. Progress requires an increasing native proc counter across adjacent completed native steps of that same owner, not an elapsed-time guess or a cross-process comparison. Visual omission remains unverified, never a passed visual domain. A wait, host procedure, progress observation, or unknown/legacy tail is never an action, termination, or equality receipt.

## Generated controls

This changes the audited vendor source and Urgal independently. The vendor
delta must be present before compiling the Urgal consumer. Do not publish
a gitlink that has not yet been made available. The existing source-only
jobs mandatorily run the generated C ABI check (using the normal no-feature
core and a small legacy mock) and the Godot numeric bridge probe. For
local reproduction, build a feature-free core and the separate fixture
generator per the Siglus CI instructions; retain an old real core or build
the existing legacy mock for the compatibility case.

```sh
"$FIXTURE_GEN" --engine siglus_observe_inputs --out "$TMP_DIR/full"
"$FIXTURE_GEN" --engine siglus_observe_inputs_short --out "$TMP_DIR/short"
g++ -std=c++20 -Wall -Wextra -Werror -I native/include \
    native/src/urgal_core_loader.cpp native/tests/test_siglus_input_observation.cpp \
    -ldl -pthread -o "$TMP_DIR/test-siglus-input-observation"
"$TMP_DIR/test-siglus-input-observation" "$NEW_CORE" "$OLD_CORE" \
    "$TMP_DIR/full" "$TMP_DIR/short"
```

The admitted long route changes from Enter and pointer to pointer only
through a real script-side disabled Enter, while the short route leaves
the admitted wait scope. The fixture holds the entire CPU framebuffer
constant across these native changes. A separate vendor control tests a
real engine modal's dismissal without crediting the still-live hard wait.
The actual VM restore test returns to the same authored wait in the same
instance and verifies a later identity. The C ABI controls check that
ordinary repeat after a fresh down still qualifies, while repeat-only,
stale down from the previous wait, duplicate down, raw/mapped pointer
outside the viewport, non-finite input, and resize do not yield receipts
even when the existing gameplay release advances.
The ordinary owned comparator additionally runs independently generated
async PRINT→R→PAGE→KEYLIST waits at authored 800×600 geometry. Two
normal launcher processes independently discover two repeated message-key
offers, preserve the distinct last hard wait, and reject a stale callback
for the same action name. Native tests cover release-only, a held input
across reveal promotion, auto-advance and restored occurrence rejection.
These are generated, production-runtime evidence only. No original or
matched cross-engine behavior was measured.

## Independent original SPSS profile

The original and port are different implementations. The passive
`native/siglus_spss_wait.js` reader is specifically for the admitted
`StartData/GameData/data/SiglusEngine.exe`, PE32 i386, 9,033,216 bytes,
SHA-256 `0d67787ca9abbadbdd8133a2e991e8d7f68d52d0311faa2ac2454cb4ceda8208`,
image base `0x00400000`, image size `0x04c11000`. The caller must check
the installation image's digest before admission; the reader additionally
checks the supplied digest/path, loaded module identity and all 121 exact
instruction/data spans. Absolute operands are not generalized to another
image or relocation. No guessed address is shared with Hy, Entis, another
Siglus build, or the Rust port.

The exact-build source anchors below were checked against the ordinary
executable's code and closed enum/mapping data, not inferred from screen
contents:

| Location (VA) | Native role |
| --- | --- |
| `64eed0`, `64fc6c`, `64fccf` | Owner constructor; input at owner+369c0; current proc at owner+67470 through globals aecaac/aeca94. Reinitialization retires evidence even for pointer reuse. |
| `689ef0`, `689fa0`, `68a050` | By-value proc push, shared copy, pop. Type dword, flags at +140/+141/+142, prior-proc vector at +158/+15c/+160 with 158-byte stride. The prior record is saved before replacement and popped after restoration. |
| `55414b` → return `554168` | KEYLIST op 0/1 creates type 19 (WAIT/WAIT_FORCE); op 1 sets +141. Other input command creations of type 19 are not admitted. |
| Returns `55575d,663ede,664f61,66515b` | Native type 26 creation. The message reveal pushes type 25 above it; the reader never calls reveal a key wait. |
| `63992f` → `63a470` | Actual main scheduler call, same owner/thread. Type 19 branches through `63aa70`; type 26 through `63ac59`. |
| `63aa9f` → `64e820`, return `63aaa4` | Native hard-wait DECIDE aggregate EDX=400, stack 2,2. Mapping at a91c00 is mouse1/Enter/X/controller. Separate controller fallback at return 63aac3 is not admitted. |
| `685f06` → `6860e0`, return `685f0b`; `686191` → `64e820`, return `686196` | Live type 26 message receiver, then keyboard aggregate 40a (Enter/X), stack 2,2. |
| `64e238` → `6c9590`, return `64e23d` | Actual stock consumer; exact mouse row input+10 or Enter row input+138+13*60. Requires active stock +c=2, bounded +4/+8, native AL=1 and all three cleared on return. |
| `63af8a`, `685fa0` | Actual ordinary pop callsites. A skip/automatic pop or stock-only success does not qualify without the observed matching source and depth−1 restoration. |

The normal Windows paired run #15 (52094995373) confirmed both original
and port live, fixed Frida RPC dispatch, and observed the original's
scaled GPU composite, but neither side supplied an admitted semantic
scope. No action, visual or audio match was measured. The owned original
live sample now also preserves the direct proc enum (0…52) from the
**existing** closed same-owner scheduler, independently of an admitted
semantic scope. The actual checked PUSH/COPY is marked `known` (admitted
creation source), `unmapped` (real different source), or `unwitnessed`
(no matching witnessed creation). A known native generation, if present,
must match that same scheduler closure; no late-attach assumption is
made from an unwitnessed push. Two distinct closed visits with the same
type/provenance and, when known, same generation permit the bounded
`proc_type/proc_origin/proc_gen` summary of the last such witnessed
pair in that process; this is not continuous or current-scene proof.
Without such a pair the summary is unobserved. This does not admit any
new action, name a title, or identify an unsupported proc as an
equivalent port scope.

The actual paired Windows runs #16 (52102378043) and #17 (52104186723)
then both observed original proc type 1, with an unwitnessed creation and
no admitted scope, while the real original GPU composite was present.
Neither identifies that type as a particular script/display/selection
proc. The port's abstract Rust enums do not encode the original proc
numbers.

Actual #20 (52123182270) independently repeated the type-1 raw proc
and GPU composite, but returned `proc1_flow=none`. The held-file source
and independent static retention corrected that absence. Actual #22
(52133002788) did not complete native installation; it produced no
native source report. Actual #23 (52136041205) then independently
observed native type 1, original GPU composite and both owned processes
while returning the bounded zero-address `source_section` reason.
This is not a decoded handler and does not identify a portable scope.
Actual #24 (52270559932) then passed that exact source mapping and the
independent source pins: its bounded result was
`0_0_0_63a4b9_0_0_opcode`. Both owned processes and the scaled original
GPU composite were present. The actual decoder reached the scheduler
loop, but had not loaded/isolated type 1 or witnessed a matching source
marker. The port reported actual proc progress, not an offered action.
No pair edge, visual, or audio comparison was measured.
Actual #25 (52279960826), after the conservative dataflow correction,
again returned the same first blocked opcode at 63a4b9. Both owned
processes, original GPU composite and right ordinary runtime progress
were witnessed; type 1 still had unwitnessed creation, no generation,
no native scope and zero pair edges. This is not a named native wait.
Actual #26 (52290811437) then identified that exact original first
instruction as `opcode_movaps_m3200_orbwx0z_mbrn0a`: legacy MOVAPS,
128-bit vector register write and absolute memory source read, no
general-register or flag writes. Both processes and original GPU
composite were present, the right VM still progressed, and both
portable scopes remained unobserved with zero pair edges. The vector
value and memory address were not read or reported.
Actual #27 (52301406896) then crossed this decoded MOVAPS and
stopped at the next original unknown condition, 63a4c7:
`0_0_0_63a4c7_0_0_condition`. Both processes and the original GPU
composite were independently present; the ordinary right VM reported
proc progress. No original type-field load, discriminating branch,
marker, portable action, pair edge, visual or audio comparison was
observed. Numeric type 1 remained unwitnessed with generation zero.
Actual #28 (52313356835) repeated precisely the same unresolved
condition after the actual-successor observer was added to the
accepted source. The actual original and port were both live, GPU
composite and right proc progress remained observed, and no scope or
edge was established. This does not prove either successor was
executed, that the loop was entered, or a particular native wait.
Actual #29 (52326281416) on the accepted independent type-dispatch
source again reported that condition, with both owned processes,
original GPU composite and right proc progress, but no admitted scope
or edge. The original failed during `live_sample` in initial scope
admission (`siglus_native_rpc_timeout`), after earlier closed proc/GPU
samples had been received. A bounded initial observation can end at
its own deadline; this result does not identify the exact point in
the native procedure, prove a full individual RPC stall, or identify
a particular game wait. It also cannot establish that no actual
source marker occurred: the former observer overwrote an unsampled
closed source visit with the next static visit, and the host could
overwrite a sampled actual hit with a later different static route.
Both losses are independently reproduced by generated native/host
controls. No stock hit is inferred from those controls.

Actual #30 (52497004588) witnessed a new, still unadmitted stock
procedure: type 20, a real but unmapped PUSH/COPY creation, generation
zero, and no settled portable scope. Both normal players were live;
the original submitted to its GPU backbuffer and the port progressed
its native VM. This is not an action, visual or audio comparison.

Actual #31 (52520107403) after the first bounded type-20 consumer
proof was accepted again observed both owned players, an original GPU
submission, the same unmapped type 20 and right native VM progress,
but no type-20 consumer marker, scope, action or edge. The original
sample ended at the initial admission deadline. It does not establish
the exact live consumer, an individual RPC stall, or equality.

The optional type-20 source proof reuses the held scheduler window and
the existing PUSH/COPY, scheduler and ordinary DECIDE input hooks. It
requires an independently isolated type-20 dispatch to the known
DECIDE call, an actual same-creation caller proven as CALL to PUSH,
and the same owned native poll and key-list helper closing idle. If the
earlier preamble is unknown, only an independently decoded proc-type
field root can admit a candidate return site. The actual consumer
return proves that site executed, not which predecessor ran.
If that actual caller is outside the scheduler window but within the
same raw-backed RX code section, the exact held executable is read
in place for that single five-byte instruction, at one location per
process. No resource, executable bytes or caller location is exported.
The finite result is not a portable scope, host input, consumed action
or successor proof; if any join is missing, it stays unverified.
Generated tests exercise this proof and refusals, not its execution
by the stock type-20 procedure.

A first direct call in the isolated dispatch is not necessarily the
consumer. When no first-call candidate exists, the existing cached
scheduler CFG can admit a later direct DECIDE call reached after a
qualified helper. This does not enlarge the source window or follow
a callee: call continuation is only static possibility. A single
isolated type-field handler is required, and a return site also
reachable from a scheduler entry without that handler cannot borrow
its proof. Unmapped local calls, out-of-window branches, incomplete
control flow, or conflicting handler roots remain unknown. The same
actual creation, exact native idle return, lower key helper, owner,
thread and scheduler closure are still mandatory. Generated controls
reproduce the old first-call omission and reject foreign, unreachable,
ambiguous and wrong-return paths. The stock #31 marker absence has not
been attributed to this omission: only a distinct real original
consumer observation could establish that result.

The exact hash/identity-verified read-only executable lease reads only
PE technical headers and exactly the scheduler VA interval
63a470…63b656 (4583 bytes). The section's arbitrary label is not a
code identity: require one raw-backed, non-overlapping section containing
the entire window, with CNT_CODE, MEM_READ, MEM_EXECUTE and no MEM_WRITE.
Before the raw bytes are decoded, the existing independent exact native
scheduler prologue and type 19/26/15 branch spans (all existing
scheduler-window SITES) must agree. Other sections are not read. Frida
decodes in readable scratch without executing the bytes, independently
verifies relative branch signed displacement, and translates the
scratch addresses to original image addresses. The pinned Frida decoder
requires 16 bytes of input lookahead even for a 15-byte x86 instruction;
this stays within the approved window. Raw code bytes, game resources,
and arbitrary live memory values never leave the owned runner.

The finite source walk starts at 63a4b9, the independently pinned
scheduler loop target. At most 384 decoded instructions are cached;
the source walk has one shared 96-instruction budget across every
possible path. Type 1 is isolated only after loading the actual proc
type through global aeca94 or a real native owner/proc pointer. A
zero/sign extension may use the low byte/word of that verified enum
(0…52), not a different native field. The pinned decoder's complete
`regsAccessed.written` (not implicit-only `regsWritten`), operand access,
and groups are retained in the local technical analysis. A narrow
non-control data operation without a value model invalidates every
written register alias and flags; unknown control, incomplete
metadata, and unproved memory writes do not become no-ops. An unknown
condition must independently establish the exact same isolating load,
branch, handler, stop and callee for every possible continuation
before a later static route can be retained. One unresolved/conflicting
path cannot borrow another's source proof. As the pinned Frida IA-32
context exposes no EFLAGS, an independent actual successor can refine
only the first unknown pre-type condition. The source must provide
both distinct direct successors of one exact deterministic loop prefix.
Each optional inline hook uses a complete, disjoint x86 relocation
span of at least five bytes, rejecting decoded alternate entries into
its interior, overlaps with the scheduler entry, loop, prefix or
other successor, and uncertain boundaries. A held-file plan requires
the existing exact live RX equality before any optional marker.
A fresh actual loop visit on the same owner, thread and proc core
opens one local observation. Only its first actually executed direct
successor chooses the continuation, without excluding any possible
proc type. The independent subsequent verified type load and
type-derived branch must still prove an isolated handler; a separate
safe marker and closed native scheduler visit are required for hit=true.
A later loop or actual native push/copy/pop retires that observation,
including restoration of numerically identical type/depth/flags.
Unsupported, conflicting, stale, unsafe-to-hook or unexecuted routes
remain unknown. Generated tests distinguish both actual successor
routes, missing independent type proof, foreign thread, stale visit,
failed installation and overlapping spans. This correction has not
yet been witnessed against the stock condition in a new paired run.
An independent type-dispatch candidate can instead begin at a real
decoded type-field read, without requiring the unrelated earlier
conditions to be solved. The same bounded map is reached from both
the independently pinned scheduler entry and loop; no new source
window is read. Only an explicit read-only MOV/MOVZX/MOVSX into a
32-bit general register with complete compatible register-write
metadata, and memory based on the proc pointer at offset zero or
owner at its independently verified proc-field offset, can be
considered. Each candidate separately starts with that one abstract
pointer role, requires a real type load at the candidate instruction,
a type-derived isolating branch, and a direct callee in the admitted
executable code section. A candidate is not a proof until that exact
load actually executes with its base register equal to the current
verified owner/proc pointer and its independently proved call-site
marker executes in the same current closed scheduler visit. Up to
six disjoint pairs use existing inline-hook relocation validation;
overlapping, conflicting, foreign, stale, unexecuted or partially
installed candidates cannot qualify. An actual native push/copy/pop
retires the witness. No raw register or field values, candidate
inventory, new action offer, or result schema are exported. Generated
old-red/new-green controls prove both independent start points,
including the scheduler pre-loop path, and the pointer, thread,
lease, conflict, read metadata and patch-span refusals. Stock actual
recognition remains unverified until a new ordinary paired run.
No indirect target is dereferenced. The exact original MOVAPS read-only load follows the
legacy IA-32 m128-to-XMM semantics in Intel SDM Vol. 2B, MOVAPS
([operation reference](https://cdrdv2-public.intel.com/782156/325383-sdm-vol-2abcd.pdf#page=782)).
The pinned Frida Capstone mapping
([instruction groups](https://github.com/frida-forks/capstone/blob/f919a03a5417e1c7ea3af7035225073437030ef2/arch/X86/X86MappingInsn.inc),
[operand access](https://github.com/frida-forks/capstone/blob/f919a03a5417e1c7ea3af7035225073437030ef2/arch/X86/X86MappingInsnOp.inc))
confirms the SSE1 group and the single explicit vector destination.
Only an exact decoded 128-bit memory read into XMM0…7 with that
complete write metadata preserves existing integer/flag facts; memory
stores, malformed addresses/access, other groups or writes are
unsupported. No reference memory is read by this source model. A
marker for a file-derived route additionally requires
the full live RX code window to match the held bytes before patching.
The existing checked live decoder remains an optional fallback.
The 25 ordinary verified native hooks commit before optional source
marker attachment; a synchronous optional attachment/flush refusal
does not retire the ordinary adapter. Static source survives a missed
inner-loop/native-type change, with hit=false. Only actual same-owner
and thread execution of a marker in the closed native visit sets hit=true.

The native source receipt preserves at most one actual source witness
from a genuinely closed scheduler visit while its observed owner,
proc core/vector end, creation identity and source generation remain
the same. A subsequent unobserved static route does not replace an
undelivered actual receipt. The first next eligible live RPC carries
that original visit and immutable source, not a fabricated hit on
the newer current visit; independent current portable scope/offer
remain unchanged. A separately delivered newer closed visit is still
required to settle the raw proc observation on the host. The type-1
private RPC proc shape includes a positive monotonic local
`source_epoch` only to distinguish observed source lifecycles even
when numeric proc type/origin/generation are identical and generation
is unwitnessed zero. Actual push/copy/pop, owner retirement or a
changed closed core/creation invalidates the retained source; the
next eligible closed type-1 visit begins a new epoch. This epoch is
not a game generation, public scalar, portable scene or action.
Same-visit source replay is immutable; a backward epoch or visit
refuses the wire. The host retains an actual source witnessed in
this same epoch even if the later static sample is unknown or the
first of two distinct visits carried the hit. Distinct actual
source routes within an unretired lifecycle produce `conflict` with
zero source addresses and hit=false; later unknown cannot choose
one. Foreign, unclosed, unexecuted or retired marker receipts do
not qualify. This is a historical technical witness only, not the
current native wait, permission to dispatch, or stock parity.

The existing bounded `proc1_flow` carries load, discriminating branch,
isolated handler, stopping instruction, direct callee, actual marker
bit and finite stop reason. When both technical sources fail, the
specific held source header/image/section/raw/pin/decoder refusal is
retained with zero addresses and no marker (or an absent source API).
Only the first unresolved instruction of the unambiguous ordinary
source walk within the approved scheduler window, before any type
load or handler is proved, may refine `opcode` to the local decoder's
bounded technical category. It contains a canonical mnemonic, metadata
group (unavailable/ordinary/control/other), written-register class
bitset and up to three operand shapes (type, width, access, base
register class, addressing mode and displacement class). No raw code,
operand values, absolute address, register value, disassembly text,
or resource content is retained. An ambiguous conditional route cannot
select a category from one speculative continuation. A later
unsupported instruction after a type load keeps the existing finite
`opcode` stop reason. The category requires zero type-load/handler/callee
and hit=false. An unresolved path/static
source is not an input action, script/result interpretation or portable
scene.

A generation is issued only for the actual observed creation/push and
matching copy, on the original proc stack. Unknown pre-attached waits,
malformed/unbounded vector, unrelated restore, unsupported aliases,
wrong owner, wrong thread, missing pop, or stale observations are not
manufactured into a scope or receipt. A message wait can be observed
under reveal only after reveal actually returns to that same generation
and the live native message helper reports a blocked keyboard poll.

The independent native sample has this closed, bounded shape:
`{schema:1, scope, generation, native_receipt, native_enter_ready, native_selection, native_frame}`.
Scope is `unobserved` (generation zero), `hard_decide`, or
`message_key_wait`, or `native_selbtn` (below). A native receipt is
`{scene,generation,source,attribution}`, source
`enter` or, for hard wait only, `primary_pointer`. Attribution
`native_stock_only` means only the native accepted stock/normal pop
was observed. `native_window_pair` is stronger and described below.
Neither attributes a fresh host down/up, identifies title/selection,
or constitutes a shared-explorer action result. Retention is bounded to 1000 ms;
the generation must be joined to independent future host-action proof.
No raw input histories, message/script data, coordinates or guest calls
are needed by this reader.


### Actual native Enter admission and ordinary message-pair receipt

A blocked DECIDE poll is not sufficient to offer Enter. The native
wrapper `64e820` sets its lower-helper gate BL=1 only when system+cc,
owner modeA+168 and modeB+2 are zero (global pointers aeca44,
aecaa0=owner+815a0, aec9f0=owner+67420). The actual lower call
`64e952` → `64e080` (return 64e957) receives that gate in DL, the
owned input receiver, and a temporary native vector of key IDs plus
the two stock arguments 2,2. The reader verifies the actual vector
[1,13,88,204h] for hard wait or [13,88] for message key wait. Its
ordinary keyboard path tests the per-key disable byte at
`64e321`: current proc+38e+VK, enabled only when zero. The actual
ordinary native disable/set and enable/clear stores are 56462d/564651.
Other modes can bypass that byte; they are not admitted here.
No aggregate alone implies that Enter is enabled.

The main window receiver has the exact vtable a7bb4c installed at
64ff16 (owner constructor 64f009), global aeca70=owner+1a8; its
HWND is +4. The normal owner update actually obtains
GetActiveWindow at 638958, compares its return with that HWND and
stores system+c8; GetFocus at 638970 stores system+c9 for that
same HWND at 638987. Both latest flags must be one, the ordinary
key mode must be active, Enter enabled, and both raw/effective
stock rows idle for `native_enter_ready=true`. This is a bounded
native admission observation only; a future host must independently
verify ownership/foreground of the same window before an action.
A native focus-loss message invalidates even otherwise stale ready
flags until a new source-qualified poll occurs.

The actual window method `6bc3c0` forwards ordinary messages at
6bc41a→6ca6d0; only the currently witnessed main receiver,
thread, wait generation, VK13, genuine WM_KEYDOWN (previous-state
bit clear) and WM_KEYUP (previous-state/transition bits set) are
admitted. The ordinary TranslateMessage WM_CHAR 13 is not another
physical edge: the exact native dispatch table at 6ca81c bypasses
that message. Native down at 6ca723→6c98e0→6c9320 sets held/down
and pair state 1 in the staging keyboard bank input+c280+VK*60.
Up at 6ca70b→6c9980→6c9380 clears held, sets up and advances pair
1→2 when still staged. When the down was already transferred,
the stage reset left pair 0, so an up-only stage can be valid but
only after a witnessed matching down in the effective bank.

The normal poll 638abb→6ca250 calls 6c9b80 at 6ca6ac
(return 6ca6b1) with the actual input object. The effective keyboard
bank input+138+VK*60 is updated at 6ca0c0…6ca139; the staging
edge reset at 6ca238→6c9aa0 clears raw down/up/pair flags without
inventing a release. Both same-transfer and split-transfer ordinary
down/up are observed; a held stock may persist across an intervening
blocked scheduler poll. The actual matching effective pair state 2
must survive to the low-level Enter consumer and the exact wait's
ordinary pop. Only then is attribution `native_window_pair`.
Stock without that full source chain is still at most
`native_stock_only`. Focus/owner/disable changes, unrelated input,
repeat-only, wrong caller/thread, nested proc, stale transfer,
incomplete or foreign native event, and absent pop cannot upgrade it.
X, controller, mouse and host-injected/fresh-input attribution are
not generalized from this narrow Enter chain.

### Independent normal GPU submission witness

Do not use a visible window or `WM_PAINT` Present as a native game
render-frame substitute. The normal loop call `656e53` → `61fc70`
has an owned render receiver, window global aeca70 = engine+1a8,
and system global aeca44 = engine+66f28. The fixed device slot 4e35ca0
is the receiver of `647138` → `714670`; its actual D3D9 CreateDevice
virtual calls are `714a38/714a6d`, with the returned device stored by
`714ad6`.

This initial witness covers **only the normal scaled-final composite**:
the system +199 flag and exact native branch at `6203c2` select the
scaled-final path. `61fcdd` → `713480` obtains a backbuffer using
D3D9 device vtable+48 at `7135c9`; the successful hidden-output return
at `71364a` provides the actual surface. The exact call at `6203ef`
→ `713690` sets render target 0 to that same surface stored at
window+1b68, requiring AL=1. The next `620675` → `6228b0`
→ `7141a0` (return 6228f6, renderer window+90) must have a nonempty
native queue (+1a48/+1a4c). The empty queue path skips GPU submission.
BeginScene at 7142da takes the successful path at 7142e4, then the
renderer invokes its ordinary draw callback. At `714326`, immediately
after EndScene at 714320, the reader sees its actual successful HRESULT
EAX=0, verifies the saved renderer at EBP−4c and draw result byte at
EBP−45. Only successful native draw, composite, and outer main-loop
render returns close a receipt. The other normal direct/intermediate
targets and redraw/presentation paths remain unobserved.

`native_frame` is independently null or
`{sequence,layer:"gpu_backbuffer_composite",scope:"scaled_final_composite",presentation:"unobserved"}`.
It is a GPU composition-completion observation, not CPU output, GPU
readback, original pixels, actual display/Present, or audio. There is
no inferred equivalence to Godot CPU frames. A native semantic scope
can be unavailable while a genuine frame is present and vice versa.
Owner/device replacement, mismatched target, failed or skipped draw,
wrong source, and expiry cannot manufacture or revive a frame witness.

Reproduction is an asset-free native callback/memory harness through
the actual reader source:
`node --test tools/runtime_compare/test_siglus_spss_wait.js`. It
independently authors the source pins and x86 stack/memory transitions,
including physical stock clearing, reveal→key wait, actual backbuffer
acquisition→submission, source/owner/thread/device mismatches and
native failure returns. This is not an actual Frida/Windows original
run. The passive profile does not attach by default. The owned
adapter below can be explicitly invoked on the same exact executable;
its stock action and scope are not yet exercised. Independent
choice-control action acceptance, audio, direct-target GPU frame
completion and any same-layer pixel comparison remain unimplemented.

### Native selector registration/hover (generated, live unverified)

The separately known original type 14 (SEL) push is at 6645f7
(return 6645fc); its scheduler branch 63b35f just blocks, so it cannot
be substituted for the SEL_BTN sync handler or named as a title.
The actual type 15 SEL_BTN ordinary start at 552abe→6648e0 uses the
selector at `[aeca50]+a4` dereferenced to the active stage, then
+dc8; 5c2fa0 starts it and 664998 pushes type 15 (return 66499d).
The active selector vector +a4/+a8 has 588h-byte entries. At
5c30c6, type +2a8 equal to 1 is the selectable item; the native
focus navigation rectangle is built from selector +134/+138 and
item +2b8/+2bc offsets plus +2c0/+2c4 width/height, but this
rectangle alone does not establish every actual hit.

The native registration cycle at 63c920 clears the current button
vector ([aec9d4]+2c/+30). The real selector registration method
616ff0, selected by caller 63ca56 or 63cac8, guards modal/processing
state and the live selector at receiver+4cc: +1d8 active, +1ac open,
+1c4 decide animation, +204 capture, and proc+37f. At 617130 it
enumerates **only item type 1** and appends the address of item+2c8
(native button ID object) to the real button vector. The global
button state aec9d4 is owner+67d24 (64fdb3). The normal button
manager 638fae→691c40 allocates missing native IDs and uses the
registered pointers, not a guessed control coordinate. Hit function
6919c0 receives that same ID object and the native logical point:
the actual half-open hit rectangle is +4/+8/+c/+10; optional clip
+14…+20 enabled by +38, rotation +2c, and optional mask +3c
are **distinct** native hit conditions. The current manager's hit
call at 691e5d checks its actual Boolean result and active window,
then the native priority +30/+34, before selecting the button ID.
Actual ordinary decision sets global +2a at 691f5f. No raw mask
or image content is required to identify a future native candidate,
but a candidate rectangle is not a verified hit or host action.

The ordinary stage consumer 6173c2→5c2a40 scans the same native active
selector's vector, matches the native decision flag +2a and actual
button ID to item+2c8, writes its original numeric index to
selector+1d0 at 5c2bb1, pushes that exact integer via 5c2bc6→68ba80,
and clears processing flag +1db at 5c2be0. Native sync helper
6869f0 observes selector +1d4 sync type 0/1/2 against +1d9/+1da/+1db
(stage+fa1/fa2/fa3); only an inactive matching sync flag takes the
actual COPY/pop at 686a3d and depth decrement at 686a5e. Delivery,
wait pop and VM continuation consumption are separate evidence.

The source reader now exposes an optional **incomplete native candidate
catalog**, not an action offer or accepted selector result. It must see
the ordinary global selector start (552abe, same receiver, actual type15
push and blocked native sync), the next real 63c920 registration reset
(return 638f88), the owning actual selector registration at 616ff0
and the real main-loop button manager return. Every ON native item
must appear once by its exact ID-object pointer in the freshly built
registry; disabled/read entries must not appear. Missing, duplicate,
malformed or changed membership cannot authorize a catalog. All
registered IDs must be independently assigned/unique before reading
the result of a native hit scan.

The local sample `native_selection` is null or contains the selector
generation, `candidate_mask` of raw slots 0…15, `unmapped_slot_count`
for any additional original ON slots, `hit_checked_mask` and
`actual_hit_slot` (null or the independently selected raw slot).
Each bounded candidate gives its raw slot, native rectangle clipped
to the actual native logical viewport (or null), and hit mode
`rect`, `native_complex` or `unavailable`. A rectangle is **only a
candidate**. Mask/rotation/clip/priority are retained as opaque
numeric hit-object state; no mask bytes are read. Native hit Boolean
and final chosen ID must both be observed through the actual fresh
scan (691e5d, not the retained-capture call 691dc8); the original
logical point must match the actual native point, all registered
objects must have been scanned and the final button state must be
ordinary hover, not held or decided. Moving the native point,
changing hit-object geometry, mask identity, priority, owner,
registry or focus invalidates the retained observation. Native slot
numbers are never compressed across OFF/READ holes or slots outside
the current wire vocabulary. The catalog is always incomplete.

No selection action/receipt is manufactured. A later live source
profile must verify actual owned pointer admission, hover, ordinary
down/up, native decision delivery and matching continuation/successor
before enabling the shared explorer; masked/rotated/overlapping
or otherwise unverified points cannot be considered accepted.
Neither native type identifies the actual game's title without
independent ordinary native/script-context evidence; protected
script or media contents are not needed or read in this source work.


The ordinary original adapter preserves current validated selector slots
in the shared explorer as unsupported, with no callable action binding.
Registered slots without a usable hit shape are not silently filtered.
The existing overflow count contributes anonymous unsupported entries up
to the shared view cap; the full native bounded count remains separate.
A fresh view without a selector has no stale entries. The generic frontier
reports counts, not slot names, geometry, pointers, or synthetic dispatch.
This does not identify an unobserved procedure as a selector or establish
any stock choice-window coverage.

### Owned ordinary Enter semantic adapter (generated controls; stock unverified)

The independent original factory in `native/windows_siglus_spss.py`
requires the exact admitted original build, a caller-owned non-breakaway
Windows Job containing the current worker, and the ordinary installed
path `StartData/GameData/data/SiglusEngine.exe`. The same held read-only
image identity and SHA-256 are checked before and after launch. It uses
normal Popen in the executable's real data directory, no suspended
startup, added game arguments, forced input, startup modification or
unrelated PID attachment. Its child environment has isolated user/temp
directories and excludes ambient secret variables. Only the newly
created process with matching creation/image identity, current worker
parent, and independently witnessed Job membership is attached. After
termination the exact retained process handle must signal, any pending
RPC must retire and the temporary environment must be removed.

The source's optional local `live_sample` has the bounded
`{view,visit,enter_gate}` shape. Each visit is issued by the closed
actual owner scheduler, not by the host reading the same sample twice.
The host-local gate is null unless the passive reader independently
observed the ordinary Enter route, current native window/GUI thread,
and the documented message-extra-information API. The gate's native
window and thread must match the ordinary Windows foreground client;
in particular, a foreground dialog or another window from the same
PID is not equivalent. Neither the gate, HWND, local generation,
selector geometry nor visit is a portable trace field.

For an admitted fresh action the original host arms the exact scope
generation once, with two distinct local 32-bit values. It does not
alter guest input memory or invoke a guest key/advance function. The
ordinary existing Windows keyboard transport sends exactly one
`SendInput` Enter down/up pair, setting the documented
[KEYBDINPUT.dwExtraInfo](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-keybdinput)
on each item. Actual native WndProc entry obtains that message's
[GetMessageExtraInfo](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getmessageextrainfo)
before the corresponding native raw staging update. In addition to
the previously described raw-to-effective transfer and ordinary
stock-consumer/pop proof, both values must match the same armed
native window/thread/current wait in order, and the native consume
must occur within the bounded alive lease. Repeats, wrong/missing
tags, focus loss, interrupted transfer, stale generation and unrelated
keys cannot receive this native attribution. The host independently
requires the original SendInput call to report both insertions and
the foreground route to remain qualified: even if cleanup of a
partially inserted down later produces both tagged native messages,
the host refuses the action and never credits it as accepted. Tags
are neither logged nor transmitted as shared events. Native
`native_stock_only` and `native_window_pair` remain independent
non-host observations; only `host_tagged_window_pair` carries the
local one-shot `attempt` identifying an armed successful route.
These are ordinary Windows host input identifiers, not credentials.

An initial scope and the post-action successor each require two
distinct closed visits of the same proven native scope/generation.
The host only issues `action.accepted(name="advance_key")` for a
matched native receipt after full OS submission and that separate
successor evidence. If the executable reached an unknown pre-attach
wait, failed any source/ownership/data qualification, produced an
untagged consume, or cannot evidence a fresh successor, the common
explorer must retain a refusal/unobserved frontier. A selector offers
no actions until its own pointer/decision/continuation proof exists;
its native candidate count and unmapped count remain explicit.
No native type or visible client is labeled a game title.

The shared semantic schema is only `scene.ready(scene: str)` and
`action.accepted(name: str)`; local identifiers never compare across
different programs. Neither a GPU composition receipt nor the
ordinary port's CPU/GPU frame lease makes them the same rendering
layer. This path therefore does not claim visual, audio, timing,
script-content, title or full action-catalog parity. The exact native
callback tests and ordinary keyboard transport tests are asset-free
generated controls; the owned adapter tests model the native RPC and
process lifecycle independently. A real normal paired Windows run
must still observe the original scope/action/cleanup before any stock
semantic coverage is accepted.

The independently opted-in MWND profile (`--owned-mwnd-v1`) recognizes normal blocking `GLOBAL.SEL`/MWND selection through its actual focused message-window owner, not SELBTN or stage GROUP numbers. Its native catalog exposes only uncompressed selectable result slots and points proven against the original port-native message hit function. A normal held pointer must still hit the same owner and slot on release, and that actual pending integer must reach the ordinary VM delayed return. An animated/unprojectable, mixed, interrupted or unknown choice is unadmitted; keyboard-only navigation and cancellation remain out of this bounded pointer catalog. No script line, label text, time guess or fixed path is used. The default profile reports a bounded live-MWND refusal instead of offering its actions. The generated ordinary Godot pair tests distinct raw slots and a missing real catalog item through the same explorer; they are not proof of any particular stock title or of audiovisual parity.
