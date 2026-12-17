# Passive first A01 letter wait on the retained port receiver

Additive, in-process and currently unwired. This is a PC134 receipt only:
not a launch mode, input authority, rain/timing/scanout result, PC1162, or
a paired verdict. No application state or private file is written. The
older room route/RoomProjection writer and existing Start mode paths do
not change.

1. Before Start, the approved active port role constructs
   `PortNaturalFirstPause` on that role's already private run and exact
   producer nonce. The run and run/port must be canonical, owned 0700
   directories. Each directory generation is pinned before Start. The
   Start capture must use this exact run/pair, not a reconstruction of
   another attempt. The already reviewed launcher (not this module)
   remains the authority for the exact producer/role epoch.
2. Consume only the exact in-process Start receipt registered by
   `PortNaturalStart.capture_opening` after its same-attempt visual opening
   validation and old recorder END + context closure. The direct Stage1
   receipt used in generated Xvfb tests, a matching public success mapping,
   a copy of the receipt, or a second request cannot stand in for it.
   The opportunity is consumed even if admission later fails. The same
   parked _StartWindow, epoch, XID/owner and display binding are checked
   again throughout. No pointer reposition or new input context.
3. Read only run/port/letter-state through existing RoomProjection
   protocol/freshness (72 ms), with before/after file metadata/inode checks
   per read; no fallback/reopen on unlink and no replacement trust.
   Reused/touched generations, wrong nonce or directory generation,
   symlink, hard link, inappropriate permissions, stale or future packet
   refuse. Normal heartbeat advancement **between** two individually
   untorn reads can qualify the same logical state.
4. Acquire actual full direct-owned app RGB888, bracketed by focus/PID
   and unoccluded window ancestry/rectangle before/after and the same typed
   A01 settled wait. Raw pixels from that source are still insufficient:
   additionally require A01 PC134 at its authored NovelWait (520,240),
   the book bright in the cell on those same bytes, and the existing
   pause/text/art recognition on the same RGB. A heartbeat file or an older
   title/letter screenshot never substitutes. Require coherent samples
   with acquisition spans <=55 ms, bounded gaps, a cohort spanning >=80 ms
   and a fresh advancing producer generation. Check current owner and
   one final timely typed state before returning the private receipt.
   These are screen and state observations, not the instantaneous first
   appearance or physical scanout.

The port's prelude projection writer is still active here on purpose:
its heartbeat makes fresh state independently testable. Its true
retirement and adoption are later work at PC1162, separate from the
already closed Start input recorder. The future natural role may pass
this receipt only through the same own-window chain; it may not use
a public result or start sending the rest of the story from this
helper alone.

Generated test: run
`PYTHONDONTWRITEBYTECODE=1 python -m unittest test_opening_port_natural_pc134 test_opening_port_natural_start`
inside tools/sr_runtime_observer. It uses real temporary projection
files and generated ownership/RGB fixtures, not a playable Windows or
Godot source. The live generated Start-only Xvfb pass is separate and
does not establish PC134. Actual PC134 in this new scope is NOT_RUN.
