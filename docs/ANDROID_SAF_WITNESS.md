# Separate Android SAF device witness

This is an opt-in test app for the read-provider boundary in #521, not a
way to enable Siglus in the normal Android launcher. No game files ship in
the APK or generated test ZIP. The normal Android preview remains unchanged,
including its intentional refusal to open a Siglus SAF tree.

## Obtain and run the diagnostic

1. On the canonical repository's main branch, the owner dispatches
   **Android CI** with `package=siglus_packaging`, `saf_probe=true`,
   `perf_probe=false`. It reuses the existing audited Siglus ARM64 library
   and official Godot 4.7 debug template; no custom template or additional
   storage permissions are needed.
2. Download the `urgal-preview-arm64-debug-saf-...` Actions artifact.
   Verify its `SHA256SUMS`, then install `Urgal-Preview-debug-saf.apk`.
   Its separate identity is `org.urgal.player.preview.saf` (**Urgal SAF Preview**).
   Keep the regular Urgal and performance preview installed. A new ephemeral
   debug certificate may require uninstalling only this diagnostic app.
3. Extract its tiny `urgal-saf-witness.zip` into local storage. Preserve the
   top-level `urgal-saf-witness` folder and its empty subdirectory; if the
   unzip tool omits empty directories, create the `empty` folder there.
4. Open **Urgal SAF Preview**, tap **选择生成测试目录**, select that exact
   generated folder in the system picker, and allow the folder grant.
   Do not select a real game. Tap **复制诊断结果** when complete and share
   the structured result. The last frame, when present, is the actual
   native CPU output of three generated colored tiles, not a GPU or
   display-scanout acceptance test.

The diagnostic operates on the scene owner thread and makes no network
request. It uses the already-audited template's permissions. It can wait
for a slow local document provider; it is not a product performance test.
Godot's file picker asks for local-only providers, so an actual pipe/remote
provider may not be offered on a particular handset. No provider is silently
substituted for a selected one. The read-only diagnostic requires Android
API 26+; older API versions explicitly report `UNSUPPORTED_API`.
Godot 4.7's Java wrapper does not admit null Java String or String[] arguments;
the API-26 four-argument ContentResolver query uses two nullable Java
object parameters instead. Actual JNI method binding and provider behavior
must still be proven on the phone.

## What qualifies

- The exact picker-selected tree URI has a persisted read grant. Use
  tree-bound DocumentsContract child/document IDs, not guessed path strings.
  Check the Java exception after actual calls and refuse null, malformed,
  denied, partial or still-loading cursors. Verify original Cursor field
  types before getters can coerce them (STRING identifiers, nullable INTEGER
  sizes/times). A complete empty cursor is
  different from an incomplete query; ENOENT is only inferred from a
  complete child enumeration. Unknown file length is not an openable file.
- The generated unique marker is admitted before opening any game-format
  file. The trusted manifest in the APK pins the tiny fixture contents;
  selected-tree bytes are not used before their bounds and exact SHA-256
  qualify. The extracted directory's entries, empty directory, nonexistent
  entry, invalid relative path, and reserved save scope are tested.
- A fresh FileAccess is created for each native lease using the exact
  tree-bound document URI. Check known length, actual nonzero seek and
  return position on that same descriptor. Do not treat position zero
  or a default length of zero as a seekable descriptor. Two independent
  handles verify distinct positions, middle and tail data, and rewind.
- The verified tiny generated fixture is copied only into this run's own
  isolated app-private physical baseline, never the user's actual game.
  The real production native core is loaded and compares its physical
  and delegated paths at six actual advancing frame indices: full CPU
  RGBA SHA-256 and step flags must match, and the independently measured
  RGB progression must be 1, 3, 7 with a dirty flag at each changed phase.
  Idle steps may reuse the owned CPU frame; these are six readbacks, not
  necessarily six dirty submissions. The delegated native core must have opened its Scene.pck
  and all three actual G00 textures through the provider.
- A private installation save sandbox writes/reads its own sentinel; the
  selected tree's same-named source sentinel remains unchanged. This
  does not attest a native script's @save write callback on Android
  (`native_save_callback=not_run`). Native host closes the provider
  leases before private scratch cleanup; no live borrowed handle may remain.
- Only a read grant actively taken by the diagnostic backend in this
  run is released. A previously persisted grant (including one already
  persisted when the picker returns) is not revoked. After release a fresh
  request must be refused by the persisted-grant guard. This does not
  prove an OS transient grant or old open file descriptor has been
  revoked after process death (`system_revocation_after_restart=not_run`).
  Repeating with a freshly extracted dedicated folder allows a fresh
  grant/release control.

The result includes finite status fields and frame counts, a coarse provider
category, Android API level and Godot version. Incomplete results retain
the finite metadata phase, generated fixture ordinal if relevant, and
provider operation/status counts (including intentional negative controls
when those phases ran). This distinguishes a failed cursor or open from a
successful read whose fixture digest does not match. It contains no URI,
document ID, file contents, raw screenshot or audio. The app writes only its own private
test state. A missing/error status remains incomplete; do not use this result
to mark general SAF, actual game rendering, or handset performance as passed.
A genuine >2 GiB provider seek is not part of the tiny fixture
(`provider_seek64=not_run`); a generated sparse local desktop file tests
the portable 64-bit contract separately.

## Existing CI and local desktop controls

`tools/android_saf_probe/stage_fixture.py` invokes the existing compiled
public `siglus_fixture_gen --engine siglus_raster` and makes the deterministic
ZIP and trusted manifest. It cannot take a game-directory argument. The
owner-only debug export temporarily stages only the diagnostic runtime source,
trusted manifest, separate package, custom feature and main scene in the
disposable checkout, restores the stock source before APK auditing, and
retains only the verified APK, generated ZIP and checksum. Ordinary APK
audits reject any diagnostic scene leakage. Generated fixture features are
not enabled in the shipped ARM64 native library.

The existing Siglus desktop CI can run:

```sh
godot --headless --path . --editor --import --quit
godot --headless --path . -s tools/android_saf_probe/test_read_provider.gd
python3 -B tools/android_saf_probe/stage_fixture.py \
  --fixture-generator /path/to/siglus_fixture_gen --out /tmp/urgal-saf-test
python3 -m zipfile -e /tmp/urgal-saf-test/urgal-saf-witness.zip /tmp/urgal-saf-test
godot --headless --path . -s tools/android_saf_probe/test_witness.gd -- \
  /tmp/urgal-saf-test/urgal-saf-witness /tmp/urgal-saf-test/fixture_manifest.json \
  "$PWD/native/bin/linux/liburgal_siglus_core.so"
```

This desktop control uses an owned generated disk tree with opaque IDs in
place of Android transport. It exercises actual independent FileAccess objects,
a sparse >2 GiB file, native host and VM, marker/digest refusals, and typed
failure/close controls. The fake-transport cursor controls check loading and
late-loading cursors, null, denied, malformed metadata and unknown length.
They do not prove Android JNI. The older native-host ABI is explicitly
`not_run_legacy_host`. No device run is implied by the APK build or any
of these controls. Actual local/provider/revoked-after-restart/unknown-length
and nonseekable on-device acceptance must precede a normal product gate.
