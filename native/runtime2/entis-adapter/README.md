# Entis native core groundwork (#927 P4)

This standalone, dependency-free Rust crate ports the current Entis CSX image
admission contract at Urgal `fd9e1f030dd5c5da1c039ee32e2a0d0ee1a9b2ac`,
`apps/entis/godot_port/scripts/csx_bytecode.gd` (_index_only_). It has no
Godot, renderer, archive/media decoding, platform access, or host calls.
A future native VM must execute only the admitted immutable image, borrowing
the verified instruction boundaries and conststr reference list from the
same byte slice. The separate code-container slice below qualifies function/prologue admission;
epilogues remain inactive and runtime stepping is a later stage. No VM, gameplay or original parity is claimed.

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

## Code container admission

`admit_code` borrows the full immutable CSX source and admits only header,
declared section spans, ordered function records, constant-string table,
image validation, and function/prologue entry boundaries. It follows the
first image/conststr and unique function-section behavior of the current
legacy loader, including ignored valid trailing bytes/function-section
tail, fixed limits and literal unresolved function-name reference
placeholders. Epilogues are exposed as **unvalidated** addresses, because
legacy load_csx does not check or execute them. No function lookup map or
case-folding semantics is invented. Valid UTF-16 (including BOM and
embedded NUL termination) is qualified; malformed surrogates that the
legacy runtime cannot represent as a normal Rust String are refused
explicitly and are outside the accepted parity scope.

The code-only API leaves global/data storage content unadmitted even if
malformed, preserving its original narrowly defined contract. The separate
pure-storage program admission path below qualifies initialization; neither
path is full VM execution. Other opaque sections remain opaque.

Five new Rust integration groups include the existing hosted main/prologue
fixture and generated constant table, plus precise source errors and
metadata boundaries. The optional test-only source differential directly
executes unchanged legacy `CsxVM.load_csx` with no global/data storage on
240 generated full CSX files and compares section spans, ordered functions,
prologues, raw epilogues, constant strings, instruction boundaries and error
strings. It copies only tracked public source and existing CP932/staging
dependencies to a temporary project; no game files or save data.

```sh
cargo +1.101.0 test --locked --offline --all-targets
python3 -B tests/container_oracle/run.py
```

Local proof: 240/240 exact (30 accepted, 210 rejected) with Godot 4.8 and
Rust 1.101.0. The earlier 8,206-case image differential remains separate.
Unsupported malformed UTF-16 and storage objects are separately tested as
explicitly unadmitted, not counted in the full legacy differential.

## Pure global/data storage initialization

`admit_program` admits code and parses every global/data descriptor in
physical section order, before image/function/prologue checks just as the
legacy index does. The earlier `admit_code` API deliberately remains
storage-blind. Descriptors preserve repeat sections, high-bit single-value
markers, unresolved string reference placeholders and ignored section tails.

Pure initialized values retain scalar types (including unsigned stored DWORD
as legacy positive i64 and exact f64 bits), nested arrays, null references,
empty hashes, ordered group tags, and the exact Point/Size/Rect/Time/SpriteParam
defaults and field order. Constructor-free custom instances are empty as in
legacy. Global/data slot lists retain duplicates; exact name lookup borrows
the last original slot instead of creating a separate cloned value. Group
duplicate tags replace the first ordered entry. Object mutation/aliasing
during execution isn't qualified yet.

Host-backed classes and classes with an exact declared script constructor are
explicitly refused with scope/class identity; no constructor is executed or
fake host object substituted. Recursion deeper than the native bounded domain
(256 descriptor levels) and malformed UTF-16 are explicit unqualified
inputs, not claimed legacy behavior. Initialization is pure and does not
expose a partially accepted executable state.

```sh
cargo +1.101.0 test --locked --offline --all-targets
python3 -B tests/container_oracle/run.py --storage
```

The existing actual legacy load_csx test harness is reused for a separate
100-case generated storage corpus. Local Rust 1.101/Godot 4.8 proof:
100/100 exact (67 accepted, 33 rejected), comparing typed initialized
slot/order/name-lookup values and exact legacy parse diagnostics. Unsupported
host/script/depth cases are covered by explicit negative Rust tests, not
counted in the parity corpus. Five storage test groups plus prior 11 pass;
no commercial data, media, renderer or new production Godot glue.
