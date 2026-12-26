# Yosuga (Entis) original: first native checkpoint

The available Windows executable is PE32/i386 with SHA-256
`dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf`.
The matching `system/yosuga.csx` has SHA-256
`157be9eb39cdc2d3cb654096340ca686f4ef48ac7fd7a6255673ba5f0c79afb6`.
These fingerprints match the previously audited build. No native trace is
included, and these static addresses do not yet make the adapter ready.

## Verified static relation

The PE image uses preferred base `0x400000`. Use RVAs relative to the
verified loaded module, not unverified absolute addresses.

| Item | RVA |
| --- | --- |
| UTF-16LE `GetCommand` | `0x147c4c` |
| Method-name table start | `0x147d10` |
| Method-name table entry 13 | `0x147d44` |
| Dispatch instruction indexing the callback table with an 8-byte stride | `0x4712a` |
| Static store initializing callback entry 13 | `0x47619` |
| Native implementation at that entry | `0x484a0` |

The callback table begins at RVA `0x1576a0`; entry 13 is at
`0x157708`. The initializer loads the address of RVA `0x484a0` immediately
before storing that entry. Method 13 is therefore a source-backed observation
point for a command poll, not for the title by itself. Other scenes also use
this method.

The shipped CSX enters `Title()` at bytecode offset `0x025eeb`; this offset
is **not** a PE RVA. The native adapter must associate the command-poll site
with the live Title interpreter context, and distinguish it from loading,
settings, and dialogue polls before emitting `scene.ready`. Confirm once
using the actual fingerprinted original process and a negative same-method
poll in a different context. Never derive readiness from a method name, boot
time, copied fixture, screenshot, or callback table address alone.

Preexisting source: [Cotopha VM script notes](../../apps/entis/godot_port/docs/csx-notes.md)
and [original executable inventory](../../apps/entis/godot_port/docs/runtime-compatibility-round3.md).

## Distinguish the real Title poll

The matching CSX was decoded with Urgal's Cotopha bytecode inspector as
**data**, not executed by this audit. Only method/callsite metadata is
reported. The ordered points are:

| CSX image offset | Relationship |
| --- | --- |
| `0x025182 → 0x025196` | `Starting` invokes `Title`. |
| `0x025eeb` | `Title` enters. |
| `0x026f9c → 0x026fc8` | `Title` calls `FlushCommandQueue` before its poll. |
| `0x027011 → 0x02702f` | `Title` invokes the shared script `GetCommand` (mode 5, two arguments). |
| `0x0089c0` | Shared script `GetCommand` enters. No nested `enter` before its native poll. |
| `0x008b22 → 0x008b40` | Shared script invokes native Window.`GetCommand` (mode 2, four arguments). |

The callback alone is too broad: other direct native or script polls use
it; even the common script's PC `0x8b40` cannot distinguish them. The exact
*immediate* script caller continuation from Title is the discriminator.
Other uses of the wrapper include saved continuations `0xb08e`, `0x14c9d`,
`0x16ee8`, `0x29968` and `0x37622`.

For the matched PE, the simplest single hook site is the queue helper at
RVA `0x5bcc0`, entered from the validated Window.GetCommand callback with
an actual queue object. At helper **entry**, `[ESP]` must be module-relative
`0x485d5` or `0x48615`; a third native callsite returns to `0x48ff0`
and cannot qualify. `EDI` is the live script context here: the callback
loads its first input argument before validating count and values
(RVAs `0x484bb–0x48536`) and keeps it in `EDI` through both accepted calls.
This picks the poll after native argument/Window validation, not merely
beginning to check an argument. It does not claim physical display.

Read the existing interpreter state at the same stopped-thread event:

| Memory field | Evidence in pinned PE (RVAs) |
| --- | --- |
| `ctx+0x0c`, then image bytes `+4` and image size `+8` | Opcode fetch `0x1900c–0x19043` and call decoder `0x1c688–0x1c6b4` consume this descriptor. |
| `ctx+0xbc` | Interpreter image offset; opcode-8 decoder advances it before dispatch; expected `0x8b40`. |
| `ctx+0x60` and `+0x64` | Active frame array and count: Enter installs frame (`0xa3165–0xa318e` on the nested stack at `ctx+0x10`), Leave takes its last element (`0xa31a4–0xa31b6`). |
| Top frame `+0x3c` | Enter stores value-stack depth as frame boundary (`0xa3167–0xa3170`); Leave restores it (`0xa31c5–0xa3207`). |
| `ctx+0x30` and `+0x34` | Value-stack array and count (`0xa3510–0xa352e`, `0xa3540–0xa356a`, nested base `ctx+0x10`). |
| Value at frame boundary minus one | Script call saves next PC as a type-4 value at `+0x1c` before transfer (`0x1aa13–0x1aa4a`); opcode-9 Return pops this value after leaving its frame and writes it back (`0x1cf75–0x1cfe1`). For Title expect `0x2702f`. |

The pinned image is 0xc6eb1a bytes. The reducer checks the two expected
call instruction encodings in the live image, the context/frame/numeric
object types, bounds and the exact saved continuation. It reads at most
15 fixed pieces of at most 30 bytes on a qualifying sample and returns
only `scene.ready {"scene":"title"}`. It does not scan or copy an image,
collect script values, search address space, or write game memory. Its
generated negative controls include the actual other-menu return values,
the third native caller, wrong image bytes, and broken/truncated layouts.

## Minimal native host, evidence still needed

The hardware-breakpoint method below is a historical title-only record, not a
supported current route. Its source and debugger-specific tests remain in the
audit baseline; the maintained comparison uses the [inline routes](README.md).


`adapters/entis_yosuga_native.py` is just the typed reducer. The trusted
Windows capture runner should first verify the two supplied file hashes and
the mapped executable of its own launched process. Use a single x86
execution hardware breakpoint, at this module-relative queue entry, on
the owned process' relevant threads (the game imports `CreateThread`; the
script thread is not yet empirically identified). With an x64 runner, use
the WOW64 view of the 32-bit registers. Recognize only the runner's own
single-step trap, acquire its EIP/ESP/EDI and bounded read-only memory while
stopped, then promptly continue. On an unrelated poll, resume the original
instruction without looping on the same trap. On completion or failure,
clear the owned breakpoint and detach/clean up the child. Do not patch
the PE, attach to unrelated processes, or pass arbitrary memory selectors
through the game profile.

