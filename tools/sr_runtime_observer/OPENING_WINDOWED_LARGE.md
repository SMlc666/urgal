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
A pre-wait blocker is not parity evidence. No live Wine success is implied
by the asset-free tests. X server locking and stock Wine logging may
perturb timing; compare repeated diagnostic behavior, not benchmark time.

Sources: [Wine 9 X11 geometry](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/window.c#L1952-L1963)
and [Win32 nonclient recalculation](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/win32u/window.c#L2933-L2978).
