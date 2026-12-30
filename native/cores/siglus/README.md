# Siglus-family Rust core

The Urgal production DLL/shared object drives the upstream Siglus, RealLive, and
AVG32 VMs. UK2 is still detected as a format, but refused as unsupported: no
placeholder frames or synthetic player audio are produced.

## Build from the pinned upstream source

Fetch the reviewed public submodule at its checked-in gitlink (from the Urgal
repository root). CI uses the same revision with a source-only sparse checkout.

    git submodule update --init third_party/siglus_rs
    cargo build --locked --release --lib --manifest-path native/cores/siglus/Cargo.toml
    cargo test --locked --release --lib --manifest-path native/cores/siglus/Cargo.toml

The fork keeps device audio and the bundled window icon enabled for standalone
desktop players, but neither feature is selected for this embedded core.
Fixture modules
require unit-test compilation or the opt-in test-fixtures feature. Build
siglus_fixture_gen with that feature and siglus_wgpu_oracle with wgpu-oracle
in a separate Cargo target directory from the production library.

An explicitly selected `configured-only-resources` build uses only the normal
supplied Scene/Gameexe and E-mote resource configuration, as read through the
existing game provider. It accepts ordinary unkeyed or plaintext supported
data, rejects declared keyed data without valid supplied configuration, and
does not try automatic resource recovery or environment overrides. The default
build is unchanged. This mode does not make a protected title compatible;
a legitimate compatible installation and any necessary explicitly supplied
configuration are still required.

    cargo test --locked --manifest-path native/cores/siglus/Cargo.toml --features configured-only-resources --lib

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
  Siglus `AUDIO_ACTIVE` is mixer work, not script CHECK/WAIT or proof of
  audible output. The same native owners remain alive for their actual
  queued commands and fade tails even after the VM's logical deadline.
  Prepared BGM and PCM voices start silent, including while unrelated SE
  audio is being pulled; explicit RESUME restores their script gain.
  Completed BGM/PCM/SE/KOE pause or retirement needs no further PCM.
- Host VFS instances route game and overlay reads through the game capability,
  and save reads/writes through the distinct @save namespace. Supported
  callbacks stream range reads/seeks; the whole-file operation is separately
  bounded. Native MPEG program-stream playback and preview use the optional
  owner-opened, seekable regular-resource capability. Header, audio and video
  probes and decoder-worker seeks retain that same descriptor, with independent
  logical cursors. Legacy/non-detaching providers refuse MPEG explicitly;
  native WMV/AVI, native-only OVK/OWP path readers, and multi-file save slot
  swaps remain unsupported rather than reopening undeclared disk paths.
  Scoped OMV video/preview also reuses the detached resource when available.
  Embedded Vorbis in an ordinary hosted GLOBAL.MOV uses the same resource and
  indexed video lifetime, with an independently seekable incremental decoder
  and verified audio EOS. Legacy scoped OMV remains video-only; standalone
  and native OBJECT movie embedded-audio behavior is deliberately unchanged.
  These restrictions do not change the standalone native players. No authored
  commercial media or audio device output is covered by the generated acceptance
  fixtures.
