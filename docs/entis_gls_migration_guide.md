# EntisGLS integration boundaries

The Entis application lives in `apps/entis/godot_port`. Its Linux launcher
and Android export remain independent of the root Godot project. From the
repository root run `python3 tools/prepare_entis.py` before building or
importing it. Changes to the shared Core belong in `addons/urgal_core`.
Neither an external repository sync nor a Git submodule is needed.

The root `engines/entis_gls/entis_engine.gd` recognizes candidate directories.
When prepared, the [optional desktop bridge](entis-hosted-player.md) attaches
the existing player, and the asset-free acceptance test proves execution of
a synthetic native `main`. Detection by itself is not gameplay. The application's
AdvPlayer scene, CSX runtime, HostWindow/HostSprite and `YzkCodec` are the
behavioral baseline. The Urgal native library's lightweight Entis helpers
do not replace the full Entis codec.

## Integration checkpoints

1. Boot the existing Entis application from the launcher with one owner for
   input, frame updates, presentation, and save paths.
2. Prove execution with a synthetic CSX fixture that starts the application's
   native `main`, changes VM state, and yields. Do not treat a successful
   directory probe or scene instantiation as execution.
3. Against a private original install, verify authored title, first choice,
   save/reload and quit/relaunch without modifying game resources.
4. Keep desktop launch, Android storage access and export checks separate:
   passing Linux does not establish Android file-provider behavior.
