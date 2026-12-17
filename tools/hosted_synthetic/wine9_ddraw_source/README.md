# Generated DirectDraw source probe for a disposable Wine build

This is a cooperative source patch, not a hook or an ordinary Urgal
runtime change. It is not wired into the stock pinned-Wine job. It must
never be used to launch an authored game or installed over a user's Wine.

## The boundary

The generated positive fixture has already shown a phase-4 full SRCCOPY
to the exact cached HDC returning true while independent root, named
desktop and client pixels remain black. That is not a source-pixel
receipt. The patch attaches small provenance metadata when
`wined3d_texture_create_dc()` passes a direct SYSMEM address, pitch and
format into `D3DKMTCreateDCFromMemory()`. It follows the DC and bitmap
through the no-3D Present exchange. Just before the existing BitBlt,
it checks the actual HDC-selected bitmap, original address/pitch,
current heap allocation, exact raster/masks, no mapped resource, and
exact rectangle. It only reads that already-owned CPU allocation; it
does not map a BO, force a readback, add a fence, or read other memory.

The public `DIBSECTION` query itself normalizes stride and height, so it
must not be used to infer the pitch or orientation. This patch takes the
pitch from the matching DC creation and the top-down layout from Wine
9's memory-DIB constructor. The fixed label is one of `color_next`,
`matches_prior_black`, `other`, or `unverified`. Black matching the prior
raster does not prove what made the source black. `sysmem_valid` is a
separate logical-location bit, not proof of presentation or freshness.

## Reproduction boundary

1. In a disposable build environment, obtain Ubuntu Noble's exact
   `wine 9.0~repack-4build3` **source** using signed Ubuntu APT source
   indexes. Extract the DSC and its archives with `dpkg-source -x` so
   the packaged quilt series is applied. Use a fresh snapshot; we
   verified the signed Noble release/index chain, not just a copied
   tarball. Confirm the distribution version before patching.
2. From that source tree run
   `patch -p1 --dry-run < /absolute/path/wine-noble-cooperative-source.patch`.
   Apply the patch with the same command without `--dry-run`, and copy
   `urgal_ddraw_source565.h` into `dlls/wined3d/`. Build the private
   **i386** Wine variant using the usual package build dependencies and
   package/autotools bootstrap, for example
   `dpkg-buildpackage -b -a i386 -uc -us` in a matching Ubuntu i386
   build environment. The distro source removes generated data and
   configure, so a source extract alone cannot build this module.
   Do not deploy that build into the user's Wine or the stock workflow.
3. Adapt a **private, asset-free** fixture runner to use that known
   custom installation and fresh 640×480×16 private prefixes. The
   checked-in stock runner hard-codes distro package/model assertions
   and is deliberately **not** a custom-library loader. Record
   source, flags, compiler, and private module hashes, and make a
   probe-disabled run of the same generated fixture under the same
   custom build first. It must still reproduce the positive-black vs
   NoSync-color contrast to credit any instrumented observation.
4. Only after the owner reviews this separate diagnostic, invoke
   `run_visual_baseline.py --cooperative` in the same sealed generated
   package environment. It reruns both disabled sequences first. If
   either reproduction fails, it does not enable the source channel.
   Each enabled sequence uses fresh positive and NoSync profiles and
   the same generated PE and installed package; the channel is
   positive-only at the phase-four API (NoSync is the quiet control).
   The authenticated PE arms the opt-in with its already-created HWND.
   At the existing copy, Wine requires that HWND to equal the
   swapchain's destination and `WindowFromDC` of the actual BitBlt DC.
   The source classification is read before the unmodified copy; it
   and the actual API Boolean are traced after it. Only one fixed
   source+copy pair between the authenticated phase-four copy-entry and
   returned worker may qualify. The exact HWND↔XID and root,
   named-desktop, and client X11 evidence are obtained independently.
   Neither the API Boolean nor the HWND comparison claims an X server
   request, completion fence, or scanout. No stock DLL RVA is assumed.
5. Source classification, X11 request/route, server completion and
   independent root/child pixels remain separate. A next-color source
   plus continued black would narrow the generated loss to a later
   boundary. A black source is not proof of timing, allocation reuse,
   or this same cause in the original. If the instrumentation changes
   the outcome or cannot bind current storage, do not infer either.

## Local pure controls

