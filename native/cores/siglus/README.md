# Siglus-family Rust core

The Urgal production DLL/shared object drives the upstream Siglus, RealLive, and
AVG32 VMs. UK2 is still detected as a format, but refused as unsupported: no
placeholder frames or synthetic player audio are produced.

## Build from the pinned upstream source

Fetch the declared public submodule at its checked-in gitlink, then apply the
reviewed Urgal overlay once (from the Urgal repository root):

    git submodule update --init third_party/siglus_rs
    git -C third_party/siglus_rs apply --check "$PWD/native/cores/siglus/patches/d9454dc-source.patch"
    git -C third_party/siglus_rs apply "$PWD/native/cores/siglus/patches/d9454dc-source.patch"
    cargo build --locked --release --lib --manifest-path native/cores/siglus/Cargo.toml
    cargo test --locked --release --lib --manifest-path native/cores/siglus/Cargo.toml

The overlay is based on public Siglus revision
d9454dc6f58e1ca821a1e7fa64b01571147a704a. It keeps device audio available for
the standalone players but disables it for this embedded core. Fixture modules
require unit-test compilation or the opt-in test-fixtures feature. Build
siglus_fixture_gen with that feature and siglus_wgpu_oracle with wgpu-oracle
in a separate Cargo target directory from the production library.

## Host boundary

- VM input, stepping and leases are owner-thread operations. The audio pull has
  access only to a distinct, synchronized upstream PCM renderer. It must be
  stopped and drained before destruction.
- Frame/IR storage is immutable through the matching release, including across
  later steps. Textures belong to an active IR lease. The returned generation
  is an opaque lease token; use the step result frame index for timing.
- On the owner's thread, the last error is a snapshot until the next
  last-error call on that thread.
- Siglus uses native script-driven upstream PCM. AVG32 and RealLive explicitly
  return silence until their upstream mixers are exposed to the host.
- Host VFS instances route game and overlay reads through the game capability,
  and save reads/writes through the distinct @save namespace. Supported
  callbacks stream range reads/seeks; the whole-file operation is separately
  bounded. Native movie streaming, native-only OVK/OWP path readers, and
  multi-file save slot swaps are explicitly unsupported in this VFS mode
  rather than falling back to undeclared disk paths. These restrictions do not
  change the standalone native players. No authored commercial media or audio
  device output is covered by the generated acceptance fixtures.
