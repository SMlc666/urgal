# Hy playable-note observations (source contract draft)

Source: PE32 SHA-256 `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
Static VAs below assume image base `00400000`; probes verify that layout
in the exact owned child. No live original capture was made in this draft. Use a Hy-only profile, not a shared
engine profile. Avoid any song-, first-letter-, or note-specific function.

| Native family | Source observation |
| --- | --- |
| Perform update | `441200` receives `EAX=Musicu unit`, `EDX=logical tick delta` from `43E9C3`; return PC `43E9C8`. Perform byte `unit+135h=3`; use chart-load/phase generation plus same-thread active invocation. Countdown tick delta is stored at `[EBP-2Ch]`. |
| Chart / candidate | Unit `+BE0h` points to rows, `+BE4h` is row count; stride `1Ch`. Row `+0/+8h/+Ch/+14h/+18h` are authored clock / sample eligibility / lane / authored shortcut / draw state. The previous cursor lives at `unit+BF0h` and the *current* cursor in outer update `[EBP-30h]`. `+1C14h+4*lane` and `+1C8Ch+4*lane` are candidate row and tier. Do not resample the tables after consumption. |
| Manual dispatch | Entry `44183C` receives unit in EAX and lane in EDX. Distinguish keyboard buffered caller return `4415D2` from optional immediate-device edge return `44162F`; only first proves a keyboard L. Buffered ESI is `&DIDEVICEOBJECTDATA.dwData`, `[ESI-4]` scancode, `[ESI]&80h` down. For first-L actual run only, require scan `26h`, lane 6 and the selected row; a port-rendered L is not input evidence. The buffered record stride is 16. `44189F` writes state 5 before tier branching, `441983` clears the consumed tier. |
| Natural timeout | `4414B2..4414EB` selects tier 0 on a normal unconsumed row (`+14h=0`, `+18h=0`) already behind the grace window. Outer ESI identifies the row, `[EBP-3Ch]` its ordinal. After the score/gauge calls `4414EB` changes the row state to 1. Authored automatic rows and lyric-only rows have separate branches and must not be recorded as a manual key or a natural miss. |
| Actual score procedure | `4410E8`, EAX unit/EDX tier; independently read signed `unit+2018h` on entry/return. `44115F` actually adds the amount. Natural score call returns to `4414C8`, manual BAD/GOOD/GREAT return to `441920/441954/441977`. There is also a keyed tier-0 return at `4418EB`; it does not establish a natural timeout and the draft reducer deliberately excludes it. Gauge at `+2014h`, streak at `+201Ch`; first fresh 0/20/0 yields 0 for miss/BAD, 8 for GOOD, 35 for GREAT. Score caps at 999999999. |
| Draw-list association | At `44174B..441792` the updater stores x, y, sprite, lane into the `unit+C00h` record (stride 16), then increments `unit+1C00h`. At the increment, EDI is already advanced 16, ESI still points to the chart row, and `[EBP-3Ch]` is the ordinal; the record for that row is `EDI-10h`. `441641..441667` sets up a fresh list (actual count clear at `441661`). A synchronous paint during list construction must use the row association valid for its exact list generation. |
| Actual staff composition | `43F17C` receives the same unit in EAX and paints only during phase 3. Read x/y/sprite/lane from its current 16-byte list record in EBX. The note/stem blit is `43F325 → 4CCB54` (27×66 source); the letter overlay uses `43F451/43F53D → 4CC9A8` (lane 6 uses `43F53D`). A draw-state write, a submitted list record, or invalidation alone is not a composed note. The invalidation seen at `441746` is **before** that record is written; `4D6344` may call renderer paths synchronously. Do not credit a stale rect or prior row, or infer a complete paint from one clip. Composition is not physical presentation. |

At `4416D9..4416F2`, lane baseline is looked up using lane modulo 10;
submitted Y is baseline plus `4 * (state-1)` if state is greater than 1,
otherwise baseline. At `441798..4417AA` state decrements by the delivered
ticks and clamps at 1. Thus an ordinary manual hit can show offsets
16/12/8/4/0; coalesced ticks can skip offsets and do **not** prove absence.
The keyed BAD path can start that same draw-state animation with no score.
A natural timeout is a different judgment and does not arm the animation.
Character CERR and the animated clef are different families and excluded.

For a future native test: use the ordinary keyboard in fresh Free Play
Normal/manual, run one natural miss first, then a separate eligible trial
for the first L. Admit only the exact loaded chart and row (A/B note identity
controls with row, authored clock and lane); join input, judge, opt-in
score trace and clipped paint by same chart generation, same judge call
and committed list identity, not timestamps or pixels alone. On both
sides, retain the independent verdicts for tier, observed score change
and composition. To prove no bounce, observe a qualified paint or explicit
non-submission throughout the entire four-tick recovery, including both
ends; missing, coalesced, unavailable and partial paints are unresolved.
One displaced submit is not a trajectory. Keep raw pointers process-local.

On the pinned SR01 Normal/manual first L (lane 6, sprite class 6), a
same-generation slot-0 list record may request Y61 against baseline Y45.
That is a geometry request, not evidence of composition. A renderer-only
fault can preserve the list and the 0→35 GREAT score while drawing at Y45.
The installed AVG mask-copy hook (`4D059C`) does not observe the rhythm
staff. For an independent render witness, qualify a tightly owned staff
crop of the same note and align baseline, displacement and recovery with
the attributed native hit and its score. Use a renderer-only flat
control with unchanged judgment; don't infer placement from invocations,
refresh rate or capture duration. No keyed original render result is
established by this source analysis.

`test_hy_rhythm_receipt.py` checks these rules with **generated receipts
only**; it does not start Free Play or simulate a live sample.

## Observed-only native row-to-canvas join (#671)

The exact PE SHA-256 above was rechecked for executable-only static
analysis. The following are complete instruction boundaries and caller
register/stack relations, not a new original execution result.

- Perform entry `44120C` saves delivered EDX at `[EBP-2C]` and
  `44120F` sets EBX=unit. `441641` sets EDI=unit+C00h; `441647..44165D`
  forms the row pointer from the authored ordinal at `[EBP-3C]` and
  chart pointer unit+BE0h (stride 28). The actual reset is
  `44165F xor ecx,ecx; 441661 mov [ebx+1C00h],ecx`.
  Observe the non-branch MOV at `441661` with ECX=0, EDI at the
  list base, and a valid prior count. The first committed slot must
  see actual count 0, so the zero write cannot be bypassed. Do not
  hook the unconditional jump at `441667` as a function thunk.
- After `441746` invalidation, `44174B..44178C` write x, y, sprite
  and lane; `44178F add edi,10h` advances the slot pointer.
  `441792 inc dword ptr [ebx+1C00h]` is the pre-increment hook:
  the four words of EDI−10h already exist, count names its index,
  ESI is the real chart row and [EBP−3Ch] the ordinal. Count must
  advance exactly once across each committed index, with monotonically
  increasing authored ordinal; the final count and all slot words at
  the existing Perform return must match. **Do not attach a commit
  observer at 441798:** `4416C8` jumps there when count reaches 256,
  without writing a slot. `441798..4417AA` then subtract the delivered
  tick count from the same row state and clamp to one. The slot stores
  the pre-decrement pose, not the state read at return.
- The 10-entry lane baseline at 57DCA4 and native sprite mapping at
  57DCCC are coordinate metadata. X is floor(row clock/441) minus
  floor(current clock/441) plus 84 (`441681..441694`); Y adds
  4×max(0,state−1) to the lane baseline. The actual slot fields and
  caller locals are checked, not guessed from the position of a glyph.
  The ordinary target must be unique and no other sealed row's
  27×66 box may overlap its box. Incomplete or capped lists that do
  not contain the target are unknown.
- Published TMusicUnit RTTI method SheetPDraw is `43F17C`.
  THyRGBPanel VMT 5C9D20+78h dispatches `4D4DC4`, which invokes
  the live OnDraw code at panel+140h with owner at +144h
  (`4D4DF4`, return 4D4DFA). It supplies EAX=unit,
  EDX=panel, ECX=destination; stack at callee entry ESP+4
  holds six dwords in order height, width, sourceY, sourceX,
  destinationY, destinationX. Require the actual unit+A8h SheetP,
  its typed VMT and live callback/owner pair. `43F21F..43F264`
  intersects the supplied region with half-open [9,0,486,180).
  `43F269..43F33E` walks the sealed stem list in EBX with
  [EBP−20h] as slot index. `43F344..43F556` revisits the same
  list for letters using [EBP−24h]. No other row can satisfy the
  target's two blits.
- Stem `43F325→4CCB54`, return 43F32A, uses EAX destination,
  EDX/ECX destination x/y and ESP+4 [height,width,sourceY,sourceX,
  source] with source=unit+194h. Sprite atlas cell dimensions are
  27×66 (column sprite%5, row sprite>=5). Letter
  `43F451/43F53D→4CC9A8`, returns 43F456/43F542, uses the same
  registers and stack with an extra packed key dword first;
  source=unit+198h. Letter atlas cell is 27×23, column lane%10,
  row floor(lane/10). The lower sprite branch (<5) draws the
  letter at note y+43, upper branch at note y. At both calls EBX
  and the caller frame's loop ordinal bind the same current slot.
  Verify the actual clipped rect at [EBP−74h], full source extent,
  destination rect and the individual blit returns AL=1, not just
  the outer staff function's unconditional successful phase return.
  These blitters check source bounds, lock and pass through
  `4C9138` (`4CCC65/4CCAD1`). Its software path clips to destination
  dimensions and can return AL1 for an empty clipped request. The
  observer therefore also requires the full target rect in the
  actual 640×480 scratch, and does not qualify the alternate
  destination+42h=1 path.
- The real dirty worker `419FA1..419FAD` stores form+31Ch scratch
  at [EBP−A4h]. `41A21E→4DB194` passes root form+4D8h in EAX,
  that locked scratch in EDX; `4DB507→4DA13C` and the recursive
  `4DB113→4DA13C` preserve the destination. `4DA5E2` invokes
  VMT+78h, including the panel callback above. Bind the exact
  active dirty worker, this compose call/return and scratch identity,
  then the existing successful COPY→UNLOCK→HANDOFF sequence.
  A union of accepted dirty rectangles must cover the complete
  target stem rect within the existing aperture. A crop retained
  from an adjacent write cannot establish row composition.

Only the existing opt-in observed keyed trial installs these additional
inline hooks. A complete slot generation is sealed on the matching
Perform return, then only one full target stem+letter in one valid
post-Perform scratch composition may qualify. Before-write synchronous
draws, duplicate/partial/foreign/stale/ambiguous visits, missing
generation, failed blit/copy or varying target state drop only the
optional row witness. On each handoff the candidate's Perform must be
the last freshly completed entry in the existing observation tail;
previous generations cannot earn a second receipt. The existing
independent native final-canvas matcher must recognize the full
unoverwritten target glyph and stem and report exactly the pre-decrement
state's displacement. Clef-overwrite recovery, a retained crop or
projection alone is not this proof. No new profile, input, workflow,
raw palette, source pixels or addresses are emitted. The optional
verified frame scalars are specified in HY_FIRST_L_FRAME_TRACE.md.
Current generated validation proves the hook and wire behavior, not
that the stock executable has yet produced a qualified paint.

## Minimal installed observer draft

`native/hy_sr_rhythm.js` adds a **judgment and score only** path. Its four
function entries are the shared Musicu session, Perform update, keyboard
consume, and score procedure. The host must already own the freshly launched
process, verify the executable SHA-256 at the exact local path, and load
this observer before resuming that process. The observer pins Windows i386
path, image layout, prologues, and relevant relative CALL encodings. It
neither launches/steers the game nor hooks or attributes painting.

The supplied profile parameters are local input, not output:
`{mode, tag, count, scan, target, next}`, with `target` and `next` both
`{index, clock, lane}`. These come from a separately authenticated chart
and route. Require exactly one fresh Free Play session: the synchronous
`421BE4` session called at `4221D2` with EDX=1, not the story caller at
`420C7C` with EDX=0. The native unit originates from the global chain
`5DC750 → 5882D0 → TMusicUnit` (VMT `589A78` through the constructor at
`421F6D`). `438718` copies the selected four chart bytes to unit+229h;
`438431` sets the fresh unit's archive selector to zero (Free Play does not
apply the story override). Pin this tag, chart length, first ordinary
target, and independent following row each time, with Normal/manual flags,
same unit/chart and same active game thread. First Perform must start with
previous cursor zero, target unconsumed and fresh score/gauge/streak.

A buffered observation checks the actual fetched record index and count
(not exported: EDI and outer `[EBP-44h]`), its location inside
the unit's 32-entry buffered keyboard array, down/scancode, selected lane
and row, and the genuine current and previous cursor intervals. The score
call must be same-thread and inside the matching key entry, with correct
return PC, tier, saved unit, scaled row registers, and genuine pre/post
score. The key must commit state 5 and clear its tier before return.
Expiry instead requires the natural timeout score call, same frame and
row while it is unconsumed and past the grace interval, then state 1 at
Perform return. A timeout verdict means **native timeout path**, not
proof of OS-wide input absence. Use a separately controlled no-input trial
for that claim. A mismatched terminal trial is not retried or credited.

The output contains only `trigger/tier/score_before/score_after/motion`.
No chart tags/row IDs, keycodes, pointers, cursor positions, runtime text,
raw bytes, or detailed exception content leave the observer. `motion`
is always `unresolved` here. No compositor or screen parity, sound,
hardware display, key release, or actual Windows result is implied.

Generated checks:
```sh
python3 -B -m unittest discover -s tools/runtime_compare -p 'test_hy*rhythm*.py'
node --test tools/runtime_compare/test_hy_sr_rhythm.js
```

## Refill an absent exact original cache without gameplay

In the existing protected seed workflow, select `recover_from_pinned_third`
and leave both encrypted-part digests blank. The owner/main dispatch and
environment gate still apply. Recovery checks the previously configured
third locator and pinned ZIP, then saves only authenticated portable
ciphertext. It does not launch either game or upload a release or artifact.
A final exact lookup fails on an unavailable cache (including a quota
refusal); this lookup is not the later Windows restore and authentication.
The default encrypted-part seed remains unchanged.

## Owned original natural trial

The explicit owner/main Windows profile `hy-sr-rhythm-natural` uses the
existing pinned archive, original WindowMode staging and signed virtual
render endpoint. It does not apply the JA-JP compatibility sidecar, build
Godot, run the port, or schedule a keyboard action.

- The common UI pump (same `4167E4` hook as the title readiness route) checks
  the exact typed foreground route. The Delphi published field `TTitleMenu +68h`
  is BtnFreePlay (`+6Ch` is the distinct BtnRank), whose
  bound owner/callback posts event 4 (`443070`). Its live parent path is
  Root → TitleMenuPanel → TitleMenu → BtnFreePlay. After Windmill,
  `422168` attaches SongSelPanel in `TSongSelectMenu`, global slot
  `5DC76C`, bound global `58C624`, VMT `58CBAC`. The equivalent ranking form
  via `422560` is not accepted here.
- The selector's BtnPlay (`+64h`, callback `44924C`) resolves the current
  row of its own TStringList at `+78h` via the index at `+7Ch`. Do not read
  `+81h` as if it held the selected chart before PLAY, since the callback
  writes it at `4492BF`. Before either tap, obtain the control midpoint
  from the live clipped panel chain, move the pointer normally, then
  recheck with a newer pump sample that the actual HitTest hover chain
  (`4D839D`, parent `+58h`) names that target. The driver checks the same
  foreground window/client/coordinate again before down. Both pairs share
  the initial admitted foreground HWND; no retries, authored coordinate
  fallback, arrows, L key, settings edit, or application method invocation.
- The fixture profile pins the selected four-byte SR01 key, exact packed
  digest, native Normal/manual, chart row count and two small first/next
  clock/lane anchors. The latter are verified from the pinned chart with
  the original `57DC24` key projection (`43C4E3..43C50F`) and
  `43C6BD` counting semantics (nonempty, non-comment rows, including
  lyrics), not learned from the measured note or fabricated UI samples.
  This configuration is SR-specific; the reusable rhythm functions do not
  have an SR01- or note-specific hook. No chart data or target coordinates
  are emitted in the workflow result.
- Only a real phase-3 session's independent timeout receipt after both
  normal pointer pairs have completed can produce a verdict. Distinguish
  missing title or selector target, refused input, Perform never reached,
  observer refusal and timeout unobserved. Motion stays unresolved.

Run the generated entry-point and source checks with:
```sh
python -B -m unittest discover -s tools/runtime_compare
node --test tools/runtime_compare/test_hy_sr_freeplay_probe.cjs tools/runtime_compare/test_hy_sr_rhythm.js
```


### Selector pointer diagnostics

The opted-in driver may arm one read-only diagnostic for an already-ready
selector point before moving the owned window's pointer. If the fresh hover
guard refuses, it reports one `selector_hover_evidence:cursor:route:queue`
line with fixed categories only:

- `point`, `elsewhere`, or `unknown`: the game's cached client cursor is
  read from Hypatia +32Ch/+330h. `419680` subtracts 15 px from both axes
  for cursor sprite indices +328h ≥ 4; this sample reverses that sprite
  origin. The game refreshes it with GetCursorPos/ScreenToClient before
  drawing (`419CD6`, `41A695`); it is not proof of a mouse-move dispatch.
- `target`, `root_empty/root_other`, `selector_empty/selector_other`, or
  `unknown`: first break in the two active native +58h hit caches.
  `416D55` dispatches queue type 0 through `4D82E4`, which subtracts each
  child origin and writes the next selected child at `4D839D` when no
  +54h capture overrides routing. Child order is the reverse of its
  +34h..+38h vector; `4D7F30` checks +24h/+25h/+27h and half-open
  bounds. A true `4D7E9C` result is transparent and searches descendants;
  it is not a direct hit.
- `exact_drained`, `exact`, `other`, or `unobserved`: a stable type-0 record at FIFO
  front (Hypatia +360h, count +388h, 24-byte record) in an enabled input
  mode, sampled only after an empty FIFO was seen at the arm. A pump can
  acquire and drain a move internally, so `unobserved` is not proof that
  a message was never delivered. A positive is a native queued record,
  not proof of dispatch or of which application generated it.
  `exact_drained` additionally brackets one invocation of the existing
  common pump: exactly one matching move was pending at entry, the
  FIFO is empty at return, the input mode and typed selector identity,
  readiness and geometry agree, and the cursor/route are from the
  return-side sample. `4168D7` calls `41B5F8` only after the pump's timing
  gate; its `416B80` drains mode 2/4, pops type 0 before calling native
  mouse dispatch, and may drain more than one event. An empty queue
  at return does not prove this exact record alone changed the route;
  a subsequent move, capture or leave within the call may intervene.
  Queue evidence is diagnostic only. The host must arm the offered, still
  current selector. A later RPC checks the same owner, phase, chart, object
  chain and geometry with paired typed reads, requiring the current native
  +58 hover chain to select Play and native cursor samples on both sides
  to match the armed point. A changed or unreadable binding is revoked.
  The resulting receipt is issued once; no earlier hover is replayed. The
  host keeps its 1.5 s budget and owned-window and cursor recheck before
  its one Play down/up pair. No change to the title path or hook sites.

The paired natural selector does not require the song preview to keep playing.
In the digest-pinned PE, GameForm's published `FormMouseUp` (`417034`)
queues type 2; `416DAA → 4D8800` follows native capture, checks the released
control and bounds, and dispatches the button's Click virtual method.
`THyRGBBtn` resolves that method to `4DC0B4`: it checks the button's
`+148h` state and uses the actual OnClick method/self pair through `4D4B20`.
The authored BtnPlay has no MouseDown/MouseUp callbacks and binds OnClick
to `44924C`. That complete handler plays the UI cue independently of the
preview, copies the selected list/index key to `+81h`, and submits event 0;
its normal supervisor leg consumes that key and calls `421BE4` for Free Play.
It does not branch on the preview flag. In contrast, `449358` checks the
preview buffer's audio status via `418034`, and `449350` only clears the
preview byte `+80h`. These are static checks for the pinned original, not
physical playback evidence.

The separate static worker checker has no launcher or executable reader.
Its intended owner-stage caller supplies the authenticated immutable image
and matching leased LLVM Intel text for one fixed worker window. The call
receipt means that the exact pinned, documented move and release callsites
matched PE code bytes and decoded instruction boundaries. It does not prove
the release type from the call opcode or that either call ran. A failed
anchor reports only its role (`release` or `move`) and check: raw opcode
or target, or decoded site, opcode, target or width. Release is checked
first in each phase; a release raw failure skips decoding. If only the move
raw check fails, the same fixed decode separately reviews the release anchor.
The unavailable receipt is still a failure: its move reason is followed
by a colon and either `release_decoded_matched`, a release decoded check
failure, or `decoder_unverified`. It cannot establish the paired call proof
or local record order. There is no search for an alternate callsite.
The optional local-order result only describes one exact type-2 fall-through:
read front coordinates, advance the same syntactic queue base's front and
count, then reach the release call. Its operand spelling, instruction bytes
and branch must agree. Other near transfers shown within the fixed window
must agree with their bytes and cannot enter the local interior. Unknown
helpers, indirect transfers and other shapes leave order unverified. This
does not establish producer, global reachability, lock lifetime, callee
arguments, sender or live record consumption. It emits no bytes, decoder
text or addresses and enables no live input.

Only the paired natural SR01 installation accepts preview byte 0 or 1.
Unexpected values and failed reads still refuse; standalone and key-window
profiles retain their original preview rule. Active selector, pinned
Normal/manual chart, typed owner/controls, native capture and current hover,
owned-window recheck, existing deadline, and independent Perform judgment
remain required.

The pinned selector DFM and CRC-checked Play strip do not support a
center-hole theory: the authored Play strip has six 100×27 cells, each
non-transparent at center, and the static sibling rectangles do not
overlap that point. Runtime routing or host delivery may still differ.
Neither the diagnostic nor the source-only artwork observation changes
the point, the 1.5 s budget, required fresh native hover, owned-window
checks, or one-pair input rule.


## Optional passive first-note window (no rhythm input)

`capture_hy_rhythm_natural.py --observe-first-key-window GAME_DIR` uses
the same launch-owned, pinned stock Windows child and Normal/manual SR01
profile. The normal Title → Free Play click is unchanged. In the selector
it sends one ordinary unmodified Space down/up instead of the Play mouse
pair, with no retry or fallback and no note key. The default natural-timeout
route still uses both original pointer pairs.

The stock SongSelPanel DFM enables KeyControl and binds OnKeyDown to the
published TSongSelectMenu method at 449390. Space (20h) and Enter (0Dh)
require the enabled Play (+64h button, +148h enabled) and call the same
44924C Play handler as the mouse. Escape takes the distinct Exit branch.
Queue type 6 (416E08) goes through 4D91BC and 4D66D0: recursively pick the
last visible/enabled child and call the first KeyControl owner on unwind,
not the mouse hover cache. A child can consume even with no callback.
Before Space, the existing pump must independently resolve the same
typed selector/chart, the top keyboard route under the same root, no
consuming descendant, and SongSelPanel +108h/+10Ch bound to 449390 and
its own form. Require native input mode 2/4, empty pending game queue,
and stable repeated reads.

The stock GUI and game loop are separate threads. 51F804 creates the
worker through CreateThread (52B29C; output ID at owner+8h); the worker's
41FB8C entry reaches the Free Play pump via 41FC5D, 4220D4 and 41F0E0.
Require that worker ID to match the observing pump and remain distinct
from the stable GUI thread. Instead of equating the threads, bind the
exact typed TGameForm (VMT 58369C) to both sides: its cached HWND at
+14Ch is the handle returned by 5138A4 and passed to ScreenToClient.
Its DFM OnKeyDown registers code 4170FC with the same form as self.
The VCL message table at 50A16E maps WM_KEYDOWN to 5125B8 and
CM_KEYDOWN to 512528; the latter passes Shift, loads self from +1B4h
and calls +1B0h. Published RTTI independently gives +1B0h for
OnKeyDown, versus +1B8h for character OnKeyPress and +1C0h for
OnKeyUp. Those adjacent pairs are never accepted as KeyDown, even
if they happen to contain the right address. The KeyDown handler
queues type 6 through 416A44 under the same form's +47Ch lock and
+358h queue drained by the worker's 416B80. Match the native cached HWND
to the Title-bound foreground window and recheck the owned visible
640×480 client, active/focused GUI window, stable GUI thread, no
menu/capture, and no modifiers before and after native admission.
No key is sent on refusal, and only fixed refusal categories are logged.
A sent pair remains distinct from accepted Play: the existing post-Play
chart observer is still independent. Hosted verification is pending.
The inherited +80h
selector guard is unchanged for this optional keyboard route: 448E83 sets it for a valid
selected row, but SongSelPanelAnime (449358) can clear it through 449350
after the audio-status check at 418034. It is not tested by the stock
Space handler itself, and a gate refusal could still occur while Play
remains legitimately available.

On the exact PE32 image above, the candidate and tier come from chart
cursor math at `441385..44150C`. Then `4415E3` calls `440E64` to
poll the system keyboard (`GUID_SysKeyboard` created into
`unit+248h` at `43A6D5..43A6F3`). At `440E8B`, the stdcall
`GetDeviceData` has returned: EAX still contains the actual HRESULT,
the wrapper's stack-local count is live, and the active Perform thread,
unit, caller, original source bytes, and exact outer frame are pinned.
Do not substitute the wrapper's final EAX: it maps a lost device and an
empty successful queue to the same zero. The observer adds only this
generic read-only post-poll instruction hook, with no code or data edits
beyond the normal interceptor and no scene-specific address. Window
ownership or visible rendering by itself does not prove a keyboard poll.

A clean candidate requires `DI_OK`, zero buffered records, the
keyboard method in an OS DirectInput module, the exact row and
clock-derived tier, and a later `unit+BF0h` match to the observed
current cursor (native commit `44181C`). Each successive frame starts
from that exact cursor. Both native chart clock modes are distinctly
reported (`timer` or `stream`); a backwards cursor, source switch,
missing read, mismatched score/row or torn commit cannot earn a report.
A single record or multiple records fail the passive trial instead of
correlating one of the records to this probe. Loss or overflow in the
eligible period is reported separately from a clean poll.

The fixed output prefix is `HY_RHYTHM_KEY_WINDOW=`. The packet distinguishes
the best clean **candidate** tier and whether a nonzero cursor interval was
wholly inside GOOD. Even a single large step across the whole window can
produce a GREAT candidate by the native interval math, so it does not
prove an interior interval. `timing: future_poll_unbounded` is intentional:
there is no upper bound yet for host notification, ordinary input
dispatch, and delivery to the **next** qualifying native poll. Do not
pause the original at this hook, send an L based on the natural
control's elapsed time, or mistake this packet for a keyed judgment,
score, rendered bounce, or permission to send a key. This is a prerequisite
discriminator; the stock Windows passive run must still be performed.


The stock-Windows rhythm selector requests one normal absolute virtual-desktop
move with `MOUSEEVENTF_MOVE_NOCOALESCE`, at the same typed Play point. The
title and other callers retain their existing cursor placement. When already
at Play, the driver stages one pixel left inside the same owned client hit
surface to make the exact arrival a real move; there is no fallback or repeat.
Before sending it validates virtual-desktop mapping, client geometry and
window ownership, then verifies the actual cursor landed at the exact point.
A [Win32 motion event](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-mouseinput)
is not proof of engine acceptance: the same newer typed native hover and the
post-hover ownership and geometry checks still gate the single Play click.

## Refused UI installation before the paired trial

The navigation/UI provider is installed in the fresh suspended owned
child, before the rhythm hook and before resume. A failed install returns
a bounded stage in the existing original child phase: module/path scope,
pump/wrapper landmark validation, navigation/mode scope, required provider
probe, pump attach or flush. The fallback remains `site_ui_unavailable`
when the status RPC itself provides no admitted category. These labels
report which guard or install operation refused, not raw code bytes,
addresses, exception text, or evidence that gameplay was reached.
The same guard conditions and hook site remain in force. A refusal still
closes the owned process and cannot produce a score or rendered-frame
verdict.

## Optional first-L delivery canary (paired natural, no note input)

On the existing protected owner/main exact-cache `hy-sr-paired-natural`
dispatch, `hy_observe_first_l_opportunity=true` retains the two normal
pointer navigation pairs and natural first-note expiry. It sends no
keyboard input and uses the same bounded window and owned cleanup.
Default runs do not install this optional poll observation.

For the pinned SR01 first row only, the already typed Perform/keyboard
boundary may provide one completed, wholly early-GREAT cursor step:
the exact row and system device, an empty successful buffered poll, and
the same committed cursor interval. The QPC-stamped sample stays on the
local observer callback. Both the poll-to-commit and poll-to-host
ages are limited to 8 ms; a callback must be after Play admission and
before the native natural judgment callback. The complete paired result
adds only `original_first_l_opportunity`:

- `delivered_fresh`: one qualified sample reached the reader in time.
- `missing`: no qualified step in the observed window; `transport_missing`:
  source says it offered one, but the callback was not observed.
- `stale` or `refused`: age exceeded the budget, or typing, order or
  ownership evidence was not usable. The natural score is independent.
- `cadence_noncomparable`: no qualified step, and a contiguous committed
  cursor step larger than the entire 1,764-unit early window overlapped it.
  This is not an FPS diagnosis or evidence of an animation difference.

This canary does not predict the next poll, send or observe a keyed
hit, establish physical input/audio/display, measure Godot equivalence,
or change the natural comparator or its visual acceptance threshold.

Select the existing Hy Title census with the exact cache, then enable only
**Read the pinned Hy Title worker only**. This separate default-off mode
keeps the inactive Entis source and all other options at defaults. It stages
only the authenticated executable, leases it read-only, and emits one fixed
status or local-order classification. It exits before provider installation,
any game process, input or comparative receipt; cache misses do not download.

When the exact move call fails its raw check but the exact release passes
both checks, the same fixed LLVM window emits one review-only move category:
a unique direct call ending at the documented reference, a unique call
elsewhere, none observed, multiple, or malformed corroboration. Each counted
call must start on a decoded row, agree with the signed raw E8 displacement,
and have its decoded successor exactly five bytes later. An end match supports
the return-address interpretation only. The receipt remains unavailable:
it does not establish a move anchor, local order, reachability, or input admission.

The same static lease independently checks the actual `416D68 → 4D82E4`
Move caller and the fixed Move routine up to the next routine at `4D8408`.
`HY_MOVE_RETURN_STATIC` contains only four three-character facts, for the
held/idle recursive-child and held/idle leaf call returns. Each character
answers whether AL at normal routine return is necessarily 0, necessarily 1,
or unverified (`u`), given incoming AL at that call return of 0, 1, or
unconstrained, respectively. A raw/decoded call mismatch, unsupported tail,
ambiguous branch, or incomplete normal teardown stays unverified. This may
separate a rejected Move return from the independent current hit-path/WAIT
evidence; it establishes neither actual native execution nor any input grant.
No code or executable bytes are emitted, and the old worker verdict is unchanged.

## Read-only compiler metadata and rhythm landmarks

The existing owner/main `hy-sr-title-census` exact-cache workflow with
`hy_title_release_static=true` also inspects the pinned PE32's metadata
under its existing immutable read lease. It does not start the game,
install hooks, decode media resources, or introduce a second route.

The old Delphi field and published-method table format (see the
[Delphi 4 RTTI study, Appendix A.1–A.3](https://umu.diva-portal.org/smash/get/diva2%3A2072737/FULLTEXT01.pdf))
is checked against this executable's already documented Title VMT and
field table, five named field anchors, six published callback targets,
distinct bounded records, and the rooted TTitleMenu RCDATA stream at its
documented file landmark. A bounded structural cursor follows the existing
Hy DFM loader's TPF0 value grammar, but skips non-reference payloads
instead of decoding or rendering them. Require explicit Parent and OnClick
identifier references ([TReader.ReadIdent](https://docwiki.embarcadero.com/Libraries/Athens/en/System.Classes.TReader.ReadIdent)),
unique ordinary components and properties, closed resource extent and
acyclic named parents. An immediate root button under TitleMenu must join
by its declared name/class to a published THyRGBBtn field and by its
declared OnClick to a published method; no callback is guessed from a
component name. All known root methods must occur in those distinct
bindings; extra structurally bound root controls are counted separately.
Only `dfm_binding=static_bound` plus the extra count or a fixed unverified
reason is published alongside the prior table counts. This is authored
static binding, not evidence of enabled state, complete live catalog,
actual callback consumption, geometry or a native action receipt.

The same check independently verifies the raw near-call spelling at
the documented Perform, candidate invalidation, three staff blit, and
final handoff sites and the literal clear/increment instruction shapes
at the documented list-count sites. An alternate spelling is unverified.
These scalar checks are static landmarks, not proof of an instruction
boundary by disassembly, a live receiver, chart ordinal, list generation,
paint ordering, or pixels. In particular, `row_paint_join` always remains
unverified. The existing release-worker result and its exit status remain
independent. No field names, pointers, code bytes, or resource data leave
the check. Generated PE controls test duplicates, invalid extents,
class/handler anchors, orphan/truncated DFM, explicit parent and method
aliases, unrelated embedded strings, unknown/malformed values, and
incorrect opcode/target or count-write shape before any authorized stock
run.

### Live raw-catalog rhythm successor (partial)

Exact PE SHA-256 `2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f`.
TMusicUnit VMT `589A78`, size `4D10`, published RTTI fields `MusicPanel` +50,
`BGPanel` +54, `SheetP` +A8, `GClef` +118 all THyRGBPanel VMT `5C9D20`;
published `SheetPDraw` `43F17C`, `BGPanelDraw` `44028C`. `421DD1..421DEA`
registers normal update `43E6C4` with actual unit; `41B6A5` invokes the
supervisor's code/data pair +480/+484, delivered ticks in EDX. Active
Perform is +135=3; +238=0 is the native Free Play archive role, and
`438718..438761` copies the ordinary selector's four-byte public song ID
at +229. No note or chart data is required to recognize this state.

The original raw adapter may expose `rhythm_ready` only for the same live
front typed owner, active MusicPanel and an active SheetP member of that
panel, continuously belonging to its owned ordinary pump. The closed
normal update precedes the actual canvas compose `41A21E -> 4DB194` into
Hypatia's same locked 640x480 scratch at +31C, and the ordinary published
SheetPDraw TMethod is called through `4D4DF4` (return `4D4DFA`, EAX owner,
EDX Sender, ECX same scratch); these nested callbacks and the compose must
return successfully. Unlike pointer/key admission on the selector, this
state-only successor offers no input. The original Perform observer's
normal update and SheetP proof are independent of the selector's mouse-idle
mode 2/4 and pending-input FIFO +388. Those gates remain on ordinary menu
and WAIT affordances. SheetPDraw is the custom OnDraw route `4D4DF4` into
the actual scratch, not the conventional `+5C` backing blit. As with the
previous verified row-paint observer, require the actual typed SheetP
callback/receiver, current scratch and closed paint, not allocation of a
conventional backing for this custom draw. A fresh stable view requires one closed update/paint
witness from the same ordinary pump as its private entry candidate. A
normal no-dirty pump remains pending within the existing host deadline;
wrong lifetime, phase, modal, receiver, failed/unclosed paint or changed
owner cannot satisfy it. No two consecutive dirty paints are required. Empty candidates are permitted only in
this demonstrated rhythm state and remain **catalog_complete:false**.
The existing raw-successor `control_view` poll may return only one bounded
pending stage (no owned pump / typed Perform not observed at entry / typed
Perform active / full owned candidate / closed update / closed SheetP /
closed compose / closed pump / unavailable). It retains the strongest actual
stage within that request; a new request resets it. Only a real successor
timeout counts that stage alongside the existing timeout, and a successful
view is unchanged. It neither opens an action nor extends its wait deadline.
A retained state-only rhythm snapshot can keep the ordinary native pump
continually active. Unlike an input request, an exact same-generation
refresh of its empty passive catalog may therefore be queued during that
same typed retained pump. The current pump's in-flight update/paint cannot
satisfy the new request: require a later fully closed ordinary update and
SheetP compose of the same witness. A failed/unclosed or replaced retained
pump revokes the request, and a stale/new generation, active input/watch,
foreign owner, recursive pump or overlapping request is still refused.
No keyboard note action, scoring, frame equality or physical presentation
is established. The existing right ordinary playing owner and actual CPU
submission independently provide this successor. The generated route is
an input/control test, not a real original run.

All optional rhythm update/compose/SheetP observers must attach and flush
before the partial view can be admitted. The raw profile's rhythm view and
optional TimeSep paint independently subscribe to **one** owned
`4DB194` compose inline entry. The original 16-byte prologue is checked
before its own activation, not reread as original bytes after a separate
observer already instrumented it. This matters on the pinned
[Frida 17.25.2 x86 backend](https://github.com/frida/frida-gum/blob/17.25.2/gum/backend-x86/guminterceptor-x86.c):
trampoline activation redirects that actual function entry. Each observer
receives its own per-invocation state and current native registers/return;
nested or detached callbacks cannot reuse one another's proofs. A failed
optional subscription is inert and never removes the other observer's
single hook. A foreign original entry still refuses all compose
subscriptions. Generated native tests model the actual inline prologue
rewrite and exercise both independently closed rhythm/clock domains,
optional attach/flush/detach failures and nested/foreign callbacks; this
is not a new stock-runtime measurement.

Anchor, attachment or flush failure
disables all of them and attempts to detach partial listeners; even a failed
detach remains inert. The ordinary menu catalog and its existing proven
callback acceptance remain unchanged. Generated controls exercise the real
ordinary button bridge with every optional installation failure, and explicitly
reject a stale partial rhythm callback.

Additional exact static visual distinctions (not asserted by this
semantic successor): `43F108` maps judgment to phase = 2*tier, resets
+1C08 only on phase change; `43F128` consumes each delivered logical tick
and moves +200 one phase toward 2 each four ticks. `43EE74` compares
+200 desired with +204 prepared; writes GClef backing (+118->+5C) only
when phase changed using +1FC input and centered 48+8p by 120+20p scaling;
invalidates via `4D63A4` before assigning +204. Its actual generic render
continues through `4DA13C`, which calls the panel virtual +78 at `4DA5E2`;
for ordinary non-OnDraw color-key backing, `4DA7C5..4DA828` uses panel+5C
and the actual keyed blitter. This is not proof of a particular painted
clef pose. Native `441792` draw-list commit precedes +18 draw-state decrement
and may differ from post-Perform state; never infer paint from updated
logical phase alone. See HY_MUSICU_BACKDROP_EVIDENCE.md for distinct
upper-plane BGPIC/BGANIM/CHAR semantics: `44007C` advances current/outgoing
records and +24C4 fade-step/+24C8 elapsed, alpha 8*floor(elapsed/step) to
128, terminal copy/retirement. `44028C` copies BGPanel+5C at `440317`.
The pinned corpus's inactive timed top-plane behavior remains unverified.

### Code-only next render-anchor review

The existing owner-expanded logical-motion run may collect one optional
technical source receipt before opening its first pair, from the already
authenticated staged `SR.exe`. The existing cold owner verifies the
same regular executable identity before and after review. The worker
reads only its PE header and the documented short executable-code spans
around BGPanelDraw/copy (`44028C..44032C`), natural clef reaction
(`4414B2..4414F2`), tick gate (`43EE37..43EE74`) and generic keyed
panel draw (`4DA7C5..4DA828`), plus 16-byte known function entry
fingerprints. It reuses the installed bounded LLVM disassembly, checks
each decoded direct call against its exact raw E8, width, target and
actual next instruction, and emits only the technical entry/call/return
SHA-256 fingerprints, fixed-code addresses and already known callee ABI
category. It never opens the DFM/resource section, emits source bytes or
decoder text, changes a game file, or launches another game or gameplay route. A short/incompatible/unrecognized span or decoder stays unknown;
an observed direct call identifies its callee, not its actual caller
arguments or runtime execution. The result is always an unverified
paint receipt. It is intended to pin the next native caller and release
anchored visual observation, not to claim the artwork or clef is drawn.

### Independently observed natural judgment from the existing generic Play

The generic raw identity profile's optional logical-motion window can also
observe the first naturally occurring manual-mode timeout after its own
closed passive `rhythm_ready` successor. It uses the existing ordinary
Play, no additional input or selected chart row. The independent original
observer pins the same executable and real ordinary Perform entry
`441200` (caller return `43E9C8`), score entry `4410E8` (natural tier-zero
caller return `4414C8`), and the post-score/gauge boundary `4414EB`.
The three optional listeners must all attach and flush or this facet stays
unavailable without changing ordinary control/empty-rhythm admission.
Only the captured typed manual-mode TMusicUnit, its same ordinary update
thread, Perform stack frame and unique closed score/timeout occurrence
qualify. Its signed score/gauge/streak at +2018/+2014/+201C are sampled
before the actual award and after its actual score/gauge return chain.
No chart pointer, row, key, audio, timing or pixel content is read/exported.
The sample is sealed only by the already existing closed native update
and same owned SheetP/compose/pump; no extra visual comparison is implied.

The right side independently subscribes to the normal natural MISS commit
from its current actual controller; it takes the same numeric before/after
counters and waits for that live playing owner's ordinary CPU submission.
The optional callback allocates its scalar record only when subscribed.
The existing `4414EB` POST boundary is also after the independent clef
reaction: `4414DA` gates only the CERR strip, not the prior clef/scoring
calls (HY_MUSICU_BACKDROP_EVIDENCE.md). We may read the actual logical
desired phase at unit+200 there; the port independently samples its
actual controller's phase from the ordinary natural MISS commit. A
missing/unreadable phase stays unknown independently of the other counters.
This is a logical reaction, not a measurement of +204 prepared backing,
the clef's actual paint, or its animation cadence. The common comparison
receives just the untimed natural-timeout facet, score delta, gauge
application relation (one step down clamped at zero), resulting streak,
and the independently observed clef reaction phase. Independent unknown
domains/fields cannot conceal known counter or logical reaction differences. A non-manual mode, replaced owner, ambiguous multiple
occurrences, missing/unclosed award or submission, unavailable pin, or no
qualifying occurrence within the existing 7.5-second observation bound
stays unknown.
The right child further classifies an empty but retained window using only
its controller's read-only pending-manual eligibility relation to the
existing grace-boundary law: none pending, beyond the nominal clock horizon,
nominally reachable but actual clock short, cursor crossing not yet settled,
judgment cursor already due without an observed commit, or pending state
changed. A clock that never advances remains separately unverified. These
finite reasons carry no note identities, counts, coordinates, clock values,
media or chart content, and never certify clock alignment or a product
difference. The original's actual dirty SheetP closure and the port's initial
CPU submission still do not imply coincident playback onsets. If the first
right submission precedes an eligible natural timeout, the retained ordinary
clock may enter the actual logical manual judgment phase (the pending expiry
falls within the controller's own judgment grace) using only time remaining
in the already accepted Play settlement budget. The fixed 7.5-second passive
window then begins, capped by the original overall settlement + 7.5 seconds;
there is no additional timeout, chart-row selection, new input or clock reset.
Observe the actual natural commit and CPU paint throughout. A clock that
stalls, changes its pending manual state, leaves the owner, or never reaches
eligibility within that settlement budget stays unverified.

A request queued in the current retained passive pump can
only be satisfied by a later genuinely closed pump; an older occurrence
cannot be reused. A retained previously closed snapshot with that same
currently validated owner may also start this new request after an ordinary
no-dirty pump; the no-dirty pump itself cannot satisfy the observation.
A bad pump, owner loss, or invalidated snapshot still refuses admission.
The observation establishes neither authored sequence
equality nor matched note timing, animation, audio, or whole-song parity.
Generated tests use the same ordinary shared explorer and actual Godot
Play with generated assets; stock original acceptance is still separate.
