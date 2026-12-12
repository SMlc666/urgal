# Urgal Engine SDK Guide (Core API v1.0)

Urgal (Universal Retro Galgame Abstraction Layer) decouples **engine-specific formats and script VMs** from **reusable Godot 4.7 runtime infrastructure**.

## Architecture Layers

| Layer | Directory | Responsibility |
|---|---|---|
| **Layer 0: Core Services** | `core/` | `UrgalVFS`, `Cp932Decoder`, `UrgalSampleAudioClock`, `UrgalLayerCompositor`, `UrgalInputBus`, `UrgalSaveSandbox` |
| **Layer 1: Native Codec Bus** | `native/` | Zero-dependency C++20 GDExtension (`liburgal_native.so`) + C ABI (`urgal_codec_api.h`) |
| **Layer 2: Engine Contract** | `core/engine/` | `UrgalEngine` abstract interface & `UrgalEngineRegistry` auto-detector |
| **Layer 3: Engine Plugins** | `engines/<id>/` | Self-contained engine plugins (`kogado_hy`, `entis_gls`, future `kirikiri`, `bgi`, `reallive`) |

## Adding a New Engine in 4 Steps

1. **Native Codec (Optional, `native/codecs/<engine_id>/`)**:
   Implement archive decryption/decompression and audio/image decoders in C++20 and expose them via `native/src/urgal_gdext.cpp` (or keep a separate `.gdextension`).
2. **VFS Archive Provider (`engines/<engine_id>/`)**:
   Implement a `RefCounted` provider with `has_entry(rel_path)`, `read_entry(rel_path)`, and `list_entries()`, then mount it into `vfs.mount_provider(mount_point, provider, priority)`.
3. **Engine Plugin (`engines/<engine_id>/<id>_engine.gd`)**:
   Subclass `UrgalEngine` and override:
   - `get_engine_id() -> String`
   - `probe_game_dir(dir_path: String) -> Dictionary` (return `matched`, `confidence`, `game_id`, `title`)
   - `boot(game_dir: String) -> Error`
   - `tick(delta_sec: float)` and `handle_input(event_info: Dictionary)`
4. **Register in `UrgalLauncher`**:
   ```gdscript
   registry.register_engine("my_engine", func() -> UrgalEngine: return MyEngine.new())
   ```

## Strict Asset-Free Policy
Never commit original copyrighted game files (`.pak`, `.noa`, `.csx`, `.adp`, `.bmp`, `.sav`, `.exe`). Always run `tools/asset_free_ci_guard.sh` in CI.
