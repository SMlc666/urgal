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
