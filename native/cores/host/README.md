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

A read-only source genuinely usable by a background decoder requires a
separate native-detached stream ownership capability, not a cast of these
owner-bound handles or a copied archive.
