# Hy native calendar slice (#927 P4)

Source-fidelity port of the pure authored calendar and CP932 text unit logic
from `engines/kogado_hy/hy_script_calendar.gd` and the qualified valid-date
state operations in `sr01_vm.gd` (0x6D, 0x72, 0x81, 0x82, authored millisecond
time). No host clock, audio, graphics, resource files or engine assets.

All accepted dates belong to the fixed 366-day authored year (February 29),
ordered November through October. Native script milliseconds wrap signed 32-bit
before Euclidean minute/fraction normalization. Relative minute/day operations
and first-forbidden-minute cap semantics remain distinct. The Rust constructor
accepts valid dates, subminute fractions and an optional validated cap; the
legacy no-valid-limit sentinel maps to None. Invalid authored/saved date fields
are explicitly outside this port's qualified domain, not silently repaired.

Raw CP932 text units are charged before translated display, with the existing
255-byte budget, formatting and segment rules. Unsupported live percent
substitutions retain zero units. The qualified TEXT (0x40) state in `text.rs` now uses the exact raw signed
operand, the authored units (first-NUL terminated, as in the image parser)
and a separately supplied resolved display string.
The reserved index zero and invalid indices produce empty reveals with zero
authored time. Hidden hosted Novel opens the panel first and charges only at
commit; immediate output charges once at append. Read identity is captured at
dispatch from the exact image digest + native packed pair, and offered once at
logical paint/dispatch release, never on emission or analysis fast-forward.
The host must still own the real ledger and decide completion; the VM's script
parser, interpolation, speaker/voice/backlog, full panel/paint timing, saves and
other barriers remain unmigrated. These isolated semantics have no effect on
existing Godot or native engine runtime behavior yet.

`tests/hy_calendar.rs` is a normal runtime2 Cargo integration test and can also
be run without third-party dependencies:

```sh
rustc +1.101.0 --edition 2024 --test -D warnings native/runtime2/tests/hy_calendar.rs -o "$RUNNER_TEMP/hy-calendar"
"$RUNNER_TEMP/hy-calendar"
```

Tests reproduce the valid-state generated vectors and materialized independent
text oracle from `tests/kogado_hy/test_hy_script_calendar.gd`. They use an
independent deterministic mixed-byte generator and extra endpoint controls.
The TEXT cases reproduce the separate generated VM calendar and authored-read
contracts, including translation length, raw identity, duplicate visible text,
deferred/instant output, unknown identity and offline reads.
They are source-fidelity witnesses, not an executable original/port VM or
save/load parity claim.

## Raw SR01 image and instruction admission

`image.rs` ports the image validation and raw table geometry from
`sr01_vm.gd::parse_script_image`, `_instruction_end` and the initial
header/immediate decode in `step`. The parsed image borrows the exact source
bytes, validates every function/string record before publication, retains raw
first-NUL CP932 names/strings and reserved string index zero, and builds the
existing authored timing table directly from those bytes. Code bounds exclude
function headers, names and record padding. It preserves the accepted signed
32-bit immediate and byte-PC behavior, including the rejected truncated
immediate at a function boundary. Unrecognized opcode values are not executed
by this slice.

The eventual host must still decode CP932 for display, compute the exact
image SHA-256 for read identity, and bind the fully admitted image into the
VM. The parser itself does not execute the image. Source acquisition and
save checkpoint handling remain external. Tests use only generated
SR01 fixtures from the public architecture/calendar test contracts and
additional malformed bounds/limit controls; no original game material.

## Executable relative stack/control family

`vm.rs` binds the exact admitted image and actually runs the pure SR01
stack/control opcodes 00–06, 08–0B, 0E–0F and 29–2B, including the return
register and relative CALL's packed six-word frame. Stack underflow returns
zero; DUP/OVER/SWAP/ROT honor the original operand counts. Signed relative
branch/call immediates are based on the opcode's byte PC, including cross-
function and unaligned admission from the raw image. Untaken branches do not
validate their target. A taken invalid condition consumes the operand and
faults after the attempted-instruction counter; malformed header and stack/
frame limits fault before incrementing. Relative return retains the live
operand stack and return register (not the saved values of its frame).
Terminal RET/HALT count as successful steps; execution after stop is refused.

