# Native Windows desktop canary for #51

This asset-free `windows-2025` job answers one question: can this GitHub-hosted
runner actually capture screen pixels and deliver a real click to its own
focused Win32 window? It is intentionally separate from the opening workflow.
It reads no Drive links or game data, uses no secrets, and uploads no artifact.
`ORIGINAL_PAIR=NOT_RUN` is printed on every terminal result.

- The live probe requires an interactive visible window station, a positive
  process session, and matching thread/input desktop names in that station.
  It does not modify the session, switch desktops, or force foreground focus.
- A synthetic borderless WinForms fixture paints an exact 640×480 client.
  Its handle, owning PID/thread, visible foreground/focus, physical client
  and window bounds, and ownership of all sampled pixels are independently
  checked around the screen captures. Four 3×3 regions are read with
  `Graphics.CopyFromScreen` twice before and twice after the expected click.
  No images, desktop names, identifiers, coordinates or raw errors are emitted.
- Input is sent only after the focused owner and exact target are verified
  and the cursor reaches the intended point. An exact, one-time pair of
  left-down/left-up messages bearing this process's fresh input token must
  reach the fixture. Its new colors cannot appear without the accepted up.
- Pure selfcheck validates the data path and deliberately rejects missing
  input, stale capture and unexpected input. The live probe repeats the
  missing-input control before sending the click, then replays a saved
  pre-click marker after the real click and rejects it as stale. Neither
  control can be passed by a missing real click.
- The workflow is bounded by one minute per step. A noninteractive or
  unverifiable host returns a fixed nonzero status instead of making
  a capture/input claim. Only `screen_and_input_verified` means the
  fixture screen and input canary passed. This says nothing about legacy
  DirectDraw rendering, game timing, Android, or original-vs-port parity.

Use the public workflow's **Run workflow** button, or from an interactive
Windows PowerShell 5.1 test environment:

```powershell
powershell.exe -NoProfile -NonInteractive -STA -File tools\hosted_windows_desktop\run.ps1
```

Append `-SelfcheckOnly` to compile and run the pure verification controls
without opening a window or sending input. During local live use, do not
move the mouse or focus another window; the live check expects the fixture
to take focus naturally. On GitHub, changes under this directory or to the
workflow also run it for review.

API references: [OpenInputDesktop](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-openinputdesktop),
[GetMessageExtraInfo](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getmessageextrainfo),
[SendInput](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput),
and [CopyFromScreen](https://learn.microsoft.com/en-us/dotnet/api/system.drawing.graphics.copyfromscreen?view=netframework-4.8.1).

The separate title-only WGC qualifier does not inject input. The generated
window repaints on its own, and the holder admits only the checked process
image and exact owned foreground client. It requires two fresh compositor
source stamps in order, with positive QPC clearance and stable identity in
a 1.6-second qualification budget. If the first read clock is equal to the
source or only one 100 ns unit later, recheck the same retained frame at
most three times within 4 ms, revalidating ownership. A future source,
unavailable or regressing clock, or timeout fails closed. No replacement
frame, pixel buffer or raw timestamp leaves the helper. No pair is
unresolved, especially for a static title.
The stock switch is off by default and only exists in the protected
owner/main exact-cache route. It stops before title navigation.

A future in-process crop consumer may use the `Sample.frame` surface while
that sample owns it, then compare ownership again after GPU readback.
Do not keep the surface after sample destruction or expand the scalar ABI.

## Optional normal mouse-dequeue fixture

On an interactive Windows desktop with PowerShell 5.1, this generated-only
mode creates and owns its only input target:

```powershell
powershell.exe -NoProfile -NonInteractive -STA -File tools\hosted_windows_desktop\run.ps1 -DequeueGenerated
```

The positive is one normal SendInput down/up into the foreground, focused
fixture. The fixture captures each message's extra information immediately
after its actual owned HWND dequeue with PeekMessageW(PM_REMOVE). Exactly one
matching injected-mouse WndProc dispatch must consume that local record before
dispatch returns, with down before up and a subsequent empty tail. The
same-thread SendMessage control is real Windows execution: it reaches this
window without an eligible removed queue record and must be rejected.

Append `-SelfcheckOnly` to test the policy without opening a window or sending
input. That test rejects a stale label, no removal, wrong receiver or point,
reordering, duplicate or missing dispatch, and an unqualified source. It
reports `policy_only`; these are policy cases, not live Windows controls.
Only `dequeue_and_dispatch_verified` reports a genuine Windows fixture
receipt. The mode emits no identifiers, copied message values, coordinates or
screen data. It is not an authentication mechanism: Win32 extra information
is application- or driver-supplied metadata, not a producer identity. It
does not test any legacy game, worker FIFO, rendering, input latency or
original/port equivalence. Default canary and protected/WGC modes are
separate and unchanged.

Windows PowerShell 5.1 compiles the two generated sources together in memory.
The result separates the compiler verdict, entry-point binding and policy or
live execution. Compilation failures and warnings cannot pass; the output
exposes at most four distinct C# error IDs and four warning IDs, never raw
compiler output. A baseline control refusal remains separate from a
mouse-dequeue policy/control refusal.

The live mode does not force focus, switch desktops, try another receiver,
or retry the gesture. A non-interactive/unsupported desktop, changed focus,
foreign point, existing held button, failed submission or missing message
source/dequeue receipt stops the test instead of making a positive claim.
