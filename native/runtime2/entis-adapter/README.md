# Entis native core groundwork (#927 P4)

This standalone, dependency-free Rust crate ports the current Entis CSX image
admission contract at Urgal `fd9e1f030dd5c5da1c039ee32e2a0d0ee1a9b2ac`,
`apps/entis/godot_port/scripts/csx_bytecode.gd` (_index_only_). It has no
Godot, renderer, archive/media decoding, platform access, or host calls.
A future native VM must execute only the admitted immutable image, borrowing
the verified instruction boundaries and conststr reference list from the
same byte slice. Function/prologue/epilogue admission and runtime stepping
are separate next stages. No VM, gameplay or original parity is claimed.

The slice covers all 15 opcode operand layouts, all seven immediate types,
strings/constants, exception/relative branch targets, and authored bounds:
64 MiB image, 10M instructions, 10K instruction batches, 65,536 UTF-16 units
and 4,096 arguments. It preserves validation order, source truncation/error
precedence, and the source's signed PackedInt32Array branch-target receipt.
It checks UTF-16 spans without materializing text, just like the legacy index
lane, leaving the later typed string resolver to enforce its own contract.
The error enum is typed; localized text belongs to the presentation layer.

Run the normal native tests without downloading any crates:

```sh
cd native/runtime2/entis-adapter
cargo +1.101.0 test --locked --offline --all-targets
cargo +1.101.0 fmt --all -- --check
```

Six integration test groups adapt the existing generated
`apps/entis/godot_port/tests/vm_safety_smoke.gd` fixtures (33 fixed forms and
truncations, Japanese UTF-16/f64, conststr references, batch crossing, branch
into operand), plus variable forms, limits and error ordering. An optional
test-only source differential compares the exact unchanged old parser and
new Rust code on the same bounded deterministic 8,206 vectors, including
5,000 random short inputs, without loading a game:

```sh
python3 -B tests/oracle/run.py
```

Requires an existing Godot executable (override with GODOT) and Rust 1.101.0.
The differential rejects changed legacy source, incomplete or duplicate
receipts, and any mismatch in valid instruction boundaries/conststr order
or invalid localized diagnostic. It is not production Godot glue and is not
yet admitted to the shared CI job. Local Godot 4.8/Rust 1.101.0 observed
8,206/8,206 exact, 155 valid and 8,051 rejected; initial four overflow
diagnostic differences corrected and retained in native tests. This is
migration of the existing project semantics, not stock runtime equivalence.
