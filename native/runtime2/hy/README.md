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
external control, text/calendar opcodes, graphics, audio, host
waits or save restore. Unsupported opcodes stop at their source PC without
pretending to execute or consuming operands. The existing calendar/text
semantics remain available on the admitted image, but this VM has not yet
connected their opcodes to a hosted session. The generated tests compare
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
