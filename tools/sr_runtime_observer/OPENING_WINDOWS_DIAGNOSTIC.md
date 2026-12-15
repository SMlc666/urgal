# Native Windows original opening diagnostic (#51)

This is an original-only host diagnostic, never an original/port score. It
asks whether the same **pinned first A01 dialogue wait (PC 134)** that showed
intermittent physical-screen black frames in hosted Wine can be observed on a
native Windows host without Wine. The positive asset-free native desktop
canary proves only its synthetic fixture.

## Contract

On an interactive native x64 Windows runner with x64 Python 3.12+ and Pillow:

```powershell
python -B tools/sr_runtime_observer/windows_opening_diagnostic.py <authenticated-stage>
```

The caller must have verified and safely extracted the exact approved bundle
into a fresh directory under `RUNNER_TEMP`; it passes the game directory (the
one containing `SR.exe`). The entry point does no download, decryption, archive
handling, or Win32 state modification. It still holds and verifies the pinned
executable and starts only that executable with the fresh game directory as
its working directory. No PID, HWND, memory offsets, input commands or
arbitrary executable can be supplied. No device-side application attachment.

- The default profile stays pristine. The manual workflow also accepts
  `authored-windowed`, a separate experiment that changes the single pinned
  `WindowMode=OFF` field to `ON` in a fresh extracted copy. It never writes
  the cached archive or adjusts the host display. Do not force focus, switch
  desktops, run a compatibility shim, or shrink/stretch a candidate rectangle. Require two agreeing observations of the foreground
  root HWND, exact owner and active/focused GUI thread, visible input
  desktop, DPI-correct 640×480 physical client, one containing monitor and
  unobstructed desktop. Reject higher, visible, overlapping windows unless
  they are verified cloaked. Recheck the retained process identity and frozen
  role before and after every screen capture.
- For neutral title and Start hover, reuse the existing exact RGB565
  title/region predicates. Park the cursor outside all three title regions,
  require consecutive neutral samples, then move only to the existing Start
  target. Recheck the hover frame and the absence of the running A01 alias
  before one guarded physical mouse-down/up insertion. No further input,
  and no input retry if Windows fails to insert the pair. This is not a
  350 ms Wine hold or a native callback timestamp; exact PC 134 after the
  action is the observed postcondition.
- Follow the [state witness](OPENING_WINDOWS_NATIVE_STATE.md) before and
  after each attempted RGB capture. Use the local host performance counter
  to reject a span greater than 50 ms; this is not an emulated/native VM
  clock equivalence. Count at most 48 attempts over a two-second burst.
  Positive healthy samples pass the same warm letter/text/book check as the
  Wine probe. Black means an exactly all-zero **RGB** frame. Nonblack frames
  failing positive recognition and invalid/expired brackets are rejected,
  not healthy. A rejected observation or a gap longer than 200 ms breaks
  the adjacent cohort and cannot be crossed by an onset/recovery count.
- Report one finite JSON receipt: phase and typed reason, attempts, black,
  healthy, rejected, longest adjacent cohort, and adjacent black-onset or
  colored-recovery counts. An initial geometry rejection can include a fixed
  `geometry_stage` and a bounded `client_size: [width, height]` after two
  agreeing observations of the still-owned foreground root. These describe
  a rejected candidate, not necessarily the terminal window or the title.
  Unavailable or out-of-range dimensions are omitted. No filenames,
  handles, positions, frames, hashes,
  audio or memory fields are emitted. Exit 0 means diagnostic receipt, not
  parity; exit 2 means not observed (the fixed reason explains the gate).
  `ORIGINAL_PAIR=NOT_RUN` remains unconditional.

A separate `startup_census` may accompany a failed bind even if there was
no qualifying foreground geometry. At most 32 samples are taken during
the existing startup budget, at least 250 ms apart. Each sample checks the
retained live process before and after, matches the current input desktop
and session, and enumerates at most 256 top-level candidates. Only roots
with the exact process owner are checked for class or visibility. Two
consecutive complete observations agreeing on the owned root identities,
class buckets and visibility are required before publishing a census.
The latest corroborated snapshot emits fixed fields `status`, `game`,
`splash`, `other`, `foreground` and `elapsed_ms`; an aborted, unstable,
or uncorroborated census reports only `status=unverified`. The foreground
is reported as `unverified` if it changed within or between those snapshots.
`not_observed` means no exact class match in that bounded snapshot of the
runner's current input desktop, not that the form never existed. An unknown
owned class stays `other` regardless of its dimensions, visibility, or
foreground status. This supplemental census never extends observation or
supplies a candidate to the receiver/title/Start/wait gates.

