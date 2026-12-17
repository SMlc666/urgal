# First-edge private pipe proof

The headless fixture starts over at the already reviewed parked PC1162
route. It cannot borrow the prior no-input process after EOF. A dedicated
reader thread owns only inherited anonymous stdin, reads exactly two
little-endian length-prefixed records (80–192 bytes each), and keeps
blocking reads off the Godot main loop. No named mailbox, input command,
raw JSON or arbitrary handle/path comes from the channel. The host
retains the only write end. Both records repeat the per-process nonce
and challenge, exact PID, Window and VM IDs, portable seed generation and
the phase-specific generation. The current app/pipe verifier, not a
matching string, authenticates which process received the descriptor.

* ACK is provisional. It may pass through the live host wrapper only
  after consuming the exact one-use typed XRecord release prefix from
  the current role. The app never advances because of a wire request.
* END is different: the live host must first prove same-stream END, the
  exact original two delivery identities and a new stable typed optical
  target. Its target generation must equal the bound Godot milestone.
  EOF is required before the GDScript writer retires; trailing bytes or
  second records of the wrong type cannot produce an accepted retirement.
* Keep the role exclusively owned and check final `letter-state`
  `other` at the next generation using the host ACK controller before
  teardown. Dispose the role and recorder before reporting any result.

The hosted activation, independent application state attestation, physical
sender and actual graphical capture are still not wired. The standalone
asset-free Python tests use typed generated XRecord callbacks plus real
anonymous OS pipes. They never launch a game or manipulate a display.
The separate authored headless test explicitly models one ordinary Godot
pair. It tests what the actual port does through real inherited stdin and
its writer, not a graphical delivery, original parity or hardware clock.

```sh
PYTHONPATH=tools/sr_runtime_observer python3 -B -m unittest test_a01_first_edge_pipe
python3 -B tools/sr_runtime_observer/check_a01_first_edge_pipe.py \
  --godot "$GODOT_BIN" --game "$ALREADY_AUTHORIZED_NOSYNC_TREE" --case positive
```

Use the usual imported Godot 4.7 test checkout with native codecs and no
ambient display/game variables. Also run `wrong-ack`, `wrong-end`,
`trailing`, `early-eof` and `missing-eof`. Negative controls must not report a complete
edge; the ACK controls cannot publish any next target. The newer target
is never clicked.
