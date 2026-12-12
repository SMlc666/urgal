# Original configuration transfer (experimental)

The original game writes a binary Cotomi `ConfigDataBase`. The port can read
that object when supplied in the profile, but its ordinary JSON writer
intentionally refuses to overwrite original binary files. Directly copying the
original `config.dat` into an active project profile is **not** a writable
migration. Convert into a fresh directory instead.

With the native codec rebuilt, run from the repository root:

    godot --headless --path godot_port --script res://tools/transfer_native_config.gd -- import /abs/original/config.dat /abs/NEW-PORT-OUT
    godot --headless --path godot_port --script res://tools/transfer_native_config.gd -- export /abs/port/config.dat /abs/NEW-NATIVE-OUT

Each output contains only `config.dat`. Use the output only in a disposable
profile or a copy of an existing profile, with that game instance closed. To
launch a separate Linux profile without touching a live one:

    export XDG_DATA_HOME=/abs/NEW-TEST-DATA
    mkdir -p "$XDG_DATA_HOME/godot/app_userdata/EntisGLS Godot Runtime/saves"
    cp /abs/NEW-PORT-OUT/config.dat "$XDG_DATA_HOME/godot/app_userdata/EntisGLS Godot Runtime/saves/"
    YOSUGA_GAME_DIR=/abs/game godot --path godot_port -- --title

Both directions validate a bounded 19-field object from the sampled game
version, including 4 finite volume levels and 9 original voice flags. They
preserve the remaining native settings as typed values without normalizing
them to project defaults. Reopen the staged file and compare its whole
canonical object before publishing it. Existing directories, including
symlinks to them, are rejected. Primary and backup selection is explicit:
pass the actual original file you intend to import. Use a private output parent.

The transfer does not copy Story slots, gallery/unlock state, `system.dat`,
or the port-only `player-settings.json`. It does not claim different game
versions use this shape, that corresponding controls have identical rendering,
or that all setting semantics have been checked. Use the supported version
and keep backups. Neither original file formats nor save guards are changed.

Regression, with your private sample and matching original assets:

    GODOT_BIN=/abs/Godot_v4.7-stable_linux.x86_64 \
      bash godot_port/tests/run_native_config_transfer_smoke.sh /abs/sample/config.dat /abs/game

The checked sample starts at BGM 128/256. The test uses the original
Title Config control projected by the port to edit 96/256, verifies it
through a fresh Godot process, and validates both conversion directions.
It guards the source, rejects an invalid format and out-of-range data,
and refuses any existing destination. A same-implementation conversion by
itself is not a Windows-runtime test.

## Recorded cross-engine differential

1. Import the sampled original config at 128/256. In the port, use the
   authored Title settings to change BGM to 96/256 and close the page.
   A distinct Godot process reopened the same setting.
2. Export that isolated port config. Launch the original Windows executable
   with the exported file in a disposable Wine profile and the installation
   mounted read-only. Confirm the BGM slider under the authored Settings page.
3. Use the original slider to change BGM to 180/256. Right-click **inside**
   the game window to leave Settings. In this reference run, Escape did
   not leave Settings. The engine rewrote its own config; only the BGM field
   differed. Reimport its file and reopen port Title Settings at 180/256.

Only BGM was changed through both UIs; the other 18 fields were verified
unchanged as typed data, not individually exercised in the UI.
