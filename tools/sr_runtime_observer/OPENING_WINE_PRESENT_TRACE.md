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

The optional `front_write_intervals` section partitions the existing owned
`front_write` event total over the same armed trace, including its tail;
it does not count screenshots. Wine 9 emits a zero interval for a direct
front update and when translating `DDFLIP_NOVSYNC`. A positive interval
(1–4) can request a backbuffer copy and queued present only on the
qualifying swapchain branch. Neither bucket proves the backend, successful
drawing, or visible pixels. Unsupported but otherwise recognized values
are `unknown`. The nested maps each count one bucket per existing `front_write`
association strictly inside the verified cohort's clock gaps; conflicting
or unknown intervals map to `unknown`. Older receipts omit this section
and supply no classification.
See [front-update branch](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L117-L169)
and [Flip interval conversion](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L1215-L1229).

For a one-setting observation, the owner can select `diagnostic_nosync`
with `present-trace-core-virtual` and `cache_only`. It checks the exact
authored settings before changing the single FPS mode field in the
throwaway extraction. It never changes the original ZIP, and is off by
default. `OPENING_FPS_PROFILE=nosync` records the applied test setting, not a
readback of the game's active Flip flags. Compare verified wait cohorts and
request classes; a different black-frame rate does not establish a drawing
cause or original/port parity.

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
identifies the backend. An absent marker leaves the backend unverified.

