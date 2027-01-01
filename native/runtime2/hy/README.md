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
VM. Stack/call/jump dispatch, source acquisition, execution/reset and save
checkpoint handling are not implemented here. Tests use only generated
SR01 fixtures from the public architecture/calendar test contracts and
additional malformed bounds/limit controls; no original game material.
