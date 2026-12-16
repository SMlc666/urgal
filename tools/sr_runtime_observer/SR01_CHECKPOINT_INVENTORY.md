# SR01 offline checkpoint inventory

This is a static authoring aid, not a test result or a route driver. It cannot
establish that a frame appeared, a click got through, a sound played, or two
runs have matching timing. All plans keep coverage `UNKNOWN`. Known gates are
numbered so a future live capture can match actual predecessors to a static
candidate, not skip them. No workflow or hosted acceptor calls this tool.

The decoder uses Urgal's existing bounded HyPack entry provider, Scene index,
and SR01 string/function decoder with extra shape checks. A record may have
zero-filled alignment after its inner code length; this padding is never an
instruction boundary. Instruction widths
come from `SR01ScriptVM.IMM32_OPCODES`; opportunity categories and stack pop
counts are taken from `SR01ScriptVM.step`. `pc` is the encoded instruction
address; `after_pc` is the next sequential instruction address, not necessarily
a wait that was rendered, a save cursor, or the actual next runtime PC.
Milliseconds, resource IDs and transition IDs are literal operands when
known, not resolved observations. Text and selection labels do not leave the
process. The offline walk never calls VM dispatch or synthesizes any input.

The CLI conserves every static row in total/kind counts. Visual kinds are
split into glyph reveal, text layout, message panels, text cadence, calendar,
place HUD, weather and screen effects. Unrecognized types/details are counted
as `unclassified`, never silently dropped or printed, and every aggregate
has `coverage_credit=NONE`. Panel/overlay requests can be redundant; counts
are not numbers of rendered transitions. Initial state and continuing
animations, such as blinking, are not ruled out by a zero opcode count.

Explicit audio commands are counted by declared layer, including parameter
updates and stops. Full stage commits and eligible weather updates get a
separate **conditional** rain context count. Actor-bank-only selector 2,
place setters and rain-overlay toggles do not by themselves request a rain
audio pair. Whether anything is sent or sounds remains unresolved; the
runtime also checks place, background, weather and prior pair. This does not
add to the explicit audio count. A static ENV command is not the guarded
ENV12 monitor: only a separate actual receiver/selection/transport receipt
with its own controls can attest its narrow measured scope.

After independent click/reveal/timer/host barriers, possible straight-line
continuations remain planning opportunities. For a later choice, map or
rhythm return the static stack receives an **unknown** result, never an input
or a chosen value. Only known conditions with decoded instruction-boundary
targets can be followed. Calls, unknown branches, dynamic or absent scene
targets, loops or exhausted budgets, media continuations and malformed state
leave an explicit `unresolved` frontier. A known literal scene edge may
resolve through the exact authored Scene index. Separate A02/A03 seeds are
index-derived only: they are not claims of successful traversal from A01.
No attempt is made to discover standalone launcher actions through SR01.

Generated controls (no assets):

```sh
godot --headless --path . --script tools/sr_runtime_observer/test_sr01_checkpoint_inventory.gd
```

Private diagnostic with the installed Urgal native codec and exact approved
archive (outputs only counts, fixed seed role and typed frontier):

```sh
godot --headless --path . --script tools/sr_runtime_observer/inventory_sr01_checkpoints.gd -- /authorized/directory/Script.pak
```

The CLI requires the reviewed SHA-256 and verifies it again before output. It
does not run the original or port, touch saves, or emit raw program text,
screenshots, locators, or archived entries.

## A01 after the first actor wait, before the movie

An optional **private static** projection derives the straight-line sequence
of next parked click waits from the exact archive, without reading a live
window, issuing input or exposing dialogue/assets. It requires a real
encoded WAIT at the seed boundary, bounds the scan and checks every opcode.
Only literal stack preparation and text/layout can be classified
`text_only`. Separate stage, panel, audio, timer or other scopes get
`separate_owned_gate`. An unknown opcode, branch, call, other host owner,
missing operand or invalid boundary refuses traversal. Movie opcode 2470
is the terminal planning frontier; the preceding interval's pending
operation kinds are not a completed click wait. Every segment is
`reached=UNKNOWN` and no plan authorizes an input or provides coverage credit.

```sh
godot --headless --path . --script tools/sr_runtime_observer/inventory_sr01_checkpoints.gd -- /authorized/directory/Script.pak --a01-actor-tail
```