This control family is extended below with direct same-image named calls;
external script lookup, graphics, audio, host waits and save restore remain
unsupported. Unsupported opcodes stop at their source PC without
pretending to execute or consuming operands. The existing calendar/text
semantics remain available on the admitted image; calendar execution is
described below along with the explicit text-host contract. Native GUI
rendering and actual application sessions remain unconnected. The generated tests compare
source-derived branch/call/fault vectors, the existing recursive-call fixture,
limit behavior and 3,200 step snapshots against an independent materialized
stack oracle; they do not claim execution of the commercial original.


## Executable signed arithmetic/logic

The same VM now executes 0x10 and 0x13–0x1F, all arithmetic/logic selectors
implemented by the predecessor. 0x11/0x12 are absent there; they and any
unmapped shift/bitwise selector remain explicit unsupported boundaries, not
invented opcodes. Signed32 PUSH values extend to the signed64 operand array.
Arithmetic wraps signed64; division truncates toward zero and remainder
retains the dividend's sign. A zero divisor returns zero; the observed
Godot typed-int signed64 MIN / -1 returns MIN and MIN % -1 returns zero.
Source underflow reads zero in pop order (right operand first); comparisons
and logical operations return integer 0 or 1. These operations consume before
pushing and must not be treated as pre-growth stack-limit faults. The regular
step counter, PC, live return register and halt semantics are unchanged.

`tests/hy_calendar.rs` executes 6,933 generated arithmetic programs through the
same admitted VM, including full signed64 values formed exclusively by legal
signed32 PUSH and multiply/add operations. Independent widened-integer
expectations match the actual predecessor too: Godot 4.8's unchanged
`SR01ScriptVM.load_script` and `step` accepted every program, checking the
three distinct before/after/final PC/count/stack states and final return/halt.
Reproduce this additional source-only differential from the repository root:

```sh
python3 -B native/runtime2/hy/source_oracle/generate_arithmetic.py /tmp/hy-arith.tsv
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/arithmetic.gd -- /tmp/hy-arith.tsv
# HY_LEGACY_ARITH_CASES=6933
```

No actual commercial game or host-side arithmetic/calendar/text integration is
claimed. The generated predecessor run uses only script classes; it can run
without the optional native GDExtension binary (Godot may log its absence).

## Executable authored calendar opcodes

`Vm::with_calendar` binds the above validated calendar to the executing VM;
`Vm::new` does not invent a date for the predecessor's invalid initial month/day
zero. The VM now executes DATE_SET and queries (0x6D–0x71), TIME_SET and queries
(0x72–0x75), relative days/minutes (0x81/0x82). Raw signed MMDD is admitted only
when it produces a valid date; invalid values explicitly stop at the source PC
before mutation. Raw signed HHMM validates its hour/minute independently as
before and always clears the fractional remainder. Date set preserves it.
Getters use the authored weekday offsets (including leap February) and obey
source stack growth limits. The date, time, fraction and cap survive relative
control transfers and reset_execution, as in the predecessor. The valid-date
family does not synthesize the legacy stage notifications or host rendering;
The following text slice adds explicit logical barriers; actual panel/paint
rendering, timer opcode 0x48 and initial invalid dates remain unqualified.

Two integration tests cover all eleven operations, reset, absent bindings,
invalid MMDD and full operand stack, plus relative limit behavior. An additional
actual direct predecessor/native differential uses 128 independent generated
programs: 65,664 executed instructions and 128 resets matched byte-for-byte in
PC, count, typed integer stack, calendar fields and terminal status. Reproduce:

```sh
python3 -B native/runtime2/hy/source_oracle/generate_calendar.py /tmp/hy-cal.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/calendar.rs -o /tmp/hy-cal-probe
/tmp/hy-cal-probe /tmp/hy-cal.tsv > /tmp/hy-cal-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/calendar.gd -- /tmp/hy-cal.tsv > /tmp/hy-cal-godot.log 2>&1
grep -E '^(CALENDAR|RESET|HY_CALENDAR_ORACLE=)' /tmp/hy-cal-godot.log > /tmp/hy-cal-old.log
cmp /tmp/hy-cal-native.log /tmp/hy-cal-old.log
```

