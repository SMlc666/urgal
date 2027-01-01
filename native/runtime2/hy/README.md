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

This remains a relative-only control family: no named script lookup,
external control, graphics, audio, host
waits or save restore. Unsupported opcodes stop at their source PC without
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
