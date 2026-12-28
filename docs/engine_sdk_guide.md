# Urgal Engine SDK Guide (Core API v1.0)

Urgal (Universal Retro Galgame Abstraction Layer) decouples **engine-specific formats and script VMs** from **reusable Godot 4.7 runtime infrastructure**.

## Architecture Layers

| Layer | Directory | Responsibility |
|---|---|---|
| **Layer 0: Core Services** | `addons/urgal_core/` | `UrgalVFS`, `Cp932Decoder`, `UrgalSampleAudioClock`, `UrgalLayerCompositor`, `UrgalInputBus`, `UrgalSaveSandbox` |
| **Layer 1: Native Codec Bus** | `native/` | Zero-dependency C++20 GDExtension (`liburgal_native.so`) + C ABI (`urgal_codec_api.h`) |
| **Layer 2: Engine Contract** | `addons/urgal_core/engine/` | `UrgalEngine` abstract interface & `UrgalEngineRegistry` auto-detector |
| **Layer 3: Engine Plugins** | `engines/<id>/` | Self-contained engine plugins (`kogado_hy`, `entis_gls`, `siglus`; the Siglus adapter also handles the RealLive and AVG32 families) |

## Adding a New Engine in 4 Steps

1. **Native Codec (Optional, `native/codecs/<engine_id>/`)**:
   Implement archive decryption/decompression and audio/image decoders in C++20 and expose them via `native/src/urgal_gdext.cpp` (or keep a separate `.gdextension`).
2. **VFS Archive Provider (`engines/<engine_id>/`)**:
   Implement a `RefCounted` provider with `has_entry(rel_path)`, `read_entry(rel_path)`, and `list_entries()`, then mount it into `vfs.mount_provider(mount_point, provider, priority)`.
3. **Engine Plugin (`engines/<engine_id>/<id>_engine.gd`)**:
   Subclass `UrgalEngine` and override:
   - `get_engine_id() -> String`
   - `probe_game_dir(dir_path: String) -> Dictionary` (return `matched`, `confidence`, `game_id`, `title`)
   - Optional `validate_hosted_installation(detection)` and `configure_hosted_patches(patches)` before core boot
   - `boot(game_dir: String) -> Error`, `attach_hosted_player(...)`, `get_player()`, and `shutdown()` for a playable hosted session. Use the shared `start_hosted` transaction rather than overriding it; present the already-mounted core once.
   - `tick(delta_sec: float)` and `handle_input(event_info: Dictionary)`
4. **Register in `engines/builtin_launcher.gd`**, the application composition root (not the generic launcher):
   ```gdscript
   registry.register_engine("my_engine", func() -> UrgalEngine: return MyEngine.new())
   ```

## One installation, distinct identities

Use `registry.detect_game(path)` for a detection report alone. Before presenting
or mounting patches, use `registry.locate_installation(path)`. Its fresh adapter
provides the normalized content root (`installation_root`) and patch family
(`patch_target_id`); neither is necessarily the selected folder or registered
adapter ID. A missing adapter is not a validated target.

For instance, a RealLive install uses the `siglus` adapter but targets
`reallive` patches. A local Entis `system/` selection can resolve to its parent;
an Android tree grant must not be broadened. The bookshelf keeps its original
URI for grants and the save namespace even when a provider maps a different
read path. A readable replacement uses its own namespace even if it shares
the old URI; a readable unrecognized folder is not assigned the old saves.
Cached IDs may locate past saves if the source is unavailable. They never
authorize patches, overwrite a different game's identity merely on opening
management, or migrate/delete old saves.

Use `UrgalPatchCatalog.inspect` for the manager and `UrgalPatchCatalog.resolve`
for startup. They share family filtering, preference order, dependencies and
build-hash checks. The launcher no longer wraps the catalog's public
`resolve`/`apply` functions. Engines without hosted patch support must refuse
a nonempty list rather than reporting it applied. Asset-free integration
coverage: `tests/test_mobile_phase2.gd` and
`tests/test_urgal_launcher_siglus_patches.gd`.

## Strict Asset-Free Policy
Never commit original copyrighted game files (`.pak`, `.noa`, `.csx`, `.adp`, `.bmp`, `.sav`, `.exe`). Always run `tools/asset_free_ci_guard.sh` in CI.