The first independently useful candidate is one opt-in gesture after an
actually owned, settled PC1162, ending at PC1184 **without clicking there**.
Confirm typed source and target, the independently owned down/up pair,
the outgoing/settled body turnover and book/ordinary layout, plus stable
actor/room guards. Carry over the existing #51 PC1162 passive-effect receipt
at its original scope; never interleave the proposed click with those
passive apertures. A matching PC with the old body, an occult/clipped
message, a blank/same-image marker, a second click, or a later PC is not a
successful visual or authored checkpoint. Untouched controls must hold
the same settled PC1162. An actor or weather pixel can change under its
existing passive animation, so do not require full-frame equality.

Separate source-derived calendar arithmetic starts from A01's 374750 ms
at PC1162, with speed 200 (150 authored story ms per eligible cell). The
successive text-only edges reach 1184, 1206, 1228, 1240 and 1262; the
subminute remainders are respectively 20450, 25250, 31700, 34250 and 35900
ms. These aren't delays or measured runtime precision. The displayed time
stays 11/27 18:06, and no stage command changes the active original room
1260, centered actor90 and empty flanks before PC1262. Live roles still
need their own typed and optical observations; do not demand a native
exact subminute field without an independently authenticated read.

The next separate gate clears the actor bank at 1262, changes message mode
at 1270 and first settles at 1294. Its negative controls are actor retained,
wrong/absent Novel panel, or crop disappearance without the next valid
settled cursor. Later, actor+voice, background/clock, BGM and SE edges
require different scoped observers. A silent media/audio transport must
never be inferred from an opcode. Stop before the movie until a distinct
media owner and playback evidence are supplied.

## First homogeneous ordinary actor batch

`--a01-ordinary-batch` emits a fixed planning stage, edge count and frontier
category only. `--a01-ordinary-batch-detail` is a private local review view of
typed numeric edges, fragment modes and authored work budgets, not a
published parity verdict. Both reuse the reviewed archive pin, exact scene
index, script 1 decoder, and final archive recheck. Neither logs script words,
text, script digests, captures or the input path.

A separate strict straight-line planner starts at the encoded WAIT anchor
and admits only CLEAR, one literal-backed full-width TEXT fragment, optionally
one authored NEWLINE and another literal-backed fragment, then WAIT. It does
not infer that mode, scene, panel, ownership or any clicks were observed.
Normal typewriter fragments and the leading CP932 8179 instant-prefix
fragment are distinct; unsupported widths, formatting, text operands and
command order do not become a partial per-edge result. Other opcodes stop
the batch at their first encoded boundary. In particular, generic
`text_only` route skeleton edges are not sufficient for this narrower grain.

The pinned A01 prefix's last literal speed and normal-mode settings are
recovered without running the earlier waits. These bound each accepted edge's
logical reveal work, excluding the instant fragment, and compute authored
calendar charge separately. They are not a wall-time prediction, don't
shrink the existing one-edge observer's 1.6 s source or 9 s target bounds,
and should not be used to avoid verifying actual new text and the book.

The exact batch derives PC1162 → 1184 → 1206 → 1228 → 1240 → 1262. It stops
before the actor-bank command at 1262; the subsequent Novel owner change
and first separate wait 1294 are not admitted. Each edge remains unreached.
A future online implementation must independently prove each role's previous
settled wait, unique delivered down/up, actual new glyph/body and settled
book with preserved room, actor and clock; abort at any lost or changed
owner, and never send an input at the final PC1262. No new mode, workflow,
real input, performance claim or production change is included here.

## Authored port software batch (separate opt-in)

For the exact authorized resource folder used by the other authored tests,
run the headless software harness with default text speed/NoSync and
`-- --actor-batch-projection`:

```sh
URGAL_SR_DIR=/authorized/game godot --headless --audio-driver Dummy --path . \
  --script tests/kogado_hy/test_hy_opening_story_prefix_live.gd -- --actor-batch-projection
```

This pins and reads the source plan through the existing offline decoder and
runs the normal port Start/letter/room path into the actual authored actor
wait. A single ordinary local Godot input pair per planned edge must visibly
turn over the composed dialogue body and settle its wait book while retaining
the room, centered actor and 18:06 clock. The port's authored calendar
remainder advances by the source-model amount for each edge. The test then
holds the terminal wait without another input or entering the actor/Novel
boundary. Negative controls try malformed plan linkage, wrong wait/clock/
actor and optical copies with unchanged body or removed book. Copies used for
negative controls never substitute for the live composed port buffer.

The fixed aggregate is port-only offscreen visual/typed model evidence. It
contains no digests, captured pixels, track data, script text or locators.
This is **not** XRecord delivery, hosted/window pixels, movie or original
parity, nor a network/device or Android result. No workflow or default
product option runs it. The old `--actor-projection` stops at 1162 and
`--actor-tail-projection` remains the one-edge hosted-projection control.
