# Symphonic Rain first-letter profile

This independent Hy profile identifies **one logical presented dialogue
checkpoint**, not optical, audio, latency, input provenance, or route parity.
The native capture is wired; the live original outcome remains unverified.

## Source anchors

The original executable hash and its PE32 preferred base are pinned in
`adapters/hy_sr_native.py`. The live VM snapshot at RVA `0x1dfff4`
has a native wait-kind byte; alias at `+0x95c`; and script ID, CRC, signed
PC, halted and pending at `+0xda4..0xdb1`. The A01 first letter is alias
`a01`, ID `1`, CRC `306b85e3`, settled PC `134`, wait kind `1`, and clear
halt/pending. See the repo's [Hy evidence dossier](../../docs/HY_ENGINE_EVIDENCE_DOSSIER.md),
[original-state notes](../sr_runtime_observer/native_opening_calibration.py),
and [A01 phase source](../sr_runtime_observer/OPENING_C10_LIVE_INTEGRATION.md)
for the original layout, authored script position, and independent visual comparisons.
The new reducer imports none of those observers.

The reducer reads only these fixed fields and the live AVG/SubWin
NovelWin/NovelWait object tags, parent, and visibility/enable flags. It
rechecks the same VM/controls around the observation. An exact VM cursor
with a stale, inactive or hidden wait marker is not enough. The trusted
launcher must first verify the executable/fixture and its own child module;
never give the reducer a process discovered or attached by PID. Its reads
return one semantic row, not addresses, memory bytes or screen/pixels.

On the port, the Symphonic Rain game policy owns script identity and letter
meaning. The player only reports after closed-modal AVG composition and
submission, completed text, and an authored visible NovelWin, NovelText
and NovelWait. No frame screenshots or injected source state are needed
for real runs. An optional event subscription limits the trace to a game's
requested comparison events: set `URGAL_RUNTIME_TRACE_EVENTS=dialogue.waiting`
to omit the earlier title event. This yields time `0` at the letter
on a letter-only run; do not infer timing from it.

After the launcher independently verifies and runs a clean right-side
tree, bind that exact tree ID. The unbound template deliberately cannot
be used by the comparator directly:

```sh
python3 tools/runtime_compare/bind_hy_letter_profile.py "$verified_port_tree" > "$profile"
python3 tools/runtime_compare/compare.py "$profile" "$native_trace" "$port_trace"
```

An actual missing event, incomplete trace and unavailable native capture
remain separate statuses. Do not substitute a generated state for the
native observation. Asset-free controls cover both decoders and the
common comparator; the Godot test uses generated packs, a generated
form and explicitly planted VM metadata, not the actual opening route.

## Original Start admission

At the initial title dispatch instruction (RVA `0x1fec9`), the original
has initialized and attached its title panel and is about to enter the
title command handling call. The compiled title handle points through
the game slot to a typed `TTitleMenu`; the native Start button is copied
from form member `+0x58` into index zero at `+0xac` and must be visible
and enabled. The source-backed 640×480 Start artwork spans `(30,36)`
with a 147×24 normal frame. The profile sends one ordinary native pointer
pair at its interior only in the exact owned foreground client. The
driver then releases the title breakpoint and samples the persistent
letter wait without any source-state writes.

The port has been exercised on the authored build with one DFM-verified
Start pointer pair, then no further input. One terminal letter-wait
event was recorded. A real original run of the new profile must still
confirm the same outcome. The Windows source fixture makes its own
verified INI copy windowed; that setting is not a timing-parity claim.
