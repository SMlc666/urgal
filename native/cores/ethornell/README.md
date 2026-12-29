# Ethornell native core integration

See the [accepted rendering matrix and verification contract](../../../docs/ETHORNELL_RENDER_MATRIX.md)
for covered operations, exact hosted evidence and explicitly unqualified gaps.

The BURIKO/Ethornell adapter uses the pinned public `ethornell-rs` embedded
runtime rather than a second implementation of the script VM, archive decoder,
mixer or renderer. It exposes the common Urgal V1 core ABI from a separate
dynamic library. The normal launcher probes a real system archive, selects
the native core, resolves patches through the common catalog, and submits
the runtime's immutable CPU frame to the common framebuffer. No standalone
window, audio device or second GPU runtime is required.

## Boundaries

- The native library supports explicit CPU and RenderIR modes. RenderIR
  compiles the actual native graph into `urgal.render.affine.v1` commands
  and immutable native source texture views (ABI IR version 2); the shared
  host owns streams, stable texture IDs/revisions and leases. This mode
  produces no complete CPU framebuffer. Native graph bitmaps are copied
  once when a mutable source revision changes; newly owned glyph images
  transfer their existing allocation. Unknown native blends fail explicitly.
  The ordinary Godot consumer is verified for the generated matrix below;
  unrecovered operations and original-title behavior remain unqualified.
- Keyboard, pointer, resize and quit enter the normal native event path.
  Audio is native mixed stereo PCM, delivered to the host with independent
  per-instance ownership and a bounded queue.
- Archive streams require the optional owned read-descriptor VFS extension.
  The current SAF provider lacks this capability, so Android device/SAF
  support is not advertised. ARM64 compilation and link are a distinct gate.
- Enabled patch overlays are projected exactly once. Disabled and selected
  physical manifest origins are excluded from base inventory; the selected
  virtual overlay is mounted through the host. Unknown override categories
  are rejected. Saves use only the explicitly provided, separate `@save`
  namespace. The core acquires the host's optional VFS session-writer
  capability before restoring saves; an older host with writable storage
  but no exclusive lease is unsupported. The local host uses exact native
  directory identity with operating-system cross-process ownership and
  releases it after runtime teardown. Concurrent participating same-root
  sessions refuse before save restore. This does not lock other applications
  or network-distributed writers. Missing save authority is an explicit
  failed save, never the game directory.
- Native modal responses and IME text entry are not implemented. A required
  modal response fails explicitly and is never selected automatically.

## Reproducible source-only verification

On Linux or Windows, install the pinned Godot 4.7 and the public test font
as in `Ethornell Rust Core CI`. From a source-only checkout with the pinned
public submodule materialized, run:

```sh
python -B tools/run_ethornell_native_ci.py --godot /path/to/godot --scratch /new/path/outside/project
```

The runner compiles the real dynamic core and GDExtension, exercises the
production C ABI using authored ARC20/BP fixtures and the upstream synthetic
440-Hz test signal, then launches the same fixture through the ordinary
Godot launcher. It verifies actual frame changes, retained immutable leases,
input, synthetic PCM, independent saves and patch selection, and checks explicit
no-provider/modal refusal. The same real authored interactive VM executes
separately in CPU and native IR mode: complete source bitmap bytes, native PCM,
actual accepted input/save/quit, immutable retained texture leases and denied
wrong releases are compared. The upstream generated eight-case independent WGPU oracle
covers affine geometry, sampling, recovered blends and native styled text. No commercial game or extracted game audio is
required. This test does not establish commercial-title compatibility,
original-runtime parity, Android device compatibility or unrestricted CPU/GPU parity.

The Android build uses the common native core cross-build helper:
`bash native/cores/ethornell/build_android.sh` with the pinned Android NDK.
See the CI workflow for the ARM64 library/export/16-KiB alignment checks;
the library link alone is not an APK or an on-device test.

## Shared hardware presentation gate

A normal graphical Godot installation selects native RenderIR when an actual
RenderingDevice and the native capability are present. A CPU-only host remains
an explicit compatibility path. The hardware compositor lowers the typed
native affine plan into one real ordered raster draw list, using the common
immutable texture bindings, shared sampled texture cache, device command
lifetimes and resident RGBA8 target owner. It does not materialize or submit a
software framebuffer for ordinary frames. Unsupported native blend selectors
are explicit failures, not a silent approximation.

The Linux CI builds the real core once and exercises normal builtin launcher
input, PCM, two patch configurations, retained save writer and quit on both
CPU and real hardware modes (the hosted Vulkan software device is a real
GPU API implementation, not a phone-performance measurement). Its independent
WGPU job generates eight source-authored typed-plan cases, including native
f32 fractional scissor edges, and actual WGPU reference pixels. The generated
manifest records the actual independent WGPU backend; the runner then
explicitly exercises the common
Godot Vulkan hardware renderer with
explicit resident captures and displayed canvas comparison. Both complete
pixel stages are gated; unknown blend, wrong owner and headless GPU absence
are failures rather than substitutes. Android still requires real device/SAF
validation.
