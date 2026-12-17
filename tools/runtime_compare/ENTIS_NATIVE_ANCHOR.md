# Yosuga (Entis) original: first native checkpoint

The available Windows executable is PE32/i386 with SHA-256
`dcfda53443f02fead45a1bee1ae6998e75c2f499cc046f76548dc85614bf4aaf`.
The matching `system/yosuga.csx` has SHA-256
`157be9eb39cdc2d3cb654096340ca686f4ef48ac7fd7a6255673ba5f0c79afb6`.
These fingerprints match the previously audited build. No native trace is
included, and these static addresses do not yet make the adapter ready.

## Verified static relation

The PE image uses preferred base `0x400000`. Use RVAs relative to the
verified loaded module, not unverified absolute addresses.

| Item | RVA |
| --- | --- |
| UTF-16LE `GetCommand` | `0x147c4c` |
| Method-name table start | `0x147d10` |
| Method-name table entry 13 | `0x147d44` |
| Dispatch instruction indexing the callback table with an 8-byte stride | `0x4712a` |
| Static store initializing callback entry 13 | `0x47619` |
| Native implementation at that entry | `0x484a0` |

The callback table begins at RVA `0x1576a0`; entry 13 is at
`0x157708`. The initializer loads the address of RVA `0x484a0` immediately
before storing that entry. Method 13 is therefore a source-backed observation
point for a command poll, not for the title by itself. Other scenes also use
this method.

The shipped CSX enters `Title()` at bytecode offset `0x025eeb`; this offset
is **not** a PE RVA. The native adapter must associate the command-poll site
with the live Title interpreter context, and distinguish it from loading,
settings, and dialogue polls before emitting `scene.ready`. Confirm once
using the actual fingerprinted original process and a negative same-method
poll in a different context. Never derive readiness from a method name, boot
time, copied fixture, screenshot, or callback table address alone.

Preexisting source: [Cotopha VM script notes](../../apps/entis/godot_port/docs/csx-notes.md)
and [original executable inventory](../../apps/entis/godot_port/docs/runtime-compatibility-round3.md).
