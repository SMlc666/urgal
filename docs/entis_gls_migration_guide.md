# EntisGLS (`entis-gls-godot`) Migration Guide to Urgal

`SMlc666/entis-gls-godot` is already registered as **Engine #2** (`engines/entis_gls/entis_engine.gd`) inside Urgal.

## Shared Components Already Extracted to Urgal Core
- **CP932 / Shift-JIS Decoder**: `core/encoding/cp932_decoder.gd` + `assets/codepages/cp932.tbl` (reused directly from `entis-gls-godot`).
- **Save Isolation**: `UrgalSaveSandbox` replaces ad-hoc `user://` paths with atomic per-game directories.
- **2D Rendering & Shader Stack**: `UrgalLayerCompositor` unifies logical viewport scaling (`1280x800` for EntisGLS, `640x480` for Kogado Hy) and post-FX shaders.
- **Sample-Accurate Audio Clock**: `UrgalSampleAudioClock` provides `AudioServer` latency compensation for both voice lip-sync and rhythm games.

## Incremental Integration Checklist for `entis-gls-godot`
1. Wrap `NoaArchive` behind a `NoaVFSProvider` implementing `has_entry` / `read_entry` / `list_entries` and mount it in `UrgalEntisGlsEngine.boot()`.
2. Point `CsxVm` script/resource reads to `vfs.read_bytes(...)` instead of direct file I/O.
3. Keep `libyzk_codec.so` (ERI/MEI/MIO) alongside `liburgal_native.so` or compile both codec modules into the unified `urgal_native` C++20 target.
4. Preserve `entis-gls-godot` as a standalone single-game repo while consuming `urgal` as a Git submodule or shared core package.