The differential exercises the native VM and unchanged public predecessor,
not original commercial software, actual UI or device rendering.


## Executable TEXT and explicit dispatch barriers

`Vm::with_text` binds a valid Calendar and a native TextSession to the exact
admitted script image. The VM executes raw signed text index 0x40, explicit
newline/clear 0x41/0x42, text speed 0x45 (reject outside 0–3000), separate
WAIT_CLICK 0x49 and dispatch override 0x4A. `TextHost` only resolves display
from the exact raw index/bytes and queries read identities. The VM owns the
PC, count, operand consumption, raw authored timing, message buffer, read
latch and barrier; no actual renderer, paint completion or input is invented.
The initial novel/visibility mode is supplied explicitly. An absent text or
required resolver binding is refused without consuming an operand.

TEXT commits immediately except a hosted hidden novel panel, which latches
raw authored identity and timing at dispatch, opens visibility, and commits
exactly once on the host's released-panel delivery. A pending panel, reveal,
or click blocks subsequent `step` without advancing PC/count or faulting.
The host must acknowledge logical paint and dispatch release, not just the
visible glyphs; only a completed release offers the original read identity.
Analysis never offers a read mark. WAIT_CLICK is separate, clears dispatch
override and increments the source click epoch. Generation-qualified receipts
reject stale/wrong-phase/duplicate completion, including across reset; the
caller routes receipts to the owning VM. Reset clears text/speed/visibility/
novel/read latch, retaining calendar and source click epoch. The digest of the
exact image must be supplied by the host when hosted. Persistent ledger writes,
CP932 display decoding/interpolation, speaker/voice/backlog, animated mode
switch/show/hide, timer and actual UI/rendering remain outside this slice.

Two integration groups test host-resolved translated display with raw authored
time, first NUL, negative/reserved indices, deferred panel/read latches,
analysis, absent binding, separate click, stale completions and reset. The
additional generated direct old-source differential uses 80 full SR01
programs over hosted versus analysis, novel/visibility, read seed and speed
boundaries, comparing 2,100 instruction/block/receipt/reset states including
PC/count/stack, text/calendar, read ledger and click epoch. Reproduce:

```sh
python3 -B native/runtime2/hy/source_oracle/generate_text.py /tmp/hy-text.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/text.rs -o /tmp/hy-text-probe
/tmp/hy-text-probe /tmp/hy-text.tsv > /tmp/hy-text-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/text.gd -- /tmp/hy-text.tsv > /tmp/hy-text-godot.log 2>&1
grep -E '^(TEXT|HY_TEXT_ORACLE=)' /tmp/hy-text-godot.log > /tmp/hy-text-old.log
cmp /tmp/hy-text-native.log /tmp/hy-text-old.log
```

These are source-level generated VM state witnesses, never an actual
commercial title, physical display scanout or device experience claim.


## Executable direct same-image named calls

Opcode 0x07 now actually resolves direct ASCII names in the admitted image,
including `::name` and an exact same-script `scrNNNN::name` prefix (prefix
case-insensitive, function name exact). First matching definition with
`entry_pc + 2 <= end_pc <= code.size()` wins, as in the predecessor. Declared
record geometry, not code length, governs named admission; a padded but empty
body can transfer then fault at decode, whereas a short unpadded duplicate
is skipped. Named CALL saves the caller's six packed signed32 words
with the target index still on the stack, resets the live return register,
pops the target while recording its cell, and enters the named function body.
While any named call is active every ordinary pop preserves the last value at
its operand-cell index; SWAP and ROT therefore use the actual source pop/push
sequence. Named RET optionally pops a result only when above the saved depth,
restores the caller PC and signed32 return register, rebuilds discarded cells
from their recorded positions, then appends the result. Relative CALL/RET
inside that scope still uses the live stack/register. Popped-cell history is
retained for outer nested named frames and cleared when the last one exits or
execution resets.

