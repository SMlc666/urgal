# Hosted engine boundary

The app scene supplies adapter factories in `engines/builtin_launcher.gd`.
A launcher selects an adapter through registry detection, resolves patch
manifests for its declared patch target, and binds fresh core services.
`UrgalEngine.start_hosted` is the shared launch transaction. It rejects an
already mounted engine or a detached/retiring mount tree before configuration
or core boot, then calls the adapter's installation validation, patch
configuration, boot and player attachment. A successful launch must supply
the actual live player beneath that mount, not merely detect or mount files.
Adapters own input, clock/VM scheduling, optional mobile presentation and
cleanup. Hy's standalone player and hosted adapter present the same already
booted core through one presentation path; the launcher does not remount it.

A candidate can load resources before a session is replaced. On a real
startup or save-handoff failure the old session remains active. Stopping
retires its input and makes its player invisible immediately, then defers
destruction. A deferred exit is bound to the originating engine instance and
cannot stop a newer one.

The launcher commits one session, not separate mutable pointers for the
player, VFS, clock, input, saves, compositor and filter. The current session
also owns its compatibility compositor: each staged core receives a separate
hidden one, so a failed boot cannot change the outgoing session's geometry
or layers. Retirement detaches only that session's compositor even if an
old player callback immediately launches a successor. The idle placeholder
is independent and never bound to a game core. Inspect the other services
only after a successful boot; they are null while idle. The empty patch
list and full bypass filter status remain available without creating an
idle filter node. A failed candidate never borrows the current session's
filter.

An explicit stop unpublishes the outgoing session before its callbacks run;
a successor started by such a callback owns its own display. In contrast, a
synchronous reentry into an already-running boot returns `ERR_BUSY` without
starting a third game. A tick result or shutdown diagnostic applies only to
its producing session. Removing the launcher from the scene tree releases its
player and native resources; reattaching it permits a fresh boot.

Launcher save namespaces include the engine, title and normalized installation
root; Android uses the persisted tree identity instead of an internal read
path. Existing shared legacy directories are left unchanged. They cannot
be attributed to one installation, so no records are automatically imported.
A desktop move or a different Android tree selection creates a new namespace.


## Authored presentation only

Title/confirmation, MenuWin, Backlog, Configuration, Save/Load, Musicu,
Song Select, Album, Map and Jukebox require the original component forms.
Incomplete resource sets no longer acquire substitute hit rectangles.
An absent optional Save/Load rail stays absent instead of being fabricated;
valid authored arrows and rows remain usable. Unsupported entries keep
their current screen and report the missing form/resource. Explicitly
generated DFM fixtures live in `tests/kogado_hy` and are not release resources.

Siglus native CPU frames and Godot Render IR are distinct presentation paths.
A dirty IR frame must normalize and present or fail, even if the producer
also marks its CPU buffer dirty. The scalar reference renderer belongs to
the comparison harness only. Audio telemetry distinguishes frames accepted
into the software mixer queue from frames consumed; neither is a physical
speaker measurement.


## Shared PCM presentation

`UrgalPcmGeneratorSink` is the common main-thread Godot generator
boundary, not an engine or a decoder. Each actual fresh playback has an
independent lease, physical free/buffered capacity, atomic packet writes,
accepted frame count and monotonic consumed software-mixer frame count.
Zero accepted frames means backpressure; a retired lease is refused. A
producer selecting a partial prefix must retain its remainder independently.
The common conversion functions implement PCM16LE mono/stereo and sanitized
float32 stereo; audio formats and native sample positions stay with the
producing engine. Neither accepted nor consumed counts claim speaker time.

- `UrgalNativeAudioHost` (Ethornell and the existing Siglus alias) owns
  native F32 pulls, underrun count and peak/RMS; the sink replaces its former
  duplicated generator/ring/count/format implementation. An unrelated
  player cannot stop or retire the current transport.
- The Entis MEI sink obtains the same factory and ring lease and accepted
  count for its actual detached primed playback. Native codec packing,
  transport epoch, authored loop/seek phase, refill watermarks, pause and
  explicit playback owner remain Entis responsibilities. Its separately
  built standalone player stages exactly the shared source file.
- Hy's ordinary video PCM path uses the same generator and signed PCM
  conversion, admits an explicit prefix, and retires its actual playback
  lease at stop. Rhythm/voice/SE and the authored sample clock are unchanged.

`test_urgal_pcm_generator_sink.gd` uses real Godot playbacks and normal Hy
and native-host calls to detect stale ownership, incomplete PCM, partial
backpressure or wrong accepted counts. The existing Siglus native PCM
mixer test and Entis real-mixer seek/loop/starvation/native-pack tests
remain independent regressions. This is generated, asset-free behavior;
commercial original/audio-device parity is not implied.


The SR-specific save codec, original layout and ending timeline live in
`engines/kogado_hy/profiles`. Save formats and the `HySaveFormat`,
`HyOriginalLayout` and `HyEndingTimeline` script-class names remain
unchanged; only their ownership and source paths changed.
