# Common Rust core host boundary

The engine-independent V1 ABI types match `native/include/urgal_core_api.h`
and `native/include/urgal_vfs_api.h`. Siglus and later native Rust cores share
this crate without linking any other VM, renderer or audio implementation.
The existing C ABI layout and dynamic export belong to the host/engine
boundary; engine-specific observation tails stay in each engine adapter.

`UrgalVfsClient` accepts only a valid, sufficiently sized V1 callback table
whose owner context outlives it. It checks the creator thread before invoking
any callback. Its owner-only `Read + Seek` leases close on drop and are not
`Send`; sharing the immutable client table never permits foreign-thread
provider calls. Storage adapters retain their own explicit save-root policy
(`@save`). The common layer neither obtains additional storage authority nor
falls back to the game's directory.

The optional `UrgalVfsOwnedReadApiV1` advertises real native file ownership
behind the unchanged V1 prefix. The owner opens one read-only ordinary
resource/overlay file and transfers a POSIX descriptor or Win32 handle.
`open_owned_read` validates the contract and wraps it in a standard Rust
`File`; its bounded `Read + Seek` lease is genuinely Send and does not need
the VFS table, the Godot thread or the host instance after acquisition.
POSIX path traversal is descriptor-relative without following links; Windows
verifies the opened descriptor's actual path and rejects reparse points.
A provider without a transferable native handle (including the current
Godot/SAF provider) explicitly returns unsupported, never falls back to a
different physical root or copies a whole archive. The owner VFS remains
the only interface for the reserved save namespace.

The optional save-writer tail provides an owner-only, non-Send RAII lease
on the pre-authorized save root. It accepts no alternate path and cannot
replace an existing writer. The host retains and retires an exact token
against actual OS ownership. Local POSIX directory locking and Win32 opened
directory identity are independent of engine type; this does not certify
non-participating or network-distributed writers. Older read and descriptor
prefixes are unchanged, and a required unavailable writer capability fails
explicitly.

`OwnerInstance<S, A>` provides one creator-thread-only execution state, a
separately synchronized audio state, structure-size checks, and panic
containment. Each engine retains its own VM and declares its own optional
semantics; it does not link another engine. The bounded inventory collector
rejects excess entries before retaining them, rather than silently skipping
resources.

## Native texture ownership

`PixelLease` is a read-only projection of an original immutable Arc; its
engine-specific type marker does not require an engine dependency or a
second wrapper allocation. Shared content keys and weak memo use original
allocation identity, dimensions and the projection type. They never retain
pixels after the last lease. The Siglus material/sprite registry retains its
native IDs and alias semantics but uses this one common implementation.

`RevisionTextureStore` admits source pixels with bounded size/count and
monotonic stream-local IDs/revisions. A complete snapshot validates every
owner, revision, geometry and duplicate before giving independent immutable
leases to renderer consumers. It uses the native IR cap (512 descriptors,
128 MiB normalized bytes, 16,384-pixel dimension); lower device-specific
limits remain renderer admissions. The store is creator-only and leases
may cross to the consumer, without linking an engine or rasterizing a frame.

`RenderIrLease` owns complete ABI command bytes, immutable source
allocations, and its exact generation-scoped texture descriptors. Both
Siglus and Ethornell use this same native ABI ownership, rather than
building independent raw-pointer tables. Acquiring a native Siglus IR
lease does not materialize or retain its lazy CPU fallback; only a flat
engine's already-created image is referenced by the flat texture lease.
Malformed, duplicate, zero-ID or over-budget packets are rejected in full.