Stack/frame limit, missing direct name, malformed prefix and missing operand
produce the predecessor's terminal `CALL_EXT_UNRESOLVED` after a successful
counted instruction, leaving its operands and frames unchanged. Dynamic
string-variable targets, external script resolution/ownership and non-ASCII
name decoding are unqualified; they explicitly refuse without inventing a
source failure or consuming the operand. This port does not implement string
variable interpolation, named cross-image transfer or save migration yet.

Three new native integration tests cover exact register truncation and popped
cell recovery, first identical name, prefix/case, underflow, capacity/error
and declared-record geometry. The direct generated oracle compares 146 full
SR01 programs with 11,432 executed instructions, 146 terminal refused steps
and 146 resets.
Across randomized nested named/relative calls, arithmetic/pop/dup/swap/rot,
first-match names and unresolved controls the old/new PC, typed stack, packed
frames, live register, named state and terminal reason match byte-for-byte.
Reproduce from the repository root:

```sh
python3 -B native/runtime2/hy/source_oracle/generate_named.py /tmp/hy-named.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/named.rs -o /tmp/hy-named-probe
/tmp/hy-named-probe /tmp/hy-named.tsv > /tmp/hy-named-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/named.gd -- /tmp/hy-named.tsv > /tmp/hy-named-godot.log 2>&1
grep -E '^(NAMED|HY_NAMED_ORACLE=)' /tmp/hy-named-godot.log > /tmp/hy-named-old.log
cmp /tmp/hy-named-native.log /tmp/hy-named-old.log
```

All fixtures are generated and run against unchanged predecessor source; no
commercial original, profile save or host/runtime rendering claim.

## Executable signed32 slot-local flags and variables

The independent 512-cell slot-local banks now execute 0x20/0x21 (flag
write/read), 0x24/0x27 (integer variable write/read), and 0x25/0x26
(variable increment/decrement). The predecessor's PackedInt32Array truncates
signed64 stack values to signed32, while the signed64 index is checked before
conversion (negative and >=512 do not access the bank). Invalid writes and
increments consume operands but change nothing; invalid reads consume the
index and return zero. Missing operands use the existing zero underflow and
pop history; reads at a full stack pop before pushing. Increment and decrement
wrap signed32. New banks start at zero and execution reset preserves both.
The system/profile boolean bank (0x22/0x23), string variables (0x28), save
migration and cross-image ownership are not implemented by this slice.

Two new focused tests cover independent banks, signed32 and signed64 boundaries,
underflow/full stack and reset. The generated source oracle compares 98
complete programs, including nested named calls and packed bank changes,
against the unchanged GDScript VM. Every receipt includes both lossless
sparse banks (omitted cells are zero), stack, frames, PC, register, named
state and halt reason, followed by terminal and reset receipts.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_banks.py /tmp/hy-banks.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/banks.rs -o /tmp/hy-banks-probe
/tmp/hy-banks-probe /tmp/hy-banks.tsv > /tmp/hy-banks-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/banks.gd -- /tmp/hy-banks.tsv > /tmp/hy-banks-godot.log 2>&1
grep -E '^(BANKS|HY_BANKS_ORACLE=)' /tmp/hy-banks-godot.log > /tmp/hy-banks-old.log
cmp /tmp/hy-banks-native.log /tmp/hy-banks-old.log
```

This is generated old/native VM state evidence, not a commercial original,
save compatibility or host rendering claim.

## Executable explicit profile boolean flag subset

0x22/0x23 now actually write/read the separate 64-bit system boolean bank,
when explicitly bound to a host-owned `SystemFlags` handle. The two popped
signed64 values are consumed value-first then index; nonzero means true.
Out-of-range writes do nothing, reads return false. Redundant writes leave
the dirty latch unchanged, actual changes set it true, and reset preserves
the profile. Explicitly cloned handles share the same owner-thread state
across VMs; distinct handles remain isolated. Slot-local flag and variable
banks remain independent. A missing profile binding refuses before executing
or consuming operands, instead of inventing a persistent profile. The
in-memory handle is not a save codec or a full implementation of HySystemData.

Two focused additional tests exercise exact boolean and dirty semantics,
seeded profile sharing/independence, reset, invalid wide index, underflow and
full-stack read. A separate generated oracle runs the unchanged GDScript
VM for 98 programs, seeded bit 0 and bit 63 with alternating initial dirty
flags. It compares complete stack/PC/control and both slot banks, all set
profile bits and dirty latch after every instruction and reset.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_system.py /tmp/hy-system.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/system.rs -o /tmp/hy-system-probe
/tmp/hy-system-probe /tmp/hy-system.tsv > /tmp/hy-system-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/system.gd -- /tmp/hy-system.tsv > /tmp/hy-system-godot.log 2>&1
grep -E '^(SYSTEM|HY_SYSTEM_ORACLE=)' /tmp/hy-system-godot.log > /tmp/hy-system-old.log
cmp /tmp/hy-system-native.log /tmp/hy-system-old.log
```

