# Siglus integration: what is verified

Reviewed the #435 stack from #439 through #460 (head 04bd8bd) together with
main d3207aa and the separate #117/#132 patch proposal. #51/#53 are not part
of this lane. The stack should not be merged as a twelve-PR chain or advertised
as four playable engines.

| Layer | Status / next acceptance criterion |
| --- | --- |
| #439 VFS | Retain the shared data-only manifest and resolver. Reject duplicate or unknown fields and invalid game/build targets. Validate directory mounts before replacing any. Generated cases exercise target, priority, fallback, incomplete overlay and link-cycle cases. |
| #443 native loader | Versioned C ABI, process-resident verified libraries and instance lifetimes are useful foundations. Linux native tests do not establish packaging or ABI parity for Windows, macOS or Android. |
| #444 / #447 render contract and host | Keep the command schema and the renderer-only differential lane. Production launcher boot now requires a real active core, publishes its CPU surface, and uses the production input and PCM callbacks. The native Godot binding still does not supply the textures referenced by the IR path; a directly driven renderer comparison is not evidence of the app taking that path. |
| #448 / #454 / #455 runtime and packaging | Preserve pinned upstream VM use, not the superseded scaffold. A launcher-owned CPU comparison and a software-mixer check are separate. An optional file/ELF check is not an APK including a usable ARM64 core or a test of the Android picker. |
| #456–#459 Vulkan and E-mote | Useful isolated feature and shader tests. The Godot renderer consumes the **reference** draw plan in this lane; matching stage-1 output is not independently generated VM/bridge evidence. The existing synthetic PSB, video frame and Ruby fixtures do not certify commercial assets, movie playback, device timing or performance. |
| #460 integration | The fork is checked out at the gitlink pin, not the moving branch. A release build still pulls CPAL/ALSA and desktop crates despite the pull-mode adapter; the built Linux core links libasound.so.2. UK2 is recognized but not presented as playable by this launcher: the current integration supplies a PC-derived placeholder frame and does not forward game controls to UK2. |
| #117/#132 | The audited production path can mount a supported loose Hy overlay before the first title/entry asset read, and passes one physical root overlay to the Siglus C host before create (verified by a native mock). The real VM does not yet consistently use that VFS during open and step. Entis uses a separate hosted asset path; archive-entry overlays and Android SAF are not connected to this native frontend. Keep one manifest/resolver and reuse picker/grant UI from #132 only where it can feed that resolver. This is not full translation or device acceptance. |

## Independent launcher lane

The generated RealLive route contains a visible color cue. The six-frame local run matched all three comparison stages, including identical nonblank CPU pixels. The reference is a
separately opened upstream VM instance. The candidate uses the shipped
`urgal_main.tscn`, game-folder entry, actual shared library, viewport input,
normal launcher ticks, the native frame index, and the CPU surface actually
submitted by the Godot node. It never reads the reference plan, pixels or
manifest. The two sides do share the native IR translation helper: this can
catch launcher/delivery drift but cannot prove that shared translation correct.

Require a real command in the completed candidate and verify that omitting one
from the candidate trace is detected by the comparator. That is a comparator
negative control, not proof of a physical missing frame on a display. The
synthetic color fixture also avoids a vacuous black-vs-black pixel pass.

The Chihaya CI run remains useful as **renderer-only** playback of real-source
draw plans. Its Godot script marks that origin explicitly, so it cannot be used
in the production-launcher gate. Before making a shipped Siglus/GPU parity
claim, connect native textures/render-IR, compare both actual entry points on a
visible publisher-authored route, and measure frame/PCM delivery and Android SAF
separately.

### Optional publisher benchmark

Required CI uses generated scenes. Its success is not a Chihaya result. Key's
[publisher page](https://key.visualarts.gr.jp/rewrite/download.html) does not
provide a SHA-256 pin, so CI does not download the archive from a mirror or
treat the publisher benchmark as passed. After independently authenticating
a locally available Ver1.10 archive and its SHA-256, a maintainer can opt in:

```sh
python3 -B tools/runtime_compare/siglus_publisher_replay.py \
  --archive /private/ChihayaRollingWE.zip --sha256 <verified-sha256> \
  --godot /path/to/Godot-4.7 \
  --oracle native/cores/siglus/target/release/siglus_upstream_oracle
```

Keep the archive and all results outside the checkout. Use Xvfb and your
reviewed Vulkan ICD (e.g. Mesa Lavapipe) as in the generated renderer lane.
The replay checks SHA-256 before opening the ZIP, extracts within a bounded
temporary directory, and still compares only a replay of the reference draw
plans. A checksum calculated from an otherwise unverified mirror alone is
not an independent source pin.

### Asset-free upstream checkout

From a fresh working tree run `bash tools/checkout_siglus_ci_source.sh` to
materialize the exact Gitlink in source-only mode. This excludes upstream demo
screenshots and unused binary fixtures, then safely applies the reviewed vendor
patch on top of its exact base. Keep Cargo's output and generated saves outside
the audited tree. The default library uses `--no-default-features --lib`;
`test-fixtures` or `wgpu-oracle` belongs only to independent fixture/oracle
builds. The build targets must not overwrite the production artifact.

### Mobile selector boundary (#521)

The ordinary mobile library recognizes known Siglus-family file layouts using
the existing adapter detector, but deliberately refuses all of them rather
than presenting an unverified game as playable. A weak Gameexe.dat-only
hint does not hide a valid mobile engine in the same directory; a Scene.pck
layout or another recognized family layout counts toward
mixed-engine ambiguity. The validation response distinguishes recognized but
not device-qualified layouts and unsupported UK2 from unknown directories.
This is directory recognition only, not archive or native boot validation.
The existing direct SAF probe has a narrow standard-marker fallback; case
variants and other family layouts on a real document provider are not proven.

The generated Godot mobile launcher test uses an actual picker callback and
synthetic tree-to-directory mappings, rejects these previews without storing
grants or library rows, and preserves the previous playable choice. It also
checks the actual selected engine label, independently of stale shelf metadata.
The native SAF gate and ordinary APK product gate remain disabled. The separate
owner-dispatched generated SAF debug package still requires actual handset
directory selection, read/seek, grants and revocation, save isolation and
runtime acceptance before mobile playback is offered.
