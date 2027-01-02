# Dynamic core module lifetime

A loaded core and a running game are not the same resource. Instance destruction
releases the game, not its module. The Godot host stops the audio pump before
destroy; each framebuffer and render-IR method copies the borrowed data and
releases its view before returning. A native caller that uses off-thread audio
must stop and join those calls and release outstanding views before destroy.
Host callbacks borrow the instance's host context, not a process-global pointer.

The V1 entrypoint returns a raw pointer to a static API table; its strings and
function pointers are also module-owned. A host can retain that table when no
instance exists, for example to inspect capabilities or start a second game.
A loader cannot count such borrows by counting game instances or C++ load
results. V1 also has no module shutdown operation. One concrete lifetime
outside the game instance is Siglus's thread-local diagnostic CString in
[native/cores/siglus/src/lib.rs](../../native/cores/siglus/src/lib.rs): copying
its text promptly does not destroy the caller thread's TLS. Some platform
loaders defer unmapping under some TLS implementations, but V1 does not rely
on that across platforms.

The loader therefore keeps validated, published V1 modules resident. It caps
direct module admission at 16 normalized keys, counting in-flight reservations
as well as published entries. The same key still hits the cache at capacity;
it never evicts a module that may have outstanding borrows. Invalid or
unpublished candidates are closed and surrender their reservation. Distinct
aliases not normalized to the same key may consume separate slots, even if
the OS opens the same module. The cap is a count of our direct OS loader
references held by the installed loader, not a byte limit or a limit on
transitive libraries. Hot replacement of a loader image or core module is
not part of the V1 lifecycle; restart Urgal before loading another distinct
core at capacity.

A future unloadable ABI needs an explicit ownership and module retirement
contract for all table/instance/view and callback users, plus module-thread
and TLS quiescence the core can guarantee. Do not unload the native library
on instance destroy as a substitute.

## Core search directories

Siglus and Ethornell use one host loader with an ordered `PackedStringArray`
of physical library directories. Commas and whitespace are path characters
rather than separators; Windows probes and loads the same UTF-8 path. The
native binding validates the entire list before loading a module (64 entries,
32 KiB per entry, 256 KiB total; no empty entry). Normal packaged Android
linker fallback and explicit library paths retain their existing behavior.

The old CSV binding still supports an older native extension where the
serialization preserves every path. New code refuses a lossy CSV fallback
or a retry after a typed rejection.

## Read-only provider sessions

The explicit native host entry `create_instance_with_read_provider` takes an
already-authorized, owner-thread `RefCounted` provider. This is a Layer 1
read-side contract, not a picker or an Android SAF enable switch. Physical
`create_instance` remains the ordinary launcher entry and does not accept a
`content://` root. A provider cannot be replaced in a running instance or
mixed with a physical overlay. The reserved `@save` namespace continues to
use the host's existing physical save root and atomic write path.

The host passes a validated relative path to one of three provider methods:

- `vfs_stat(path)` returns `[kind, size_bytes, mtime_unix_ms, overlay]` as
  integers. Kinds are file (1) and directory (2). A directory reports size 0;
  overlay is 0 or 1. A provider resource is always read-only.
- `vfs_read_dir(path)` returns a flat Array of (integer kind, String child
  name) pairs. An empty Array is a successfully read empty directory.
  The host bounds entry count and UTF-8 copy size before handing names to
  the core; it never opens a path returned by the provider.
- `vfs_open(path)` returns a fresh, seekable read-only `FileAccess`.
  The provider transfers the lease without retaining or reusing that object.

Any method can instead return an exact symbolic status String: `ENOENT`,
`ENOTDIR`, `EISDIR`, `EACCES`, `EMFILE`, or `EIO`. The host maps these to
the platform's C ABI errors; a malformed return maps to `EIO`, never
absence or an empty directory. Access errors do not fall back to local game
data. There are at most 256 open streams in a provider session.

Create, calls, destruction, and final release of the host belong to the
scene owner thread. Foreign-thread VFS calls touching that session fail
without invoking the provider; a foreign close request cannot release a
lease. Provider callbacks may not re-enter the active native core, including
its optional input observer.
Refused native lookups do not invalidate the owner's existing render
snapshot, and foreign threads cannot read owner-only native metadata.
Core destruction runs before the host releases leftover descriptors
and the provider object, including after a partial failed create. The ABI
table and all its handles remain scoped to the host instance.

The asset-free desktop tests use a generated provider, real Godot
`FileAccess`, and a loaded native fixture core. A production Android
integration still needs its own provider/grant checks, distinct failure and
empty-directory handling, a validated seekable descriptor, and generated
on-platform acceptance before the launcher enables `content://`.


## Optional host messages

An engine need not implement a message UI in its own renderer. A resident
core may export the independent `urgal_core_get_host_interaction_api(1)`
table from that same module; older V1 and input-observation tails retain
their layouts. The ordinary scene host explicitly enables it before its
first native step. Missing/invalid optional tables do not prevent loading a
legacy core, and an unnegotiated message still fails explicitly. A valid
pending view is bounded UTF-8 plus an instance-owned request ID and
generation; the native bridge copies it immediately. A pending frame's
clock/input do not advance, and only an explicit visible choice for the
current HostedSession may complete its continuation. Destroying the session
discards the unanswered request, never invents a response. No prompt text
is logged or serialized into a comparison or diagnostic artifact.

The current Ethornell implementation covers BP 0x78 Yes/No (the actual
confirmation opcode, not an incidental preceding native call), BP 0x79
acknowledgement and source-confirmed UserB0:80/81/82 (acknowledgement,
Yes/No, or typed OK/Cancel). Native default-button flags set focus only,
never an answer. The real authored bridge exercises both choices/defaults
and stale/cross-thread/borrowed-view refusals for these forms. The ordinary
launcher fixture verifies actual Viewport clicks, pre-held activation
release, exact frame and clock pause, owner replacement and save branches;
the existing graphical gate additionally requires full resident GPU RGBA
and zero CPU submission for both response branches. File-retry and
structured input/selection/date/segmented/modeless dialogs remain distinct
unsupported capabilities; they must not be silently mapped to Yes/No.
