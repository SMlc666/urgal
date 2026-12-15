# Larger-desktop windowed opening control

`surface-virtual-windowed-large` is an original-only, owner-approved,
manual diagnostic. It applies only the existing pinned `WindowMode=ON`
fixture edit and provisions a separate, authenticated 800×600×16 Xvfb
with an 800×600 named Wine virtual desktop. The ordinary 640×480
comparison, the old windowed diagnostic, and port behavior are unchanged.
No game screenshots, trace strings, IDs or geometry coordinates are
published. `ORIGINAL_PAIR` stays `NOT_RUN`.

The larger display tests the original windowed startup prerequisite:
the pinned executable only selects its windowed desktop mode when
the display is wider than 640 **and** taller than 480. The
previous 640×480 windowed run could not isolate later rendering behavior.

Wine 9's bounded stderr reader binds native client coordinates to the
specific outer XID using `X11DRV_create_win_data`, `calc_ncsize`, and, if
present, `create_client_window`. The client must be exactly 640×480,
contained in the authenticated outer window and inside the 800×600 root.
The exact virtual desktop and full X ancestry, map state, depth and
focus are checked. Every read revalidates live bounds/stacking and
compares the cropped root, app drawable and cropped root in one X11
bracket. If a client child is explicitly traced, it must have the
same exact absolute crop. Neither the crop origin nor decorations are
guessed. The trace's rectangle must agree with the live outer bounds;
strict authored neutral and hovered-title checks still gate one Start.
No focus/root fallback or unverified black/healthy sample is accepted.

The last successful milestone and bounded exact-PC134/black/stable
counts appear in `OPENING_WINDOWED_LARGE` and the fixed cursor label.
When launch stops after the fixture setting but before a receiver binds,
a fixed `startup=` code distinguishes desktop configuration, process exit,
visible-candidate absence, absent or invalid geometry trace, crop mismatch,
ambiguous receiver, ownership/focus, and startup I/O. A crop mismatch means
a visible candidate had traced bounds but did not meet the existing crop
requirements. When several incomplete observations occurred, the code
represents the most specific one observed, not a proven root cause. No
window IDs, command output, paths, or coordinates are included.
For a crop mismatch, an optional `crop_shape=` receipt describes the first
rejected candidate verified in two consecutive normal discovery polls.
The polls must agree on the visible set, uniquely trace-qualified X
receiver, ownership, private trace state and live X outer size. A
verified historical observation survives the candidate disappearing before
the discovery deadline; it does not identify the game form and can
describe an earlier splash. The optional path does not change focus,
send input or grab a frame. An exact eligible receiver is handled first
on every poll; historical shapes cannot make a rejected window eligible.
Optional probes stop after their first I/O error (including timeout), so
a repeatedly hung diagnostic command cannot consume the discovery window.
It reports bounded outer/client widths and heights, whether the outer
rectangle is on the desktop, and whether the client is inside the outer.
The creation snapshot is independent of the latest matching
`calc_ncsize` old/new pairs, when present. The Win32 window dimensions in
those pairs are not a claim about the X11 outer dimensions; the separate
live X size is included precisely to distinguish the two. The latest
accepted-by-parser layout is used only to confirm the rejection, never
to accept an undersized or out-of-bounds crop. The receipt omits positions,
IDs and raw logs. Without a receipt, the bounded `crop_unretained=`
reason reports the last blocker to establishing the bracket, such as
a vanished candidate, ambiguous trace, unverified ownership or unstable
read. It does not imply the native title or game form was identified.
A pre-wait blocker is not parity evidence. No live Wine success is implied
by the asset-free tests. X server locking and stock Wine logging may
perturb timing; compare repeated diagnostic behavior, not benchmark time.

Sources: [Wine 9 X11 geometry](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/window.c#L1952-L1963)
and [Win32 nonclient recalculation](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/win32u/window.c#L2933-L2978).

## Interpreting the original's requested size

The pinned executable's embedded `GameForm` (binary form at file offset
`0x1f53e8`) declares a borderless 640×480 client. Its distinct
`SplashForm` (file offset `0x206964`) declares a borderless 320×240
client. Both forms record 96 pixels per inch. A PID-owned visible
candidate is therefore not, by itself, proof
that it is the game canvas. A rejected size provides a diagnostic only
and cannot authorize input or comparison.

The normal startup call at `0x4153c0–0x4153c9` passes the cached display
mode back into the routine at `0x415ad8`. Its same-mode branch
(`0x415ae4–0x415aeb`) skips the explicit resize. The *switch* into
windowed mode (`0x415b46–0x415ba9`) instead uses Win32 system metrics
for the fixed frame and caption and calls `SetWindowPos` with outer
size `640 + 2×SM_CXFIXEDFRAME` by
`480 + 2×SM_CXFIXEDFRAME + SM_CYCAPTION`. These paths are static
evidence, not proof which owned window or geometry Wine actually
returned to the runner. Compare the bounded receipt before changing
any startup logic or crop requirements.
