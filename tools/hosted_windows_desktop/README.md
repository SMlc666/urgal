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

### Opt-in compositor-source candidate

On an interactive Windows x64 desktop with installed Visual C++ and a current
Windows SDK (including C++/WinRT), run from the repository root:

    powershell.exe -NoLogo -NoProfile -NonInteractive -STA -File tools\hosted_windows_desktop\run.ps1 -WgcKey -SelfcheckOnly
    powershell.exe -NoLogo -NoProfile -NonInteractive -STA -File tools\hosted_windows_desktop\run.ps1 -WgcKey

For a hosted qualification, add this as a separate, explicit step immediately
after the ordinary key case in the existing `platform-probes.yml` `canary` job.
Do not restore the removed Windows standalone workflow or schedule an
original-game run. A passing receipt must say
`WINDOWS_DESKTOP_WGC_KEY_CANARY=source_frame_and_input_verified`.
Compiler, capture and source-clock refusals are nonzero; there is no screen
capture or downstream timestamp substitute. The regular canary and its
known-good mouse/key receipts do not depend on the helper. A failed helper
build logs up to four primary error messages, without source locations or paths.

The created foreground HWND is the only capture target. The native helper
copies four fixed internal 3×3 patches on the GPU and maps only those patches.
An observed baseline precedes the one guarded L pair. L release requests the
first change; a different second palette is requested only after the first
qualified capture. Each observed frame's WGC source time must be strictly
between its applicable paint boundary and the independently sampled QPC at
completion of pixel readback, after conversion to 100 ns units and rejection
of quantization-edge ties. A fresh read cannot make an old source stamp pass.
No RGB values, window identifiers, frame bytes, or pixels are logged. This
is a synthesized qualification of the capture and timing boundary, not proof
of a stock game's logical ticks or a physical scanout.

The optional \`-WgcChild\` case uses the same generated Windows lane. One
freshly compiled fixture launches one copy of itself, captioned, receives
one ordinary L pair and reports the accepted release clock over stdout.
The coordinator pins the live launch handle/creation time and the exact
title/foreground HWND/GUI thread in the same desktop. It translates client
coordinates using the physical visible frame bounds, then reads only four
tiny regions. Both baseline and after must reject the same-frame one-pixel
shift (one extra column per crop). This qualifies a generated captioned
child only, not the original window or game. A pass is
\`WINDOWS_DESKTOP_WGC_CHILD_CANARY=source_frame_and_input_verified\`.

References: [owned HWND interop](https://learn.microsoft.com/en-us/windows/win32/api/windows.graphics.capture.interop/nf-windows-graphics-capture-interop-igraphicscaptureiteminterop-createforwindow),
[manual capture and QPC time base](https://learn.microsoft.com/en-us/windows/apps/develop/media-authoring-processing/screen-capture),
and [compositor source timestamp](https://learn.microsoft.com/en-us/uwp/api/windows.graphics.capture.direct3d11captureframe.systemrelativetime?view=winrt-26100).