The oracle uses generated in-memory profile state only; no persistent save,
commercial original or host rendering was opened or tested.

## Executable string variables and decoded same-image call targets

Opcode 0x28 pops the signed64 source index and then signed64 dictionary key,
uses the admitted authored value decoded once with the existing tracked CP932 table,
applies the predecessor's canonical single-pass `$s<signed decimal>`
substitutions, and stores the resulting value. Invalid source indices
resolve to empty; keys are not truncated. Reset preserves string variables.
Exact CP932 single-byte extensions, halfwidth characters, table pairs and
the predecessor's whole-input byte fallback on an invalid sequence are
supported, with source first-NUL trimming retained in the image parser.
Substitution scans original Unicode scalar positions, never replacement
text, accepts only full canonical signed64 tokens, and falls back to the
original template if scheduled replacements exceed 262,144 scalar values.

Direct/interpolated and high-bit dynamic string-variable CALL targets now
resolve same-image decoded names (including valid non-ASCII names and byte
fallback names); dynamic values are not expanded again. Missing targets
retain the counted unresolved-call outcome, while cross-image lookup
remains explicitly unqualified. TEXT's display host now supplies the decoded
or translated template before VM-owned substitution. This preserves raw
operand identity and authored CP932 time independent of display expansion.

Three focused tests cover dynamic names, canonical/negative/wide keys,
nonrecursive substitution, translated text, reset, CP932 Unicode scalar
expansion cap and original-template fallback. Generated old/new probes
compare 123 full programs, including every nonzero single-byte value, pair
boundary samples, malformed sequences, 96 randomized programs, named
calls and the Unicode cap. Receipts include every string variable as hex
UTF-8 in addition to exact PC, stack, frames, register, terminal/reset state.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_strings.py /tmp/hy-strings.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/strings.rs -o /tmp/hy-strings-probe
/tmp/hy-strings-probe /tmp/hy-strings.tsv > /tmp/hy-strings-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/strings.gd -- /tmp/hy-strings.tsv > /tmp/hy-strings-godot.log 2>&1
grep -E '^(STRINGS|HY_STRINGS_ORACLE=)' /tmp/hy-strings-godot.log > /tmp/hy-strings-old.log
cmp /tmp/hy-strings-native.log /tmp/hy-strings-old.log
```

Only generated source/state equality is claimed, not commercial original
game, cross-image script ownership, save migration or rendering.

## Executable explicit cross-image named CALL / RET

The pure-control VM can now bind a host-owned, read-only `ScriptResolver` by
numeric SR01 script ID. No filesystem path or title asset loading exists in
this layer. An exact valid `scrNNNN::name` prefix targeting another image
queries that resolver, validates the complete SR01 image and requires its
header ID to match. First-name/declared-record admission remains identical
to same-image resolution. Missing, malformed, wrong-ID and missing-name
images produce counted unresolved CALL with no partial image installation.
Malformed prefixes and stack/frame-capacity refusal never query the resolver.

A successful cross-image call retains the exact previously admitted caller
image, pushes the packed caller frame, records the popped target cell and
switches to the found target PC in the new image. Same-image nested calls
do not duplicate the immutable image. RET restores the retained caller
image, even if the resolver now supplies another object with the caller ID.
Relative calls and named stack/register restoration preserve prior behavior.
All slot/system/string state remains VM/profile-owned, not reset on image
switch. Execution reset clears frames but retains the currently loaded image,
matching the predecessor's reset after a terminal halt inside a callee.

An unbound resolver is still an explicit unsupported boundary. At this
pure-control increment, cross-image TEXT refused until the explicit
per-image digest association described in the next section was added. This is a generated pure-control slice,
not archive/VFS integration, scene transition or actual game playback.

Three new tests cover retained caller image identity, nested same/external
calls, admission refusals, reset semantics and pre-lookup stack/frame limits.
The generated oracle uses the unchanged predecessor VM's real UrgalVFS
with an in-memory generated provider and the native VM's explicit resolver.
It compares 105 complete programs: same-ID distinct resolver image,
nested/dynamic calls, randomized control/stack operations, malformed/
missing/wrong-ID/duplicate/padded targets and exact capacities. Every trace
includes current image ID, checksum, decoded current string, stack, frames,
register and persistent string variables, with terminal and reset receipts.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_cross.py /tmp/hy-cross.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/cross.rs -o /tmp/hy-cross-probe
/tmp/hy-cross-probe /tmp/hy-cross.tsv > /tmp/hy-cross-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/cross.gd -- /tmp/hy-cross.tsv > /tmp/hy-cross-godot.log 2>&1
grep -E '^(CROSS|HY_CROSS_ORACLE=)' /tmp/hy-cross-godot.log > /tmp/hy-cross-old.log
cmp /tmp/hy-cross-native.log /tmp/hy-cross-old.log
```

