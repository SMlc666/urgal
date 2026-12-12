# Cotomi-only game saves: migration and validation candidate

`migrate_cotomi_profile.gd` prepares a new, native game profile: system
index, configuration, quicksave and every occupied numbered slot including
its embedded thumbnail. It keeps existing valid Cotomi data byte-identical
except a historical index backup points to the newly published inventory.
Legacy bookmark timestamps preserve native seconds and weekday, without
the port-only duplicate weekday and millisecond members.

Close the game and supply an offline source profile with its PNG sidecars:

```sh
godot --headless --path godot_port \
  --script res://tools/migrate_cotomi_profile.gd \
  -- /absolute/closed-source /absolute/new-output
```

The tool rejects an existing destination, ambiguous names, symlinks,
unfinished writes, invalid backups, or an index that advertises missing slots
(or omits existing ones). It fingerprints the source before and after
preparation, verifies native payloads and bitmap pixels, stages checked bytes
in a sibling directory and publishes the whole directory with one rename.
An interrupted stage remains private and can be ignored on retry. The
source is never edited. Export and install of these files are separate
operations: do not point the tool at a running application's live profile.
Port-only launcher preferences and unrelated files are not part of the
Cotomi profile.

The opt-in integration candidate writes the four authored data types directly
through CSX SaveObject using only Cotomi, keeps the previous readable file in
a backup, and rejects writing JSON over the native profile. It is presently
enabled only by an explicit test save-directory override. There is no
automatic switch of an installed user's active save directory. For a slot update the candidate waits for the script's following system
index write, stages both native payloads and publishes a redo directory.
The slot is replaced first, then the index. Before startup reads any file
it replays interrupted publications idempotently and preserves prior
validated backups. The directory must be exclusively owned, not shared
with a concurrently running original engine. The tests model a process
interruption, not arbitrary filesystem corruption or physical power loss.
Device acceptance is required before normal writes are switched.

## Verification

Use a rebuilt in-process codec, fresh XDG roots and read-only game assets.
Run `native_cotomi_profile_migration_smoke.gd` and
`native_cotomi_write_smoke.gd` with the original resource path after `--`.
Use the migration's `COTOMI_PROFILE` output in a *separate* Godot
process with `native_original_slot_restore_smoke.gd -- GAME PROFILE 1`.
That checks the native thumbnail, exact cursor and four consecutive script
waits from the authored Continue flow. Smoke tests exercise an isolated
profile, not a device upgrade.

Release acceptance still requires loading the output in the original Windows
game and continuing, then an Android device importing an original profile,
saving, exiting through Settings, and cold-starting with persistent written
state. Local round-trip validation is not either of these acceptance tests.