Wine 9’s [GL present tail](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L553-L587)
banner follows both GDI fallback and WGL dispatch. The diagnostic now
counts it as `gl_present_tail`, not as a GL swap. Interpret old
`gl_swap_observed` logs only as having reached that ambiguous tail.
The narrow `frametime` channel emits `present_worker_return` from
[the command worker](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/cs.c#L662-L683)
after its selected present operation returns, if there was a prior
timed frame. It is attributed to the observed Wine process, not to a
specific drawable. Neither line observes scanout, GPU/X server completion,
or same-frame source pixels. All phase, clock, and byte limits still apply.

An optional fixed counter can recognize the already enabled X11 driver's
[surface flush entry](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/bitblt.c#L1800-L1855).
`x11_surface_flush_attempt` requires a typed successful surface creation,
the exact sampled X drawable, private process/pointer lifetime and source
buffer identity, and bounded intersecting 640×480 geometry. A destroyed,
wrong-drawable, malformed, or ambiguously recreated surface is not
counted. The event precedes the actual graphics transfer, and says nothing
about SHM vs core transfer, completed presentation, or whether the pixels
it hands off are black. No pointer or intermediate pixel data is reported.
The optional `x11_surface` field distinguishes `target_unbound` (no
accepted creation for the sampled drawable), `no_owned_attempt` (such a
creation was seen but no accepted attempt), `owned_attempt`, and `budget`
(the bound on this optional observer was reached). A negative state does
not rule out a different presentation path or an unrecognized trace.
Legacy receipts omit the field.

The existing full `+d3d` diagnostic can separately count the exact
[invalid-context early return](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L535-L553),
entry after the context check, the
[GDI fallback entry and source DC setup](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L370-L427),
and the existing final tail. This does not label fallback setup as a
successful copy. All four are bounded same-process timing associations,
not exact per-window or per-frame calls. The core profile still does
not enable the larger `d3d` trace. Channel flags and byte limits are
unchanged.

On [run 64](https://github.com/SMlc666/urgal/actions/runs/49726974510)
the original had 20 all-black and 28 positively identified healthy
samples, but full `+d3d` exceeded the boot byte budget. The separate
`present-trace-warnings-virtual` keeps the core profile and adds only
`warn+d3d,err+d3d`: exact invalid GL context or GDI fallback failures
can be distinguished from a mere worker return, without opening all
D3D trace traffic or increasing a budget. It requires an authenticated
cache, uses the authored default profile, and never exports raw logs,
pixels, or materials. An unobserved warning is not a backend attribution.

### Distinguishing composition from presentation

[Run 54](https://github.com/SMlc666/urgal/actions/runs/49556898126)
observed 33 healthy and 15 black samples at the same verified first
click wait. That does not establish which pipeline stage produced the
black samples.

Source inspection of the pinned executable identifies distinct candidate
surfaces. Render selection at `0x419932–0x419950` can choose a scratch
surface rather than the presentation target; the scratch copy has its
own destination lock and unlock. Do not infer either surface's identity
from the observed window depth or dimensions. The game's unlock path
clears its locked flag but leaves the saved pixel address and pitch.
Readable memory and equal lock metadata before and after a read do not
establish a single completed frame. An asset-free controlled fixture
repeatedly produced identical reads mixing two completed frames, even
though neither frame had those resulting pixels. This falsifies the
sampling rule, not a hypothesis about the cause of run 54.

The separate synthetic Wine workflow attempts to verify that a directly
observed Win32 `BitBlt` return and its destination HWND can be bound
to two independently checked X11 windows. Its three cases are success
at the intended destination, success at the other destination, and
failed copy with neither window changing. This demonstrates at most an
API-level synthetic control. The [Wine 9 GDI
swapchain](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L1175-L1232)
logs intent before destination setup and does not check the copy's
result there. A request line cannot stand in for a completion result.

For an original-game diagnosis we still need to bind three observations
to the same verified wait and frame: coherent completed content in the
actual presentation source, the completed presentation result and
actual destination, and the independent X11 capture. A healthy source
and black capture can exclude missing composition for that event but
cannot by themselves distinguish failed presentation from a wrong
drawable. No acceptance thresholds or live results change here.

### Producer-side stop control and candidate edges

On the pinned executable, the mounted A01 AVG tree is selected through
`0x42098E–0x42099F` and parented into the game render root by
`0x41BBC8–0x41BBCE`. This is a static ownership chain, not a live
original render observation. Two candidate returns on that root:

| Path | Candidate return before Unlock | Limit |
| --- | --- | --- |
| Normal dirty-rectangle draw | `0x41A223`, after `0x41A21E`, Unlock at `0x41A234` | Check that the necessary region was actually covered; a black or unclassified dirty sample is inconclusive. |
| Normal full draw | `0x4199E6`, after `0x4199E1`, Unlock at `0x4199F1` | Stronger coverage if this path happens naturally; do not force a redraw. |

The `0x41A10A` return is for the transition delegate, not the normal
settled AVG path. The selected target may be scratch, and this edge is
before the cursor overlay and possible scratch-to-presentation copy.
A future producer receipt must verify the stopped instruction, actual
game/panel tree, exact lock and rendered target, independently
authenticated story wait and ROI, and bounded quiescence of all
backing-memory writers. It must also verify resumption. Missing an edge
or a writer, or seeing a different target, is inconclusive. A halted
diagnostic is not timing or cadence evidence.

`test_owned_surface_epoch_stop.py` is a Linux **synthetic control**. Its
own single writer publishes anonymous generated pixels, stops at a
cooperative edge, and resumes between and after two generations. Tests
reject the stale generation, the wrong (colored) source, wrong edge,
bad lock depth and a clock-budget violation. They establish the
cooperative control only, not Wine quiescence or a live original
breakpoint. No raw frames, game files, debugger, arbitrary PID, or
original execution are involved.

### Generated GLX back-buffer control

The opt-in synthetic GLX runner opens two non-overlapping, owned windows
on a disposable Xvfb. In a single owned, double-buffered context it reads
the current default `GL_BACK` immediately before each known swap. A
separate authenticated X11 connection reads both window drawables. Every
raster is checked in full: two different asymmetric generated patterns
detect stale generations and upside-down reads. The control also shows
a black source that replaces a nonblack frame, a healthy but withheld
source while both windows remain black, and a healthy source presented
only to the other window. A mismatched current drawable is rejected
before source read. Only case labels are emitted.

The fixture establishes neither that Wine called GLX nor that its
swapchain uses the fixture's framebuffer, drawable, or dispatch order.
The readback synchronizes work and can perturb scheduling; a future
instrumented Full run must preserve the failure and establish native
wait, actual context/target and generation independently before
interpreting an original source pixel. The observed X11 client drawable
is not physical scanout. The fixture never starts Wine or the original.

Do not assume a generic ELF symbol interposer sees this path. [Wine's
X11 OpenGL driver](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/opengl.c)
resolves GL operations through a specific libGL handle and a GLX function
table. The generated control calls GLX directly; it does not validate a
Wine hook. A driver-side diagnostic needs explicit branch coverage and
must distinguish an unobserved call from an observed black source.

### Exact Wine 9 passive X11 CopyArea producer

The cache-only authored Full warning arm can add one optional
`x11_copyarea` receipt during the verified first-letter wait. It qualifies
both Ubuntu Noble `libwine:i386` and `wine32:i386` at
`9.0~repack-4build3`, and verifies the exact shipped i386 Unix
`winex11.so` before arming. These are the package revisions installed
by [run 69](https://github.com/SMlc666/urgal/actions/runs/49732570605);
that earlier run did not use this witness.

An authenticated X RECORD connection selects only core CopyArea requests
from the verified Wine process's own live client bases, with a fixed
length decoder, request budget, and terminal record marker. X-Resource
1.2 binds both window creation and GDI request connections to the same
local process using server-side transport PID, not a mutable property.
The bounded owned base set must match at the end; there is no all-client
recording fallback. The guarded native
wait and owned target lifetime are checked around the window capture
cohort; only a positive-size destination intersection is counted.
Public output is fixed counts (owned full requested rectangle, owned
partial, or other source), exact target unobserved, or unavailable.
The request size is not proof of actual clipping or rendering. No
request payload, IDs, screenshots or original bytes are exported.

Wine 9 uses CopyArea both for
[the GL child/pixmap flush escape](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/init.c#L246-L259)
and [the same-format GDI copy](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/bitblt.c#L809-L848).
The request does not distinguish these branches, prove success, identify
source pixels, or establish a window sample's same-generation identity.
A direct GL swap, different drawable, MIT-SHM, other request or probing
failure may be unobserved. No copy is therefore not a renderer outcome.

The separate asset-free `Synthetic Wine CopyArea route` workflow uses
the same pinned backend: reset two owned windows, paint a red patch in
A, copy that exact window-DC patch into B, and verify both X windows
independently. The generated scope accepts only that exact A→B request.
A NULL-source API failure must not add another matching request.
This exercises the transport and ownership gate, not a GLX branch or
native game parity. The passive tap avoids game/driver changes, GL
readback, extra GL waits or pixel payload copies, but Xvfb still
duplicates request records. If black disappears or cannot be reproduced
against the no-tap Full control on the same host, mark the instrumented
attempt inconclusive, not fixed.

The first generated [run](https://github.com/SMlc666/urgal/actions/runs/49769143297)
passed the pinned Wine API and independent B-window pixels but not the
exact wire receipt. In upstream Wine 9
[`x11drv_main.c`](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/x11drv_main.c#L669-L677)
opens a process-wide GDI X connection independently of its
[per-thread connection](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/x11drv_main.c#L772-L784).
The old monitor selected the window's resource allocator only, which
is not sufficient to cover the GDI request path. Even with both
authenticated connections, the exact generated test does not accept
a different source, destination or rectangle.

The [second Wine fixture execution](https://github.com/SMlc666/urgal/actions/runs/49770204338/job/153326732889)
again proved the A→B output and authenticated both local Wine X
connections, but received zero core CopyArea requests. A Win32 BitBlt
success and visible pixels do not force an X CopyArea: Wine can flush
a [window surface using either MIT-SHM or plain PutImage](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/bitblt.c#L1838-L1857),
and the driver also has a CopyPlane path.

The generated test can now identify which of those bounded request
forms actually targeted B during the already-verified A→B Win32 arm.
CopyArea and CopyPlane require the exact A→B source, destination and
rectangle. Uploads can establish only the destination and its exact or
covering rectangle, never X drawable A as their source. MIT-SHM must
reference a segment allocated by the authenticated request sender; only
its fixed packet header is used. For Core PutImage, the X RECORD server
does duplicate the generated request, including its pixels, but the
observer inspects only its bounded wire header. The test independently
reads both windows and requires no qualifying B request from the initial
A paint or the subsequent failed API operation.

The [qualified Wine fixture execution](https://github.com/SMlc666/urgal/actions/runs/49771654311/job/153331687771)
observed the window update through `shm_upload_exact_roi`, with no
qualifying B upload after the failed operation. This identifies a useful
candidate branch without implying the original uses it.

The already cache-only native Full warning arm can now add `x11_shm`
from exactly one MIT-SHM extension request type, PutImage. This shares
the existing XRes same-local-PID/terminal marker scope and CopyArea
budget. The server request is ten words; the observer copies only that
fixed 40-byte header. It requires an exact owned drawable, sender-owned
GC and SHM ID, RGB565-compatible depth/format, and a bounded source
rectangle entirely inside the declared image with the requested
destination rectangle entirely inside the actual 640×480 target. Counts
distinguish a full requested rectangle from a partial one. Missing
extension, no qualifying request, and broken witnessing stay separate.

No Core PutImage payload is selected in the native run; no attachment,
shared-memory read, source data, request IDs, or pixels are introduced
by this witness. It does not force a flush, acknowledge a server
completion, associate any particular request with a black sample, or
establish same-generation source pixels. The independent prior
root/application window capture and native wait remain unchanged.
Compare Full with and without recording on the same runner before
interpreting any apparent failure disappearance; a clean instrumented
cohort is inconclusive. The protected original route is not exercised
by the generated CI.

### Bounded X11 request/visible-change timing

[Authored Full run 80](https://github.com/SMlc666/urgal/actions/runs/49773983808/job/153339665920)
produced 23 black and 25 healthy window samples and 27 qualified
full-target MIT-SHM requests. It did not associate these requests
with particular transitions. The renderer and same-generation source
remained unobserved.

The additional optional receipt uses
[XRecordFromClientTime](https://xorg.freedesktop.org/archive/X11R7.7/doc/libXtst/recordlib.html)
for a server timestamp on each request, not the local time when Python
drains the record stream. Two read-only
[XSync SERVERTIME](https://xorg.freedesktop.org/archive/X11R7.7/doc/xextproto/sync.html)
queries bracket the existing capture burst. Before and after each
query the worker reads the same Wine tick field used to bracket the
root/application screenshots; the two clock offsets must agree within
bounded round-trip and advertised-resolution uncertainty (plus one
Wine tick). No timestamp, offset, PID, XID, or segment identifier is
published. Missing, overlong, wrapped inconsistently or disjoint
calibration cannot produce an association.

A positive count requires one full-target MIT-SHM request whose
**entire** calibrated time interval falls strictly between adjacent,
independently verified opposite-color captures. A possible second
full/partial upload or CopyArea request, or an interval touching a
capture boundary, makes the gap ambiguous instead. No gap across a
rejected capture is considered. Absence of qualifying requests is not
evidence that no graphics work ran. These are associations with the
earliest observed black onset or recovery, not submit-to-scanout timing,
source-pixel evidence, completion, or causation.

The generated-only pinned Wine control brackets a known isolated B
window recovery before and after its exact MIT-SHM ROI request and
checks the no-request initial/failed API controls. It may insert a
small guard delay around these deliberate synthetic observations; the
original worker does not. Exact live hosted testing is still necessary:
running a diagnostic can change scheduling, so disappearance of black
requires a same-host no-probe comparison and is not a repair.

[The first generated clock attempt](https://github.com/SMlc666/urgal/actions/runs/49775787473/job/153345921255)
failed before the fixture phases in Python. Its foreign-function
binding had swapped the name-pointer and counter-ID fields of
`XSyncSystemCounter`; accessing the name could therefore dereference
an XID as a pointer. The corrected layout follows the
[X.Org C binding](https://xorg.freedesktop.org/archive/X11R7.6/doc/libXext/synclib.html).
Generated CI compares every used field offset, size and alignment
against a program built with the distro Xlib headers, rejects the old
reversed layout, and then separately exercises the C and ctypes
SERVERTIME queries under private Xvfb. Both the standalone check and the
full generated fixture run with Python's fault handler enabled.

### Can the original upload provide a completion event?

[Authored Full run 83](https://github.com/SMlc666/urgal/actions/runs/49777981662/job/153353506128)
found two unique full-upload request associations with black onsets and
three ambiguous colored recoveries. The older receipt did not retain
the optional completion-request bit. The associations do not establish
whether or when an upload completed.

[MIT-SHM](https://xorg.freedesktop.org/archive/X11R7.7/doc/xextproto/shm.html)
emits the optional image-write completion event only if the request asks
for it. The event speaks to the X server's use of the upload, not to
physical display or source-generation ownership. The corresponding
[Wine 9 window surface path](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/bitblt.c#L1838-L1857)
passes `False` and calls `XFlush`, not a round-trip waiting for the server.

The existing fixed-header receipt now counts how many **already
qualified** uploads requested this event. An explicit zero excludes the
optional event as a witness for that observed request set; a missing
field in older receipts is unknown. Neither zero nor a positive
request count means completion was measured. The asset-free Wine
fixture requires the selected MIT-SHM B-window upload to have the
flag off, independently of its existing window pixels and timing
checks. Header tests also exercise the flag-on case. No subscription,
shared-memory access or timing operation is added to the original
worker.

If the flag is off, a next passive order witness would be a **natural**
[Xlib server round-trip](https://xorg.freedesktop.org/archive/current/doc/libX11/libX11/libX11.html)
after the upload on the **same** authenticated X client connection.
A request and its bounded matching reply must be tied to that connection
lifetime and unambiguous sequence, with any matching error or competing
qualified write handled before a positive result. A read from a second
X connection does not alone order the producer's requests. Test first
with generated same-connection and different-connection round-trips,
plus a competing write, and independently read the target drawable.
Such ordering still does not certify coherent source pixels, GPU
completion, composition or scanout. Never inject an extra round-trip
into the original to manufacture the condition.

### Same authored Full diagnostic with MIT-SHM disabled

`present-trace-warnings-no-shm-virtual` is an explicit owner/main,
cache-only control with `diagnostic_nosync=false`. It verifies the exact
unchanged authored Full `SR.ini` using the existing read-only profile
check. The only changed runtime input is the owned 640×480 RGB565
Xvfb's `-extension MIT-SHM`. Before Wine is bootstrapped, the authenticated
server must return a complete extension table with MIT-SHM absent (and
RECORD, SYNC, and XTEST still present). The empty-cookie query must still
be rejected. The actual game input/wait, package, trace, sample checks,
and screenshot handling are unchanged.

The control publishes `xvfb_mit_shm=verified_absent` only with a complete
existing exact-wait trace and the owned XRecord observer independently
reporting `x11_shm.status=extension_unavailable`. Unobserved uploads,
missing telemetry, and a blocked launch do not establish absence; such
an arm has only `shm_control_unverified`, no qualified capture counts
or artifacts. Original downloads, cache saves and evidence uploads
remain ineligible.

This control tests whether MIT-SHM is **necessary** for the black frames
on the hosted default Full path. Reproducing exact black with the extension
verified off rules out necessity in that condition; losing the symptom does
not identify a cause or a user-facing cure. A comparison against an
earlier hosted run is observational, not paired on one runner. Wine's
[window-surface code](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/bitblt.c#L1838-L1857)
uses the same GDI display and a core XPutImage fallback before XFlush.
The known [setup synchronization](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/window.c#L1510-L1532)
and [thread-display focus query](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/event.c#L699-L709)
do not establish a natural steady-frame round-trip on the upload
connection.

For an independent asset-free on/off precheck (no Wine or game):

```sh
xvfb-run -a -s '-screen 0 640x480x16 -nolisten tcp' \
  python3 -B tools/hosted_synthetic/test_xvfb_shm_profile.py on
xvfb-run -a -s '-screen 0 640x480x16 -nolisten tcp -extension MIT-SHM' \
  python3 -B tools/hosted_synthetic/test_xvfb_shm_profile.py off
```

### After verified MIT-SHM-off: source boundary and remaining unknowns

[Authored Full run 87](https://github.com/SMlc666/urgal/actions/runs/49784614884/job/153376321297)
verified MIT-SHM absent, reproduced 14 exact black and 33 healthy
accepted samples, and observed positive-interval front-write requests
near all five onsets and all five recoveries in its contiguous cohort.
The exact-target CopyArea and live renderer execution remained
unobserved. This excludes MIT-SHM as a necessary condition on this
hosted path. It does not identify a producer, source pixel, or commit.

The Wine surface trace's `target_unbound` says **no qualified create at
the exact sampled XID**, not “no windows, no surfaces, no uploads.”
The receipt requires an owned Wine PID/HWND mapping, exact allocated
640×480 extent, nonnull buffer/image addresses, a nonambiguous pointer
lifetime and, separately for a flush, a matching bits pointer and
intersecting bounds. In Wine 9 `window.c`, `get_surface_rect` clips to
the virtual screen and aligns the allocation by 32; the regular
`X11DRV_WindowPosChanging` allocation is for `whole_window`, skips the
root/embedded/client-window cases, and can reuse an allocation or draw
direct rather than create a window surface. `create_client_window` has
both whole and client XIDs, not interchangeable identities. The
verified app→desktop→root bracket is not permission to sample an
unbound child, ancestor or sibling. If adding metadata, separately
count no recognized create, the exact XID at a different allocation
extent, and an independently proved same-HWND alternate drawable.
None of those is a source witness or a reason to loosen acceptance.

For the CPU path, the nearest coherent candidate is the whole input
image at the exact locked [Wine surface flush call](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/bitblt.c#L1838-L1857),
after any conversion to `surface->image` but before `XPutImage` splits
it. On the qualified Noble i386 `winex11.so` the static call/return
offsets for that branch are `0xa0a0`/`0xa0a5` (executable segment
file offset equals virtual offset); the alternative MIT-SHM call is at
`0x9f81` and both branches lead to `XFlush` at `0x9f92`. These are
static branch candidates only. Other call sites of XPutImage, the
direct-draw or GL path, and all unidentified lifetimes remain unknown.
A positive interval and the present worker return do not prove this
branch executed.

Do **not** substitute a whole-frame guess from one representative
Core PutImage packet. In [Xlib PutImage.c](https://github.com/mirror/libX11/blob/master/src/PutImage.c),
`PutSubImage` bounds each request by the normal request size (capped at
65,536 four-byte words minus the header) and slices by rows. A complete
640×480 RGB565 upload is 614,400 bytes, at least three requests (up to
204 rows per request at that cap). Wire fragments do not carry an
upstream generation identifier, so adjacent matching rectangles, a
current pixmap read, or absence of protocol errors do not bind the
source from one submitted frame. The source-level XPutImage return
and XFlush do not confirm server completion.

The next **conditional generated** test should issue a known complete
non-SHM XPutImage from a locked RGB565 image and classify only
black/nonblack at the call boundary (no storage of pixels). Bind a
single writer and exact target; compare against independent drawable
and root reads after a deliberate same-writer round trip **in the
generated fixture only**. Test both a genuinely black source and a
colored source with the correct target, plus withheld/wrong target,
wrong image extent, stale generation and mixed/competing fragments.
An old nonblack source followed by a newer black generation cannot
qualify by geometry or equal sequence proximity. This supplies a
control for a future branch-bound tap, not authorization to hook
Wine, read original source memory, record original Core PutImage
payloads, or add a round trip to the authored run. No strict source-
to-commit association is available from the current native receipts.

#### Generated CPU source-to-window control

The separate `Synthetic X11 RGB565 source and drawable` workflow builds
`tools/hosted_synthetic/x11_rgb565_source.c`. It uses only generated
values, an authenticated disposable RGB565 Xvfb with MIT-SHM absent,
a producer mutex, exact full source geometry and a padded pitch. It
checks the whole current raster at the non-SHM XPutImage call without
exporting pixels; the generated writer's XSync and request bounds must
agree with that exact generation and destination before independent
reader root → window → root comparisons can qualify it. The controls
include visible black and colored uploads; withheld, partial, wrong
destination/writer, mixed-writer and pixel-identical stale inputs;
returned work with only a peer round trip; and a completed upload whose
drawable is subsequently covered. These are generated visibility checks,
not original rendering, GPU readback, physical scanout or a justification
to add a native fence.

On Wine 9 the positive-interval [DirectDraw screen write](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L117-L137)
selects a swap-chain back buffer, issues the immediate-context 2D blit,
and then submits Present. The [command-stream 2D execution](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/cs.c#L2463-L2495)
dispatches the texture blit from its op; queueing and worker return are
not backend completion. A future source-side diagnosis would need a
qualified execute path in the exact deployed Wine build. If the current
source is already CPU-mapped, [the software-blit source mapping](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/surface.c#L667-L687)
supplies format, subresource and pitch after any conversion and just
before its existing read. An already-current, direct non-BO
[SYSMEM texture location](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/texture.c#L4151-L4156)
may be another branch-bound candidate. A stale alias, nearby timestamp,
unverified worker return, or newly forced GPU readback is not a source
witness. No exact current generation, correct target, and completion
joined to independent pixels means `FRAME_NOT_JOINED`.

#### Generated Wine 9 DirectDraw Flip profiles

The independent, asset-free `Synthetic Wine 9 DirectDraw Flip` job builds
a PE32 DirectDraw7 fixture and uses a fresh authenticated 640×480×16
Wine virtual desktop for each arm. The only intentional API difference is
`Flip(front, NULL, 0)` versus `Flip(front, NULL, DDFLIP_NOVSYNC)`. In
[Wine 9's flag decoder](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L1215-L1229)
these select 1 and 0. A [primary flip](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L1289-L1295)
requires exclusive mode; this [dispatch after renaming](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L1352-L1365)
then calls the front-buffer update. The [qualified foreground update](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L117-L137)
queues Present only with a positive interval. A different live route
does not count as this specific arm passing.

The fixture writes and reads back a known full raster **while its actual
attached RGB565 back buffer is locked**, then presents colored and black
controls, paints another source without flipping, and finally presents
that second color. A result requires the exact owned HWND/XID and
cooperative trace, exact ordered Flip/front-write/Present request shape
for the arm, and two independent uncovered root → client → root
comparisons of the entire raster. The DirectDraw Flip return and bounded
GetFlipStatus result are recorded as API statuses only; neither is
backend completion or scanout. In the [Wine 9 implementation](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/ddraw/surface.c#L3099-L3120)
the latter already returns success for this flag without waiting for a
backend event. A missing mode, RGB565 allocation,
exact interval branch, ownership, API status or independent pixels
refuses rather than silently choosing another route. This isolates API
flags in generated Wine fixtures, not original Full/NoSync configuration,
native Windows behavior or physical display timing.

The [first hosted generated result](https://github.com/SMlc666/urgal/actions/runs/49818398580/job/153493795938)
observed the positive arm's color, black and withheld checks, then refused
the next color at the independent destination-pixel gate. The NoSync arm
observed all four. That reproduces a generated interval-dependent
asymmetry on one runner, not the original game's root cause; the initial
refusal did not tell whether capture was unavailable or what was visible.

The follow-up keeps the old sequence and can run `--no-withhold` in a
fresh display/prefix per arm. Phase 3 still has the same no-Flip deadline,
expected black pixels and empty route delta, but does **not** lock or
prepare the next backbuffer. Phase 4 still fills and presents the same
second color. Both sequences must independently pass; one cannot
overwrite a refusal in the other. A fixed failure receipt classifies the
last qualified sample and makes at most two explicitly **post-refusal**
read attempts. Only after focus, ownership and ancestry checks do these
separate root, named desktop and exact child reads in one server bracket,
and they distinguish equality/divergence, black, prior color, next color,
other, or an unverified scope/read. They disclose no imagery and cannot
turn an earlier refusal into acceptance or establish first-frame timing.

[The hosted follow-up](https://github.com/SMlc666/urgal/actions/runs/49819879143/job/153499043066)
found an actual black phase-4 raster, not just missing samples: the
positive arm's last qualified bracket was black and both deferred
root/desktop/child brackets agreed on black, independently in the
baseline and no-withhold sequences. Both generated NoSync sequences
recovered to the exact second color. Skipping phase-3 CPU preparation
therefore did not prevent this generated failure. This does not show the
source consumed at the failing phase-4 backend or explain the original.

A manual, generated-only `ddraw_stage4_detail` workflow input (CLI
`--trace-detail`) reruns the baseline with a bounded private `+wgl`
trace. Ordinary PR checks do not enable it, and a black independent
destination remains a failure. The fourth-phase label requires the
existing exact HWND/XID and route receipts, one pinned swapchain and
submission thread, earlier qualified generation boundaries, and an
unambiguous worker thread/ordered backend sequence. It exposes neither
handles nor raw trace, and can say `not_joined` if the exact stage cannot
be bound. A WGL entry qualifies only when its HDC matches the exact
same-thread GL context-ready line; it is not a server exchange.

This ordering follows Wine 9, not guesses from the tail's wording:
[command-stream Present](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/cs.c#L627-L683)
calls the backend before its optional frame-duration message, which
normally has no first-frame value. The
[GL path and fallback](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L536-L589)
share a tail after either GL or GDI fallback, and the
[X11 WGL entry](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/winex11.drv/opengl.c#L3109-L3178)
logs before drawable lookup, then can take materially different GLX,
copy or flush routes. Even a matched driver entry and returned worker
cannot distinguish exchanged black from a stale or already-black source.
Real X11 exchange evidence would need an independently bound exact
drawable and route-specific request/completion; no single GLX message is
required by every path. A post-flip primary DirectDraw lock is not that
source witness either: it can load/map a different location after the
operation. A current CPU source at the actual executed Wine branch,
correct destination/generation and independent completion remain
separate requirements.

The [first hosted generated stage-4 route trace](https://github.com/SMlc666/urgal/actions/runs/49821942144/job/153506407794)
reported a positive queue, GDI copy entry and returned worker, with no GL
tail. The black root/desktop/client raster still refused. The
[Wine 9 no-3D backend](https://github.com/wine-mirror/wine/blob/wine-9.0/dlls/wined3d/swapchain.c#L1167-L1237)
exchanges the two DC/bitmap/memory slots and calls the front-buffer
updater's GetDCEx → BitBlt → ReleaseDC, ignoring BitBlt's BOOL. Neither
the copy-entry line nor the worker return establishes that a copy
succeeded, used the expected destination, or carried the known source.

For the generated positive profile only, the manual
`ddraw_stage4_gdi` setting (CLI `--gdi-relay`) adds the i386 BitBlt
relay grammar previously exercised by the generated two-window route,
filtering the callee to `gdi32.BitBlt` and callers to `wined3d.dll`
in the disposable fixture prefix. The package PE hash and the generated
process's private loaded system-module base must bind the return address
to the qualified build's exact RVA `0xdc47f`, just after BitBlt in the
front-buffer updater (there are other BitBlt sites in Wined3D). Only one
call/return pair between the fourth-phase exact GDI worker markers can
qualify. Return site/thread must agree, and current GetDCEx/HWND plus SET_DRAWABLE can classify a
fresh exact drawable or a revalidated cached DC return. A different
exact HWND, an alternate drawable, or a missing mapping is not silently
treated as the sampled client. The fixed receipt can distinguish a false
return, an empty/other copy rectangle, and a mapped true return without
exporting handles or pixels. A true return is not display completion;
the source DC's pixel generation is still unverified. The independent
pixel gate and its refusal remain unchanged, and an unavailable or
ambiguous relay does not replace them.

The [generated stage-4 relay](https://github.com/SMlc666/urgal/actions/runs/49824828987/job/153516819319)
subsequently qualified a true full-origin SRCCOPY with an exact cached
destination HDC. All three independent X11 surfaces still agreed on
black. That rules out a false return or unbound destination for this
generated call; it does not verify what the renderer selected as source.

The [disposable cooperative source recipe](../hosted_synthetic/wine9_ddraw_source/README.md)
contains a test-only patch against the exact signed Noble Wine source.
It carries actual DIB creation provenance and classifies the selected
direct CPU raster before the existing phase-4 copy. It is not yet a
linked or live-run custom Wine path, and remains separate from exact
X11 request/completion and original-game evidence.