## Executable cross-image TEXT with exact authored digest ownership

The explicit resolver now returns one immutable image-and-digest association.
The digest contract remains host-owned: the host computes the SHA-256 of
those exact bytes (not an ID, header checksum or reconstructed image).
The VM validates the SR01 image and requested ID itself. For a real external
target in hosted TEXT mode, missing digest is an explicit pre-consumption
refusal, never an invented unresolved-call result or reused caller digest.
Missing/malformed/wrong-ID/missing-name targets retain counted unresolved
CALL semantics. Analysis sessions remain unhosted even if a digest is
available. No SHA implementation, dependency or save codec is duplicated.

On external call, the exact previously admitted image and its read digest
are retained together. The TEXT owner switches only its image identity,
not calendar, message buffer, read latch, presentation generation or click
epoch. The display template host receives the actual admitted image
as context; raw signed operands and CP932 timing still come from that
current image. Successful reveal emits the current image's exact
digest-plus-packed-script/index key once. Named return restores the retained
caller identity (including when another supplied image has the same script
ID); reset after terminating inside a callee retains that callee's identity.
Existing pending panel/reveal/click barriers forbid call or return until
released, and stale generations remain invalid after an image switch.

One new focused native test verifies exact generated hashes, root/callee/
root read identity, stale reveal refusal and analysis no-read behavior.
The generated oracle supplies SHA-256 of each raw fixture through Python
hashlib; unchanged Godot image parsing independently checks each digest.
80 multi-image programs cover nested same-ID/different-content images,
hosted/analysis, novel/ordinary, visible/hidden, seeded read ledgers,
ordinary return and terminate-in-callee reset. Every receipt compares
current digest (hosted only), script ID/checksum, exact ledger bits, stack,
PC, calendar, text buffer, speed, visibility, barriers and click epoch.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_cross_text.py /tmp/hy-cross-text.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/cross_text.rs -o /tmp/hy-cross-text-probe
/tmp/hy-cross-text-probe /tmp/hy-cross-text.tsv > /tmp/hy-cross-text-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/cross_text.gd -- /tmp/hy-cross-text.tsv > /tmp/hy-cross-text-godot.log 2>&1
grep -E '^(CROSS_TEXT|HY_CROSS_TEXT_ORACLE=)' /tmp/hy-cross-text-godot.log > /tmp/hy-cross-text-old.log
cmp /tmp/hy-cross-text-native.log /tmp/hy-cross-text-old.log
```

This is a generated source-state and identity witness, not concrete game
archive resolution, storage persistence, physical text rendering or timing
acceptance.

## Executable authored four-slot choice barrier

Opcode 0x78 actually consumes four signed stack operands in the source order
(c3 through c0), resolves the current image's decoded/interpolated labels,
and publishes a single authored wait with the script ID, source PC, exact
raw operands, four labels and enabled-slot projection. Slot zero is always
enabled (even empty); the other three require nonempty labels. Navigation
skips disabled rows, does not wrap and retains the current index at the end.
The VM cannot advance until an enabled slot is consumed. It pushes only
that source slot index; the return register changes only when the script
later executes its own register opcode.

The query is a logical VM barrier, not proof of physical presentation.
The host consumes the current epoch once; invalid/disabled/duplicate/
stale receipts fail without writes. Execution reset clears the choice
without reusing an epoch, and exhaustion explicitly refuses before
consuming operands. This adds no synthetic choice, UI, click or auto-driver.

Two new native tests cover signed indices, interpolation, empty/disabled
slots, navigation, input consumption, retained return register, underflow,
full-stack pop-before-push and reset epoch. Generated old/new differential
uses the unchanged predecessor's authored choice wait, actual submit_choice
and consumption signal. 98 programs compare every intermediate stack/frame/
PC/register, wait site/epoch/operands/labels/mask, 24 navigation cases for
each wait, blocked step, invalid/disabled attempts, valid and duplicate
receipts, terminal and reset. Stale epoch refusal is a native boundary
test, not a claim the predecessor's low-level submit_choice took an epoch.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_choice.py /tmp/hy-choice.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/choice.rs -o /tmp/hy-choice-probe
/tmp/hy-choice-probe /tmp/hy-choice.tsv > /tmp/hy-choice-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/choice.gd -- /tmp/hy-choice.tsv > /tmp/hy-choice-godot.log 2>&1
grep -E '^(CHOICE|HY_CHOICE_ORACLE=)' /tmp/hy-choice-godot.log > /tmp/hy-choice-old.log
cmp /tmp/hy-choice-native.log /tmp/hy-choice-old.log
```

