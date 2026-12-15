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
