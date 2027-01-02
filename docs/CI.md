# CI entry points

Runtime CI is the single automatic asset-free entry point. The workflows below
retain targeted manual dispatches. Keep one-time diagnostics in an existing
lane or a reproducible script, not a new persistent workflow.

| Workflow | What it verifies |
| --- | --- |
| [Runtime CI](../.github/workflows/asset-free-runtime.yml) | Shared Urgal/Kogado/Entis Godot runtime, generated MPEG-1/MP2, pixel rendering, codec co-loading and Linux sanitizers. Dispatch quick guards or full regression. |
| [Platform Probes CI](../.github/workflows/platform-probes.yml) | Generated Windows desktop, DirectSound, render endpoint and Godot saves, Wine/X11/Godot input and display, Entis Windows codec, and native HyPack sanitizers. Dispatch with the named `probe` to run one probe without the others. |
| [Siglus Rust Core CI](../.github/workflows/siglus-core-ci.yml) | Feature-free release ABI, generated multi-engine fixtures, independent CPU lockstep and Vulkan/Lavapipe oracle. Production and test/oracle builds have separate Cargo targets. |
| [Ethornell Rust Core CI](../.github/workflows/ethornell-core-ci.yml) | Exact public source-only pin, headless embedded CPU VM/PCM/independent storage contracts on Linux and Windows, preservation of the existing WGPU host with a real Vulkan software device, real Urgal C ABI/native VFS and ordinary Godot launcher on generated BGI input/PCM/save/patch fixtures (Linux and Windows), linked Android ARM64 native library, and no inherited window/GPU/device-audio dependencies in the headless core. Generated independent WGPU vs actual Godot Vulkan resident affine matrix (7 cases; complete device and displayed-canvas pixels) and ordinary Linux native hardware launcher with both patch modes, in addition to the CPU/portable contracts. Not an APK, Android SAF/device, or stock-title parity claim. |
| [Android CI](../.github/workflows/urgal-android-apk.yml) | Urgal or Entis debug APK, separate opted-in Ethornell playable preview, plus native ARM64 Android/Bionic codec via the `bionic` lane. APK build, signature and virtual tests do not establish handset/device behavior. |

Ethornell's initial upstream integration retains its runtime behavior rather than changing recovered numeric constants or native dispatch to satisfy lints. On the original upstream baseline `1bb067313b1d9b2460221fac26c205f69b6ee948` and the reviewed embedded-core candidate, plain library Clippy reports the same eight existing errors: six approximate constants in `image/cbg.rs` (four), `image/cbg2_encode.rs` and `logic/space.rs`, and two duplicate native selector conditions in `lib.rs` (0x90/0xbe and 0x90/0xcc). This CI verifies builds and the real host tests; strict Clippy is not claimed green. Correct those lints independently with behavior tests, not a blanket allow or a change to reverse-engineered algorithms.

The existing approved workflows `manual-opening-draft.yml`,
`native-runtime-profile.yml`, `seed-opening-original-cache.yml`,
`verify-private-asset-release.yml` and `windows-original-opening.yml` retain
their own owner/ref/preflight/environment boundaries. They are not required
for asset-free runs. The native profile's manual workflow and its contracts
stay independent; its generated PR checks run through the public caller below.
Do not move original assets, credentials, cache warming or release checks
into the public caller.