No commercial original, physical control or rendered choice acceptance is
claimed.

## Executable authored timer and ordinary 30-Hz delivery

Opcode 0x48 pops the signed authored milliseconds and charges the existing
calendar once before timer admission, including zero, negative, skipped
or capped calendar cases. Analysis mode retains the source nonnegative
millisecond wait and signed `tick_wait` subtraction; no real wall clock
is read. Hosted mode admits exactly `max(1, (ms * 30) / 1000)` ticks
with signed64 wrapping multiplication and truncating division.
This is distinct from the calendar's native signed32 millisecond accounting.

The hosted ordinary timer delivery ports the predecessor's
`_advance_script_pause` TIMER and RELEASED phases: accumulate delta * 30,
floor with the same epsilon, retain fraction, decrement ticks, and update
the remaining milliseconds by the same ceiling expression. Zero ticks
still accumulate fraction but do not unlock, even on Skip. Zero remaining
ticks/milliseconds are blocked; a later positive delivery crossing below
zero or Skip releases, but does not dispatch. A separate subsequent positive
delivery permits resume. The next wait gets its own full budget. Generation
and mode validate the current receipt, reset never reuses an epoch, and
invalid negative/nonfinite/out-of-range hosted deltas refuse without mutation.
No automatic dispatch, rendering, modal/Skip policy or physical FPS is claimed.

