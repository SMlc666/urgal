# Multi-slot native profile merge and recovery

This tool builds a **new** standalone Windows profile. It never writes to
the existing native profile or to an incoming export. Close the game
before copying profiles and keep an independent backup of your regular
profile before trying the merged one.

1. Use the numbered exporter to prepare a single-slot native export per
   incoming numbered slot. These two-file inputs are the output of
   `export_native_numbered_save.gd`.
2. Use the original game's current profile (or an offline copy) as the base.
   Merge into a new directory with an existing parent:

```sh
godot --headless --path godot_port \
  --script res://tools/merge_native_numbered_profiles.gd \
  -- /absolute/native-base /absolute/new-merged \
     /absolute/incoming-04 /absolute/incoming-13
```

Slot indices are zero-based: slot 04 is `Save003.dat` and slot 13 is
`Save012.dat`. An occupied slot is refused by default. To replace slot 01
in the *new copy only*, pass `--replace=0` and an actual export for slot 01.
The prior valid file is retained as `Save000.dat.bak`. Unknown/duplicate
replacement permissions are refused. Do not merge different game builds.

## Preservation and recovery

- Untouched numbered saves and native quicksave/config files remain
  byte-identical. The base's global progress and unaffected bookmark
  records are retained. Incoming profiles contribute only their own
  numbered slot and that slot's bookmark.
- The native index, slot primary, and other supported data are checked.
  If the primary is bad or absent and its `.bak` is valid, the valid copy
  becomes the usable primary in the output; it is never promoted over
  the source. Recovery keeps the base index's recorded comment/time.
  That metadata can predate or postdate a recovered file; its agreement
  with the recovered file is not inferred.
- If both copies are bad, a recognized save is unindexed, the index points
  at a missing file, or a pending file exists, merge refuses to create
  output. Case-ambiguous files and symbolic links are not imported.
  Unknown non-save files are left in the source. An invalid backup beside
  a valid primary is reported and not copied.
- All recognized source files are fingerprinted twice. The new directory
  is reserved without replacing an existing directory; its files are
  staged and verified, then the new `system.dat` is published last. Its
  `.bak` contains the same new index to avoid advertising a different
  inventory if the new primary index is later damaged.
- The original engine is not assumed to read `.bak` automatically. Put
  the verified output in a disposable Windows profile and use Continue.
  A power loss during export can leave an incomplete **new** directory;
  a profile with pending files is not accepted as merge input.
- Aggregate input and output budgets are 64 MiB each. Unsupported native
  types, files exceeding codec bounds, and unsafe paths fail closed.
