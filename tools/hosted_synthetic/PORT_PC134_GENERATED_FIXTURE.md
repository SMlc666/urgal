# Generated X11 PC134 witness

This is a no-game Godot X11 transport test. It reuses the independent
private Xvfb, owned PID/window and inherited report pipe from the Start
fixture. The only actual input is the existing one Button1 at Start on
this generated viewport, verified by the real Stage1 recorder and END.
Godot's own same-instance input handler must independently report DU.
It cannot display the generated pause or publish a state before DU.

Only the legacy full opening prelude callback and its optical replay
are modeled: there is no original archive, VM, real opening script,
rain or letter animation simulation or claim. On the same retained
generated Godot receiver, all the **PC134** checks are the ordinary Stage2
adapter: real RGB888 app drawable, fresh same-attempt projection reads
around it, typed book plus independent optical pause, advancing
generations, and final role/ownership checks. Pillow supplies art, text
and book primitives for this test only, and a Godot post-draw callback
creates the exact private nonce/generation wait packet, atomically with
0600 mode, on the expected isolated producer path. The runner never
writes a state packet or an old preset after Start.

The three full generated negative runs still require actual Start DU
on their own receiver. Typed-only displays the correct book but no text
lines and cannot get optical pause credit. A stale writer emits just
once and is deliberately aged past the current production threshold
before the test starts checking it. Foreign nonce writes on the same
private path but cannot establish the authorized typed source. A wrong
failure code is not a negative-control pass. The good role receives and
consumes **one** generated passive PC134 witness, nothing downstream.

Run in an explicitly asset-free shell (no DISPLAY, XAUTHORITY or game
directory):

~~~
python3 -B tools/hosted_synthetic/check_port_pc134_generated.py --self-test
python3 -B tools/hosted_synthetic/check_port_pc134_generated.py \
  --godot "$GODOT_BIN" --xvfb /usr/bin/Xvfb
~~~

The live command uses the pinned Godot version and the existing private
Xvfb ownership checks. Success is limited to `prelude=MODELED
authored=NOT_RUN`. It says nothing about hosted authored PC134,
original/port parity, rain or letter timing, a later actor endpoint,
or the shared five-input route.
