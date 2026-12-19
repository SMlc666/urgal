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
