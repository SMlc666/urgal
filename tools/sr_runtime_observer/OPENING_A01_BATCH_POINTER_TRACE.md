# Continuous pointer trace: fixture-only, unwired

No existing game worker uses this code. The only caller is a generated Xvfb fixture. This is an
independent, read-only verifier for a separately authenticated disposable
Xvfb. The legal owner must prove fixture provenance and the exact receiving
window/process before the first X query and at every boundary. It cannot be
used against the user's display, an ordinary browser session, or the game
as part of this rehearsal.

The one-pair holder selects the receiving client only and cannot prove the
empty intervals between pairs by reopening contexts. This separate context
stays on the same data connection; it uses XRecord AllClients **only in
the private fixture** with a bounded delivered core KeyPress through
FocusOut range and a single read-only GetGeometry request range. Unexpected
or foreign-client delivered events are fixed refusals; no identifiers,
bytes or unrelated client details are collected into the result. Delivery
evidence comes from the existing exact client/root/window/position,
button, state and literal core packet decoder. A focus subscription on the
observer's own connection is used to cover FocusIn/FocusOut in the
fixture. This is a delivered core trace, not a physical input capture,
generic device audit or application-handler acknowledgement.

A prefix requires a fresh same-stream fiducial. The observer reads
GetGeometry on its own control connection and waits for the exact request
on the XRecord data stream, matching major opcode, length, target,
control-client base and one exact request sequence. Clock
fields use the protocol flags rather than a cross-connection XSync
assumption. The resulting local coverage bound is the **start** of that
marked read; neither receipt time nor marker time is a presentation time.
An edge receipt requires a later server tick and the existing bounded
45 ms receipt, 130 ms held interval and per-pair state semantics. Exact
ordering, timestamp ambiguity, no marker, queued earlier input, changed
focus/ownership, bad data, extra events, incomplete pairs or missing END
fail closed. Event identities are minted from the independently delivered
stream, not from intended click counts or repeated recorder sessions.
END requires one context and a final prefix, with no further input past the
terminal. A read-only check does not authorize an actuator; future code
must separately obtain/consume the ledger's fresh permission before any
send, and discard the role on uncertain input delivery.

See [X.Org Record protocol, headers and contexts](https://www.x.org/docs/Xext/record.pdf)
and [X.Org libXtst Record interface](https://xorg.freedesktop.org/archive/current/doc/libXtst/recordlib.html).
The protocol describes the preceding sequence. In the generated Noble
Xvfb/libXtst [marker discriminator](https://github.com/SMlc666/urgal/actions/runs/49894171157/job/153762844267),
the exact request instead reported its current sequence. This fixture uses
only the observed relationship and refuses the preceding value; no
protected timing or general Xserver conformance is claimed. The
local generated test uses fake scope/transport receipts only and calls no
X server or input API. This cannot prove protection against unrecorded
device activity, physical input, or a malicious peer in a shared desktop;
those are not admitted environments.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tools/sr_runtime_observer \
  python -m unittest test_opening_a01_batch_pointer_trace
```

## Disposable Xvfb transport control

The separate asset-free `Synthetic XRecord pointer witness` workflow starts
its own Xvfb and generated receiving client for each case. It first proves
that the exact child-bound display rejects an empty authority file. Only this
fixture has a separate XTest driver, fixed to Button1 in the generated window;
the verifier itself never sends input. It checks:

- a real RECORD Start and same-stream GetGeometry barrier;
- five distinct down/up pairs, each also acknowledged independently by
  the receiving process, five continuous prefixes, and real RECORD END;
- a fresh fixture where a delivered unarmed pair is expressly refused,
  rather than scored or ignored.

The experiment is limited to Xvfb loopback transport and a generated Xlib
receiver, not Wine, SR.exe, the port, an operating-system desktop, physical
input or protected workflows. No raw trace, images, cookies, secrets,
game data or job artifacts are exported. Before execution here it is
`NOT_RUN`; missing or failed protocol/receipts do not establish a game failure.
