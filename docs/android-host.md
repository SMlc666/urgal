# Urgal ARM64 Android host

**Urgal Preview** (`org.urgal.player.preview`) is a side-by-side ARM64 test
build. Keep the original Urgal (`org.urgal.player`) installed. Preview cannot
see its saves, settings or folder grants and does not migrate them. Choose
the game directory again and start with a separate profile; the original
installation stays independent. No game data ships in the APK.

In **游戏字体**, preview Japanese text using the dialogue rasterizer, import a
single TTF or OTF (up to 32 MiB, with Japanese coverage), and tap **保存**.
Only a private copy persists. **预览默认字体** + **保存** removes the override.
Hy uses this face for text, not bitmap art. Hosted Entis keeps its authored
and user font choices ahead of the last-resort CJK fallback.

The build downloads the unchanged [Noto Sans CJK JP Regular 2.004](https://github.com/notofonts/noto-cjk/tree/523d033d6cb47f4a80c58a35753646f5c3608a78/Sans/OTF/Japanese)
and verifies its SHA-256 and the upstream SIL OFL 1.1. Both font and notice
are verified again in the APK. Font rendering remains fully offline.
The APK requests **only** `android.permission.INTERNET`, strictly for
user-triggered on-demand cover image search (VNDB, Bangumi, NextMoe, and
optional SteamGridDB with a user-supplied API key) inside per-game management.
Urgal never runs background network requests or uploads local paths; selected
covers are compressed and cached locally as WebP under `user://urgal_covers/`
so the bookshelf loads 100% offline. The font check excludes private-use mappings: a visible
missing-glyph box is not evidence of a correct character.

1. Pick a single unpacked game folder on local storage. The system picker
   grants read access; Urgal does not copy the folder or request all-files access.
2. Confirm the title with **打开游戏**. The new selection is remembered only
   after startup succeeds. Switching games does not delete saves.
3. Next launch offers **打开游戏**, not automatic restoration of unsaved play.
   Use the game's Load menu. If access expires, reselect the folder.
4. The portrait library has a large-text toggle. Games request landscape.
   Back on the Hy title returns to the library; in play it follows Escape.
   Entis retains its authored Back handlers. Hy touch keys appear below
   the original rhythm framebuffer; a physical keyboard still works. If a
   song cannot load, touch Retry or return to the title/story selection
   appropriate for that session.

Profiles: Symphonic Rain (Script, SR, EvBG, EvCG and EvSE packs; SR.exe
supplies layout data, never executed) and the standalone Yosuga manifest.
The mobile Hy probe requires a PE32 x86 layout with a usable Delphi title
form in its resource directory. It reads bounded RT_RCDATA records, not the
whole image, and repeats validation at mount. Before remembering the folder,
the mobile host also checks that the rendered Start control has visible
artwork and that its center routes to Start through the live component tree.
If the profile opens a route picker, both choices and its panel must also
be usable. The launcher checks the resolved alternate entry in a temporary
VM (4 MiB packed and unpacked limit, no script execution). A fresh profile
does not require alternate resources. Back cancels the picker without
leaving the title. Desktop keyboard-only fallback is unchanged. This is not an authenticity
check. Checking required files does not verify every voice, chart or movie.

## Reproduce

Follow the [ARM64 workflow](../.github/workflows/urgal-android-apk.yml) in
a fresh checkout. Use Godot 4.7 stable, its matching Android debug template,
Android SDK build tools 36.0.0, NDK r28b (28.1.13356709), CMake 3.20+, JDK
and the standalone Entis build prerequisites. Keep signing material, SDKs,
caches and game assets outside the checkout.

```sh
python3 tools/prepare_entis.py
(cd apps/entis/godot_port && ./tools/build_codec_extension.sh && YOSUGA_ANDROID_ARM64_ONLY=1 ./tools/build_android_codec.sh)
bash native/build_linux.sh
bash native/build_android.sh
python3 tools/prepare_entis_player.py --android-codec
python3 tools/prepare_entis_player.py --android-codec --check
python3 tools/stage_android_font.py
godot --headless --import
godot --headless -s tests/test_mobile_fonts.gd -- --require-bundled
godot --headless --export-debug "Android ARM64" /outside/Urgal-Preview-debug.apk
apksigner verify --verbose --print-certs /outside/Urgal-Preview-debug.apk
zipalign -c -P 16 4 /outside/Urgal-Preview-debug.apk
apkanalyzer manifest print /outside/Urgal-Preview-debug.apk > /outside/manifest.xml
python3 tools/check_urgal_apk.py /outside/Urgal-Preview-debug.apk /outside/manifest.xml /outside/android_debug.apk
```

The Android staging option includes the Linux editor and Android ARM64 runtime
codecs. CI uses an ephemeral debug key, checks both packaged extensions against
the build, verifies CP932, registrations, permissions and excluded files. It
uses the pinned official template, not a Gradle rebuild. The workflow retains
only the audited APK and SHA256SUMS in an Actions artifact for three days.
Download and unzip it, then run `sha256sum -c SHA256SUMS`. Each job creates
and discards a unique debug key. A build signed by a different key cannot
update an existing install; uninstalling may erase local saves. This is not
a store release, an installation or proof of on-device correctness.

Godot 4.7 [FilePicker](https://github.com/godotengine/godot/blob/4.7-stable/platform/android/java/lib/src/main/java/org/godotengine/godot/io/FilePicker.kt#L119)
returns a tree. [SAFData](https://github.com/godotengine/godot/blob/4.7-stable/platform/android/java/lib/src/main/java/org/godotengine/godot/io/file/SAFData.kt#L120-L208)
resolves fragment path components and owns the descriptor and FileChannel.
Native HyPack and MPEG use independent FileAccess references for virtual
paths; no shared offset, full-archive copy or libc access to a URI.

## Evidence boundaries

- The clean lane runs real native methods against **user://** in
  tests/test_virtual_reader.gd and both hosted players with synthetic files
  and simulated picker/grants in tests/test_mobile_launcher.gd. Per-cell
  font checks run on the Linux host, not a phone.
- Device acceptance still requires both real profiles, local and non-seekable
  providers, cancel/reselect, revoked/moved folders, restart after process death,
  Back, cutouts and gestures, large text, pause/audio recovery, rhythm latency
  and multi-touch, movie playback and save persistence.

## Post-processing filter chain and built-in super-resolution

- Each library entry can select one of five built-in presets (`原版直通`, `像素锐利`, `CAS 清晰`, `二次元超分`, `夜间护眼`) or build a custom ordered filter chain with per-node toggles, reordering, parameter sliders, and light/medium/heavy performance tags from the per-game management panel.
- All 23 built-in GPU filter nodes — including MIT-licensed VN-SR (`C08`/`C12`/`C16` 2X AI super-resolution), Anime4K CNN (`S`/`M`/`L` and `Soft S`/`M`/`L`), Anime4K auxiliary filters (`Clamp Highlights`, `Deblur DoG`, `Bilateral Mean/Median/Mode`, `Thin Lines HQ`, `Darken Lines HQ`), and built-in `CAS`, `Lanczos`, `Bicubic`, `Bilinear`, `Sharp Bilinear`, `Deband`, and `Warm Night` — are bundled offline directly in the APK (~201 KB compressed) with no runtime model downloads or NPU dependencies.
- Filters attach strictly at the host screen output layer (`UrgalPostFilterHost`) without modifying engine-authored in-game UI. An empty chain stays in zero-overhead direct pass-through (no extra `SubViewport`), and any node that fails to parse or compile is skipped automatically so playback degrades safely without black screens.

## Vulkan Mobile & OpenGL ES 3 Auto-Fallback

- `project.godot` prioritizes Godot 4.7 `mobile` (Vulkan `RenderingDevice`) while keeping `rendering_device/fallback_to_opengl3=true` and `gl_compatibility/fallback_to_gles=true`.
- `addons/urgal_core/render/render_backend.gd` (`UrgalRenderBackend`) probes active backend capabilities (`vulkan_mobile` vs `gl_compatibility` vs `headless`).
- **Siglus**: Automatically selects `RENDER_MODE_RENDER_IR` (Vulkan `RenderingDevice` GPU backend) when the native `UrgalCoreHost` Render IR texture transfer bridge (`get_render_ir_texture_*` with content-addressed FNV-1a cache) and Vulkan RD are ready, and automatically falls back to `RENDER_MODE_CPU_FRAMEBUFFER` on OpenGL ES 3, headless, or RD init failure.
- **Filter Chain**: Routes `VN-SR C08/C12/C16` (7-pass fused `shaders/vnsr-mrt/`) and `Anime4K CNN M/L` through GPU-resident `UrgalRdComputeFilter` (100% render-thread-owned main `RenderingDevice` creation/dispatch/disposal + `Texture2DRD` zero-readback GLSL 450 Compute, verified under `--render-thread separate`), with Plan-Before-Allocate VRAM budget enforcement and automatic runtime fallback to `shaders/vnsr/` single-output multi-pass `SubViewport` execution on OpenGL ES 3 or RD error.


## Ethornell / BGI playable Android preview

Install the separately named `Urgal-Preview-debug-ethornell.apk` from the
**Ethornell playable preview APK** Android CI artifact. Verify the supplied
SHA256SUMS first if desired. This ARM64 debug package is a separate app
(`org.urgal.player.preview.ethornell`), so it does not overwrite ordinary
Urgal or its data. Android 8.0+ and a seekable document provider are required.
Each CI build uses an ephemeral debug signing key; a later differently signed
preview cannot replace the earlier one directly (preserve your preview saves
before removing the old test app).

Open its ordinary bookshelf, use the system game-folder picker, choose the
already-extracted exact game directory containing `system.arc` or a supported
language-specific System archive, and tap play. The selected tree is read
through the persisted read-only grant, acquired during ordinary launch; the
native core opens each seekable archive independently, with no whole-game
copy or broad storage permission. Saves and installed physical patch overlays
remain in this app's private storage. Unsupported patch kinds and nonseekable
or unknown-length documents are explicitly refused.

This is a playable **preview for device verification**, not a stock-title or
handset certification. First check actual boot, first visible image, tap to
advance, audio and saving/reopening; test longer play and animations before
treating it as accepted.
