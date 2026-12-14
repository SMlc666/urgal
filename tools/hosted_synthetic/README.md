# Public host smoke: Wine32 → synthetic frames ← Godot

On public PRs/pushes that change these fixtures, or a manual run after the workflow
exists on the default branch, the standard `ubuntu-24.04` runner compiles a
purpose-written PE32 window fixture and an independent X11 probe. It verifies
Wine's real i386 package and a Win32 prefix. After `wineboot`, it waits up
to 35 seconds for Wine's own atomic registry publication, using an optional
passive wait on just that private server. A missing, replaced, non-owned or
non-Win32 registry cannot reach capture. Two fresh authenticated 640×480 Xvfb
servers exercise root depths 16 and 24. An empty-cookie client must be rejected;
the wrapper requires that the private Wine server has exited and that its own
Xvfb child, PID lock, Unix socket, and authority directory are gone on both
success and failure. Only the locally spawned Xvfb child is signaled; unexpected
socket or PID-lock remnants are errors and are not removed. Cleanup failures
never replace the original comparison error or publish a success result.

Before each single XTEST F8, the Win32 fixture must answer a fresh per-phase
nonce via a bounded poll on its own Win32 message loop, whether idle or busy. The receipt identifies its
generation and four bits: completed EndPaint, GetFocus, GetActiveWindow and
GetForegroundWindow match the fixture. The observer verifies the owned raw X
window before focusing it and both before and after the three-second readiness
gate; stale, wrong or withdrawn receipts and mismatched raw focus cannot send
a key. If readiness fails, a separate optional fixed-size status word per
phase identifies the last marker: PeekMessage, TranslateMessage, DispatchMessage,
a window callback, default processing, a paint operation, or the receiver's
own I/O/wait. PeekMessage can invoke a sent-message callback before returning;
the marker restores the enclosing operation after a nested callback returns.
Returning to the same label changes the operation serial; saturation is
reported separately. An unchanged marker identifies the last observed boundary,
not a cause inside Wine. Only stable enum labels are printed. Missing, unstable
or non-owned telemetry reports diagnostic_unavailable. The status words never
satisfy, extend or replace the readiness gate, and no message details, request
bytes, nonces, paths or identifiers are included in the diagnostic.
When no readiness reply arrives and the same pre-gate `PeekMessage` marker
remains, the observer may report `peek_wait=pipe_read|socket_read|poll|futex|unavailable`.
This is a bounded Linux wait-class observation for the exact owned fixture
leader, not a Wine stack trace, a peer identity, or extra acceptance evidence.

This does not activate the Win32 window or repair a missing key. Key
receipt and captured pixels remain independently checked. This witness is for
the authored fixture only, not unknown controls in the original game.

The Win32 fixture and the actual Godot 4.7 Hy supervisor use separate processes
and independent clocks. Each explicit checkpoint uses a single XTEST F8 down/up on the observed
fixture's verified raw X focus, tied to its fresh Linux session and process
group. A bounded, runner-local receipt records fixture-side F8 down, dispatch
and up; it only diagnoses input, and cannot stand in for a missing root-pixel
checkpoint. The hosted log identifies depth, role, and checkpoint; on failure
it may include only the short synthetic input counters, not a file or image.
In Godot, the first step submits an ordinary Album Exit press/release through
the viewport, then clocks the real Return-to-Title supervisor. The observer
samples the **display root**, not process memory or internal logs. The portable
RGB expectations cover outgoing, Wait0, heartbeat, partially masked wipe, and
terminal Title. The deliberate Win32 fixture omission retains heartbeat instead
of the wipe, while preserving both endpoints. The job requires the independent
oracle to reject **only** that omitted intermediate phase. Godot is compared on
depth 24; depth 16 exercises Win32 and the independent oracle, not Godot GLX.

`NATIVE_SYNTHETIC_RUN` means only these public source fixtures. There are no game
files, credentials, network callback assets, saved states, or uploaded artifacts.
`PROPRIETARY_ORIGINAL_PAIRED: NOT_RUN` is reported separately. This does not earn
original-game coverage, certify native wall-clock cadence or claim full image
parity. It is deliberately independent of any protected original-game workflow.

The CI entry point is `bash tools/hosted_synthetic/run.sh /path/to/pinned/godot`.
It assumes a disposable Ubuntu runner with the workflow's installed packages.
The default CLI and push jobs start the normal fixture first. PR jobs instead
start the omission fixture first at both depths, so the usual CI check exercises
the crossover without adding a job. To choose an order for an exact revision
once the dispatch input is present on the default branch, set
`win32_role_order` on a manual run (or pass `normal-first` or `omit-first`
as the script's second argument). Each depth still runs both roles on the same
display and prefix, each with its own process group, nonce, and exact
checkpoint expectations. The omission flag changes only the phase-three
swatches, not the first readiness checkpoint. Compare the recorded depth,
role order and failing checkpoint with a
normal-first observation. A failure that moves with the second launch suggests
an ordering or host effect; one that stays with a role suggests more work
is needed to distinguish role behavior from host variation. Neither a single
reversal nor a passing result identifies a cause, and a blocked observation
remains a failure. This is not an automatic retry and changes no budgets.

The script gives each display a bounded 240-second watchdog with a 50-second
forced-stop margin. Each fixture has a fresh session and process group. A healthy Win32 role
requests a separate terminal F9 only after all five pixel checkpoints and all
four F8 receipts match. Linux independently re-verifies the same owned window
and exact X focus. The fixture accepts F9 only with the final EndPaint,
released F8, and its Win32 focus, active window, and foreground window on
both F9 edges. It closes on F9 release and returns a distinct status. The
observer requires that exit status and complete owned-group drainage before
starting the next role on the same Wine prefix and X display. Merely sending
F9 cannot pass the lifecycle check. When only auxiliary processes remain, a
non-reaping kernel status proves the fixture itself already exited with the
dedicated status; cleanup can then drain the remaining owned group within
the original budget. No status or any other status is still a failure. The
existing grace budget is shared with owned TERM/KILL cleanup; no failure
becomes a retry or a pass. Godot and F8/pixel/readiness checks are unchanged.

The Linux subreaper holds its unreaped leader as the group identity until
descent cleanup finishes and then verifies no waitable group child remains. An unknown
process or separate group is never signalled. This supervises the authored
fixture group, not arbitrary programs that detach into their own session;
Wine's private-prefix shutdown is independently required. Deadline and TERM
handlers record the first cancellation without throwing into teardown; cleanup
runs to its own bounds before cancellation exits. The outer watchdog signals
only the supervisor, not its ambient group. SIGKILL, a runner crash, or
host-level termination cannot run program cleanup.
Local headless and mocked tests do not run Wine/Xvfb; the first native synthetic
display result must come from an actual hosted run.
