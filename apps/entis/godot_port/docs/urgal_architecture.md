# EntisGLS-Godot × Urgal Core API v1.0 Architecture

`entis-gls-godot` has been aligned with the **Urgal (Universal Retro Galgame Abstraction Layer)** 4-layer architecture while preserving 100% backward compatibility with `scenes/adv_player.tscn`, `play.sh`, `CsxVm`, `CsxHost`, `ArchiveVfs`, and `libyzk_codec`.

## Added Urgal Alignment Modules (`godot_port/`)
- `addons/urgal_core/` (Layer 0 & 2; generated from the monorepo root): `UrgalVFS`, `UrgalSampleAudioClock`, `UrgalLayerCompositor`, `UrgalInputBus`, `UrgalSaveSandbox`, `UrgalEngine`, `UrgalEngineRegistry`.
- `scripts/noa_vfs_provider.gd` (`NoaVFSProvider`): Wraps `ArchiveVfs` + `NoaArchiveReader` into the standard `UrgalVFS` provider contract (`has_entry`, `read_entry`, `list_entries`), including `.eri` / `.mio` extension resolution.
- `scripts/entis_urgal_engine.gd` (`UrgalEntisGlsEngine`): Implements `UrgalEngine` (`engine_id = "entis_gls"`, 1280×800 logical viewport, `system/` + root `.noa`/`.csx` auto-detection).

## Verification

Follow the [monorepo preparation and Linux import steps](../../README.md#monorepo-preparation)
first. From `apps/entis`:
```bash
bash godot_port/tools/verify_urgal_alignment.sh /path/to/Godot_v4.7-stable_linux.x86_64
```