Two focused native tests reproduce the 999 ms + 1 ms zero/unlock/resume
boundary, next timer full budget, stale/invalid deliveries, signed analysis
time, underflow, calendar charge and reset. The differential runs 96
generated programs against both unchanged SR01 VM and the real old
KogadoHyMainPlayer ordinary timer-delivery method in a detached headless
player (no game boot, audio or graphics). Signed64 endpoints, calendar
cap, zero/negative waits, normal/skip deliveries and mixed 120/60/30-Hz
fractions are compared after each executed/blocked step, tick, release,
resume, terminal and reset. Host skips are explicit test inputs, not
a claim of the user's physical input routing.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_timer.py /tmp/hy-timer.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/timer.rs -o /tmp/hy-timer-probe
/tmp/hy-timer-probe /tmp/hy-timer.tsv > /tmp/hy-timer-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/timer.gd -- /tmp/hy-timer.tsv > /tmp/hy-timer-godot.log 2>&1
grep -E '^(TIMER|HY_TIMER_ORACLE=)' /tmp/hy-timer-godot.log > /tmp/hy-timer-old.log
cmp /tmp/hy-timer-native.log /tmp/hy-timer-old.log
```

Generated VM/host logical state equality only; no commercial title,
physical timing, restored save wait, stage or pose animation claim.

## Executable dialogue visibility, novel mode and positioned rows

Opcodes 0x43/0x44 change authored message visibility only on a real state
change. Ordinary and analysis visibility changes publish a separate
logical dispatch yield; the host releases that generation before the
next instruction. This represents the predecessor's ordinary batch exit,
not a click and not physical presentation. Hosted Novel show/hide instead
enters the source five-step panel progression: one step per nonzero 30-Hz
delivery, regardless of batched ticks, then a separated release and next
positive-delivery resume. Eligible Skip releases but never dispatches
on the same delivery.

0x46 consumes the boolean mode and changes it only when different, clears
the message buffer, and resets transient mode confirm. A visible hosted
mode switch takes the same source five steps, including protected
manual confirm (dispatch override prevents the cut), explicit Skip/confirm
cut receipt, and separate released-delivery resume. A hidden hosted
switch still yields on the next positive delivery without inventing a
fade. Analysis changes the state without hosted motion. The host can
observe these authored states; no panel raster, calendar animation,
input policy or actual renderer side effect is synthesized.

0x47 pops row then column, admits only x=0..25/y=0..15, counts Unicode
ASCII/halfwidth as one CP932 cell and other characters as two, clears
backward/overlapping rows and fills the requested row with fullwidth
spaces exactly as the predecessor. Invalid coordinates change nothing.
The shared ordinary 30-Hz accumulator is reused by timer and these
presentation phases. Existing TEXT pending-panel and reveal receipts
remain separate. All logical presentation receipts are generation-scoped;
stale, wrong-phase and nonfinite/negative deliveries refuse.

Three new native tests cover ordinary redundant visibility and nonzero
Novel deliveries, mode confirmation/override/cut, and positioned CP932
rows. The 128-program generated differential runs unchanged SR01 VM and
actual old KogadoHyMainPlayer pause and confirm methods in a detached
headless player, across hosted/analysis, visible/hidden, novel/ordinary,
Skip, confirm, override and raw generated CP932 text. It compares actual
phase, active-phase ticks, transient confirm, visibility, mode, message
buffer, authored calendar, read latch, blocked step/release/resume and
reset. Ordinary visibility yields compare the state before the next
dispatch, not a fictitious old input receipt. Inactive prior pause ticks
are intentionally not a presentation metric.

```sh
python3 -B native/runtime2/hy/source_oracle/generate_presentation.py /tmp/hy-presentation.tsv
rustc +1.101.0 --edition 2024 native/runtime2/hy/source_oracle/presentation.rs -o /tmp/hy-presentation-probe
/tmp/hy-presentation-probe /tmp/hy-presentation.tsv > /tmp/hy-presentation-native.log
godot --headless --editor --path . --import
godot --headless --path . --script native/runtime2/hy/source_oracle/presentation.gd -- /tmp/hy-presentation.tsv > /tmp/hy-presentation-godot.log 2>&1
grep -E '^(PRESENT|HY_PRESENT_ORACLE=)' /tmp/hy-presentation-godot.log > /tmp/hy-presentation-old.log
cmp /tmp/hy-presentation-native.log /tmp/hy-presentation-old.log
```

Generated logical host/state evidence only, not physical frame timing,
commercial game startup, audio or panel rendering acceptance.
