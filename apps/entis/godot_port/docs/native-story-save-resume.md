# Read-only Cotomi Story continuation

A native slot is opened directly by the original CSX File::LoadObject
route. There is no implicit conversion, private progress schema, hard-coded
story replay position, or change to the project's JSON writer.

- The format reader recognizes direct Cotomi containers and the observed
  Story envelope (120×90 in the real sample, bounded positive 32-bpp
  BI_RGB BITMAPINFOHEADER generally). Its pixel extent is checked against
  the BMP's declared boundary; no searching for context magic.
- The context's ERISA-N decoder, section/object bounds, exact root
  consumption, recursion budget and supported scalar types are reused.
  Tag 5 now preserves finite IEEE-754 binary64 values.
- Host recognizes Story slots, SystemObject and ConfigDataBase at their
  known names in the save directory. It runs the existing isolated
  graph validation/hydration/commit pipeline. A Story load must restore a
  named scenario and a nonnegative integer wait cursor; in the live
  scenario restore path the scenario function must exist in the loaded CSX.
- Title -> Continue -> native slot card -> original confirmation hands
  off to the existing ScenarioLoop, which uses the game's own restoration
  logic. Thumbnail pixels come from the native BMP prefix. They are not
  regenerated or substituted from the port's PNG sidecar.
- Native files are still protected from JSON writes, including the
  primary and recovery filenames (readability never makes a file
  a valid result of the JSON save writer). New project saves remain JSON.

## Reproduce the real-data regression

Use the pinned Godot and rebuilt in-process Linux codec. Supply the
unchanged game assets and a private directory with copies of Save000.dat,
system.dat and config.dat from the *same original profile*. The test
stages separate files under an isolated Godot test save directory.
Set XDG_DATA_HOME, XDG_CONFIG_HOME and XDG_CACHE_HOME to fresh writable
directories before running:

```sh
godot --headless --path godot_port \
  --script res://tests/native_original_slot_restore_smoke.gd \
  -- /absolute/game-assets /absolute/native-profile-copy
```

The test needs the native file in the first slot, traverses the authored
UI using pointer events, checks the embedded thumbnail, poisons the
pre-load cursor, verifies the exact restored cursor, and reaches four
consecutive authored Story waits. Intermediate input waits can happen
before a line advances (for example, for text reveal). The test compares
the actual script wait cursor instead of counting mouse presses as lines.
It checks all three source and copy hashes. Do not commit user saves,
game assets, screenshots or unfiltered execution logs.

This verifies the supplied save and its continuation. It does not establish
serialization for the original runtime, compatibility of other binary
record types/branches, migration of arbitrary saves, graphics/audio parity,
or that a project-written save can be opened by the original game.
