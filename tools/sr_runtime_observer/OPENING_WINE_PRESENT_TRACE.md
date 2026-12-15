# Original-only Wine 9 presentation trace

`present-trace-virtual` is a manual option in the existing approved
opening workflow. It uses the selected approved Drive source and verified
original archive and game executable, the existing owned virtual desktop
and one original game process. Trace mode does not start the port, install
Godot for this job, publish an artifact, or contribute to a visual parity
verdict. Its public result is always `ORIGINAL_PAIR=NOT_RUN`.

The game process alone gets the fixed Wine trace preset. The binary's
Wine 9.0 version is checked before enabling the fixed shared tick read.
The worker retains no raw stderr files; a bounded nonblocking pipe
recognizes only approved Wine trace families. PID/HWND/XID relationships
are used privately to bind the trace to the verified receiver. Only typed
aggregate fields can leave worker temp through the parent report reader.

After one strictly verified Start action, the worker waits briefly for
the authenticated exact A01/PC134 wait. For at most two seconds and 48
attempts it checks the same native wait before and after each individually
server-bracketed X11 sample. At each sample, the owned app must have focus
and its mapped root/desktop/app geometry and stacking must be verified.
Wine ticks immediately bracket root/app/root image reads, and all three
must match: a healthy sample must also pass the existing native visual
pause checks, while a black sample must be bytewise all black. The longest
adjacent eligible sequence is used; a rejected sample or wide clock gap
breaks the sequence. Generic nonblack window pixels are not a positive
wait control.

`OPENING_PRESENT_TRACE` gives the last successful scope breadcrumb
(`fixture`, `wine9_verified`, `receiver_bound`, `title_ready`,
`start_released`, `exact_wait`, `sampled`, or `receipt`), capped
counts, and a typed trace status. A receipt means an owned trace was read;
it does not establish any graphics cause. With no recognized rendering
path, expect `execution_unobserved`, not an inferred backend.
`gdi_copy_observed` is a copy attempt, not confirmation that BitBlt
succeeded. `clear_zero_rgb` is normalized color intent, not proof about
the visible buffer. An association counts only an eligible event strictly
between two narrow sample brackets, excluding any timestamp on the
boundaries. Tail gating mitigates pipe lag but cannot prove completion of
all Wine threads. The mode is intentionally separate because logging and
sampling may perturb timing.

Source references for the fixed assumptions: [Wine 9 clock header](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ntdll/unix/debug.c#L291-L313),
[DirectDraw presentation route](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L1268-L1436),
[GDI presentation](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L1167-L1237).

Use `present-trace-core-virtual` when the full Wine stream cannot be retained.
It keeps the X11 owner binding and DirectDraw API/primary updates but leaves
out the high-volume WineD3D channel. As a result, it does not attest the
normalized clear color or backend copy execution. Both modes distinguish
byte, line, mapping and event bounds, plus pipe errors, without forwarding
raw stderr or ever returning a comparison verdict. In the first full trace
run the native sampler authenticated 48 consecutive samples including 22
black and 26 healthy, but the old aggregate incomplete code did not identify
which trace bound or pipe failure was hit.

The core stream also reached its whole-run byte limit in [run 42](https://github.com/SMlc666/urgal/actions/runs/49535703533),
despite capturing 48 consecutive first-wait samples (24 black, 24
healthy). Boot now keeps only the owner mapping and cooperative
binding, with a separate bounded drain budget; it does not retain any
pre-wait drawing events. The smaller event budget starts only after
the exact native wait is identified and the owned X11 sampler is ready.
A boot byte failure and an armed trace byte failure remain distinct.

[Run 44](https://github.com/SMlc666/urgal/actions/runs/49538261968) got
a core receipt: all 48 exact-wait samples were black even though Wine
logged 245 Flip and 245 front-buffer write requests. Those are request
counts across the trace, not success, painted pixels, or paired parity.
[Run 46](https://github.com/SMlc666/urgal/actions/runs/49539197387)
retained 48 exact samples (27 black, 21 healthy) but broad WineD3D
logging exceeded the separate startup byte bound. Instead of increasing
that bound, the core preset now also listens to Wine 9's narrower WGL
channel. The exact [GLX driver's SwapBuffers entry](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/opengl.c#L3109-L3125)
can yield `gl_driver_request` from the owning process. That line precedes
drawable resolution; it neither proves use of the intended HWND nor
promotes the renderer to `gl_swap_observed`. An absent marker leaves the
backend unverified. The full preset and all phase/clock/byte checks stay
unchanged.