```sh
cc -std=c11 -Wall -Wextra -Werror -O2 test_source565.c -o /tmp/urgal-source565
/tmp/urgal-source565
```

The test checks the actual generated quadrant pattern, prior black,
each last-pixel mismatch, poisoned padding, invalid pitch and short or
null buffers. The same helper is included by the proposed Wine patch.
No output contains pixels, addresses, pixel checksums or raw trace data.

Validation to date: the diff dry-applies to the exact package source
after its distro patch series. The patched `texture.c` and `swapchain.c`
were compiled as i386 COFF translation units using signed Noble
`libwine-dev:i386` generated headers, Wine 9 tagged WGL/Vulkan helper
headers and an authenticated MinGW toolchain. This is a compile-only
check, not a linked DLL or a qualified installation. The generated PE32
fixture and pure classifier also built. No cooperative live source
label has been observed.

### Build-only feasibility (no runtime claim)

The distro's [official i386 build 27994904](https://api.launchpad.net/1.0/ubuntu/+source/wine/9.0~repack-4build3/+build/27994904)
was a native i386 chroot on amd64. Its [build log](https://launchpad.net/ubuntu/+source/wine/9.0~repack-4build3/+build/27994904/+files/buildlog_ubuntu-noble-i386.wine_9.0~repack-4build3_BUILDING.txt.gz)
reports 25m22s and 3,252,560k of build disk after setup, four jobs. Host
bootstrap, apt, current hardware, and any subsequent display test are extra;
budget 45 minutes and at least 8 GiB free for a first package proof, not a
20-minute SLA. That historic unmodified build does not make a new package
reproducible byte-for-byte.

1. In a disposable **Noble i386** native chroot or existing i386 builder on
   amd64 (e.g. `linux32`, with signed Noble `main universe` binaries and
   sources enabled), install `build-essential fakeroot file patch` and run
   `apt-get build-dep wine=9.0~repack-4build3` as the chroot's package
   administrator. Read build-deps from its matching source entry; do not try
   `dpkg-buildpackage -a i386` in the default amd64 runner. In the historic
   build, GCC was 13.2.0-23ubuntu3, MinGW 13-win32 and Autoconf 2.71-3;
   current signed package revisions can differ and should be recorded.
2. Fetch only the three matching public source files into a private staging
   directory. [Ubuntu source pool](https://archive.ubuntu.com/ubuntu/pool/universe/w/wine/)
   paths are `wine_9.0~repack-4build3.dsc`, `wine_9.0~repack.orig.tar.xz`,
   and `wine_9.0~repack-4build3.debian.tar.xz`. The script independently
   checks their pinned SHA-256 values from the authenticated Noble Release
   `universe/source/Sources.xz` before extraction. No archive can be
   substituted based on name alone.
3. As a normal build user **inside** that chroot, invoke:
   `./build-noble-i386.sh package "$archives" "$new_workspace"`.
   `prepare` runs integrity/extraction/patch checks on any Linux host with
   dpkg-dev; it never builds. `link` is an optional faster **build-only**
   attempt keeping the same native prerequisites and distro generation, then
   asking Make for `dlls/wined3d/i386-windows/wined3d.dll`. The ordinary
   package build produced this target; its standalone dependency closure has
   not been exercised. Never put a link-only DLL into a packaged Wine.
4. The package path uses `dpkg-buildpackage -us -uc -B -rfakeroot`. The
   repacked source has no `configure`: normal debhelper runs
   `dh_autoreconf -a` → `autoreconf -f -i` before the distro configure
   override regenerates Unicode, request headers, OpenGL/Vulkan, icons and
   related sources. There is no need to bring over an upstream-generated
   configure script. Its verified native flags include `--with-gnutls`,
   `--without-oss --without-sane --without-netapi --disable-tests`,
   `--enable-werror --enable-maintainer-mode --with-mingw ZLIB_PE_LIBS=z`,
   and the distro i386 install directories.

The script requires an actual linked i386 PE DLL with the cooperative marker;
package mode additionally checks that the marker reached the i386 libwine
package. Its receipt always says `runtime=not_run`. Keep the custom packages
and loader together in a disposable test chroot; only a separate generated
Wine/Xvfb run with the same custom build disabled and enabled can judge
preserved reproduction and consume a live marker. The build script performs no
installation, starts no Wine process, and uses no game resources.

### Hosted build-only job

`Generated Wine Noble i386 build` is limited to the canonical same-repository
`dot/51-synthetic-wine-ddraw` draft branch against `main`; explicit dispatch
also requires that ref and a true build-only input. No protected secrets are
referenced; there is no cache, artifact, or game download. It bootstraps a
native-signature-checked Noble i386 `buildd` chroot using Ubuntu's
`debootstrap=1.0.134ubuntu1`, the installed Ubuntu archive keyring and its
fixed HTTPS archive, then resolves exact source-version build dependencies via
signed Noble `main universe`. `linux32` is required before entering the
chroot; the actual build user is unprivileged. Build logs, archive bytes, and
packages stay in the disposable runner; only fixed stage receipts and
`runtime=not_run` are emitted. The chroot never installs or launches Wine.

### Optional generated cold-module smoke

The build-only default still never installs or launches Wine. On the same
canonical diagnostic PR, the explicit `generated-wine-cold-smoke` label (or
the additional workflow dispatch input once the workflow is registered) also
tests whether the custom build can load into an empty Wine prefix. This
stage uses only that job's **paired** native i386 `libwine` and `wine32`,
installed in the disposable build chroot with Ubuntu's signed i386 Xvfb,
not ambient or packaged stock Wine. It binds the installed package records to
the fresh archives and independently checks SHA-256 of the PE and Unix
modules, loader and server. No package, digest or raw log is uploaded.

The small generated PE loads only the named `wined3d.dll`, then separately
checks its expected Win32 path, image allocation, read-only mapped memory,
and the unique marker at the exact RVA derived from the package. A shifted
probe is an actual second bounded read in **the same already loaded module**
and must mismatch. The generated PE cannot emit the accepted receipt unless
both controls execute; package, loader, Xvfb or early runtime failures cannot
count as a negative. Xvfb is cookie-authenticated and time-bounded within
the same chroot, and an exceptional wineserver cleanup cannot count as a
passing smoke. The output is `visual=not_run`: neither control renders
the known DDraw phase or classifies its pixels. The asset-free amd64
observer/custom i386 runtime bridge and baseline-must-reproduce gates remain
a separate next stage.

The cold option first exercises the actual chroot tools as the builder
**before** the long custom package build: the expected native architecture,
user/home, Linux device and entropy access, fixture compilation, cookie
authentication (including a denied unauthenticated client), 16-bit Xvfb,
and local receipt stream separation. A failed preflight never starts the
Wine build. This infrastructure check does not run Wine. After the build,
the refusal vocabulary distinguishes package manifest, marker lookup,
compile, display startup, Wine process, fixed in-PE checks, exact receipt
and teardown. Only this bounded vocabulary reaches the public Action log.

The earlier generic `cold_boot` refusal did not prove that the PE ran.
Noble's `xvfb-run` combines its subprocess's stdout and stderr, and Wine
can print fresh-prefix messages on stderr even with tracing disabled.
The fixture's stdout must be redirected **inside** the wrapper, separately
from that infrastructure output; the generated preflight exercises that
separation with deliberate stderr noise. The final receipt admits one
exact line terminated by LF or Windows CRT CRLF, and never accepts
a loader failure as the shifted-marker negative.

The next exact package run had passed the authenticated display preflight
and package custody, but reported only a generically masked teardown
refusal. Ubuntu Noble's `debian/patches/fixes/temporary-directory.patch`
changes `include/wine/server_tmpdir.h`: when `/run/user/<uid>` is absent,
it borrows the `TMPDIR` pointer from `secure_getenv` and frees it. A
separate local generated no-client control ran the official signed i386
`wineserver32` under QEMU: an owned empty Wine prefix with `TMPDIR` set
aborted with status 134 (`free(): invalid pointer`); its fresh counterpart
with the variable absent exited zero. An absent prefix exited zero either
way. This proves a scope-specific distro failure mechanism, not where the
previous hosted run first failed. Unset `TMPDIR` only for the Wine process
and same-prefix wineserver children; Xvfb, authorization and tooling retain
the private temporary directory.

The primary fixture result, server teardown and scratch removal now have
independent, fixed receipts. Any failed cleanup blocks the public accepted
cold result even if the primary marker was qualified. Absent preflight or
failed-launch prefixes are not killed. Exceptional teardown recovery is
separately labeled and not an accepted smoke.

### Generated visual bridge, source scan disabled

The cold receipt remains one unrelated no-visual result. The visual
entry point is `wine9_ddraw_source/run_visual_baseline.py`, with no game
or arbitrary PE parameter. It compiles the checked-in generated
`wine_ddraw_fixture.c` itself. The build-time marker RVA comes from the
same-job installed package bytes; the rendering PE must prove the marker
in the actual read-only mapped custom module, with both DirectDraw DLLs
loaded from the Wine system directory, before emitting its existing
window/readiness receipt. This is module identity, **not** a live source
pixel or cooperative marker receipt.

A future explicit generated job should build the paired i386 packages
inside the same runner's Noble i386 chroot, but install them together
only on that disposable **Noble amd64** runner. The i386 signed indexes
lack several dependencies of this existing Python/X11 observer. Do not
install alongside stock Wine or copy a single DLL into a stock loader.
Install signed amd64 observer dependencies (`xvfb xauth x11-utils
xdotool python3-pil python3-numpy libgl1-mesa-dri libglx-mesa0` and
`gcc-mingw-w64-i686-win32`), enable i386 signed runtime dependencies,
stage only the root-owned 0644 paired same-job packages beneath a new
root-owned 0755 `/run/urgal-ddraw-visual`, and install them from that
directory with no Wine recommendations. The root-only
`seal-visual-package.sh` does not install or launch anything: it
compares installed package records and payload hashes against those
archives, including the package's own loader and server, and creates
the fixed destination manifest without overwrite.

Invoke the generated runner as the unprivileged job user with the tools'
normal public tree, a private Actions scratch environment, and a total
timeout, once per sequence:

```sh
timeout --foreground --kill-after=25s 220s /usr/bin/python3 -B \
  tools/hosted_synthetic/wine9_ddraw_source/run_visual_baseline.py
timeout --foreground --kill-after=25s 220s /usr/bin/python3 -B \
  tools/hosted_synthetic/wine9_ddraw_source/run_visual_baseline.py --no-withhold
```

The wrapper never uses the ambient Wine command/registry/server or
receives a profile log as input. It preserves the pinned
640×480×16 owned Xvfb, exact HWND↔XID proof, authenticated generated
phase command bytes, exact public Flip/worker trace and RGB565 raster
checks. The probe activation and debug channel are absent on both sides.
Positive (Full-style interval) and NoSync each use a fresh prefix,
authenticated display, and owned fixture. A stopped or misbound window,
wrong module, no visual sample, unexpected raster, uncovered-surface
disagreement or teardown failure cannot qualify a contrast. Positive
needs an independently held black phase-four failure against the strict
expected-color oracle and an exact GDI worker-return classification.
NoSync needs all four visible stages, including exact next-color.
The published `REPRODUCED_DISABLED` is only that reproduction
prerequisite. It does not certify phase-four visual parity, explain the
loss in this generated reproduction, or establish anything about the
original game. Until both generated sequences qualify, do not start the
cooperative source scan. No workflow or uploaded output is added here.


Locally, `cc -std=c11 -Wall -Wextra -Werror test_custom_visual_identity.c
-o /tmp/urgal-visual-module-test` exercises the exact PE identity helper
with generated read-only/bad ABI records; it is not evidence that the
Win32 fixture compiled, loaded or rendered on the runner. Run the local
Python controls with `PYTHONPATH=../../sr_runtime_observer:.. python -B -m
unittest test_visual_baseline test_cold_marker` from this directory.

The optional hosted connector, when enabled by the repository owner, uses
the separate `generated-wine-visual-baseline` **labeled event** on the
canonical same-repository diagnostic PR, or the explicit visual dispatch
input together with the existing build authorization. Head updates
and synchronize/open/reopen events do not start any heavy build. The
separate cold-smoke labeled event/input cannot start visuals; the explicit visual mode does
not run the cold-module fixture. Before building it checks the outer AMD64
dependencies, PE compilation, pure negative controls, and a stock-free
authenticated 16-bit display. The outer APT wrapper uses only the
Ubuntu source file already provided by the hosted Noble runner,
excluding supplementary feeds, and keeps standard job-local lists and
package cache. It refreshes indexes at bootstrap and again after adding
i386, not at the later package install. Signed indexes and download-only
operations have a bounded timeout and one timeout-only retry with the
same options. Final installs are untimed. Repository tooling is
cache-only; the two positional same-job archives use ordinary install
after staging, since `--no-download` can lose their absolute local paths.
An unprivileged two-marker-package control exercises those exact local
argument semantics before compiling Wine, without host packages or
network sources. Fixed stage and reason receipts distinguish archive
resolution and dpkg refusals from update/download failures and missing
visuals. After building, it copies only that job's
two exact i386 packages out of the still-live build chroot and installs
them together on the disposable runner, seals their custody, then invokes
both generated sequences while the packages are still present. The only
published output is the existing bounded profile and comparison receipts;
packages, trace files, and frames are not artifacts. The hosted
connector still does not invoke the new source diagnostic or change
its trigger; the optional entry point is standalone. Source classifications
are fixed: `source_next_color`, `source_prior_black` or `source_other`
all mean a qualified source at a true API-owned BitBlt alongside
independent continued-black evidence, not delivery. A visibly changed
contrast is `probe_perturbation`, and ambiguity, missing worker/label,
or unavailable evidence is `source_unverified`. No linked enabled
visual run has been qualified by the generated local protocol tests.


The distinct opt-in GitHub label `generated-wine-cooperative-source` runs the
generated-only `--cooperative` entry point with the same pinned package and
custody checks. The wrapper prints only fixed labels. After both disabled
comparisons qualify, each enabled profile reports
`SYNTH_CUSTOM_DDRAW_ACTIVE=sequence:profile:optics:source:reason`. For
example, `markers_absent` means the phase-four monitor found no complete
custom marker, not that the source was black. A `layout_*` refusal
means both markers joined but a creation or live guard refused the
backing layout: for example, `layout_create_extent` is the original DIB
extent gate, and `layout_source_rect` is the rectangle gate on the actual
BitBlt path. Neither classifies a partial raster or guesses its pitch.
These rows diagnose failures and do not replace the two existing
`SYNTH_CUSTOM_DDRAW_SOURCE` verdicts. No Wine stderr, paths, identifiers,
or pixels are relayed.
On that job the two disabled sequences run before any opt-in profile, under
one bounded experiment. A normal head update or ordinary visual baseline
does not run the cooperative source probe. Successful Win32 API ownership
and return still do not prove an actual X11 copy or original-game parity.

### Package marker and trace format

The package build, cold PE RVA check and generated fixture's mapped-module
check use the exact current format, including `layout %s`. A trace format
change requires updating all three layers; the previous format is not evidence
for this build. The generated test binds these checks to the patched trace
source. A failed package job prints one fixed last checkpoint so the next
run can distinguish compile failure from a linked or packaged marker refusal.

The hosted generated run 14 accepted the rebuilt package but refused source
classification as `layout_source_allocation` on both positive runs (with and
without fixture withholding); its NoSync controls advanced and stayed quiet.
That earlier label combined two checks. The build now separately classifies
pointer inequality, allocation-span inequality, or both. All three still
refuse before reading pixels. In this Wine build, the GDI flip rotates
DC/bitmap, heap address and the private probe's creation receipt; it does
not rotate the subresource span with those fields. This explains why a
span mismatch is plausible but does not establish which check failed on
run 14, or what the original game's Full presentation did.

Run 15 distinguished the allocation mismatch in both positive sequences:
`layout_source_allocation_pointer` means the recorded span still matched but
the creation tag differed from the current texture's aligned address. At
that boundary, Wine 9.0's no3d present swaps the DC, bitmap and aligned
`heap_memory`; its separate allocation owner is not swapped here
(`dlls/wined3d/swapchain.c:1328-1339` in the unmodified Noble source).
The command stream's post-present `DISCARD` can evict a back texture's only
system-memory location. The memory DIB retains the address supplied at
creation rather than querying the texture each time. This explains why
the live allocation and DIB tag can separate; it does not establish
which allocation was live at the sample or which pixels reached the copy.

On that exact former pointer refusal, only the selected bitmap and
`GetObjectW` RGB565 DIB metadata are queried. Fixed suffixes
`current_heap`, `creation_tag`, `neither`, and `metadata_unavailable`
describe identity only. Each remains `source_unverified`; none permits
source pixel reads or relays addresses. No conclusion transfers to the
original game's Full mode from this generated fixture alone.

### Generated allocation-lifetime discriminator

Run 16 observed `layout_source_allocation_pointer_creation_tag` in both
positive profiles: the selected DIB reported its creation address, not
the texture's current aligned address. Neither value establishes the
allocation's lifetime or any pixel contents.

In pinned Noble Wine, Draw's swap effect is DISCARD (`ddraw.c:587`).
The no3d present swaps the DC, HBITMAP and aligned view, but not the
allocation owner (`swapchain.c:1328-1339`). After the copy, the worker
marks the back location DISCARDED (`cs.c:699-704`); only conditional
SYSMEM eviction actually asks the allocator to release it
(`texture.c:662-703`, `resource.c:362-369`). Later preparation can
allocate a new generation. The memory-DIB wrapper does not own that
allocation (`win32u/dib.c:1578-1594,1654-1700`). These are separate
operations: marking discarded does not prove eviction, freeing the
DIB wrapper does not prove freeing its memory, and a successful
HeapFree does not prove page decommit or the sampled pixels.

This extension tracks at most 16 non-reused epochs for this explicitly
enabled positive RGB565 OWNDC fixture. The epoch identifies the allocator
owner; the DIB's creation epoch is recorded only when its address really
matches that owner. The sampler sees only whether the recorded birth is
live, released, still releasing, release-failed, untracked or ambiguous,
plus whether one of the retained front/back owners accounts for the
current view. `released_address_reused` needs an observed successful
release and a different retained live epoch with the same creation address.
Missing/exhausted metadata is untracked. An equal current view and DIB
address is outside this former pointer-refusal diagnostic; it is not
reclassified as a separate lifetime here.

Only if both disabled cases qualify, the active positive still retains
black with the exact creation-tag refusal, and active NoSync stays quiet
and colored does the adapter publish a fixed `SYNTH_CUSTOM_DDRAW_LIFETIME`
line for that sequence. The old source refusal and exit gate are
unchanged. Nothing dereferences a refused buffer, exports an address,
changes the copy, or transfers any conclusion to the original game.

The generated control distinguishes two extra fixed birth results:
`released_before_guard_present_discard` records successful logical release
by the command stream's **post-present backbuffer discard** path before the
same DIB birth epoch's later source guard, while
`released_before_guard_unattributed` records the same order without that
specific caller. Texture discard's location flag by itself is not release;
the qualified eviction must actually reach a successful heap operation. If
the two snapshots disagree, the original `released` result remains and
does not timestamp release before the guard. An address reused by another
known allocation and contradictory owner records retain their original
classifications. The probe does not read refused buffers or run on a game.

In the pinned Wine source the command stream submits the present backend
before its own post-present discard (cs.c:699–704 before patch); that
discard can release an epoch visible to a *later* present, not earlier in
the same worker function. Other texture/cleanup paths can also reach heap
release, so do not infer the caller from a later location flag. A qualified
copy and a prior logical release are not proof of uploaded bytes, kernel
page state, or original-game causation.

A refined `released_before_guard_present_discard_first` or
`released_before_guard_present_discard_second` qualifies only after exactly
two tracked-swapchain discard attempts before the phase-four copy guard
and with two earlier authenticated GDI workers on the same swapchain. They
are fixture presents 1 and 2 (step 3 cannot enqueue a present). Failed,
unattributed, reused-address or uncertain history retains the older
classification. This is a passive chronology control, not a pin, DIB
refresh, change to copy or upload, or claim about the original game.

A preservation-only control is not sound here: backing liveness would
change, but the persistent selected DIB would still differ from the active
view, and deferred release can change replacement allocation. Do not pin,
retain, redirect or inspect the refused image. The closest read-only
control is `released_first_ingress_active:back_owner` when the same
first-discard refusal also has one completed unscaled 640x480 RGB565
CPU copy into a tracked live allocation in the final fixture aperture,
and that exact allocation is the current front view, retained as a back
owner and distinct from the selected DIB's birth. A missing, partial,
extra, reused or unowned ingress does not qualify. It refines the existing
receipt only under the previous controls and copy/optical custody. This
proves a CPU copy into a joined active view, not its pixel values, the
bytes GDI used, a presentation fix, or original-game behavior.
