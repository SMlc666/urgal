# Local authored graphical seed handoff rehearsal

This opt-in test does not launch the original or any protected workflow. It
uses the existing authored port software route to reach the PC1162 ordinary
18:06 wait with a graphical Godot app. Modeled test clicks prepare **only**
the prior route. From that wait onward, there are no input events or calls to
the gameplay update; fixture repaints request the unchanged real CPU
framebuffer. This runs with a disposable save profile and existing read-only
authorized NoSync assets. It does not read user settings or desktop state.

Run from an already-imported disposable checkout with the usual native
extension and pinned Godot 4.7, on a host that permits a new private Xvfb (no
ambient DISPLAY or XAUTHORITY, do not substitute a desktop X connection):

```sh
python3 -B tools/sr_runtime_observer/check_a01_godot_seed_graphical.py --self-test
python3 -B tools/sr_runtime_observer/check_a01_godot_seed_graphical.py \
  --godot "$GODOT_BIN" --game "$APPROVED_NOSYNC_TREE" --xvfb /usr/bin/Xvfb
python3 -B tools/sr_runtime_observer/check_a01_godot_seed_graphical.py \
  --godot "$GODOT_BIN" --game "$APPROVED_NOSYNC_TREE" --xvfb /usr/bin/Xvfb \
  --case wrong-receiver
```

Before the transfer, a real `RenderingServer.frame_post_draw` callback in
the same Godot app visits the old observer. Its wrapper is fenced and
disconnected after its callback returns; one deliberately already queued
wrapper must be refused. A dedicated worker, owning only the stdin pipe,
handles the bounded request and awaits EOF. The main loop still requests
the exact same texture/body and receives real post-draw notifications at
three private milestones. The renderer never shows the pipe challenge.

The parent verifies the disposable X server, launched Godot executable,
live app XID ownership, X11 geometry/mapping/cover/focus and independent
app-only RGB888 reads. At each bracket both private typed reads must be at
the named generation and `actor wait 1162`; the actual app frame must show
the room, dialogue and book, and the dialogue body and static room/actor
support must stay stable. Only after the final such bracket can the parent
send EOF. Success also requires the matching challenge and IDs, generation
+1, exact queued-skip count as checked by Godot, a final revocation (+2),
and clean termination. The wrong-VM request must refuse without changing
the generation or visible seed. No transcript, nonce, XID, assets, hashes,
pixels or files are exported. A failing or unavailable optical/owner/draw
check is NOT_RUN, not a game divergence.

This test joins an authenticated transfer to a fresh independent **same
visible drawable** observation on either side. Identical gameplay pixels
cannot attest which post-draw produced them. The test does not measure
natural idle cadence, claim new pixels are produced by the newer generation,
appoint a live protected producer, approve an input event, or count as
native/gameplay parity. The generated X11 progress control and the authored
headless texture proof remain separately runnable and distinct.


## Protected hosted opt-in

The existing manual opening workflow has a separate
`story-port-seed-graphical-virtual` job on the owner-dispatched main branch
and `first-opening-approved` environment. It requires both cache-only
and NoSync inputs, default other options, and the exact encrypted cache
hit before provisioning. It neither exposes a Drive locator nor falls
back to any download. The job shares the checked ZIP/SR.exe pin and
reviewed single-field NoSync edit. The original executable is a
non-executable local **DFM data file** only; no Wine or native game role
is installed or started. A save-bearing or incomplete extracted profile
is rejected. There is no cache save, artifact step, or exported raw output.
A success is one authored graphical observer transfer, stopped at PC1162;
it is not an original/port pair and does not approve future input.