The third authored-windowed [original run](https://github.com/SMlc666/urgal/actions/runs/49575974352)
retained a rejected `other_class_foreground` observation at about 1.3 s;
no client shape, Start or first-wait frame was measured. That result
cannot establish that the exact game and splash forms were absent from
the desktop behind that foreground window.

## Windows startup auxiliary (diagnostic only)

If the independently corroborated foreground is an “other” root, its
`foreground_auxiliary` can distinguish a native `#32770` dialog from the
pinned binary's VCL `TApplication` window. Only these two exact runtime
class matches are emitted as `native_dialog` and `vcl_application`. The
snapshot follows up to four exact-owned `GW_OWNER` edges. It records the
direct/root owner role, direct owner enabledness, whether that owner's
last active popup is the foreground auxiliary, and whether the exact
game/splash forms are enabled. Another process's window, an unanchored
owner edge, and all texts and titles stay unread. The owner link, popup
and enable observations must be rechecked and agree in two complete
owned-roster samples. This evidence does not by itself identify the
message or make a visible auxiliary a valid target.

The pinned executable supports **multiple** distinct startup explanations:

- The splash OnCreate handler installs a one-shot idle callback
  (`0x401953 → 0x4019E8`). Its surviving branch shows the application
  window (`0x401B89–0x401B96`), then invokes the GameForm constructor
  (`0x401BC0`), and only after that returns calls Show(GameForm) at
  `0x401BF8` and Hide(SplashForm) at `0x401C00`. The VCL application
  window's registered exact class is backed by the pinned WNDCLASS
  reference `0x5CD13C` (class pointer `0x5CD160 → 0x505D24`), register
  call `0x506019`, and creation storing the handle at object +0x24
  (`0x506089–0x506093`). So a visible application auxiliary is not,
  by itself, evidence of a modal or of a deadlock.
- GameForm's DFM `OnCreate → FormCreate` resolves to `0x41533C`. A
  DirectSound initialization failure reports before Show(GameForm)
  (`0x41538D`); its check is the component's initialized byte and not
  a single inferred device HRESULT. The component calls imported
  DirectSoundCreate at `0x4B3B9A` and then configures buffers.
  A separate DirectDraw initialization failure reports at `0x4153E5`.
  Both use the VCL error wrapper `0x53F428 → 0x5072E8`, which calls
  synchronous USER32 MessageBoxA at `0x5073C6` via the exact thunk
  `0x57C0E4`. It passes Application.Handle and disables eligible visible
  thread windows before the call. Inside the display-init helper, a
  separate windowed failure branch at `0x415D04` issues an OK/Cancel
  fallback prompt; OK recurses into the fullscreen path. The diagnostic
  does not answer or dismiss it.
- The [fourth authored-windowed run](https://github.com/SMlc666/urgal/actions/runs/49587266398)
  observed hidden game, visible splash, and an owned other foreground
  at 7.875 s with zero accepted attempts. That is compatible with the
  constructor not yet returning, but the historical run did not sample
  the auxiliary class, owner topology, any native error, or any renderer
  output. Until distinguished, there is no evidence-backed audio or
  display setting to change.

Win32 semantics: [GetWindow and GW_OWNER](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getwindow),
[GetLastActivePopup](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getlastactivepopup),
[IsWindowEnabled](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-iswindowenabled).
The asset-free canary adds an owned synthetic Win32 message box with a
disabled application owner. The only action toward that control is
read-only window topology; the fixture's parent cleans up the child.

The capture is a screen DC's physical `SRCCOPY` into a bounded RGB DIB,
not an exclusive DirectDraw backbuffer and not an independent compositor
oracle. Black on native Windows would not by itself prove an engine drawing
bug. A failed title/geometry gate does not measure first-wait presentation
at all. For example, the first pristine Windows run started the pinned
original after a cross-OS cache hit but stopped at `receiver_geometry_mismatch`
with no frames or input. That coarse status did not establish a particular
window size or measure the renderer. The authored-windowed
[second run](https://github.com/SMlc666/urgal/actions/runs/49569870902)
authentically measured 320×240 before rejecting it, with no input or frames.
That run lacked a class witness, so the measurement alone does not establish
the role. Even a healthy-only receipt is finite, not proof of the absence of
native blackouts. The driver's generated controls test missing/stale/wrong
state and captures, wrong ownership, slow samples, and single guarded
input. They do not replace a real runner execution.

Win32 references: [EnumWindows](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-enumwindows),
[GetClassNameW](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getclassnamew),
[GetGUIThreadInfo](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getguithreadinfo),
[GetThreadDesktop](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getthreaddesktop),
[CreateDIBSection](https://learn.microsoft.com/en-us/windows/win32/api/wingdi/nf-wingdi-createdibsection).

The optional asset-free `windows_opening_desktop_smoke.py` exercises this
adapter on native Windows. It starts its own cross-process borderless color
fixture with an allowlisted environment, verifies both physical patterns and
the missing-input control, and targets only that exact owned fixture. A
second, read-only census smoke checks a synthetic 320×240 splash first
without, then with a hidden synthetic game-class window in its own child. A
third child verifies that the independent inventory sees a hidden synthetic
game class even with an unknown-class foreground. Set a
one-minute workflow deadline; a noninteractive host fails closed. The
fixture's success does not establish DirectDraw or original behavior.
