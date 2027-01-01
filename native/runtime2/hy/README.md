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
substitutions retain zero units. VM string indexing and commit-once state are
not migrated here; this is a pure calculation and has no effect on existing
Godot or native engine runtime behavior yet.

`tests/hy_calendar.rs` is a normal runtime2 Cargo integration test and can also
be run without third-party dependencies:

```sh
rustc +1.101.0 --edition 2024 --test -D warnings native/runtime2/tests/hy_calendar.rs -o "$RUNNER_TEMP/hy-calendar"
"$RUNNER_TEMP/hy-calendar"
```

Tests reproduce the valid-state generated vectors and materialized independent
text oracle from `tests/kogado_hy/test_hy_script_calendar.gd`. They use an
independent deterministic mixed-byte generator and extra endpoint controls.
They are source-fidelity witnesses, not an executable original/port VM or
save/load parity claim.
