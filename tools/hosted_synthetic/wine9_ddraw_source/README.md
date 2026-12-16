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
4. Opt in with `URGAL_SYNTH_DDRAW_COOPERATIVE=1` on the known
   `wine-ddraw.exe` and enable its `urgalddraw` Wine debug channel only
   on that generated process. The PE clears an inherited phase tag and
   sets it just before positive phase-4 Flip, keeping it active while
   the worker can execute. The patched no-3D path emits only a fixed
   classification just before the existing BitBlt. Require one marker
   on the same worker within the proven generation's exact GDI copy and
   completion-bracket candidate, independent exact X11 observations
   still black, and the unchanged strict oracle. Compare against an
   explicit black and color fixture source and reject duplicate or
   unbound markers. The patched DLL needs its own exact returned-site
   RVA and module digest; **do not reuse** the distro binary's hash or
   RVA 0xdc47f in `--gdi-relay`. Until the custom runner and these gates
   are validated, there is no live source receipt.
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
