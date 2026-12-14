# Entis player inside Urgal (Linux prototype)

The canonical runtime remains under `apps/entis/godot_port`. It is a separate
Godot project, hidden from the root editor by `apps/entis/.gdignore`. From the
monorepo root, prepare the hosted player before importing Urgal:

```sh
python3 tools/prepare_entis_player.py
python3 tools/prepare_entis_player.py --check
# Start with a clean root checkout; import before building the Urgal extension.
godot --headless --editor --path . --quit
bash native/build_linux.sh
godot --headless --path . --script res://tests/test_entis_hosted_player.gd
```

This builds **one ignored overlay** in `engines/entis_gls/generated/`: the
dependencies reachable from AdvPlayer, its shaders, font and notices, Android
icon, and a small hosted subclass. It does not copy the standalone adapter,
game files or test tree. The script remaps literal resource paths for the
overlay; all changes go in the original sources and require restaging and
reimporting. Generated files with local edits are not overwritten. Run with
the editor closed. The shared CP932 table stays at its normal root path.

For Linux media and native save support, build and verify the Entis codec first
using [the standalone instructions](../apps/entis/README.md). Then add
`--linux-codec` to **both** preparation commands before the clean root import.
This stages the checksum-verified Linux YzkCodec, not the UrgalEntisCodec
metadata probe. The latter alone cannot decode ERI/MIO/MEI. The asset-free
test does not require the native Entis codec.

After preparation, run `godot --path .` and use **Open game folder…** to
choose the desktop game directory. Canceling or picking an unrecognized folder
leaves the launcher available for another attempt. To launch directly:

```sh
godot --path . -- --game-dir=/absolute/path/to/your/game
```

The launcher mounts the actual AdvPlayer, which owns CSX loading, entry
selection, VM time slices, input, audio and shutdown. Successful detection or
loading does not count as VM execution: `get_runtime_status()` reports
`player_attached`, `vm_executed` (instructions since the application entry)
and `running` separately. A failed load must not replace the active player.
A normal return from CSX main restores the Urgal chooser instead of quitting
the shared process. Standalone AdvPlayer still exits on completion.
The standalone Android app keeps its picker and export. The separate
[unified host](android-host.md) owns its grant and prevents a second picker
without replacing the player’s authored input or lifecycle. Synthetic
execution is not evidence of original-game playability or media parity.
