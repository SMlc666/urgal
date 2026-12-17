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

## Next route waypoint: Title → actual new-game script entry

The pinned authored script selects `ID_START` in `Title` at CSX
`0x270a4–0x270e9`. The dispatcher in `Starting` loads the fixed new-game
argument `00_Z000` at `0x251b4`, then calls `ScenarioLoop` at
`0x251c9 → 0x251eb`. Its five other `ScenarioLoop` transfers resume at
`0x2525f`, `0x25342`, `0x25458`, `0x254b6`, or `0x25514`; none
qualifies, including a Continue with a matching scene name.

After observing Title and performing one correctly targeted Start input
against that same application, the capture host can watch executable RVA
`0x1aa50` (after `0x1aa4a` writes resolved script PC). At that site
`EAX` and `[EBP+0xbc]` must both be the resolved `ScenarioLoop` entry
`0x8f83`; `EBP` is the context. The call's saved continuation has just
been pushed; before CSX Enter, it is the top typed value
`[ctx+0x30][[ctx+0x34]-1]`. The decoder checks type and `0x251eb`, plus
the expected two call/argument instructions in the qualified image.
No global stack search or raw scenario contents are needed.

The matching hosted Entis hook observes the live `ScenarioLoop` frame
with `return_ip=0x251eb` and the same formal argument before emitting
`scene.entered {"scene":"00_Z000"}`. This means the new-game branch was
entered, not that the first scene finished loading, rendered or waits
for dialogue. Do not compare transfer microseconds until the two
boundaries and runner clocks have been qualified. The completed native
Title run does not itself establish this waypoint.

An authored live negative for the original Title classifier is the
same command-poll helper after opening the real `ID_CONFIG` control:
`ConfigWindow::run` calls the shared `GetCommand` at
`0x37604 → 0x37622`. Its wrapper PC remains `0x8b40`, but its immediate
saved caller must not produce a Title event. Tests cover this return
address and the analogous `AdvScreen::hitret` and `startSelect` callers
with generated memory. Real action and non-title capture remain to run.

The pinned authored Godot client, with its actual Entis codec enabled,
has exercised one normal pointer pair on Start and generated
`scene.entered(00_Z000)`. An independent real Config pointer pair
reached the other callsite without emitting a new-game event. The
original title poll has already been observed on Windows; native Start
and Config input parity are not established by those port controls.
The new Windows observer only attempts the one Start pair in the
owned 800×600 client, after its exact original Title poll. See
[Microsoft's native input contract](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput).
