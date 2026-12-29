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

### Optional immutable Render IR texture provenance

The common V1 function table and prefix keep their layout and release rules.
An interested host supplies the exact larger
`UrgalRenderIrWithProvenanceV1` output capacity. A compatible core can return
an ordered stamp for each descriptor in the **same acquired lease**. Old
cores, old callers and unstamped flat producers use the unchanged V1 path.

The shared producer issues non-recycled tokens from bounded weak references
to actual immutable allocation/projection/dimension tuples. The table never
keeps texture pixels alive, exports a native address, or identifies an
allocation by pixel hash alone. The C++ consumer checks the exact lease,
descriptor, instance and content key; a newly seen allocation still copies
and checks its actual RGBA. A proven unchanged allocation needs neither the
old byte comparison nor a copy. Conflicting aliases in the current borrow
refuse the complete frame, even if their bytes happen to be equal.

The Godot packet consumer separately qualifies reuse by native instance epoch
and allocation token, plus the existing packet source and native frame
generation. Legacy hosts keep their old path. The actual Ethornell fixture
checks identical legacy/new IR and all RGBA bytes, and reuses an unchanged
1,920,000-byte texture with zero scan/copy bytes. Both authored native
Ethornell/Siglus entry points exercise same-allocation reuse, changed bytes,
stale/foreign rejection and fresh instance epochs. These are retained-pixel
and ownership measurements, not a GPU or handset frame-rate result.