Keep native state `unavailable` until the first live fingerprinted Title
poll actually matches on Windows and a live same-method off-Title poll is
rejected. The hosted port's Title checkpoint and these static/generated
native results are separate facts, not an original/port pass.

## Inline-interceptor title pilot

The Windows title experiment can instead launch the exact owned executable with
the pinned Frida client, verify that the injected agent sees the same IA32
main module and expected queue-helper bytes, and install just the fixed
Gum Interceptor at the existing native poll entry. The agent uses the
original return address and IA32 EDI; script qualification is identical to
the native title reducer above. It never changes arguments, return values
or game data. Gum manages its temporary executable trampoline; the original
on-disk EXE/CSX are not patched. No debugger breakpoint or fallback is used
by this CLI. The only positive agent message is the fixed title marker;
raw bytes, addresses, paths, dialogue and screenshots never enter the trace.
Neither successful installation nor the generated Gum fixture is a native
game observation. Running the actual original game on Windows with the
inline provider is required to verify that path.

The earlier [paired logical-title run](https://github.com/SMlc666/urgal/actions/runs/50074706761)
used the old Windows acquisition backend. It is a baseline, not proof
that inline acquisition works. The current workflow chooses only the
inline backend for Entis. The command-poll marker does not prove that the
visible port menu was assembled without its media codec or that timing
matches the original.

## Reusable inline event families

The Entis adapter installs the same two sites for this executable in
every route. Its facts are internal to the agent and contain at most
VM-image-relative offsets, not process addresses.

| Family | Fixed native site | Bounded observation |
| --- | --- | --- |
| `window.poll` | RVA `0x5bcc0`, native Window.GetCommand's actual queue helper | Verifies the native caller, live GetCommand wrapper, current frame and typed immediate continuation. The caller instruction immediately preceding the continuation must genuinely invoke GetCommand. Valid for more than the title; a poll alone does not prove a physical frame, user input or the queue contents. |
| `script.call` | RVA `0x1aa50`, the common resolved-CSX-call commit in the interpreter, before loading the current frame | Entry in EAX must agree with the committed image cursor at EBP+0xbc. The top value is the typed continuation stored by the interpreter immediately before the transfer. This observes resolved script calls, not all branches or returns. |

These fixed sites use Frida's normal function listener and instruction
probe respectively. The latter reads IA32 registers, not a fabricated
arguments view. Its preceding path at `0x1aa13–0x1aa4f` pushes the numeric
continuation then commits the resolved script entry; the trampoline begins
with the two complete, straight-line instructions at `0x1aa50–0x1aa54`.
No breakpoint, per-scene machine-code hook, script scan, or arbitrary
profile-supplied read is involved.

The Yosuga-only data rules select a command poll returning to Title
(`0x2702f`) and a committed `ScenarioLoop` call at entry `0x8f83`, returning
to the new-game branch of `Starting` at `0x251eb`. The pinned CSX's calling
branch passes the authored scene ID `00_Z000`; other callers of the same
ScenarioLoop do not satisfy the continuation. Only the selected marker
is emitted, in route order and at most once. The second marker proves a
script transfer, not rendered scene readiness, visual parity or dialogue.
The original two-site trace was observed in
[Windows run 8](https://github.com/SMlc666/urgal/actions/runs/50083552944).
That job compared only Title on both sides; its New Game receipt was
original-only.

The opt-in **Compare Title to New Game** action now runs both sides in the
same Windows job: select `entis-yosuga-config`, `entis_config_source=cache`,
and leave both Config Return and BGM measurement off. It uses only the
existing authenticated encrypted cache, exact source staging and codec
build, with no Drive fallback. The hosted driver submits one viewport press
and release on the unique interactive authored `ID_START`. It cannot emit
the checkpoint itself. The hosted player must see the active
`ScenarioLoop` frame with continuation `0x251eb` and its `func` argument
`00_Z000` after Title. An identical scene argument on Continue's different
continuation does not count. The comparison validates exactly the ordered
`scene.ready(title)` and `scene.entered(00_Z000)` events; it uses the
current clean tracked port Git tree, not the historical port fingerprint
in the profile. This is script entry, not rendered readiness or timing.


## Passive Title command diagnostic (generated validation)

`windows_yosuga_inline.observe(game, title_command=True)` is an internal
opt-in diagnostic for the existing owned and fingerprinted Title source.
It installs only the existing Window.GetCommand queue listener and never
sends an input. The default route and its message schema are unchanged.

The immediate Title GetCommand return must be `0x2702f`. The candidate
raises the owner bar for this diagnostic: the next enclosing typed VM
frame must be named `Title` with its saved Starting continuation
`0x25196`. Recheck that live interpreter, native queue receiver, and
owning frame at return, not the temporary shared GetCommand frame
address between polls. Require a prior closed poll without a successful
output before admitting the next successful result. Nonzero return is
not a proof of an empty queue.

A successful queue return publishes the same typed `WndSpriteCmd`
structure used by the Config BGM observation. Only compare the two
fixed UTF-16 IDs `ID_CONFIG` and `ID_CONTINUE`. The diagnostic returns
`command_seen: config|continue`; it does not publish notifications,
input positions, raw IDs, or pointers. A first queued command before
the baseline, a foreign command, owner drift, and malformed/overlapping
samples are non-passes. Nobody should interpret a timeout as a mismatch.

After that queue output, the same listener may report a separate
next poll. It classifies Config or Title-owned Load from the actual
typed continuation, not from the command alias. Keep the Title interpreter
and queue receiver, revalidate the enclosing Title and immediate modal
across the same call, and require it to close without successful output.
An unsupported first poll, changed owner, another command, or a missing
close leaves the next poll unverified without promoting the command.
This observes a logical poll, not command copyback, actual input
readiness, a rendered state, or proof that the command caused it.

The earlier Config and Continue CI jobs compared selected logical
checkpoints in different sessions, not two controls offered from one
live native Title. Static form coordinates and a Title poll cannot
identify currently visible, enabled, front-owner controls. Before
automated exploration can admit an action, verify its live offer,
receiver-side consumption and fresh settled state. This diagnostic has
generated positive and rejection controls only; no new stock run is implied.

## Passive Title accessibility census

`capture_entis_inline.py <owned-game-root> --title-accessibility` runs only
the authenticated Title child, without sending input. The existing Title
queue hook requires a freshly requested closed poll before and after
reading accessibility, with the same interpreter, queue receiver and
Title owner. Every poll in that scope must close without successfully
returning a command. Win32 foreground and delivered focus-change checks
can revoke the bracket. Neither a failed poll nor a timeout proves an
empty queue or an empty menu.

The UI Automation worker uses
[FromHandle](https://learn.microsoft.com/en-us/dotnet/api/system.windows.automation.automationelement.fromhandle?view=netframework-4.8)
on the current owned foreground HWND. It walks at most 64 control-view
nodes at bounded depth, stops before reading foreign controls' properties,
and ignores unsupported property defaults. A candidate requires two
agreeing bounded samples of unique exact `ID_CONFIG` and `ID_CONTINUE`
provider IDs, both Button, enabled, and not offscreen. The worker does
not read labels or coordinates, invoke a pattern, or report a raw tree.
A separate worker timeout is capped at eight seconds.

The JSON is either `candidate_pair` with the two normalized names, or
`unavailable` with a fixed reason. A candidate means those accessible
properties were observed within the bracket, **not** a hit/readiness
receipt or a list of all game controls. A custom Sprite UI may expose
only its container. Do not infer that either button is absent, use
coordinates to fill gaps, or dispatch based on this diagnostic.
[Exact-cache Windows run #356](https://github.com/SMlc666/urgal/actions/runs/50853449388/job/156956421545)
closed the owned Title bracket and returned `unavailable/no_supported_pair`.
It sent no input. This is a negative result for this accessibility provider,
not evidence that the original Title has no controls.

## Native input owner: next read-only qualification

The legacy GLS3 members of the [official SDK](https://www.entis.jp/gls/download.html)
identify a concrete source seam. These are reference-source relationships,
not compiled addresses or object layouts for the pinned original:

- `GLS3/Source/glscsobj_window.cpp:2926–2977` polls the Window's interface on
  both timeout paths. The exact original calls the existing queue hook
  (RVA `0x5bcc0`) from returns `0x485d5` and `0x48615`. Its `this` is a
  candidate interface identity, not proof that the interface itself is the
  input root. The reference window can attach its separate script-facing
  view (`glscsobj_window.cpp:753–795,901,1783`).
- In `GLS3/Source/glssprite.cpp:1415–1468,1511–1524`, WindowProc takes the
  window lock, selects the attached view (defaulting to itself), and later
  routes ordinary left-button messages through that view. A filter can
  process a handled release. The queue wait can time out without taking that
  lock and releases it before returning on the other paths
  (`glssprite.cpp:2673–2722`). Do not walk a Sprite tree in the queue hook.
- `EGL/Source/sprite.cpp:1672–1687` enumerates live children.
  `glssprite.cpp:230–273,883–934` chooses captured input or checks the
  ordered visible/enabled hit candidates. `GLS3/Source/glsbtnctrl.cpp:272–308`
  makes an eligible released Button emit via its parent. The Window
  can build an ancestor-qualified command ID or forward it to a
  synchronization target (`glssprite.cpp:2317–2345,2607–2625`). A form's
  authored ID or a consumed leaf ID alone cannot establish a live offer.

First resolve the pinned PE's WindowProc and its post-lock read of the
attached view against the existing queue interface and owned HWND. Use
the fingerprinted executable already staged by the protected cache job,
before Frida or the game launches. Trace the two pinned queue calls and
the same class's Win32 paint path (the paired BeginPaint/EndPaint calls,
possibly via wrappers); require both compiled owner provenance and lock
ordering, not merely string or import matches. The compiled post-lock
site, receiver adjustment, HWND relation and view field are not yet
verified. No SDK offset, raw disassembly, or PE/CSX needs to be uploaded.

Dispatch **Native runtime profile** with `profile=entis-yosuga-title-static`
and `entis_config_source=cache`, with the other inputs at their defaults.
Only the repository owner on canonical main can access this route. An
exact cache miss stops without download, seed or upload. It stages only
the pinned executable from the authenticated archive and keeps it
read-only while the bundled Windows LLVM disassembles bounded slices.
No game, Frida, Godot or codec is started. Review the fixed JSON summary:
`both_calls_verified` refers only to the two known compiled call targets;
`manual_review/exact_owner_and_lock_unverified` is a locator, not a
validated WindowProc or attachment offset. Other statuses mean the
static evidence could not be qualified.
[Run #361](https://github.com/SMlc666/urgal/actions/runs/50862482653/job/156987840239)
verified the exact cache and staged source, but the first locator returned
`pe_shape_unverified` before checking either native queue call. It did not
launch the game. Separate fixed reasons now identify the first refused
PE header, extent, overlap or code-mapping check.
[PE/COFF](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#section-table-section-headers)
does not make a section name a code identity: require the entire pinned
GetCommand callback slice and poll head to map into one executable,
file-backed code section and verify both targets within it. The LLVM query
uses only bounded addresses and [requires the COFF code flag](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/llvm/lib/Object/COFFObjectFile.cpp),
not a section name. A raw span outside the loaded code extent or a section
of the wrong type still cannot qualify.
[Run #368](https://github.com/SMlc666/urgal/actions/runs/50868619742/job/157009407986)
verified the exact cache and staged source, then refused the earlier
combined section virtual-extent check before checking the queue. This
did not identify which part of that check failed. The locator now
bounds loaded spans by `VirtualSize` within `SizeOfImage` and
checks file bytes by `PointerToRawData` and `SizeOfRawData`
independently. File padding cannot enlarge a loaded span or qualify
code; a zero-filled loaded span still participates in overlap checks.
Starts in the headers or outside the image, missing declared loaded
extent, and loaded ends beyond the image have separate fixed reasons.
[Run #371](https://github.com/SMlc666/urgal/actions/runs/50871802962/job/157020467183)
then verified both pinned queue calls on the exact staged original. The
local receiver syntax and the original paint dispatch stencil remained
unresolved; no game was launched. If the strict stencil fails, the
locator now distinguishes a decoded, ordered
[BeginPaint/EndPaint pair](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-beginpaint)
inside one bounded local decode (`paint_pair_without_dispatch_stencil`)
from no qualified local pair (`paint_pair_not_observed`). It uses the
same seed ranges and wrapper limits, does not join calls across a
return, tail jump or known padding boundary, and preserves decoder
failures separately. Neither outcome identifies the owned WindowProc,
proves any paint was delivered, or means a relevant path is absent.
[Run #374](https://github.com/SMlc666/urgal/actions/runs/50875524858/job/157033449250)
found the ordered pair without the original three-test stencil on the
authenticated original. Neither queue receiver syntax nor an exact paint
owner was resolved.

The reference `glssprite.cpp:1418–1468` separates an early paint/timer
**event wait** from the later `Lock()`, view selection, and paint dispatch.
It pairs the Win32 paint calls, signals completion, then unlocks. An
alternative review locator therefore uses the same bounded decoded
body, but looks for an equality-to-`WM_PAINT` branch that falls through to
both paint calls and the direct completion signal. Its opposite edge
must skip that local sequence to a decoded boundary. Any intervening
modeled forward choices must reconverge at the required calls. The local
check accepts register compare/subtract or a stack compare, rather than
demanding all three source predicates reuse one register. Multiple
qualifying bodies are ambiguous; a plain paint pair still grants no
candidate. The optional attached-view-looking load is just an instruction
locator. The alternative does not annotate the early wait as a lock, or
report a mutex identity. These are local code-shape facts, not a proof
that the compared value is the Win32 message, that the signal is for the
current owned HWND, that the queue `this` is the paint receiver, or that
the lock held. The existing `manual_review` summary shape and exact-stage
scope are unchanged. No memory read, game launch or action is enabled.
[Run #377](https://github.com/SMlc666/urgal/actions/runs/50880378986/job/157050218029)
still did not qualify that branch on the exact original. This is not a
reason to infer the owner from lexical code shape.

The [official legacy GLS3 reference](https://www.entis.jp/gls/download.html)
has a separate window-creating thread (`glscsobj_window.cpp:185–218`).
Its message loop passes a retrieved MSG to `ESLThread::DispatchMessage`
(`glscsobj_window.cpp:254–308`, `eslthread.cpp:355–371`), which calls the
ordinary Win32 API. That same source can also use a synchronous timer
and UpdateWindow, bypassing queued dispatch. These are reference paths,
not a pinned call site for this original.

The exact static route also reports normal named main-image USER32 imports
in `user32_dispatch`, `user32_get`, and `user32_peek`: `ansi`, `unicode`,
`both`, `none`, or `unverified`. A compatible retrieval and dispatch pair
is a reason to review the bounded exact call path, not evidence that
both calls use the same MSG or run on the creator thread.
`queue_dispatch_site` remains `not_anchored`; this diagnostic does not
search alternate modules, delay/dynamic or ordinal imports, or change
the existing paint result. No game is launched.

The separate `--title-window-entry` experiment is off by default. For
an owner-dispatched main run of Native runtime profile, select
`profile=entis-yosuga-config`, `entis_config_source=cache`, and
`entis_title_window_entry=true`, leaving the other options at their
defaults. The job requires the exact authenticated cache and never
falls back to a download. It emits a fixed summary, not an artifact.
[Run #384](https://github.com/SMlc666/urgal/actions/runs/50892557899/job/157092382914)
restored the exact source but returned the earlier generic passive scope
refusal. It did not identify the failed phase or observe window metadata.

For this mode, one closed Title poll first establishes the scope. The
host then makes one foreground-checked request for the next fresh
closed poll of the same Title owner. Only a poll entered after the
request can spend it. A context change or successful native command
retires the request without reading that command. The separate UIA
route still uses its before/after polls around the external lookup.
The window-entry mode has no UIA lookup, new interception, input or
procedure invocation. Fixed refusal codes distinguish missing readiness,
failed arming, unclosed evidence, malformed markers and context/command
retirement. One synchronous sample binds the HWND privately to the
owned child process, requires
the current callback and HWND-creating threads to agree, and rejects
owned popups and children. It samples native-encoding class and instance
Win32 procedure metadata separately. Only executable mappings in the
pinned main image can be review candidates; a returned value can instead
be an opaque token. It emits only fixed classifications, not handles,
module addresses, or RVAs. Equal metadata is not a cross-poll window
lifetime witness. No candidate identifies the Sprite receiver, attachment
or lock, and none proves a live offer. The generated x86 HWND canary
[passed on Windows](https://github.com/SMlc666/urgal/actions/runs/50883048590/job/157059510062)
without the original. It does not qualify this stock callback or its thread.

The separate default-off `--title-window-locator` mode reuses the same
closed-poll and foreground bracket, not the strict entry mode's thread
admission. On owner/main, select `entis-yosuga-config`, exact `cache`, and
**Observe owned Entis Title registered callback if qualified**; leave the
other options off. Both samples must see the exact owned top-level HWND,
the same creator thread different from the callback, and identical native
A/W class and instance metadata. The installed instance value must map to
executable memory in the pinned main image; a class-only or nonqualifying
value cannot nominate it. This cannot distinguish every possible opaque
value, prove the procedure executed, establish a WindowProc receiver or
lock, or prove the HWND lived uninterrupted. The only positive is
`installed_instance_candidate` with `single_poll_lifetime_unverified`.
Identity, process, same-creator, metadata-change and unsuitable-instance
refusals are fixed; no raw value leaves the owned process. The original
`--title-window-entry` still requires the creator thread. Neither mode
sends input, starts Godot, downloads original data or uploads artifacts.
[Exact-cache Windows run #50951235776](https://github.com/SMlc666/urgal/actions/runs/50951235776/job/157290966574)
returned `review_candidate/installed_instance_candidate` with
`single_poll_lifetime_unverified` on the merged #573 source. This admits
only stable metadata within that poll, not callback execution or a live
control. Repeating the locator cannot establish either.

[GetWindowLongPtr](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getwindowlongptra)
can supply an opaque value rather than a callable entry. The locator now
separately retains successful normal RegisterClassA/W and RegisterClassExA/W
input callbacks from the suspended-child installation. If USER32 is not
yet loaded, the [module observer](https://frida.re/docs/javascript-api/)
waits for its natural load and detaches after installation; it does not load
a DLL. A documented [WNDCLASS](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-wndclassa)
callback pointer, main-image HINSTANCE, returned atom, native
encoding and registration thread must agree with both fresh instance and
class metadata and the HWND's creator. A subclass or ambiguous registration
does not qualify; successful UnregisterClass retires the retained generation.
Only the qualified executable entry may receive the existing inline hook.
One natural WM_PAINT or non-callback WM_TIMER entry and return must retain
the exact owned HWND, creator and metadata and be closed by a later fresh
same-Title poll without successful command. Reentrancy, observed creation/
destruction, owner or metadata loss and the bounded timeout are non-passes.
The finite additional `execution: executed|unverified` field says only
whether that standard callback ran and returned; the metadata lifetime
scope is unchanged. No game message is forced, no procedure invoked by the
observer and no input or receiver/child/lock evidence is inferred. The
generated JS controls exercise this contract, not actual stock execution.

Only after this entry is qualified, the smallest live discriminator is **one natural `WM_PAINT` or
`WM_TIMER` owner sample inside that already-held lock**, between fresh
same-Title closed polls. Bind that WindowProc receiver and HWND to the
scoped queue owner and report only whether its typed input root is the
attached view or the window itself. Do not force a message, invoke any
method, examine a foreign window, read child fields or send input in this
step. A missing natural update, stale/different owner or unknown type is
unverified; it is not a report that an attached view or a control type
is absent. The subsequent control census must prove the compiled child,
Button, effective visibility/enable, capture and command-routing fields
under that same live owner before it can propose an action. Neither
stage proves physical hit acceptance or complete menu coverage.

## Title Continue to Load-ready

The paired `continue_load` route stops at the authored Load menu's active
command poll. It does not choose a slot, open a save, compare save status,
or claim rendered or audible parity. Use **Compare Title Continue to Load
menu** with `entis-yosuga-config` / `cache`, leaving New Game, Config Return
and BGM measurement off.

The verified `system/title.noa` defines Continue at local (25,31), 127×24,
for both Title menu variants. Title moves that form to (313,324)
(`0x26724→0x26754`), so one ordinary pointer pair at the opaque interior
(401,367) of the same 800×600 client targets Continue. The authored
`ID_CONTINUE` branch creates the modal with `fLoad=-1` (0x27167), selecting
`ID_PAGE_LOAD` rather than `ID_PAGE_SAVE`, and calls `LoadSaveWindow::run`
at 0x27223 with return 0x27233.

The native collector reuses the exact original window poll, GetCommand
return 0x33cba. It additionally validates the immediately preceding
typed active modal frame's saved return (0x27233), including the pinned
Title create and run instructions. A Story Save/Load caller such as
0x1a0b4 (or a Title return in a deeper unrelated slot) is not this modal.
The hosted player independently requires live Title, the same exact
modal and poll, `fLoad=-1`, and an owned input-ready window.
The result compares `scene.ready(title)` and `scene.ready(load)` only.


## Title to Config

The same window poll recognizes ConfigWindow::run's authored GetCommand.
Its call is at CSX offset 0x37604 (mode 5, two arguments) and returns to
0x37622. After semantic Title, the Config route permits exactly one
ordinary press/release at the authored Config button interior (401,398)
on the verified owned 800x600 client. Start or Continue entering
ScenarioLoop does not satisfy this window-poll checkpoint. Neither hook
address nor decoder changes between the New Game and Config routes.

The hosted port emits the same normalized Config checkpoint only after
its owned Config window is ready and the immediate GetCommand frame
returns to that authored caller. This is a logical menu checkpoint, not
proof that every Config control is implemented or rendered identically.
The profile template's right fingerprint must be bound to the exact
candidate tree before a dual-end comparison. Generated controls alone
are not proof of the new original Windows route.


### Owned right-only title discovery

On an already authenticated, staged Entis fixture and prepared runner, the
explicit `compare_entis_owned.py GAME GODOT RUN --route port_title` route
uses the same Authored codec prerequisites as Config (supply the existing
`--windows-codec` on Windows). It does not start the original and rejects an
original trace input. It selects one action from the enabled, independently
projected Config/Continue controls; the custom channel's known leaf is the
end of this test boundary, not the end of the game. No fixed screen point,
direct command injection, or native screenshot is needed.

The host receipt binds the consuming queue sequence to the actual typed
command copy-back in the same Title continuation. The CSX factory's
`WndSpriteCmd` has the same historical HostWindow field behavior, but only
that factory type can supply the authored receipt; an ordinary Window or
field bag can receive the legacy copy-back without certifying it. The exact
ID, full ID, notification and parameter must all agree with the owned queue.
Peek, flush, no typed callback, a foreign/early command, retired scope, bad
output and duplicate callbacks are not acceptance. The diagnostic reports
arm/refusal, missing typed callback, command binding, retiring context,
invalid output and duplicate callback separately. A missing typed callback
does not prove the game failed to consume a command. Only a fresh published
Config or Load readiness witness closes the action. The
child reports fixed semantic records through its private pipe; it does not
export engine or fixture data. Even a verified right receipt returns
`status: not_run`, `original: not_run`, and exit 3. The synthetic channel
does not certify this authored app or a paired comparison.

Hosted qualification is the owner-dispatched **Native runtime profile**
`entis-yosuga-port-title` with `entis_config_source=cache` and all other
options at their defaults. An exact authenticated cache miss stops without
warming or downloading. The same existing Entis codec and staged fixture
are used, no original or Frida is started, and no artifacts are uploaded.
The fixed `ENTIS_PORT_TITLE` receipt reports only allowed action, enabled set,
ready scene and, when available in the protocol, `successor_catalog` for an
observed right; original and comparison remain
`not_run` even when the owned diagnostic succeeds. A negative is published
after private cleanup, not as a raw Godot or Python error. Bootstrap
(fingerprints, preparation, editor import), child launch and offer/response
transport each have a fixed failure category. The hosted child separately
checks codec registration, game boot, published Title and live supported
projection. An attached form may make the immediate `Title` frame its own native
modal: the player already gates those controls by that frame's live
surfaces. Any other front frame refuses the offer. The snapshot therefore
retains the exact front owner (or no modal) and poll return across hover,
selection and typed copy-back. If published Title cannot offer, report
the deepest qualified stage: missing live Title/GetCommand, wrong saved
continuation, unverified front owner/window, missing supported targets,
or ambiguous/invalid projection. No supported target is not evidence of an empty menu. After selection it distinguishes the request and viewport
command admission, the scoped typed command copy-back, and the fresh
independently ready destination. Child refusal records require the same
nonce, legal phase, sole terminal record, EOF, and exit 2; an unsealed
response or failed cleanup cannot certify acceptance or a child reason.

The separate internal successor catalog can read a fresh, independently
ready Config or Load modal's projected click-command keys (`strID`, `strFullID`).
It checks that the same front frame, window, input scope and projection still
own the controls, and reads a lease only once. Hidden, disabled, unbound and
offscreen controls are not offered; duplicate keys or no eligible keys leave
the catalog unverified. The bounded keys stay in process. They are not
semantic actions, exact GUI pick receipts, or a claim about sliders,
keyboard actions, or original Entis. Only the authored right-only title channel
reads it once in the same independently verified ready frame, without a second
input. It reports `observed` for a nonempty qualified catalog, otherwise
`unverified` without revoking Config or Load readiness. The old action record
without this field is still valid. No ordinary player mode reads the catalog.

## Title, Config, and return to Title

In the title-owned Config, the Story-only `ID_TITLE` and `ID_END` actions
are hidden. Config's authored input filter admits Escape (see the owned
Title player smoke), and the pinned CSX Config loop checks
`GetJoyButtonPushed`. After the normal Config click, the round-trip route
uses one ordinary Escape press/release in the same owned 800×600 window;
no input is sent if focus, geometry, or the expected checkpoint changed.
The terminal event requires a **new** poll at the authored Title return
(`0x2702f`) in the same existing window-poll family, rather than repeating
the initial Title receipt. The Godot driver forwards Escape through the
active authored filter and checks a separate scene re-entry event from
the hosted player.

Run against the exact owned authored build with
`compare_entis_owned.py … --route config_return` (on Windows, also supply
the same verified x64 codec as for `config`). The route asserts the
logical sequence Title→Config→Title only, not animation, button visibility,
or timing parity. The generated positive and failure controls are not a
substitute for an authored port run or a Windows original run.

The hosted round trip is opt-in on the existing cached Config run. Only this
route stages the pinned archive's `system/input.xml` so the authenticated
original and the port receive the authored Escape mapping. The title-only and
two-checkpoint Config routes keep their previous fixture and defaults.

## Port-only: check that the BGM slider takes effect

Prepare and import the Linux codec-enabled Godot project, then run the
standalone driver against a privately staged authored Entis fixture
(`stage_entis_original.py --include-input-filter`). Use fresh XDG save
locations and a fresh absolute trace directory with `scene.ready,scene.reentered`
enabled and the verified tree fingerprint. The entry point is
`res://tools/runtime_compare/drivers/entis_bgm_roundtrip.gd`; pass the
fixture directory after `--`.

One viewport pointer press/release on the BGM slider must deliver its own
authored command. Compare the new slider position with the CSX configuration
value and active decoded BGM player gain, accounting for the separately
authored category level. After Escape and a second Config click, a newly
created slider and its projected thumb must reflect the same value. The
success receipt is `ENTIS_PORT_BGM_ROUNDTRIP=`; a fixed failure label is not
a pass.

In local authored runs the setting advanced from 128 to 60 and reopened
at 60. Keeping the knob change but removing its command, or preserving the
command and removing only the player gain write, must fail. This does not
measure audible sound, a new process, or original-Windows value parity.

## Original Windows: observe one BGM slider submission

From the authenticated staged Yosuga fixture, use the original-only
`capture_entis_inline.py <game-dir> --route config_bgm` entry point in the
same x64 Windows/Frida environment as `config`. This route also pins
`system/frame.noa` since it supplies the BGM control geometry. In the 800×600
client, Config centers the 532×552 backdrop at (400,300) (`create`
0x34f13..0x350ba); the form puts the unique BGM rail at local (256,83), width
218, with 13-pixel-high art. The ordinary second click is (446,113), inside
that original rail, guarded by the already-ready Config and the same
foreground HWND. The point is not a predicted volume step.

The existing script-call inline observer matches the authored one-Real
`SetBgmVolume` call (entry 0x21e18, return 0x37b92), excluding the initial
apply (return 0x3621e). The original executable appends the saved return
object before publishing the new script PC (0x41aa13..0x41aa4a), so the
preceding slot must be a typed Real within the current caller frame. The
reader reports only the exact authored integer step (0..256); it reads no
arbitrary addresses supplied by the profile. An unavailable/invalid value
or missing submission is not a successful route.

The original `EScrollBarSprite` vtable at 0x52dbc8 handles rail and thumb
separately. A rail click applies the clamped position and posts notification
3 (0x4c8b91..0x4c8ba7). A captured thumb posts notification 4 only on changed
drag motion (0x4c87b1..0x4c87d3) and 5 on release (0x4c8bdc..0x4c8c4c).
The Config script selects the exact `strID` rather than filtering by
notification (0x37acf..0x37b09); its 33 is a poll timeout, not a mask.

On the **existing** Window.GetCommand hook, wait for a successful
`WndSpriteCmd` result matched to the same Config VM and receiver, then
classify the owned BGM control notification after the approved pointer pair.
The two callers pass their typed output buffer at `[ESP+4]`; 0x45bcff..0x45bdba
copies command data and 0x44861b..0x44865e copies the ID and notification into
the CSX object. We report a missing command separately from a command that
never reaches the typed scalar call, and thumb release separately from rail
click. Unknown/unreadable context does not count as a missing command.
The receipt carries no position, pointer or other control data. Only the
later script argument supplies the tested integer.

The final event is `setting.submitted`, not mixer application or persisted
settings. Generated fixtures verify admission and decoding controls but do
not prove real Windows pointer delivery, the live value, or port parity.

## Candidate: first authored manual dialogue wait

This is a source-backed, **opt-in projection only** for the pinned Entis
game above. In the existing Native runtime profile workflow, select
`entis-yosuga-first-dialogue`. This choice requires the exact encrypted
cache and never falls back to Drive or warming; the Config and Start
choices still stop at their original checkpoints. No original process
was launched during development of this projection.

The authored `sc00_Z000` opening outputs its first dialogue before mode-5
`Hitret` at CSX `0xbb5594 → 0xbb55aa`. `Hitret` forwards to
`AdvScreen::hitret` (`0x2832f → 0x28345`); `sc00_Z000` itself returns to
`0x91ff`. The source's anonymous frame in `AdvScreen::hitret` is created at
`0x14210` and left at `0x147ad`, before the mode-5 `GetCommand`
`0x14c7f → 0x14c9d`. The latter executes both while text is pending and
after prompt activation: its polling timeout is **not** a readiness signal.

Within the unchanged native Window.`GetCommand` callback (`0x45bcc0`),
the candidate requires the already-witnessed Starting VM (`0x8f83`, return
`0x251eb`) and the *direct* named active frame chain
`AdvScreen::hitret → Hitret → sc00_Z000` with the typed continuations above.
No search for a frame below that chain is accepted.
The GetCommand wrapper is validated at each call, but is not part of
the persistent wait identity. The loop (`0x16146 → 0x14c54`) enters a
new wrapper each time; native Enter allocates it at `0x4a30a2` and
the return destroys it at `0x4a32cb`. Replacing the temporary allocation
must not invalidate a witness whose actual owning frames remain the same.

| Bounded read | Pinned native source (PE addresses at base 0x400000) |
| --- | --- |
| Current receiver | Enter sets the named frame and working boundary at `0x4a30f2..0x4a3170`. It binds the declared first `this` local at `0x41c0b6..0x41c105`; `0x4a33c0..0x4a3440` records its name in the frame's local vector and its value at the frame boundary. `0x494530` unwraps value tag 1; the candidate accepts a direct owning object or one typed reference (`0x529c68`). |
| Instance ownership | CSX member loading (`0x41b9cb..0x41b9f4`) resolves current `this`. The script object (`0x52cb58`) contains its class name at `+0x50` (`0x41a4b9..0x41a4cc`); its named member getter (`0x4a1910..0x4a19de`) searches the vector at `+0x20/+0x24` and reads field value at entry `+0x10`. Require `AdvScreen.msgFrame` to be the actual `MessageFrame`, then read only that frame's `isShowBlinkHit` and `msprMess` members. |
| Prompt latch | The authored `MessageFrame::isShowBlink` reads `isShowBlinkHit`. `showBlink` writes tagged Int -1 at CSX `0x2d5c7`; `hideBlink` writes zero at `0x2d6d4` and is invoked on the next-advance paths (`0x15370`, `0x1618a`). Tagged Int is vtable `0x529da0`, tag 4, payload `+0x1c`. |
| Same-instance pending | `MessageFrame::isPending` calls `msprMess.IsMessagePending`. Its actual `MessageSprite` vtable is `0x52c5a8` (`0x47ed59`), not the particle vtable. Method table `0x557b48` (`0x5298e8` metadata) resolves this name to index 4 with zero receiver adjustment (`0x48247f`, `0x4824f1`); `0x4828fe..0x482941` computes `U32[sprite+0x74c] < U32[sprite+0x738]` and returns -1 only while pending. The projection does not call it. |

The authored enable path at CSX `0x16055..0x1611e` requires no active prompt,
no pending reveal and no auto mode before `showBlink`; both outcomes may
then call the same `FlushJoyButton` and poll again. No new hook is installed
at `showBlink`: its mode-2 transfer bypasses the generic mode-5 script-call
commit site.

For the first authored wait on a fresh Start, require both transitions
during one invocation with no additional input and the same VM, Window,
owned frames, `AdvScreen`, `MessageFrame` and `MessageSprite`:
`blink=0, revealed<total` → `blink=-1, revealed==total`, on the same
positive total and with no reveal regression. An unpaired already-ready
sample cannot pass. Inconsistent continuation, ownership, reveal progress,
or an early raised latch retires the witness after it arms. This is stricter
than checking a lone prompt flag and intentionally leaves a fast reveal
unproven if no pending poll was sampled. This is not a general native
generation ID for other waits or an automation of later clicks.

The first latch does not identify a text generation. At this exact
`sc00_Z000` wait, the authored Talk/Mess sequence (`0xbb5503..0xbb5585`)
precedes `Hitret` (`0xbb5594`). The text branch in `AdvScreen::hitret`
clears the page at `0x1418d` and outputs at `0x144fd`; that branch may be
skipped at `0x14170` when `fLoadEnd` is set by the load path
(`0x14014..0x14041`); the local starts at zero for ordinary Start.
`clearPage` clears the message sprite and resets its
cursor (`0x2e32a`, `0x2e372`), but does not reset the prompt latch; the
constructor initializes the latch to zero (`0x2a77b`). Also, the prompt
condition at `0x16055..0x1611e` tests !pending, not positive vector length,
so a fresh empty prompt is possible. An empty raised latch cannot prove
a stale prelude or authorize rearming. The first-latch diagnostic uses
empty, pending, or overshoot in that order, with no counter disclosure.

The native counters are not inferred from assumed glyph timings.
`MessageSprite` initializes an empty vector at +0x730, length +0x738, and
sets +0x74c to 1 (0x47eca3, 0x47edeb); this empty sentinel must not pass.
Appending a generated entry resizes the vector at 0x4802ab..0x4802d4;
ClearMessage clears that vector and resets +0x74c to zero
(0x480ffb..0x481001, 0x48105b), whereas FlushMessage writes the current
length into +0x74c (0x480f91..0x480f98). The stock pending predicate uses
an unsigned less-than; it is not evidence that an overshoot on the same
active nonempty generation is valid. `showBlink` begins the prompt
activation or writes transparency before setting the authored latch
(0x2d522 / 0x2d574, then 0x2d5c7); this does not attest scanout.

The observer emits the agreed logical marker (`dialogue_ready` in the
generated fixture), not pointers, counters, raw script/lines, or images.
On failure only, a fixed diagnostic can distinguish an invalid first latch
before a witness from an armed wait that retired. After source and owner
checks, the armed-wait reasons are ordered by the first failed invariant:
total changed, reveal regressed, reveal exceeded total, or latch rose
while pending. They never grant readiness. The opt-in route maps the
logical marker to
`dialogue.ready {"scene":"00_Z000","wait":"first_user_advance"}`, paired
with the established authored Godot witness for this same first manual wait
(`AdvScreen::hitret` at PC `0x14c54`, fully revealed, authored prompt
active, VM parked without additional input). Neither side claims a
particular line rendering, actual prompt visibility, audible sound,
wall-clock latency, refresh cadence, or all dialogue. No such paired
original run was performed.

## Separate candidate: authored page submission

[Windows run 148](https://github.com/SMlc666/urgal/actions/runs/50318975505)
reached Start and rejected the first owned dialogue poll: the latch was
raised, but its typed sprite vector was empty. This is a non-pass for
dialogue readiness, not evidence that the game failed to present text.

The existing mode-5 call commit (`0x41aa43 → 0x41aa50`) can witness a
different milestone. In the exact live `sc00_Z000` frame (entry
`0xbb543d`, typed return `0x91ff`), its ordered direct calls are:

| Call | Authored origin → continuation | Resolved entry |
| --- | --- | --- |
| Talk | `0xbb5503 → 0xbb5515` | `0x28234` |
| Mess, body | `0xbb5557 → 0xbb5569` | `0x28290` |
| Mess, suffix | `0xbb5573 → 0xbb5585` | `0x28290` |
| Hitret | `0xbb5594 → 0xbb55aa` | `0x282d6` |

Use the same authenticated VM and named owning frame throughout; nested
helper commits are not direct scenario calls. Fresh Start commits
`ScenarioLoop` with return `0x251eb`; the load path returns at `0x2525f`
and can commit `EnterLoad` (entry `0x30372`, return `0x2ee0f`). Do not
certify a clean Start from a late observation or from the scene name.
The Mess wrappers append through `AdvScreen::mess` (`0xf61e..0xf650`).
The following Hitret commit proves both direct Mess calls returned. A
future verifier can compare the bounded typed operands against the pinned
authored stream locally and emit only a fixed event; no text, hashes,
lengths or addresses should leave the observer. This is **page
submission**, not a readback of the composed text. The mode-2
`MessageFrame.output` call is conditional and outside this hook, and
submission does not imply pixels, a valid prompt, or user advance.
No runtime route or Windows proof of this proposed milestone is included.

The optional native diagnostic `inline_dialogue_first_latch_empty_after_authored_calls`
requires these direct commits plus the same scenario frame at the already
verified empty poll. It reports typed argument roles, not text equality;
it emits no literal, length, hash or address. If it cannot witness the
chain, the earlier empty-latch reason still applies. Neither one advances
the semantic queue or certifies the first dialogue's readiness.

### Inspect current text input separately from glyph entries

The original `MessageSprite` has an embedded wide string at `+0x7d8`
(vtable `0x529518`, pointer/units/capacity at
`+0x7dc/+0x7e0/+0x7e4`; initialized empty at `0x47ed3c..0x47ed59`).
Output appends input to this string (`0x4800ae..0x48010d`) independently
of successful glyph generation into the `+0x738` vector. A missing
generated entry or backing bitmap can leave that vector unchanged
(`0x480281..0x48029b`, `0x480330..0x480339`).
`ClearMessage` empties both (`0x480fb0..0x4810c8`); save restore also
populates the string (`0x482344..0x4823a3`). Therefore this is the
**current input buffer**, not necessarily the first authored page.
At the same owned retiring first latch with zero glyph entries, the
observer reads only the embedded 16-byte header once. With the expected
vtable, coherent units/capacity, and a numerically bounded and aligned
payload range when it is non-null, the existing empty-latch reason gains
an `_input_present` or `_input_empty` suffix. With an unreadable or invalid
header, the previous reason remains unqualified (input unverified).
These suffixes compose with the existing authored-call classification;
historical reasons without a suffix did not inspect this descriptor.
The observer does not read any text or attest the allocation's contents.
Neither category proves first-page identity, a missing font, displayed
text, or readiness. There are no additional hooks or input actions.

### Independent port receipt on an authenticated empty original latch

The protected exact-cache first-dialogue route can still record the port's
logical wait if the original returns the typed empty-latch result after
complete owned-process and provider cleanup. The base reasons and the
four exact input-header variants use the same ordered single-reason seal;
malformed, additional, or conflicting reasons do not qualify. The port runs the existing
first-dialogue driver once and must produce the exact checked-in three-event
right-side route. It does not advance the original or retry it. The original
reason remains the primary result and the comparison remains `not_run` with
zero compared events. `port_dialogue: logical_wait_observed` is not a statement
about glyph rendering, a physical display, or original behavior.

The explicit first-dialogue driver can separately report
`port_first_page_cpu`: it reads only the same still-owned message sprite's
CPU text layer at the settled wait. Retained runs and partial or missing
rasters are unverified; a completed transparent raster is `no_ink`. This diagnostic
does not affect `dialogue.ready`, the native failure seal, or comparison
status, and does not report the first appearance time, the final
composited screen, or GPU/display parity. No asset pixels are exported.
