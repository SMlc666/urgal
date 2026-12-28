# EntisGLS Godot Runtime

An experimental Godot compatibility runtime for Cotopha / EntisGLS game content. The project keeps the original CSX scripts and archives as the source of game behavior, while Godot provides the host runtime and rendering/audio/video services.

## Status

- Linux is the current development target. The project includes NOA/VFS loading, a CSX virtual machine, native `HostWindow`/`HostSprite` composition, and ERISAN/ERI/MIO/MEI support under active development.
- Android ARM64 export produces an app without the game itself. Use Android’s system folder picker to play from your own unmodified resource directory in place and launch the authored title menu. See the [Android verification checklist](godot_port/docs/android-porting.md) for current scope.
- This is a prototype, not a stable release. A passing smoke test covers only the specific path named by that test.

## Monorepo preparation

From the **Urgal repository root**, prepare the independent Entis project before
its first Godot import, test, Linux launch or Android export, and repeat after
changing or pulling the shared core or CP932 table:

```sh
python3 tools/prepare_entis.py
python3 tools/prepare_entis.py --check
cd apps/entis
```

All commands below run from `apps/entis`. Maintain `addons/urgal_core` and
`assets/codepages/cp932.tbl` only at the Urgal root. The existing
`godot_port/tools/generate_cp932_table.py` writes the root table; re-run
preparation afterward. Both staged directories under `godot_port` are ignored
by Git. Preparation uses real files (no symlinks) so Entis's
asset-isolation checks remain intact. If local edits block regeneration, move
the generated directory aside and reconcile them in the canonical core.
The standalone export target is Android ARM64, and the standalone desktop
development/launch target is Linux. On Windows, use the root Urgal hosted
player and its built `native/bin/windows/urgal_native.dll` alongside the
Entis codec (see the root README). The native bridge is required for safe
same-filesystem replacement of existing saves. A standalone Windows
decoder-only development project without that DLL explicitly refuses save
writes and pending native-save recovery; it does not fall back to deleting
or renaming away the previous file. The staged save helper is shared source,
not a second Windows implementation.

Keep native dependency checkouts outside the monorepo, for example with
`export YOSUGA_REFERENCE_ROOT="$HOME/.cache/urgal/entis-reference"`.

## Run

Install Godot 4.7 or newer. Before the first launch from a fresh Linux checkout, build and verify the native codec, then run Godot's initial project import scan:

```sh
(cd godot_port && ./tools/build_codec_extension.sh)
(cd godot_port && ./tools/verify_linux_runtime.sh)
godot --headless --path godot_port --import
```

After that preparation, launch from `apps/entis`:

```sh
YOSUGA_GAME_DIR="/path/to/your/game" ./play.sh --title
```

The local game directory is read-only to the runtime and is excluded from Git. See [the Godot project guide](godot_port/README.md) for launch modes, test commands, Android status, and codec build details.

## Runtime and behavioral evidence

The project owns its EntisGLS/GLS3-compatible runtime; Godot is the rendering/platform layer. The official SDK is not used as an Oracle. CI keeps quick safety guards and focused, asset-free regression checks for project-owned behavior; these checks do not establish parity. The target behavior reference is the original game executable under fixed resources, initial state, and input. An automated differential harness has not been built yet. Original game assets remain strictly read-only and are excluded from public CI.

## Repository layout

- [`godot_port/`](godot_port/) — Godot application, CSX VM, host APIs, codecs, tests, and technical notes.
- [`play.sh`](play.sh) — Linux launcher.
- [`godot_port/docs/`](godot_port/docs/) — runtime trajectory and platform notes.

Original game archives and local installs are not included. The root `.gitignore` excludes the complete `缘之空（全cg步兵版）` directory and raw NOA/CSX/Entis media files wherever they appear.
