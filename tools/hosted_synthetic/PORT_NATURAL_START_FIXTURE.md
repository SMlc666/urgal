# Generated port Start receiver

This fixture uses the existing private Xvfb/authority setup and pinned Godot
executable. Its only project is a generated 640×480 viewport and a Godot
_input listener. It loads no Urgal game, Wine, script, save, or asset. No
existing/user display, app, login, protected launcher or route is used.
The inherited private pipe reports actual Button1 events observed by the
generated viewport; the host independently verifies its exact PID, XID,
drawable scope, role epoch and the production Stage1 StartRecorder.

* Pass: the **existing** paired-port title actuator delivers Button1 down/up
  exactly once to the generated receiver at (80,48). The actual old
  XRecord returns verified END and its same context retires with no error.
  The application reports DU. Re-taking the proof or re-invoking the
  one-use Stage1 hook cannot send another pair.
* Wrong window: move administrative focus only to the isolated Xvfb root,
  on purpose. Confirm the retargeting happened. Stage1 must refuse before
  the actuator runs and the original generated app reports no buttons.
* Extra action: a fixture-only wrapper adds one second pair to the same
  verified generated app. The independent app reports DUDU; Stage1 must
  refuse the tape, not return a receipt or qualify END. It never retries.

Any unrelated error, bad marker, extra protocol line or missing app
evidence refuses; none counts as a negative-control success. There are
no screenshots, event coordinates/times or receiver identifiers in the
result. `game=NOT_RUN` remains true even after a successful generated run.

~~~
python3 -B tools/hosted_synthetic/check_port_natural_start.py --self-test
# Invoke from a clean shell with no DISPLAY, XAUTHORITY, or game environment:
python3 -B tools/hosted_synthetic/check_port_natural_start.py \
  --godot "$GODOT_BIN" --xvfb /usr/bin/Xvfb
~~~

Next integration seam: retain the exact delivered Start proof, role epoch
and window object supplied by `PortNaturalStart.capture_opening` in the
same active private role. The existing `hosted_port_room_route.capture_port`
currently builds a new Window wrapper even for the same XID; a new opt-in
internal entry should use the retained, freshly revalidated object and
owner scope, not recreate identity from a summary or PID/XID strings.
Bind `RoomProjection` to that role's nonce and inode before using its
first typed PC134 reading. Before one later authorized input, use two
same-cursor typed reads around a fresh owned drawable with fully painted
letter+book and correct shaped marker (existing prefix/readback gates).
Refuse later/wrong cursor, new VM/projection epoch, stale/mutated sequence,
book loss or focus/ownership change. No click should be consumed before
this new independently qualified PC134; optical pause alone isn't typed
wait, and the observer still cannot authorize the eventual five-edge
writer handoff. Retain the rest of the normal title/letter/room route.
