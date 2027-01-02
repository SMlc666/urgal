# Direct Ethornell embedded spike (Urgal 2.0 P2)

Compilation and generated tests run in `public-native2-ethornell-upstream`.
The standalone Cargo.lock is resolved and retained. This crate remains
excluded from the root workspace members (`native/runtime2/Cargo.toml`), while
root `Cargo.toml` / `Cargo.lock` optionally depend on it via feature
`ethornell-upstream`. The only
engine dependency is public clean upstream `xmoezzz/ethornell-rs` pinned to
`1bb067313b1d9b2460221fac26c205f69b6ee948`, feature `embedded`.
No legacy render-plan translator, renderer fork, assets or Godot.

`EthornellSession::open` accepts an explicit upstream config/storage and
the caller-owned device/queue/target size/format (same wgpu30.0.1 type as P1).
The host drives the absolute nanosecond clock and normalized input; no second
P1 scene clock is advanced. Stage size comes from `logical_size`, and the
platform should map letterboxing to logical coordinates before input. Pause,
close, and request completion retain upstream semantics. A rendered frame is
encoded directly by the upstream renderer into a single-sample view and
submitted by the caller, not translated to a host IR. The wrapper rejects
unexpected CPU frame output. Upstream retains an embedded CPU presenter
internally for PCM/coordinate semantics, not for final GPU readback.
The upstream renderer makes queue uploads/flushes itself; caller ownership
does not mean absolutely no internal queue operation.

PCM is drained as stereo pairs of f32 at 48 kHz. A later host writes them to
the P1 playback ring with bounded capacity, backpressure and explicit
underflow/overflow accounting. This spike does not open a playback device.
Host events are passed unchanged; kind 2 requires explicit int completion,
kind 5 requires the corresponding typed JSON dialog; unknown/stale IDs
must fail and no dialog is answered automatically.

`ResourceFiles` lists normalized resource entries and opens seekable
`ArchiveSource` objects. `UserStore` has exclusive live-session access;
a real host overrides `try_persist` for save IO failure propagation,
rather than relying on the infallible default. A future filesystem/SAF
bridge is not implemented here. Explicit font bytes/paths and required CJK
coverage remain platform obligations. Flash, desktop/audio-device features,
actual title behavior, mobile GPU lifecycle and presentation are **not**
qualified.

The upstream `crates/ethornell-vm/tests/embedded.rs` has official independent
session/save/clock/PCM and GPU-owner tests. First run those unchanged on the exact
clean commit, using its checked-in lockfile, with a configured wgpu backend and
CJK font:

```sh
cargo +1.101.0 test --locked -p ethornell-vm --no-default-features --features embedded --test embedded
```

The adapter integration test reuses the same upstream generated ARC20/7-byte
bootstrap and in-memory save providers (MPL-2.0 attribution), and drives
caller-owned actual GPU submission, PCM counts, save creation, pause/input,
stale requests and closure. No commercial resources or sound output. Its
GPU check is command completion, not pixel parity or physical device evidence.
The standalone lock was generated with Rust 1.101.0 and resolves 237
dependencies (238 packages including this crate). Online and offline locked
metadata agree; offline locked feature trees resolve for Linux x86_64,
Android aarch64 and Windows x86_64 MSVC. The only Git packages are the VM
and its MPEG2 video-only dependency from the same exact upstream revision.
The selected VM feature is embedded only, without optional Flash/Ruffle,
device audio or platform networking. The upstream workspace lock may still
resolve optional dependencies for other members. This spike is not admitted
to production or CI before an actual upstream/adapter compile; do not count
lock/metadata or manifest/syntax checks as real renderer acceptance.

## Public generated fixture gate

After installing the P1 signed Mesa/compiler packages and
`fonts-noto-cjk fontconfig`, invoke the standalone gate from `native/runtime2`:

```sh
python3 -B ethornell-adapter/ci_gate.py
```

The gate performs a fresh detached checkout of the exact clean public commit,
verifies the immutable upstream lock and official fixture hashes, and runs
the two stock embedded tests without altering them. Each invocation requires
one exact selected test, zero ignored/failed tests and a passing summary.
It then builds/runs this adapter's own locked generated fixture, additionally
requiring actual Vulkan CPU/llvmpipe adapter metadata; the official test uses
its own unmodified default backend selection. Neither a skipped test nor a
zero-test exit status qualifies. No game files, secrets, cache acceptance
receipts or Godot runtime are used. A larger upstream workspace dependency
resolution (including optional Git dependencies such as Ruffle) can still
fail; the gate must report failure, not silently switch source or lock.
This is a candidate gate, not evidence of completed compilation.
