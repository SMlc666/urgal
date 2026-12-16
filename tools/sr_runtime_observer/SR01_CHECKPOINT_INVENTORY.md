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