For a read-only Hy title check, select `hy-sr-title-census` and
`hy_rhythm_source=cache`, with all other options at their defaults. The
owner/main workflow requires an exact existing portable cache; it does not
relay, save, or fall back to Drive if absent. It keeps the existing signed
Windows render endpoint preflight because [stock Hy fails DirectSound before
Title on the runner without a playback endpoint](https://github.com/SMlc666/urgal/pull/217), not to measure
audio or pixels. It runs no WGC, Godot, or scripted input. Only the bounded
candidate pair or a fixed refusal from the
[passive probe](../tools/runtime_compare/HY_UI_PUMP_WIRE.md#passive-title-candidate-pair)
is emitted, not a menu coverage or parity result.

For an existing protected Hy paired run, dispatch the native profile
`hy-sr-inspect-sealed-logs` with its numeric `hy_sealed_logs_run_id`. The same
owner/main environment verifies the original run, exact capture attempt and
sealed logs artifact. It emits bounded diagnostic scalars only. It neither
replays the game nor reads expired artifacts. Set `hy_sealed_inspect_traces`
to read the same run's separately sealed natural trace instead of logs; it
emits only aggregate frame qualifications and coarse follow-up intervals.
Add `hy_sealed_keyed_trace` only to the existing trace reader to summarize an
original first-L keyed trace with exact input and +35 judgment anchors.
Historical keyed runs may have retained one side only. An absent or invalid
Godot member is reported separately from an admitted original trace. These aggregates are diagnostic only and never
attribute an input or declare parity. The default natural trace path is unchanged.
An absent hover classification or insufficient trace is not a parity verdict.

The [route policy](../tools/ci_route_policy.json) keeps previous PR/push path
and branch restrictions. These are job selectors rather than workflow path
filters: changes outside GitHub's initial file-list slice are still considered.
New pipeline/route changes select the corresponding lanes; missing Git comparison
data selects all branch-eligible asset-free checks
rather than reporting an unsupported skip. Scans do not follow checkout symlinks.
Re-scanning after a compiler/editor run admits only the named build/cache
outputs, not arbitrary game fixture filenames. Keep all original-game inputs
out of the checkout.

The existing Runtime build-and-test check now waits for five isolated jobs:
the direct native, synthetic Python, headless, X11 and dual-backend checks,
plus four generated Godot method shards. The 37 existing suite selectors
remain the only list, and every method in a named class is discovered at
runtime with its original per-case deadline. No baseline result is cached.
Full local validation still runs all cases with at most two workers;
`bash tools/run_urgal_asset_free_ci.sh <godot> generated-0` (through
`generated-3`) or `direct` reproduces one phase. A clean checkout is required
for each phase. The shard matrix fails if any selected job fails, cancels or
does not finish; the original build-and-test check and Runtime CI result
remain aggregate checks. Both the matrix and the preserved result name use
the same merge-base scope output: Markdown-only or empty diffs skip the
heavy build; manual quick selects guards only; full/code or unknown history
requires every full build shard. Scope outputs must be complete booleans and
control-plane route policy changes require codec sanitizers too. On a cold
canonical-main package-cache seed,
only the direct job may stage the signed public package bytes in a
same-run artifact; cache publication still waits for successful completion
of every shard, and future runs requalify each byte with the signed APT plan.

The public `win32` platform lane keeps the same actual Wine32, X11 and Godot
fixture. Signed Noble metadata has a 90-second bound; package planning,
network acquisition and local installation have separate phase receipts and
limits (30, 180 and 180 seconds respectively). The optional package-byte
cache uses a normalized current SHA256 plan fingerprint, not a cached plan.
Stale candidates must be requalified before APT installs missing bytes using
its normal signed repositories. Only a successful canonical-main push may
save one complete public package set for that plan. No test result is cached.
A dependency timeout is a red provisioning failure, not a skipped test.

## Public dependency route authority

One exact cumulative PR merge-base or main push before/after comparison
produces all Runtime, Android, Platform, Siglus, Ethornell and Native public
selections. More than 300 modified paths, deletions and renames do not
truncate the plan. Unknown source or missing comparison data selects the
full asset-free inventory. Markdown-only or empty diffs run the selection
and result gates, not heavy jobs. A child's job list is verified against
its selected lanes; unexpected skips, cancellations and failures are red.
The branch-protection context remains **Runtime CI result**.

PR and canonical main push enter independent trusted-context checks with
read-only contents permissions. The enclosing PR run cancels superseded
revisions of that PR, not other PRs, pushes or manual runs. Do not cancel or
skip a main run because a later push touches other paths: its before/after
interval may be the only one that contains its changed lane. Main pushes
apply the same PR dependency closure plus any main-only paths. Test only
what the route selects, but do not count results from another run as
acceptance. Call groups in parallel after the one scope checkout. Child
route checkouts do not fetch history again. Siglus has no separate route
runner: each worker revalidates the exact parent plan and caller immediately
after checkout, and the group still requires the independent Rust core and
three same-run GPU phase receipts. The final verifier revalidates the plan
and the actual job outcomes. This removes one scheduling hop, not a test;
whole-run latency still depends on runner availability. The single history
job has a ten-minute limit to allow for GitHub checkout retries; manual scope
selection needs only a shallow checkout.

Dispatch Runtime CI with `public_routing_pilot: false` (default) to retain
the quick or full **Runtime-only** options. For every asset-free group, the
repository owner can dispatch on main with `regression_mode: full-regression`
and `public_routing_pilot: true`. The caller and children reject non-owner,
non-main or quick-mode full dispatch. No secrets are passed. Targeted
Android package and Platform probe dispatches and Siglus/Ethornell
dispatches still work independently, with their existing options. Fork PRs
still do not gain access to the maintainer-only APK-build gate; if that
required lane is selected, a suppressed APK is not treated as verified.
Use a trusted same-repository revision for that package check.

`native-public-contract.yml` is callable-only and exactly preserves the
generated cross-OS seed/Windows steps, including the previous PR canary and
creator-dispatch checks. The protected Native workflow retains its manual
entry, jobs, cache guards and owner preflights. No public run calls it.
The Android matrix independently builds the ordinary and Siglus modes
when both are selected. For automatic Platform calls, the exact parent typed lane plan allocates workers without waiting for the independent route-check job. Each selected worker revalidates the canonical caller and its own lane immediately after checkout; the real route-check job retains the same route, phase and generated transport assertions and is required by the strict group result. The direct manual route still determines worker selection. The Platform route still invokes the generated
private-bundle transport unit test without real content. Optional
SAF/performance/Wine-relay diagnostics remain separate options.

Local source tests and actionlint verify the route graph, not hosted tests.
Qualify the exact transition in hosted Actions before merging a change to
its automatic triggers.


| Changed source | Required public consumers in the cumulative plan |
| --- | --- |
| Only Markdown or empty exact diff | Scope/admission and final result, no heavy group |
| Missing/ambiguous history, unclassified source, CI control-plane edits | All public groups (including native codecs and ARM) |
| Hy player/leaf | Full Runtime initially; applicable Windows/Hy and Android Urgal |
| Entis source/codec | Full Runtime, applicable Entis Windows and Android exports; codec native/sanitizer/Bionic/LOT when relevant |
| Siglus native leaf | Full Runtime, Siglus CPU/WGPU, generated native contract, Windows Siglus and Android Siglus package |
| Ethornell native leaf | Full Runtime, Ethornell embedded/Linux/Windows/ARM and independent GPU; actual preview APK lane where configured |
| Shared core/render/host/launcher | Every affected engine and package consumer, including shared Ethornell preview dependencies after that lane lands |
| Unified manual quick/full | Quick guards only / every public group; existing named component manual choices remain available |

These are complete base-to-head dependencies, not the most recent commit.
Known source still runs the full Runtime inventory initially, including its
cross-engine tests. Narrower runtime groups require a later audited
dependency inventory; no prior method is removed. The `native_public`
group represents only the generated canary and contract, not original
launch or private resources. All real original/profile/release workflows
remain separately dispatched under their existing owner/main boundaries.
The ordinary Android package job keeps its current same-repository PR /
explicit manual authorization; a reusable call must not turn an external
fork into a trusted package source. A package consumer selected by the
public plan but disallowed by that gate is partial, not a passing full
result. To qualify it, maintainers can review and import the exact
candidate tree into a normal same-repository integration branch/PR, then
run the complete selected public acceptance on that branch. Do not grant
private workflow privileges, use a stale receipt from another run, or
treat an unauthorized skipped package as success.

For workflow edits run [actionlint](https://github.com/rhysd/actionlint/releases/tag/v1.7.12)
over all workflow YAML files. The Python layout checks and route tests are
not a substitute for actual Actions expression context validation.

The Windows save witness builds the actual x64 extension and uses the pinned
Godot 4.7 binary. A real file handle denies delete sharing on a generated
save. The test requires the existing bytes to survive the failed replacement
and a normal replacement to work. It does not use proprietary game data.
The existing Windows Entis codec job also uses that same native prepared-file
replacement in the ordinary hosted player, with the codec it just built and
source-generated Cotomi/JSON saves. The legacy rename control locks the
prepared source (destination remains unlocked); the shared helper must
preserve both files on failed replacement and publish after release. Separate
backup and primary file leases exercise real SaveObject failures, exact
previous bytes and the established backup order, followed by a newly launched
ordinary LoadObject and idempotent native redo recovery. No native save
format or index ordering is changed. Existing actual hosted Windows Entis
preparation installs the same required native bridge before private data is
staged and retires its owned DLL with the existing scratch cleanup; it does
not run the synthetic file-lease fixtures. A standalone Windows decoder-only
fixture explicitly refuses save writes before creating any stage.

## Reproducing replaced workflow routes

Previous configurations (including all commands and versions) remain in Git
at commit `07b753d4c00105b01dda117cff6df7a17c8293d4`. For example,
`git show 07b753d:.github/workflows/synthetic-wine-input.yml` retrieves the
old entry point without reactivating it. An authenticated operator may run
the new equivalent:

| Former workflow(s) | Current selector |
| --- | --- |
| `synthetic-audio-transport`, `synthetic-glx-source`, `synthetic-win32-godot`, `synthetic-wine-copyarea`, `synthetic-wine-input`, `synthetic-x11-rgb565-source`, `synthetic-xrecord-pointer` | Platform Probes: `audio`, `glx`, `win32`, `copyarea`, `wine_input`, `rgb565`, `xrecord` |
| `windows-directsound-preflight`, `windows-native-desktop-canary`, `windows-entis-codec-smoke` | Platform Probes: `directsound`, `windows_desktop`, `windows_entis` |
| `urgal-hypack-native`, `windows-render-endpoint-smoke` | Same path-scoped automatic Platform Probes jobs, with no added manual dispatch capability |
| `urgal_ci`, `tone-pixel-ci` | Runtime CI full regression. Rendered-pixel tests are still the three original isolated invocations; standalone: `apps/entis/godot_port/tests/run_tone_pixel_ci.sh`. |
| `entis-android-apk`, `codec-arm64-bionic` | Android CI: `entis`, `bionic` |

## Historical tool disposition

A zero in-tree reference count is not evidence that an opt-in reverse
engineering probe is obsolete. Keep useful probes with their source-backed
documents, fixture requirements and safety limits. Retire only a specifically
identified obsolete entry point, recording its former path and the replacement.

- `tools/sync_urgal_core.sh` was only a no-argument alias for
  `python3 tools/prepare_entis.py`; old wrapper:
  `git show 07b753d:tools/sync_urgal_core.sh`.
- `tests/test_hy_map_story_window.gd` is an intentionally opt-in actual
  story-route check; run the command at the top of the script using authorized
  resources outside the checkout. It is not part of generated CI.

| Historical entry point or group | Disposition and evidence |
| --- | --- |
| `tools/runtime_compare/capture_entis_title.py`, `native/windows_pe32_capture.py`, `test_windows_pe32_capture.py` (all under `tools/runtime_compare/`) | Archived as one disconnected backend. The title-only entry had no caller in a checked-in workflow, script, import or document. Its implementation was called only by that entry and its three backend-specific unittest cases. The active original title route uses the inline provider; original/port pairing still validates title through `compare_entis_owned.py`. Tests for command context, measured image/module identity, ownership/lifecycle and route refusal remain in the inline and adapter suites. The older source, debugger-specific tests and original method can be read at `git show 07b753d:tools/runtime_compare/capture_entis_title.py` (and the two other recorded paths). |
| `tools/runtime_compare/drivers/entis_bgm_roundtrip.gd`, `drivers/hy_rhythm_first_hit.gd` | Kept: documented manual probes in the [Entis anchor notes](../tools/runtime_compare/ENTIS_NATIVE_ANCHOR.md) and [Hy rhythm evidence](../tools/runtime_compare/HY_RHYTHM_PORT.md). Their lack of automatic dispatch is intentional. |
| `tools/sr_runtime_observer/test_*.py`, `tools/runtime_compare/test_*.py` | Kept unless tied solely to a retired implementation: the authorized opening rehearsal and the native-profile contract use unittest discovery, which does not need a literal filename mention. |
| Remaining observation/adaptor scripts | Kept where imports, filenames constructed by a route, dispatch cases, tests, or source evidence still establish a use. Historical evidence is not elevated to a present passing result. |

The disposition check used filename and extensionless module references in
tracked code, workflow steps, route tables and documents, then reviewed the
API boundary of each retired implementation. Dynamic discovery and documented
operator entry points count as reachability. This is not a claim about
possible local callers outside the repository.

## Private Release verification

Only the repository owner may dispatch **Verify private encrypted Release
bundle** on canonical `main`, with `confirm` enabled. It is not a PR workflow
and does not start a game, unpack the inner ZIP, warm a public cache, or
publish an artifact. The selected sibling private repository, Release and
file layout are code-bound. The job needs the read-only Contents
fine-grained token restricted to the private asset repository, the existing
7z password, and the independently pinned SHA-256 of the private manifest
as three Actions secrets (`PRIVATE_ASSETS_TOKEN`,
`URGAL_PRIVATE_ASSETS_PASSWORD`, `URGAL_PRIVATE_ASSETS_MANIFEST_SHA256`).
Do not supply a hash or key as a public dispatch input or commit the manifest.
It streams ordered ciphertext and verifies the individual parts and the
combined ciphertext before decoding. It then verifies the raw ZIP pin,
publishes it only inside the runner's private temporary directory, and
cleans up that directory. This is a transport/integrity proof, not game
acceptance or Release publishing.

Explicit `siglus_inner_run=true` (with owner/main `confirm`, mutually exclusive
with the metadata preflight) runs the approved private bundle on the Windows
runner. The same pinned manifest and verified ZIP are used; only this mode
stages the exact original installation subtree and launches its unique
inner executable from the data directory, no arguments or input. It reports
bounded process identity, window category and natural exit or observation
cutoff, not title, frame, audio, or comparison parity. No licensing state
is fabricated, no authorization dialog is handled, no media or package
is uploaded; private files are removed before the receipt.

Optional `siglus_normal_preflight=true` reuses that same authenticated ZIP
stream in the same owner-only job. It reads bounded central and local-header
names only, looking for one structural `Start.exe` ancestor of a distinct
`data/SiglusEngine.exe` beside `Scene.pck` and `Gameexe.dat`. Unsafe,
malformed, missing or ambiguous layout fails with a fixed reason and no
member content, path, or hash output. It does **not** extract members, start
anything, or establish a legitimate installed or portable game. A positive
receipt is only `ENTRY_METADATA_CANDIDATE`, with startup and comparison both
`not_run`. Before any future ordinary launch, the owner must independently
establish the normal installed/portable entry, runtime path and client
geometry; only those exact images may be passed to the passive normal-launch
observer (issue #668). No auto-generated configuration or authorization
handling is part of this preflight.

### Existing Hy/Entis native profiles, explicit private Release source

The ordinary owner/main **Native runtime profile** has an alternate exact
source, not a fallback from a missing cache. Choose `hy_rhythm_source=private-release`
for `hy-sr-rhythm-natural` or `hy-sr-paired-natural` (leave Entis source at
`drive`); or `entis_config_source=private-release` for ordinary
`entis-yosuga-config` or `entis-yosuga-first-dialogue` (leave Hy source at
`third`). Entis Config may explicitly select the existing passive
`entis_title_window_locator=true` metadata-only route on that same verified
private ZIP, with all its previous owner/main, no-input and conflict gates;
live title-entry, other specialized views, static probes, continuous
port-only trials and unrelated flags remain cache-only. The paired first-L
selection and independent observation/receipt gates are unchanged.
With ordinary `cache` selection, a missing exact cache still refuses before
launch; with explicit private Release selection neither game cache nor Drive
download is used.

For the independent Entis native control profile, choose
`profile=entis-yosuga-original-led`, `entis_config_source=private-release`
and `hy_rhythm_source=third`; leave every unrelated observation/route
flag off. The exact private ZIP and existing Windows codec preparation
feed an owned original plus independent Godot session. The common
explorer selects only currently discovered native semantic offers.
The Entis profile verifies the actual native Sprite tree, normal
pointer hit/command production and consumption, and fresh successor;
it initially maps only the independently known Config and Continue
buttons. Unknown eligible buttons, unqualified subtrees and other
structural leaves are counted, not guessed or treated as absence.
A closed action window is not a complete catalog or game parity;
an incomplete result remains `not_run`. See
[Entis compiled control ABI](../tools/runtime_compare/ENTIS_NATIVE_CONTROL_ABI.md).

These immutable bundle identities are separate from the existing Siglus bundle:

| Family | Private Release tag | Ordered ciphertext names | Independently pinned manifest Actions secret |
| --- | --- | --- | --- |
| Hy | `bundle-hy-sr-v1` | `bundle-hy.7z.part01`, ... | `URGAL_PRIVATE_ASSETS_HY_MANIFEST_SHA256` |
| Entis | `bundle-entis-yosuga-v1` | `bundle-entis.7z.part01`, ... | `URGAL_PRIVATE_ASSETS_ENTIS_MANIFEST_SHA256` |

Prepare the owner-authorized exact original ZIP offline as a **single**
`payload.zip` member of a 7z AES-256 archive with encrypted headers. Split
ciphertext only into ordered parts of at most 600 MiB, and create the same
schema-1 `manifest.json` recording each part, the combined ciphertext and
exact plaintext ZIP sizes and SHA-256 values. Upload only these encrypted
parts and manifest to the existing private asset repository; never the
raw ZIP, password, key or token. The two known plaintext pins in the
transport must match the corresponding ordinary game stager pins. The
manifest pins for these new tags are independent secrets, not public
dispatch inputs. The existing private `bundle-01-20261223` is Siglus and
cannot be selected as Hy or Entis; the new bundle must already exist and
its manifest secret must be provisioned before dispatch.

The owner-local packer reuses those exact plaintext pins and the existing
pinned Python archive dependencies. Install the dependencies before entering
any password (Python 3.12, in a clean venv). Then run from a trusted checkout:

```sh
python3.12 -m venv .private-pack-venv
.private-pack-venv/bin/python -m pip --isolated install --only-binary=:all: --require-hashes -r tools/private_release_assets_requirements.txt
.private-pack-venv/bin/python -I tools/pack_private_assets.py hy /local/exact-hy.zip ./hy-sealed
.private-pack-venv/bin/python -I tools/pack_private_assets.py entis /local/exact-entis.zip ./entis-sealed
```

On Windows use `py -3.12 -m venv .private-pack-venv` and
`.private-pack-venv\Scripts\python.exe` instead. Supply the original ZIP you
already hold, not a downloaded URL or an unpacked/repacked directory. The
packer asks twice for the **existing** asset password on the terminal without
echo; it refuses the echo fallback. It stores a single encrypted `payload.zip`
member directly into 480 MiB ciphertext volumes, hashes and decrypts to a
streaming hash without writing any plaintext copy, and publishes only the
verified parts and manifest in a new output directory. Allow free space about
the original ZIP size plus 64 MiB. It neither uploads nor contacts any service.
Keep the printed `manifest_sha256` for the corresponding Actions secret above.

If you choose to upload locally using GitHub CLI, first confirm the fixed
repository is still private, then explicitly create the matching new Release.
For Hy, in a POSIX shell, for example:

```sh
test "$(gh repo view SMlc666/urgal-private-assets --json visibility --jq .visibility)" = PRIVATE &&
  gh release create bundle-hy-sr-v1 --repo SMlc666/urgal-private-assets --title 'Hy encrypted bundle' --notes 'Encrypted bundle and manifest' ./hy-sealed/manifest.json ./hy-sealed/bundle-hy.7z.part[0-9][0-9]
```

For Entis use `bundle-entis-yosuga-v1`, `./entis-sealed/manifest.json` and
`./entis-sealed/bundle-entis.7z.part[0-9][0-9]`. Never supply the raw ZIP or
password to the Release, and do not overwrite a previously verified Release.
The existing password in the Actions secret must match the one entered locally.

The explicit owner/main `seed_bundle=hy|entis` mode of Verify private encrypted
Release bundle supports a separately authorized one-time private transit. Only
an already authorized, locally verified ZIP can be packed into the dedicated
private transit draft with an independent temporary password. The runner uses
a separate temporary Contents:write credential restricted to
`SMlc666/urgal-private-assets` and the exact transit draft ID/manifest pin;
normal read-only credentials and published-reader behavior are unchanged.
It verifies the transit, rewraps with the existing asset password, uploads a
new fixed-tag private draft and verifies the complete remote encrypted ZIP
before publishing. It removes only the known verified transit draft after
successful publication. Transient upload transport failures, 429 or 5xx
allow at most three attempts, each reconciled against the exact newly
created private draft. A recovered uploaded asset must have the expected
name, size and SHA-256; missing assets may be retried from byte zero.
Starter/partial assets or conflicting metadata are retained for review,
not deleted or overwritten. Recovery diagnostics contain only the finite
failure category and retry/recovered action. A refusal preserves remote
drafts for review; never rerun blindly or overwrite an existing Release.
The default transit source does not contact Drive. Neither source uses a
public artifact, exposes a password, or launches a game. After
verification, read the final private manifest SHA-256 independently and set
the corresponding manifest-pin secret. Revoke the temporary credential and
remove the one-time transit secrets. This mode is off by default and requires
a separate owner-authorized transfer, explicit confirmation and temporary
credentials; regular verify/launch modes are mutually exclusive with it.

When the owner separately authorizes the exact file from their connected
Drive, select `seed_bundle=hy|entis`, `seed_source=gdown`, and `confirm=true`.
Set `URGAL_PRIVATE_ASSETS_DRIVE_FILE_ID` to that raw file ID as a one-time
Actions secret. This direct mode does not need any transit secrets or upload:
it downloads that one ID in a bounded, quiet gdown process with no cookies
or access to the runner's private credentials. It refuses all bytes except
the bundle's fixed size and SHA-256, then uses the same encrypted draft and
remote round-trip verification before publishing. Remove the one-time Drive
ID secret and revoke the temporary write credential after the run. Do not
enter the ID as a dispatch input or commit it to the repository.

The same bounded private Release transport fetches the selected verified
ZIP directly into the Windows capture runner's private temporary directory,
using the existing read-only PAT and password only in the preparation
step. This avoids re-encrypting raw data into another large, evictable
Actions cache. The pinned decoder is installed before secrets are
provided. No credential or source bytes enter the launcher environment,
public artifact or logs: the ordinary stager re-verifies the ZIP pin
before the existing launcher receives the staged installation. All
temporary ciphertext, ZIP and decoder paths are removed on success or
failure. If the tag, manifest pin, credentials, digest, staging or cleanup
is unavailable, the private source refuses; it never switches to Drive.
The alternate source shares the native profile's existing comparison,
scalar evidence and cleanup contracts, not a new workflow or a game
acceptance shortcut.

### Opt-in Siglus ARM64 packaging audit

For the separate generated SAF device test, use the same manual packaging lane with `saf_probe=true`; see [Android SAF device witness](ANDROID_SAF_WITNESS.md). The generated diagnostic remains isolated from ordinary play.

The `ethornell_preview` Android lane exports a distinct debug app using the
ordinary bookshelf and exact feature-free ARM64 Ethornell core, with the
`urgal_ethornell_saf_preview` feature. Relevant internal pull requests run this
variant alongside (without replacing) the stock Android packaging gate.
Owner-dispatched main can also select `package=ethornell_preview`. No game
data is included. The resulting audited APK is a handset **preview**, not
evidence that JNI, selected-tree I/O, real-game boot, touch, sound or rendering
has already passed on Android.

Use Android CI with `package=siglus_packaging` on owner-dispatched main,
or matching packaging changes on an in-repository PR. This cross-builds
the pinned source-only Siglus core into a separately named debug APK.
The export temporarily declares the ARM64 dependency, signs and audits
the actual bytes, and restores the ordinary manifest. Default manual Urgal,
Entis and local exports are unchanged. This lane does not launch Android,
exercise SAF, or claim Siglus is playable on mobile.

## Independent Siglus GPU acceptance phases

The existing required `Upstream wgpu Oracle vs Godot 4.7 Renderer Diff` check waits for the renderer, production media/VFS/SAF, and ordinary frontier/message phases on separate Linux runners. The renderer builds the original WGPU-feature oracle/fixture binaries; both native consumers build the original feature-free production library and only the same WGPU-feature fixture binaries they actually use. Every previous test, timeout and exact frame criterion is unchanged. Fresh native host/Godot setup is repeated where necessary to avoid a serialized producer dependency or a shared mutable project. The ordinary Rust core job remains independent. Each phase proves its exact selected step inventory, and the aggregate requires all three same-run, exact-source successful receipts; earlier successful attempts are allowed only within the same run/source. No generated frames or test results are cached. All three phases restore the original dependency-only Rust cache prefix; one canonical main media phase can save it, without multiplying large cache keys. Signed public APT package seed is saved only after all three GPU acceptance phases pass.

The build summary reports the cache action result, fresh/rebuilt Cargo artifact counts, and wall time separately for WGPU fixture binaries and the feature-free library. A restored key is not necessarily compiler reuse. Counts include Cargo compilation units (a crate may appear in more than one unit). Stderr diagnostics and the original command exit remain authoritative; the summary is never acceptance evidence. This version favors independent consumers over a serialized producer/download barrier. Measure end-to-end gate wall time, queue and cold/warm build durations before introducing shared binary artifacts or changing cache storage.

The existing direct Siglus workflow can explicitly enable `fingerprint_diagnostics` on the canonical owner/main only to investigate restored dependencies that Cargo still rebuilds. The default and all automatic callers leave it off. The additional summary counts only fixed fingerprint-reason categories, never names, paths, values, or traces. A missing/unknown reason is not a correctness or cache claim, and the original Cargo status and acceptance gates still apply.

## Durable tool admissions

- `tools/ci_cargo_fresh.py`: bounded Cargo compilation-unit summary; no Cargo JSON archive or untrusted field is emitted.
- `tools/test_siglus_gpu_phases.py`: synthetic validation for independent GPU phases, feature-specific commands, and exact same-run acceptance.

- `tools/ci_wine32_apt.sh`: bounded signed Ubuntu Wine32/X11 provisioning and optional public package-byte cache; the real fixture remains mandatory. The distinct `runtime-mesa` amd64 profile retains all thirteen existing native/Mesa/Xvfb dependency specifications without adding i386. Its separate cache admits fresh signed SHA256 matches only, uses the same path for restore and post-full-regression publication on canonical main, and bounds package acquisition at 360 seconds (a previously successful slow-mirror transfer took 226 seconds). No installed toolchain or fixture output is cached. The native RGB565 profile keeps the original five packages, no i386 or Wine, separate tiny opaque cache and 60/20/20/40/40s phase bounds. Its real generated fixture stays mandatory. The separate `wine-input` profile retains the pinned thirteen Wine/input package specifications and i386 architecture. Fresh signed metadata has the original 70s deadline, retrying only a real APT acquisition error within that same deadline; the 230s aggregate package-download budget permits a progressing acquisition. The Wine-input profile uses the direct canonical Ubuntu archive and security repositories in `tools/ci_wine_input.sources` throughout metadata, plan, download and installation, with all four Noble suites/components and the archive keyring explicit. This removes the mirror-list indirection from the path that stalled, without changing the signed metadata requirement or deadline; whether it prevents a future stall is a hosted measurement, not a proven root cause. Its separate exact-plan SHA256 package-byte cache is optional and may be published only after all three original generated Win32, Escape/panel and GDI/X11 witness steps pass on canonical main. The Siglus Oracle profile retains its exact 23 public package specifications, original mirror source/retry/transport policy, and requires a fresh signed current plan before restoring any v2 fingerprint-keyed cache. A legacy/prior v2 prefix is only an opaque candidate, with each byte revalidated; the canonical media job alone may provide a complete export for its exact fingerprint, published only after all three mandatory same-run GPU phase receipts. The existing 30-minute job limit and actual tests remain; the 180/30/30/720/180s dependency phase bounds accommodate observed 60s metadata and 488s package acquisition. This targets the observed 15/105 warm-cache coverage without claiming all future plans hit.
- `tools/ci_wine_input.sources`: durable, source-only deb822 configuration shared by the Wine-input and CopyArea provisioning profiles and native2 hosted Linux gates for authenticated metadata, planning, download and installation; pins the four official Noble suites and archive keyring without mirror-list indirection. The signed package checks, 70-second metadata deadline and all runtime witnesses remain mandatory. CopyArea uses the same direct signed source for plan and install after the accepted main #2264 runner reached its 90-second metadata timeout before any fixture. Metadata is now quiet rather than silent (`-q`), without a new retry or deadline change. Its sixteen exact package specifications (including the pinned Wine trio), i386 checks, cache/witness ownership and 90/30/30/180/180-second phase bounds are unchanged; the transport root cause or speed improvement has not been proven.
  Native2 foundation, upstream Siglus/Ethornell, Flutter Linux (`apps/urgal2_flutter/ci_install_linux_deps.sh`) and generated Android use this same canonical signed source for their existing bounded dependency steps. The accepted #2269 Siglus runner completed metadata in 52 seconds but exceeded the 180-second install deadline downloading libclang/Mesa from the hosted mirror. All packages, signed checks and witnesses are preserved; these five steps now pass `-o Acquire::Retries=2 -o Acquire::http::Timeout=45 -o Acquire::https::Timeout=45`, keep the 180-second metadata limit, raise the install limit to 360 seconds, and set step deadlines to 11 minutes for foundation, Siglus, Ethornell and Flutter Linux (`ci_install_linux_deps.sh`) and 12 minutes for Android. The transport/retry change is not proof that future hosted fetches succeed.

- `tools/runtime_compare/native/siglus_normal_launch.py`: opt-in passive normal-launch process/window observer for #668; requires an already-owned, caller-admitted normal installation entry and runtime image, no launch/input/asset access.
- `tools/runtime_compare/test_siglus_normal_launch.py`: actual generated shell/child process identity and cleanup controls, stale/foreign process refusal, passive client classification; Windows GUI and Linux generated window-API controls, never stock.
- `tools/runtime_compare/native/siglus_proc1_source.js`: exact admitted original Siglus scheduler type-1 executable-code source decoder and passive same-owner/thread closed-visit marker, loaded only by the existing owned native adapter; mandatory generated Node controls in `test_siglus_spss_wait.js` cover bounded direct branches, pointer provenance, false type inference and marker refusal. No raw code/content export, action admission, guest calls or stock execution in CI.
- `tools/runtime_compare/native/siglus_proc1_contract.py`: finite typed scheduler-source receipt validator shared by the existing worker and paired host, exercised by mandatory asset-free `test_windows_siglus_spss.py` and `test_siglus_paired_owned.py` discovery; rejects unsupported addresses, reasons and scope/type joins. No independent launcher, original-resource access, secret or new workflow.
- `tools/runtime_compare/native/siglus_spss_wait.js`: optional independent exact-build original SPSS native KEYLIST/message wait, ordinary Enter admission and one-shot native WndProc tag/staging/stock/pop attribution, incomplete registered native SEL_BTN slots/actual hover and scaled-final GPU composition witness. No default attachment, guest input mutation, title guess, raw frame/content or original parity claim.
- `tools/runtime_compare/test_siglus_spss_wait.js`: mandatory asset-free generated x86 memory/callback regression in the existing Native runtime profile job; requires bounded native stack/stock/pop, normal Enter focus/disable/staging/transfer and host-tag controls, fresh native selector membership/hit ownership, and actual backbuffer/target/queue/submission joins, rejects missing/foreign/failed/stale observations. No stock run.
- `tools/runtime_compare/native/windows_siglus_spss.py`: worker-only exact-build original ordinary-launch semantic adapter for the common explorer, existing owned non-breakaway Windows Job and held image SHA-256, one-shot OS Enter pair joined to native tag/stock/pop and two independent successor visits, incomplete selector catalog and bounded exact child/RPC cleanup. No title inference, guest calls, raw game data, cross-layer media parity or new default stock workflow.
- `tools/runtime_compare/test_windows_siglus_spss.py`: mandatory generated independent native wire, stale/duplicate/foreign/untagged receipt refusals, genuine common original-led explorer integration and normal owned image/parent/job/process cleanup controls; no proprietary inputs or stock execution.
- `tools/runtime_compare/native/normal_launch_bridge.py`: worker-only normal entry bridge for a separately admitted installed root, exact private in-memory archive metadata pair, independent image pins/client geometry and an existing non-breakaway owned Windows Job. No stock workflow or installation admission.
- `tools/runtime_compare/test_normal_launch_bridge.py`: generated ordinary executable and inner runtime metadata/identity, actual launcher receipts and owned cleanup; Windows Job/GUI and Linux native process/mock-client controls. No private archive or game launch.

- `tools/runtime_compare/drivers/hy_owned_natural_window.gd`: retained Hy ordinary Play observer; verifies the selected chart, no-key natural judgment and scoped final CPU canvas, with missing visual evidence explicit. Reuses the existing owned pipe and comparator; no separate launcher or raw media export.
- `tools/runtime_compare/test_hy_retained_natural.py`: bounded retained-window wire and generated ordinary Godot worker tests, including stale marker, mismatched receipt, absent visual evidence and unrelated generated chart refusal.
- `tools/runtime_compare/siglus_mwnd_next_fixture.py`: authored two-page generated message fixture with real read flags, reveal completion and hard Enter waits; uses only the distro font, no game resources.
- `tools/runtime_compare/drivers/siglus_mwnd_next_probe.gd`: ordinary generated launcher continuation witness, dynamically chooses stable native wait, verifies real consumption and distinct next-page ink, records CPU service and virtual time; not original or device latency acceptance.
- `tools/android_saf_probe/read_provider.gd`: read-only generated diagnostic provider with complete-list qualification, opaque child IDs, known-length and genuinely seekable individual FileAccess leases. Not the product SAF enable switch.
- `tools/android_saf_probe/android_documents.gd`: Android API26+ diagnostic-only tree URI grant and typed ContentResolver cursor bridge, refusing incomplete and failed queries without inferring absence. Does not access arbitrary installations.
- `tools/android_saf_probe/witness.gd`: same-device physical versus delegated native generated RGB CPU raster witness, independent read cursors, isolated app-private save sandbox, descriptor cleanup and explicit untested boundaries.
- `tools/android_saf_probe/screen.gd`: standalone opt-in picker, generated fixture verification, explicit report copying and newly acquired grant release in the separate diagnostic package.
- `tools/android_saf_probe/screen.tscn`: standalone debug scene, deliberately excluded from the ordinary launcher and exports.
- `tools/android_saf_probe/stage_fixture.py`: creates a tiny separate ZIP from the pinned public authored Siglus raster generator and a trusted manifest for the separate SAF debug APK; no game-folder input.
- `tools/android_saf_probe/stage_export.py`: temporary diagnostic scene and package overlay for the disposable owner-only Android CI checkout, with stock restoration.
- `tools/android_saf_probe/test_stage_export.py`: generated fixture ZIP, exact restore, distinct diagnostic manifest and forbidden permissions regression controls.
- `tools/test_stage_android_font.py`: Android route tests bounded retry of the pinned public font for transient HTTP or timeout failures, unchanged exact font/license checks and terminal/corrupt-data refusal. Generated offline fixtures only.
- `tools/android_saf_probe/test_read_provider.gd`: pure opaque-tree and actual local FileAccess contracts, including sparse 64-bit seek and nonseekable negative; no Android acceptance.
- `tools/android_saf_probe/test_witness.gd`: ordinary generated native C++ host and Siglus core through physical and delegated readers, wrong fixture marker/digest controls; not Android/stock parity.

- `tools/ci_signed_apt_cache.py`: Runtime and Platform Ubuntu dependency provisioning may reuse public opaque package blobs only against the same run's fresh signed APT SHA256 plan, exact size and copied-byte digest. Invalid or unavailable plan falls back to signed APT; a package cache never includes metadata, executables installed in place, or game resources. The Runtime immutable key is seeded only by complete validated canonical-main build-and-test; update that key when measured useful coverage declines. Wine32 uses a separate current-plan fingerprint key and publishes only after the real canonical-main fixture passes. Full workflow status still governs merge.
- `tools/test_ci_signed_apt_cache.py`: generated package-byte and plan admission controls covering same-size corruption, stale/missing data, path/link refusal, invalid or duplicate records and exact copied bytes. No package acquisition, installation or game resources.

- `native/cores/siglus/build_android.sh`: asset-free ARM64 Siglus NDK cross-build for the separately labeled APK packaging audit; validates the release ABI symbol and aligned ELF. No Android runtime validation.

- `tools/runtime_compare/run_siglus_inner_direct.py`: owner-only explicit private-source direct inner or normal Godot production port execution in the same gated Windows Job; scalar process/window/exit observation, bounded owned dialog categories and visible-client optical evidence. The port starts the pinned Godot GUI with the ordinary `--game-dir` entry and uses only finite startup/refusal categories from its own temporary local log. No exported raw text, pixels, input or audio. Repeated non-flat client samples do not identify game title, exact renderer handoff or parity.
- `tools/runtime_compare/run_siglus_paired_owned.py`: existing explicitly owner-selected ordinary Siglus paired worker, independent copies of the same verified private installation inside the existing non-breakaway Job, source-bound original-first semantic explorer with finite local receipts and no media equality claims. Uses normal cooperative closure; no raw game data, input tags, audio, images, or private resource configuration output.
- `tools/runtime_compare/test_siglus_paired_owned.py`: generated independent normal production-player pair, retained closed prefix after a typed consumed-but-unobserved successor, malformed/stale window refusals, Job assignment and cleanup, separate local install copies, space refusal and finite receipt controls. No original game input, private credentials or stock execution.
- `tools/runtime_compare/native/windows_client_pixels.py`: shared passive Windows optical sampling of exposed owned client points with matching client/screen reads, actual geometry and process identity; no input, recorded imagery, renderer timestamp or semantic title claim.
- `tools/runtime_compare/test_windows_client_pixels.py`: generated ownership, geometry, clipping, color disagreement, stale-source and non-uniformity controls for the passive optical witness; real Windows positive/flat/covered generated windows also exercised in the existing normal-launch bridge tests.
- `tools/private_release_assets.py`: owner/main-only private Release transport, bounded exact ciphertext and raw ZIP verification, and private atomic staging; no artifact/cache upload.
- `tools/pack_private_assets.py`: owner-local offline packer for the fixed Hy/Entis ZIP pins; secure terminal-only password, direct encrypted volumes, streaming roundtrip hash and manifest; no network/upload or raw output.
- `tools/private_release_seed.py`: one-time owner-approved private draft seeding from encrypted transit or a pinned Drive ZIP via gdown, with a temporary write credential and verified remote round trip; no public artifact or game launch.
- `tools/private_release_assets_requirements.txt`: reviewed binary-wheel hashes for the private verification workflow's stock 7z decoder and its dependencies on Ubuntu/Windows x86_64.
- `tools/private_release_gdown_requirements.txt`: hash-pinned public binary wheels for the explicit owner/main gdown seed route on Ubuntu x86_64, installed before granting the step access to secrets; no original asset or credential material.
- `tools/test_private_release_assets.py`: generated AES/header-encrypted fixture, offline packer roundtrip, mocked GitHub transport, redirect credential, integrity and cleanup controls; no network or proprietary assets.

- `tools/run_hy_desktop_mode_x11.sh`: Runtime CI launches the ordinary generated Hy desktop-mode test in a bounded Xvfb session with a real Openbox window manager and validates the actual owned X11 window state and client geometry. Cleans up its own fixture and window manager, requires the native success marker, and uses no original game or external display. Run `GODOT_BIN=/path/to/pinned/godot bash tools/run_hy_desktop_mode_x11.sh` after the native asset-free build with signed Noble `xvfb`, `xauth`, `openbox`, and `x11-utils`.

- `tools/runtime_compare/drivers/entis_choice_ordinal_witness.gd`: local observer for independently qualified Entis choice construction, ordered operand references, typed command consumption, same-receiver result write and new CPU projection; unknown setup contracts remain unverified. Generated normal viewport controls qualify the observer without external game execution.
- `tools/runtime_compare/drivers/entis_local_choices.gd`: optional ordinary owned Entis choice registry and viewport press binding; process-local occurrence tokens require the existing exact ordinal witness and cannot name cross-side states.
- `tools/runtime_compare/profiles/entis_choice_generated_v1.json`: separate generated Entis choice semantic schema; no executable or commercial script selected by reference data.
- `tools/run_codec_method_batch.py`: bounded two-worker Linux runner for the discovered codec-enabled generated Story and Choice methods in `run_codec_coload_ci.sh`; keeps each original method deadline, independent HOME/XDG/temp state, complete logs, non-skipped single-method acceptance, and owned process-group failure cleanup and targeted unreaped-session close qualification. No original game or additional engine entry point.
- `tools/test_run_codec_method_batch.py`: generated Linux worker concurrency/isolated-state, fail-stop, non-skipped single method, original timeout, signal, dangling-success and different-group refusal controls; exercised by the existing asset-free unit-test gate.
- `tools/runtime_compare/test_entis_owned_choice.py`: codec-enabled generated actual CSX choice branch discovery from an independent reference, wrong result and wrong CPU-paint negatives, stale/foreign controls and incomplete-catalog handling through the shared explorer.
- `tools/runtime_compare/test_entis_story_framebuffer.py`: codec-enabled Xvfb/Mesa check drives two independent generated Entis sessions, comparing verified displayed glyph masks after actual Story Start and Advance; absent ink and stale coverage remain distinct, and no frame pixels are exported.

- `tools/runtime_compare/hy_choice_generated.py`: generated-only trusted binding for the owned Hy authored-choice explorer and independently pinned recorded paths. The existing generated explorer test also drives both actual VM children from the relocated, independently pinned reference choice catalog without a hand-written action sequence. Uses ordinary VM choice receipts and CPU settlement; incomplete catalogs remain incomplete; no stock launch, unverified ordinal mapping, or full parity.
- `tools/runtime_compare/profiles/hy_sr_generated_choices.json`: separate generated Hy choice semantic schema with scoped site identities; exercised by the ordinary generated explorer tests. The profile cannot select a process or a commercial game.

- `tools/runtime_compare/reference_replay.py`: durable shared offline adapter for independently admitted, pinned semantic reference recordings; preflights scoped ready views and closed action windows, then passes only the recorded path to the existing owned-port explorer. No executable selection, original launch, timing or overall parity claim. Opt-in generated fixtures can compare one typed media domain only when each edge has independent, compatible coverage; unknown and incomplete observations are not silence or cuts.
- `tools/runtime_compare/test_reference_replay.py`: Runtime CI discovery covers generated path selection, missing offers, invalid provenance and bounded input, scope, cleanup, and incomplete-catalog semantics; actual generated Hy and Entis integrations are in the existing launcher and codec gates.
- `tools/runtime_compare/drivers/hy_dialogue_witness.gd`: bounded owned Hy AVG mouse-down, true wait consumption, emitted text, first fresh CPU text-state submission and settled-ready timing; no raw text, pixels, GPU, or extra rendering. Optional existing owned player performance callbacks add logical reveal, voice-call, CPU composition and pre-text known wait-phase lower bounds; generated repeat/reload/paced/voice/timer and bounded projection tests qualify it.
- `tools/runtime_compare/drivers/hy_start_phase_witness.gd`: optional owned Hy Start phase attribution attached to the existing timed diagnostic action. Bounded relative wall spans over adjacent process callbacks and a synchronous preparation annotation; generated normal launcher and protected receipt tests cover scope and cleanup. No raw game content, displayed-frame or CPU-time claim, and no new launcher.

- `tools/runtime_compare/drivers/entis_owned_input_session.gd`: in-process test adapter used by the generated Entis Runtime CI suite for scoped Title and modal action receipts, projected owner state and bounded settlement. Its untimed owned Start extension independently verifies a projected dialogue wait; subsequent mapped input is admitted only by the story witness.
- `tools/runtime_compare/drivers/entis_owned_named_modal_session.gd`: opt-in Yosuga hosted Config/Load identity; combines the current typed poll, receiver and same projected form owner, never a route guess or original-process channel. Unmeasured or ambiguous identities do not settle.
- `tools/runtime_compare/drivers/entis_story_input_witness.gd`: opt-in owned Entis actual idle and normal mapped input poll observations, one fresh message output and subsequent projected dialogue wait; final finite reason when no safe offer is observed. No stock process, injected queue state, raw text or pixels.
- `tools/runtime_compare/drivers/entis_story_config.gd`: opt-in owned Entis Story Config offer from a current typed native command poll; verifies ordinary projected button delivery, modal ownership, scoped cancel and fresh Story projection after the old surface retires. Generated codec-backed Runtime CI only.
- `tools/runtime_compare/drivers/entis_bgm_frontier.gd`: opt-in Entis Story Config BGM setting discovery, exact typed rail tracking and fresh model, thumb and active playback gain witnesses. Generated codec-backed Runtime CI tests both directions and rejects incomplete effect receipts.
- `tools/runtime_compare/canvas_phase_window.py`: local opt-in comparison of independently admitted, complete CPU-submit phase windows by named channel, retaining intermediate order and optional qualified timing. Tested by the existing Runtime Python and Godot canvas suites.
- `tools/runtime_compare/test_canvas_phase_window.py`: finite phase contract tests, including the actual generated Hy motion matrix report from the existing asset-free runner. Verifies missing intermediate animation with matched endpoints and refuses a real omitted submission.
- `tools/runtime_compare/closed_audio_cues.py`: compares independently closed, scoped owned software-mix cue and retained-transport windows through shared event comparison; measured quiet and unavailable remain distinct.
- `tools/runtime_compare/test_closed_audio_cues.py`: typed contracts and generated output of the existing Hy menu mixer test. Detects missing/incorrect cues and independently silent, absent, stopped or replaced retained Title music; capture loss stays unverified.
- `tools/runtime_compare/drivers/hy_owned_pointer_session.gd`: in-process adapter for scoped, independently accepted title, Album and song-selector actions, plus opt-in untimed actual AVG wait-to-wait advances, shared by the Hy multi-action port and generated Runtime CI. The generated tests on the ordinary authored pointer entry follow Album, Free Play, local Config and Load siblings, BGM steps and close controls from independently offered partial catalogs, require closed action windows and guard disabled, foreign-scene and mixed measurement modes. The Config/Load scope never activates saved slots and accepts only standard settings files in its disposable sandbox.
- Raw Hy DFM identity mode: generated ordinary mixed-session tests exercise canonical published-style `form.field` offers (including 43 local Config buttons), actual renamed-resource/field and disabled/obscured controls, exact unique DFM executable provenance, current nonce/step ordinal leases, and independent discovery. Manual story continuation joins the same dynamic catalog as semantic `advance` only at a current independently witnessed WAIT; generated raw Start→advance→advance uses both the native-wire VM receipt contract and ordinary actual Godot input/settlement. Host display switches, drag tracks, saved-slot actions and other unverified gestures remain outside this mode; no native original parity claim.
- `tools/runtime_compare/drivers/hy_action_events.gd`: bounded event projection on each ordinary mixed Hy catalog action. Uses actual playback-submission callbacks and CPU framebuffer submissions, emits only scoped source IDs, scalar projected reveal counts, transition-frame change evidence and the final RGBA8 digest. Generated Runtime CI exercises independent Godot sessions for missing/extra cue, missing active BGM slot, and incomplete observation; no stock content, PCM, displayed-frame or original parity claim.
- `tools/runtime_compare/drivers/hy_local_choice_sites.gd`: bounded process-local registry for genuine authored Hy choice waits on the ordinary owned channel. Opaque per-session site tokens support local branch observation, never cross-engine or original identity.
- `tools/runtime_compare/drivers/owned_canvas_window.gd`: shared generated test recorder for bounded CPU framebuffer submissions with declared identity scopes and accepted/settled boundaries; not GPU readback or original-process capture.
- `tools/runtime_compare/drivers/hy_owned_rhythm_occurrences.gd`: opt-in two adjacent generated note occurrences under one uninterrupted owned Play; reuse actual key/score/CPU motion witness and independent software keysound capture. The contiguous accepted-receiver prefix must include the verified actual newly playing matching keysound slot and 3072 covered later mixer frames; silence before a delayed playback submission cannot stand in for quiet playback. Refuse missing, discarded or ambiguous occurrence without retargeting.
- `tools/runtime_compare/hy_owned_rhythm_rows.py`: shared typed admission for two independently witnessed generated note occurrences on the same authored chart; validates closed rows or explicit unavailable reasons without equating incomplete captures to missing events.
- `tools/runtime_compare/test_hy_owned_rhythm_occurrences.py`: typed occurrence contract, actual generated note-pair report and live dual-viewport shared exploration from the existing asset-free runner; equal final score is not sufficient if a later motion or keysound differs.
- `tools/runtime_compare/drivers/owned_mixer_window.gd`: shared generated test recorder for bounded software-stereo bus windows in owned Godot sessions, including a separately qualified actual playback submission when required. Generated delayed-start, genuinely quiet, no-submission and discard controls preserve explicit incomplete outcomes; not physical sound output.
- `tools/runtime_compare/drivers/hy_owned_rhythm_window.gd`: generated-only continuous window after ordinary owned Play. Selects an unambiguous live projected note, pairs one normal viewport key with the same controller commit and actual CPU paint, and probes the submitted glyph, clef and background samples plus owned software mixer prefix. No original execution, on-disk capture, media/latency parity or input into a parked process.

- `tools/runtime_compare/drivers/owned_explorer_wire.gd`: shared bounded action-window wire for owned Godot sessions; validates the parked view, nonce, step and clean close without exposing coordinates or internal owner identities. An opt-in closed reason is independently typed by the trusted parent.
- `tools/runtime_compare/compare.py`: shared bounded original-led comparison and retained exploration for independently admitted engine profiles. A genuinely closed and rechecked semantic successor remains discoverable when optional occurrence identity cannot be aligned; its observation stays not_run, strict replay and owned teardown still apply, and independently verified catalog differences remain differences. Complete event-type order plus separately declared, unique and matching occurrence keys can also establish a known payload difference in one event type while another optional type remains unaligned, without a clock or overall-equivalence claim. Trusted non-overlapping untimed domain declarations add one independently closed observed/unverified coverage marker per action; an unknown domain cannot provide event rows, is excluded from both comparison projections, and retains its full raw typed evidence in replay. An explicit ordered-domain subset may independently attest a fully observed, ordered symbolic sequence, so unequal sequences are differences even with repeated identity keys and other unaligned observations. Observed ordered rows cannot contain reserved unknown member values; use the whole-domain unknown marker. No individual occurrence or timing alignment is claimed. Other independently closed differences remain strict; no production adapter or media acquisition is added by this core contract.
- `tools/runtime_compare/test_compare.py`: generic closed-window, independent catalog and replay regressions. The asset-free Runtime CI also exercises unaligned optional scalar, independently known differences, whole-domain unknown/malformed markers, and observed repeated ordered-domain sequence controls through two actual generated Hy VM children and an independently authored Entis modal model with an actual generated Godot child; synthetic scalar markers test only comparison logic, not real media coverage or commercial-game equivalence.
- `tools/runtime_compare/frontier_hints.py`: existing owner/main expanded Hy private-Release dispatch selects a bounded priority list only from the completed owner-run public paired scalar. Verifies workflow, owner, exact capture job and typed frontier; no sealed-log or game-resource access, no new input or replay authority, no prior verdict import. The default and existing sealed reader remain unchanged.
- `tools/runtime_compare/test_frontier_hints.py`: maintained asset-free prior-scalar source, route and injection/refusal controls plus independently restarted generated explorer verification; the existing live generated Hy test also compares ordinary repeated starts against fresh hint-led traversal. No stock game or private artifacts.
- `tools/runtime_compare/owned_explorer_pipe.py`: shared owned subprocess transport, isolated environment and wire framing for generated and authored Godot sessions, with no engine-specific profile or original-process launcher.
- `tools/runtime_compare/generated_explorer_pipe.py`: maintained asset-free subprocess adapter used by the generated Hy and Entis explorer suites; verifies owned-channel receipts, typed media windows and orderly shutdown without running stock games.
- `tools/runtime_compare/test_entis_generated_explorer.py`: Runtime CI exercises an independent generated Entis reference through consecutive native Godot actions, comparing complete CPU-composition, mixer-cue and paced timing observations while rejecting capture gaps.
- `tools/runtime_compare/test_hy_generated_explorer.py`: Runtime CI exercises an independent generated Hy reference through consecutive native Godot selector actions and validates intermediate CPU-frame and mixer-cue differences, including incomplete catalogs.
- `tools/runtime_compare/test_generated_explorer_pipe.py`: Runtime CI covers generated pipe receipt and media-gap handling, quarantine, EOF and clean shutdown with in-memory controls.
- `tools/runtime_compare/drivers/siglus_native_observation.gd`: shared hard/revealed-message wait and SELBTN typed frame-scoped observation/mapping for ordinary and generated Siglus sessions.
- `tools/runtime_compare/drivers/siglus_owned_native.gd`: ordinary owned Siglus launcher with real native wait/action receipt and CPU submission; no fixture clock, pixel oracle, media parity or original title claim.
- `tools/runtime_compare/adapters/siglus_port.py`: source-owned Siglus authored adapter for the existing dynamic catalog and left-led explorer. Trusted callers prepare an admitted installation and independently verified production resource policy; CI uses generated resources and actual renderer/VM only.
- `tools/runtime_compare/drivers/siglus_generated_frontier.gd`: generated file-backed Siglus waits through the ordinary production launcher. Observes down/up acceptance, fresh CPU submissions and a bounded owned software-mix cue; no original, GPU presentation or physical audio claim.
- `tools/runtime_compare/drivers/siglus_native_input_probe.gd`: verifies the optional native Siglus hard-wait observation with generated files in the existing Godot runtime lane.
- `tools/runtime_compare/profiles/siglus_generated_frontier.json`: Siglus-only generated state and media schema for the shared owned walker. No original reference is admitted.
- `tools/runtime_compare/siglus_generated_frontier.py`: scoped generated Siglus adapter for the shared owned explorer. Admits only normal generated fixture launches, typed frame and software-mix windows, and verified process closure; absence is distinct from unobserved capture.
- `tools/runtime_compare/test_siglus_generated_frontier.py`: Runtime CI validates the closed receipt shape; the source-only Siglus production-launcher job additionally requires live generated tests, including shared exploration detecting a missing cue at the same verified successor. No original comparison.
- `tools/runtime_compare/test_siglus_selbtn_frontier.py`: mandatory generated native selector protocol and ordinary two-process traversal regression in the existing Siglus Rust/Godot CI job. Exercises actual original-slot receipts, VM-consumption boundaries, fresh CPU/mixer windows, stale occurrence rejection, retained sessions and incomplete scope. The authored adapter additionally uses normal process deltas, non-fixed authored geometry, dynamic native slot offers, independently identified fully revealed message-key waits, delayed natural successors and actual CPU submissions; no stock executable or original parity claim.
- `tools/runtime_compare/verify_siglus_global_wipe_controls.py`: existing Siglus Rust/Godot oracle verifies actual authored whole-scene WIPE_ALL progress, unchanged strict reference frame/temporal gates and exact independent mosaic pixel-center controls; records known interpolation-edge and strict temporal failures without claiming parity, rejects unclassified differences; generated files only.

- `tools/runtime_compare/native/hy_sr_control_catalog.js`: opt-in exact-build shared Hy control-tree census and native mouse-click witness through the existing owned UI pump; generated pump tests cover metadata joins, fresh hit routing and receipt closure. No host attribution or parity.
- `tools/runtime_compare/native/hy_sr_title_pointer.js`: opt-in owned original Hy title pointer observation and callback witness for the title explorer.
- `tools/runtime_compare/native/hy_sr_title_pointer.py`: the original Hy explorer's bounded normal pointer transport and native callback/selector-state observation.
- `tools/runtime_compare/native/hy_sr_story_wait.js`: independent exact-build Hy manual story WAIT and normal mouse-down/VM successor projection, joined through the existing owned pump and dispatcher. Generated standalone profile and integrated catalog controls exercise reveal/auto, stale or missing execution, and genuine same-PC loop progression; no dialogue or media claim. See `tools/runtime_compare/HY_STORY_WAIT_WIRE.md`.
- `tools/runtime_compare/test_hy_sr_story_wait.py`: generated typed heap/stack controls for manual AVG WAIT, normal callback consumption, and fresh dispatcher barrier; no commercial assets or game launch.
- `tools/runtime_compare/native/hy_sr_motion.js`: exact-build Hy passive logical-effect projection for the existing owned AVG update, with independent settled clock/weather/actor facets and closed-pump callback contract. Installed only by the explicit raw logical-motion profile; no original frame or timing claim. See `tools/runtime_compare/HY_MOTION_WIRE.md`.
- `tools/runtime_compare/test_hy_sr_motion.py`: unrelated generated heap/callback controls for actual source-mapped motion fields, owner/visibility/mode and stale/incomplete callback refusals; no game resources or original launch.
- `tools/runtime_compare/hy_motion_wire.py`: shared raw Hy logical-update field relation and qualified/unknown facet normalization for the existing untimed explorer. No wall-time or absolute random phase comparison.
- `tools/runtime_compare/drivers/hy_logical_motion.gd`: opt-in existing owned product AVG delivery observation, independently qualifying actual live stage/time/actor bindings and applied ticks; no game-advancing command.
- `tools/runtime_compare/test_hy_motion_wire.py`: generated native callback projection and actual authored Godot raw story traversal; independent dormant/unknown fields and known wrong logical update; no stock run or pixel claim.
- `tools/runtime_compare/native/hy_sr_opening_skip.js`: opt-in exact-build startup-only ordinary movie dismissal using the verified native input queue, live MoviePanel hit, ordinary left mouse-down callback and closed playback-stop receipt. Existing owner-main private-release raw Hy exploration still requires a fresh normal title view; the opening's media is not compared. See `tools/runtime_compare/HY_STARTUP_DISMISS_WIRE.md`.
- `tools/runtime_compare/test_hy_startup_dismiss.py`: asset-free generated native heap/stack and host pointer controls for startup-only dismissal, ordinary callback closure, malformed/stale offer, missing fresh title and non-startup refusal; does not launch the commercial original.
- `tools/runtime_compare/native/hy_sr_rhythm_view.js`: exact-build active TMusicUnit/ordinary update and owned native SheetP compose callback receipt for an empty incomplete rhythm successor; no chart rows, media or pixels read/exported, no note action or visual parity claim. See existing HY_RHYTHM_WIRE.md.
- `tools/runtime_compare/test_hy_sr_rhythm_view.py`: generated native heap/register callback qualification, including missing/unclosed draw, stale owner and modal front; no stock input or assets.
- `tools/runtime_compare/native/hy_sr_semantic_profile.js`: independent exact Hy live typed form, selection and active tree projection for the native control catalog; generated controls verify no static route or background/form mismatch can settle a state.
- `tools/runtime_compare/hy_title_explore.py`: existing owner/main Hy title exploration uses the exact verified private Release for the new live control catalog: independent live native callback/fresh successor and shared original-led explorer, including ordinary manual story continuation; default remains semantic-only. Explicit raw numeric Config/track gesture and START-only audio evidence share one ordinary action session with independent coverage. Known Config differences survive unknown audio, and known ordered audio sequences may differ independently. Generated controls do not establish timing, host attribution, wider media or whole-game parity. The existing exact-cache invocation retains its legacy sealed-reference diagnostic and unrelated profiles retain their own gates. The existing owner-only private Release dispatch can opt into broader fair original-led exploration via `owned_extended_continuation=true`; the 64-edge/eight-level budget stops new input/replay after 20 minutes and reports time-limited frontier after independently closed owned operations. The default and Godot-only continuation gates remain unchanged.
- `tools/runtime_compare/test_hy_title_explore.py`: asset-free title-session admission and shared-explorer receipt controls, including unsupported actions and refused right-side execution.
- `tools/runtime_compare/test_hy_cold_ini.py`: asset-free cold original settings replay regression covering exact generated FPS INI mutation, strict next-pair pinning, owned close and RPC reap, atomic baseline restoration, and forbidden foreign/linked/oversized/unclosed scopes. No game files or original data are required.
- `tools/runtime_compare/inspect_hy_release_static.py`: fixed-window Hy worker source verifier for an owner-staged image; passive library only, with no opener, raw output or live launch.
- `tools/runtime_compare/test_inspect_hy_release_static.py`: generated PE32 controls for Hy call anchoring, local-order evidence and ambiguous decoded shapes.
- `tools/runtime_compare/inspect_hy_metadata_static.py`: maintained Hy original-led comparison diagnostic, owned by the existing owner/main exact-cache static workflow. Reuses the checked PE mapping and immutable read-only executable lease to verify bounded Delphi title metadata, authored component/field/published-method bindings and documented call/count shapes; only allowlisted scalar results, no new acquisition, process launch, injection, raw source export, live action or row-to-paint claim.
- `tools/runtime_compare/test_inspect_hy_metadata_static.py`: asset-free native-profile contract tests with generated PE32, class-table/DFM identity, static binding and call-shape fixtures; verify bounds, ambiguity, malformed/incorrect anchors, explicit reference joins and scalar-only workflow admission without any original image.

- `tools/runtime_compare/title_channel.py`: bounded single-action wire retained for existing authored title-only and generated one-shot controls.
- `tools/runtime_compare/adapters/hy_port.py`: Hy-only authored title, pointer, choice, and rhythm session profiles and typed receipt validators.
- `tools/runtime_compare/adapters/entis_port.py`: Entis-only title, input, modal, story BGM and choice profiles and typed receipt validators.
- `tools/runtime_compare/drivers/hy_title_channel.gd`: opt-in authored Hy title-only and pointer entries via the normal Godot launcher, with disposable saves and independently observed CPU settlement; exercised by the generated actual-entry CI contract.
- `tools/runtime_compare/drivers/entis_input_channel.gd`: opt-in Entis owned-player entry through the normal Godot launcher; reaches the existing projected Title and modal input session with disposable saves. Runtime CI stages generated disk assets for consecutive real viewport gestures.

- `tools/runtime_compare/inspect_entis_title_static.py`: owner-dispatched exact-cache Entis static instruction locator. Opens only the pinned staged executable, starts no game, and emits only bounded status and build-relative review locations.
- `tools/runtime_compare/test_inspect_entis_title_static.py`: generated PE32 and exact-stage regression controls for the offline Entis locator.
- `tools/runtime_compare/native/windows_yosuga_accessibility.py`: passive bounded UI Automation property census of the launch-owned Windows Title, with no input or captured content.
- `tools/runtime_compare/native/entis_yosuga_controls.js`: independent exact-build Entis native control-tree, lock, hit, produced/consumed command and fresh typed successor profile for the existing owner/main private Release original-led comparison; no UIA, fixed coordinate or whole-catalog claim.
- `tools/runtime_compare/native/windows_entis_controls.py`: owned original Entis session adapter for the shared explorer, using the existing bounded synchronous RPC worker and ordinary pointer transport; exact HWND ownership, foreground input grant, source-qualified action leases and closed cleanup.
- `tools/runtime_compare/test_entis_native_controls.js`: asset-free production-inline hook fixture for Entis native tree, real-hit, lock, command and successor acceptance guards; executed through the Python Runtime CI test.
- `tools/runtime_compare/test_entis_native_controls.py`: asset-free shared-explorer, exact private route, background observation, bounded RPC and ownership/cleanup regressions; runs the generated production-inline JS fixture, never a stock game.
- `tools/runtime_compare/drivers/hy_song_clef_pin.gd`: native bounded in-memory reference fingerprint for the owner-dispatched exact-cache Hy port smoke. Only the validated SHA-256 of the one clef BMP can reach the public log; no gameplay, audio, captures or original asset bytes are emitted by this driver.

New files under `tools/` other than documentation and editor UIDs need a
reviewed entry here describing the persistent caller or maintained contract.
Temporary troubleshooting scripts should remain outside the tracked tree.

- `tools/check_ci_layout.py`: Runtime CI checks layout, new tools, dependency direction and fixture isolation.
- `tools/hosted_windows_desktop/owned_wgc_frames.cpp`: Platform Probes qualifies owned title compositor frame sources; the existing protected native profile can opt in to the same scalar initializer.
- `tools/hosted_windows_desktop/mouse_dequeue_canary.cs`: Platform Probes checks marked Win32 mouse removal and matching dispatch in a self-created test window, with a direct-message rejection control. No original game, capture, or protected workflow admission.
- `tools/install_ci_godot_windows.ps1`: shared verified official Godot 4.7 archive installer, outside checkout, for Windows native runtime gates.
- `tools/run_siglus_mpeg_fixture.sh`: durable Siglus CI ordinary launcher regression generates a two-color MPEG2 program stream and an isolated mathematical non-musical MP2 test tone plus silent control inside its supplied temporary root, uses the feature-gated authored VM fixture, and verifies the existing native VFS, movie wait, PCM consumption and owned retirement through normal Godot. Run `bash tools/run_siglus_mpeg_fixture.sh <fixture-generator> <pinned-Godot> <fresh-temporary-root>` after the asset-free native build with signed FFmpeg; no original data or generated media in the source tree.
- `tools/run_siglus_omv_fixture.sh`: durable Siglus GLOBAL.MOV regression reuses the normal launcher and host PCM sink, with freshly authored indexed Theora video and one isolated mathematical Vorbis test tone plus silent control. Five ordinary cases cover equal, no, shorter and longer audio, and same-owner restart. The same generated inputs are reused in the existing Vulkan lane with actual RD receipts, fixed IR mode, and zero native CPU frame submissions; headless CPU controls cannot pass that variant. Run `bash tools/run_siglus_omv_fixture.sh <fixture-generator> <pinned-Godot> <fresh-temporary-root>` after the source-only native build with signed FFmpeg. No original game data or generated media is committed; this does not qualify OBJECT movie audio.
- `tools/write_generated_omv_fixture.py`: test-only structural Ogg page/packet table authoring helper called by the OMV regression above. It wraps only that freshly generated local fixture in the native OMV index, verifies expected video frame count and keyframe metadata, and is never a production decoder or a commercial media extraction tool.
- `tools/run_ethornell_native_ci.py`: source-authored BGI ARC20/BP test, exact reviewed synthetic PCM fixture, production native dynamic core and VFS, normal launcher, isolated saves/real input and enabled/disabled physical patch projection. No original game.
- `tools/checkout_engine_ci_source.sh`: shared exact source-only gitlink materialization with separate audited Siglus and Ethornell source profiles.
- `tools/checkout_siglus_ci_source.sh`: Siglus CI retrieves the reviewed source-only gitlink.
- `tools/ci_route.py`: Runtime CI computes the public route; called workflows verify job results.
- `tools/ci_route_policy.json`: shared input policy for the grouped workflow selectors.
- `tools/runtime_compare/drivers/hy_rhythm_render_trace.gd`: bounded Hy profile used by the natural/keyed SR01 port drivers and the generated renderer canary.
- `tools/runtime_compare/hy_paired_evidence.py`: protected same-host Hy worker evidence, sealed separately by category using the existing authenticated AES256 helper.
- `tools/runtime_compare/test_hy_paired_evidence.py`: generated coverage for private worker capture, independent authenticated decryption, category isolation and failed capture/upload admission.
- `tools/runtime_compare/run_hy_paired_natural.py`: same-host Hy SR01 joint probe, opt-in under the existing protected owner/main exact-cache native-profile job.
- `tools/runtime_compare/test_run_hy_paired_natural.py`: generated Runtime/native-profile contracts cover concurrent owned-process cleanup, result status and protected route admission.
- `tools/runtime_compare/compare_hy_first_l_frames.py`: compares source-stamped final-frame render trace packets for the pinned Hy SR01 first-note profile.
- `tools/runtime_compare/test_compare_hy_first_l_frames.py`: Runtime CI generated trace controls for missing frames, input timing, and independently measured score and animation.
- `tools/runtime_compare/native/hy_first_l_optics.py`: private local Hy SR01 letter/stem and staff matcher for the original canvas.
- `tools/runtime_compare/native/hy_first_l_refs.cpp`: opt-in in-process pinned HyPack reference bridge, used only by the natural-canvas check.
- `tools/runtime_compare/windows_codepage/first_l_buffered_fixture.cpp`: Platform Probes measures legacy DirectInput buffered receipt independently of an owned generated window witness; no game assets or capture.
- `tools/runtime_compare/windows_codepage/owned_hwnd_fixture.cpp`: Native runtime CI verifies process, creator-thread, root ownership, and class-versus-instance Win32 procedure metadata on self-created x86 test windows only; no game assets, input, or execution through retrieved pointers.
- `tools/runtime_compare/windows_codepage/owned_creator_dispatch_fixture.cpp`: Native runtime PR CI distinguishes actual queued dispatch from a same-process creator-thread observer on self-created x86 test windows. No game assets, user input, or protected capture routing.
- `tools/runtime_compare/test_hy_first_l_optics.py`: asset-free SR01 reference layout, quantization, occlusion and frame-identity controls.
- `tools/runtime_compare/native/hy_sr_audio_transport.js`: optional exact-build passive owned DirectSound START/Stop and freshly observed current-slot source; only the independently closed common UI/BGM START sequences are admitted into the existing raw control/semantic WAIT action stream. No PCM/music/output content capture.
- `tools/runtime_compare/test_hy_sr_audio_transport.py`: generated Gum true-wrapper return, failure, nested restart, unverified source and fresh current-slot controls. Existing owned UI pump and real generated raw Godot tests verify independent consume/settlement, missing/extra cue, scoped unknown audio without hiding a known independent Config difference, and observed audio despite unknown Config values, not stock parity.
- `tools/runtime_compare/native/hy_sr_canvas.js`: opt-in owned stock Hy canvas hook in the native rhythm profile.
- `tools/runtime_compare/native/hy_sr_canvas.py`: local original-frame collector exposing only scalar comparison records.
- `tools/runtime_compare/test_hy_sr_canvas.js`: generated active-lock, pixel-stride, frame marker and native transport controls.
- `tools/runtime_compare/test_hy_sr_canvas.py`: asset-free scalar wire and raw-byte exclusion tests for the original Hy adapter.
- `tools/runtime_compare/siglus_publisher_replay.py`: bounded manual replay for an independently authenticated publisher archive.
- `tools/runtime_compare/test_siglus_publisher_replay.py`: runtime regression tests for the publisher archive loader.
- `tools/runtime_compare/windows_save_contract.ps1`: Platform Probes verifies Windows Reader and native save contracts. The selected `windows_siglus` route requires the native save checks even on Siglus-only dispatch, the native Rust host and clock isolation checks, and both ordinary and configured-only graphical startup. Three independent fresh Windows producers build the silent rectangle/wait fixture, the feature-free production DLL and the explicit configured-only DLL in parallel; each uses its own Cargo target and deletes its build intermediates. The two graphical checks run in parallel after the producers, import pinned Godot, and build their own native bridge before exercising the transferred production DLLs. The ordinary graphical phase launches the ordinary graphical application with the feature-free Windows Siglus DLL and the source-generated silent fixture. A temporary project override attaches only the generated test observer `tests/siglus/normal_launch_viewport_witness.gd` to the default main scene, requiring the same active native instance, bound generated game and the expected rectangle in two real root-viewport post-draw samples; the existing owned-client optical outcome is independently reported as visible or not observed (GPU client DCs can differ from the Godot viewport). The override is removed even on failure. The configured-only phase runs its ordinary launcher worker with generated plain resources and malformed explicit configuration; success and refusal must both be observed. No private game directory, original executable, recovered resource key or parity claim is involved. A separate owner/main-only `siglus_port_run` selection in the existing private Release workflow reuses the authenticated data staging and the same ordinary feature-free product build as the launcher, before any private inputs are staged. The configured-only build remains an explicit generated acceptance mode, not a substitute for that product test. The generated Windows lane exercises that same worker and independently verifies its generated unprotected inputs remain unchanged. Neither preparation mode handles game data; no custom key or license handling is introduced. The private worker exports only bounded scalar startup/optical status with `comparison=not_run` and removes the temporary installation and local logs. Only the two generated input files and their receipt, or the selected source-built DLL and its receipt, are uploaded under this public run and attempt. `tools/ci_windows_siglus_artifact.py` verifies the exact checkout and Siglus pin, attempt, variant, allowed file names, sizes and SHA-256 before the DLL or fixture is used; the producer and consumer both check the DLL export. No cross-run binary cache is used. Retry a confirmed runner failure with a complete attempt if these inputs require rebuilding; a partial retry must not fall back to another attempt. The original Windows required check is a strict aggregate over all selected phases; exact generated receipts and scratch removal are mandatory. The old combined entry point and both private preparation switches remain unchanged in meaning.
- `tools/ci_windows_siglus_artifact.py`: Seal or verify the fixed generated Windows Siglus fixture or production DLL at the same-run public CI boundary. Binds checkout, upstream pin, run, attempt, variant and exact bytes without admitting other files.
- `tools/test_windows_native_phases.py`: Platform Probes controls for exact route phase selection, required aggregate result, independent generated contract receipts, production/fixture feature separation and preserved preparation cleanup.
- `tools/test_ci_route.py`: Runtime CI tests route and admission policy.


## Native runtime2 foundation

The existing Runtime CI caller owns the mandatory native2 result alongside the
six legacy groups. The independent `native/runtime2/` source-only workspace
uses Rust 1.101.0, locked fmt/Clippy/tests/build, real lavapipe and llvmpipe
three-frame pixel witnesses, and explicit miniaudio Null callback transport.
The target directory and witness receipts stay in runner scratch. A missing
backend or incorrect receipt is a failed job, not an optional skip. This does
not prove a physical GPU, speaker output, or platform/device compatibility.

An exact cumulative diff limited to this standalone workspace can select
native2 only; legacy dependencies are unaffected. Mixed changes retain their
existing legacy routes and require native2. Unknown/control changes select the
entire public set, while Markdown-only and manual runtime-only scopes remain
unchanged. Windows compilation and handset acceptance are follow-up gates.


### Native2 embedded engine gates (P2)

The independent `native2_siglus_upstream` and `native2_ethornell_upstream`
results join the same typed public aggregate, not a second workflow.
They start from the exact scope result independently of one another and P1.
Exact Siglus/Ethornell adapter files select their independent engine lane and
the consuming Flutter desktop bundle. Root Cargo/entry, shared foundation,
unknown/history/CI controls select both; the shared native X11 test helper
selects both engine lanes and the desktop bundle (not Android), as does the
shared Flutter-side X11/color helper imported by both native test drivers. Every selected job must pass its exact pinned-source fixture
receipts. A known legacy-only source edit need not compile either engine.
Each independent lane includes strict locked native owner tests and an actual
generated X11 player on signed Mesa Vulkan, before the separate integrated
Flutter acceptance. Neither an upstream fixture nor software graphics proves full game or
physical-device acceptance. P1's original foundation gate remains unchanged.


### Native2 independent Hy and Entis semantics (P4)

The same required native2 foundation job runs the Hy root integration tests
and the separate Entis zero-dependency crate's locked offline generated
image suite, with exact fresh named test receipts. The optional old-parser
source differential remains test-only and is not a runtime Godot dependency.
Exact reviewed isolated Hy/Entis files select the foundation-only
`native2-semantics-only` route. Mixed legacy changes preserve all legacy
routes; mixed shared native2 or other engine changes keep their P2 gates.
Unrecognized files still take the conservative shared/full route. No
upstream engine group can be skipped on a full or shared change merely
because the cumulative diff also includes a P4 file. These are
source-fidelity slices, not gameplay/VM/platform acceptance.

The next P4 increment extends the same exact allowlist and foundation checks:
Hy has fifteen mandatory named calendar/text/image tests; Entis has six
image, five container and five pure storage tests, separately locked and
offline with exact named receipts. The native2
Siglus group additionally requires its downstream generated direct-host test
while preserving the independent upstream embedded test. Neither fixture
claims stock game parity.

### Independent heavy Runtime admission

Full runtime and codec sanitizer workers are allocated directly from the
same selected parent scope, instead of waiting for a separate Quick guard
runner allocation. Each checks its exact typed selected phase and actual
asset-free checkout, then runs the identical complete Quick guard suite on
its own checkout before package setup, cache restoration or Godot use.
The independent Quick job still runs every check, and the existing strict
final result requires its actual success and every selected heavy result.
No test is removed; this trades a small duplicated local guard cost for less
runner-queue dependency. It does not guarantee a particular wall time.

### Native execution and generated-player lifecycle (next increment)

The existing native2 foundation admits forty-eight Hy integration tests and
four independently locked offline Entis suites (6 image, 5 container,
5 storage, 31 execution), with exact named receipts. The foundation also requires test-only generated old-source storage (92 cases, 81 accepted/11 refused) and startup (15 cases, 178 receipts) differentials, using the existing pinned official Godot 4.7 archive strictly as the legacy oracle. No native player, shared Rust library or APK depends on Godot. The exact isolated
source allowlist expands only for these reviewed VM paths. Shared player
control and presentation paths continue to require both upstream groups.
The generated desktop player protocol has two mandatory root unit tests;
the same signed X11 Vulkan/GL foundation separately exercises real native
player processes: exact first present READY, matching CLOSE and clean exit,
EOF close and clean exit, wrong-ID and malformed CLOSE with nonzero exit.
No extra protocol lines are accepted. Existing strict desktop smoke and
offscreen GPU/Null checks remain separate, unchanged witnesses. This is
generated-only lifecycle and VM semantics, not original-game acceptance.

### Independent generated Flutter Linux bundle gate

The unified public route uses typed plan version 5 and retains
`native2_flutter` as a separate selected/required group. Reviewed exact shell
files run native2 foundation and this group without forcing legacy or upstream
engine checks, except the common X11/color helper used by both direct native
engine drivers. Shared/unknown runtime2 source, root Cargo/entry changes and
both direct upstream adapters select the bundle; isolated Hy/Entis VM paths
do not require the SDK. Unknown files outside these reviewed dependency
domains and public control-plane changes conservatively run all eleven groups.
Existing runtime-only manual and Markdown scopes remain unchanged.

The independent worker first admits its exact selected route and asset-free
checkout, then installs pinned Rust and signed official Ubuntu dependencies.
The GTK/X11 lane uses the same explicit canonical Ubuntu Noble archive and
security configuration as Wine-input, avoiding the runner mirror-list path
where metadata succeeded at 62.1 kB/s but a 101 MB package transfer exceeded
the original install deadline. The four suites, archive keyring, dependency
list, 180-second metadata and 240-second install limits are unchanged. This
transport change is not proof of future hosted speed.
The GTK embedder from the pinned Flutter SDK reads `org.gnome.desktop.interface`.
The official signed `gsettings-desktop-schemas` package and exact `gsettings
list-schemas` preflight prevent relying on ambient runner schemas. The #2270
shell-exit failure also logged a missing GSettings object, but that warning
alone does not prove the cause of the nonzero exit; exit zero and all real
X11 controls remain mandatory.
The tracked Flutter package lock is mandatory, and the official SDK archive
SHA-256, framework commit and Dart version are verified before the actual
locked analyzer, sixteen Flutter tests, strict combined native release Clippy
and Linux release bundle build. The strict live Xvfb harness runs both
configured Vulkan and GL controls, six actual generated sessions per backend
(two each Demo/Siglus/Ethornell), real generated pixels and native input,
one shell-close and one native-close for each engine, and three independently
reopened histories with count two. Each backend is bounded to 240 seconds. It does not claim physical GPU, mobile or actual game
acceptance. No SDK, generated bundle or game data is committed or shared
across runs. The final strict result requires the selected Flutter job and
all other selected groups, never treating a skipped or missing job as pass.

### Independent generated Flutter Android gate

The typed public plan adds `native2_android`, independently required in the
same unified Runtime CI final result. Exact Android adapter and Flutter
Android host paths select native2 foundation and this group, not Linux
Flutter or the legacy product Android gate. Shared root GPU/owner/manifest
changes select both native2 shells; the tracked Flutter package manifest and
lock select both shells. Known unrelated desktop shell files, isolated Hy/Entis semantics, independent
Siglus and independently executed Ethornell test/lock/oracle paths do not install
Android SDKs. Shared Ethornell source/manifest and native owner select Android
in addition to the independent engine and desktop consumer. The Android direct
transaction source selects its exact offscreen owner witness and Android gate.
Unclassified runtime2 paths conservatively run both shells and upstream
checks; unclassified Flutter paths and control-plane changes run all groups.
The eleven typed results must each be present, with selected groups successful
and unselected ones skipped; old ten group requirements remain unchanged.

The worker uses the verified official Flutter archive/framework/Dart, JDK17,
Rust1.101, signed Ubuntu compiler/Pillow dependencies and Android SDK36,
NDK28.2 API24. Both Android ABI libraries must be actual linked and byte-equal
inside the inspected generated APK; signatures, 16 KiB segments, zip alignment
and restricted generated package identity are checked. Dedicated uniquely
named API36 x86_64 SwiftShader/Vulkan KVM AVD, not a physical device, exercises
20 actual Demo UI tap, rotate, Home/relaunch and close cycles with generated color
screenshots and native epoch/retire receipts. Two independent generated Ethornell
cycles additionally require the true upstream authored blue/yellow 4:3 frame,
ordinary input/store, rotation, Home/relaunch and close. Both ABI libraries must
expose exactly six JNI methods with matching APK bytes. Each process is
observed by a fresh bounded append-only sequenced receipt collector; finite
ring snapshots only synchronize matching current suffixes, never replace
or backfill collected history. After all 20+2 actual
Vulkan cycles pass, the exact previously inspected APK is rehashed against its
build receipt and uploaded as a short-lived CI artifact with only the
generated preview APK and SHA256SUMS. Its generated preview/debug signer may
differ between runners; it is not a production release or handset claim.
No real game content, production signer, signing keys, logs, credentials or
legacy storage privileges are published.
The source-only host controls are not substitutes for actual Android build and
lifecycle success.
