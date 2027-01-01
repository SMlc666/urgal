# Presentation target epoch spike (#927 P3 preparation)

`../src/target_gate.rs` tests owner-local lease admission and retirement.
This isn't a Flutter integration, Android surface implementation, GPU-drain
implementation, or a renderer. It is compiled into the CLI and Cargo unit tests, without adding dependencies.
The existing three-frame GPU smoke retires and replaces an offscreen texture,
rejects stale epoch operations and suspended draw, and keeps exact pixel
validation. This is not external surface or GPU-drain acceptance.

Epochs must be generated once per new native target, with no wrap/reuse. A
cleanup event raises a watermark even before a matching attach arrives. Attach
does not replace a live target implicitly; ownership remains with the caller
if it is refused. Resize/draw must match the active epoch; draw also requires
the exact current nonzero extent. On retire, the owner takes the target and must
stop submission, drain outstanding target work and destroy it before sending
cleanup acknowledgment to the platform. No acknowledgment is implied by the
gate itself. The gate cannot enforce contracts on GPU aliases or external
submission threads.

Run without any external crates:

```sh
source_file=native/runtime2/src/target_gate.rs
rustfmt +1.101.0 --edition 2024 --check "$source_file"
rustc +1.101.0 --edition 2024 --test "$source_file" -o "$RUNNER_TEMP/target-gate-tests"
"$RUNNER_TEMP/target-gate-tests"
rustdoc +1.101.0 --edition 2024 --test --crate-name target_gate "$source_file"
```

The tests cover reordering/stale events, rejected resource ownership, exact
extent/zero-size suspension, epoch exhaustion, and drop counts. The compile-fail
doctest checks that the gate cannot be sent across threads.
