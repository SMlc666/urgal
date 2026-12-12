# Exporting a numbered native slot

The exporter creates a **new, standalone, single-slot profile** for the
original Windows game. It does not merge or overwrite another profile.
First save normally in the Godot port so the project has the corresponding
numbered save, its PNG thumbnail, and its updated project-format system.dat.

Use the pinned Godot and the native codec from this checkout:

```sh
bash godot_port/tools/build_codec_extension.sh
godot --headless --path godot_port \
  --script res://tools/export_native_numbered_save.gd \
  -- /absolute/PROJECT-SAVES 3 /absolute/NEW-EXPORT-DIRECTORY
```

Numbers are **zero-based**. `3` exports `Save003.dat`, shown as slot 04
by the original UI. The allowed indices are 0 to 59. The directory must
not exist and its parent must already exist. The output has exactly the
two files `Save003.dat` and `system.dat` for this example. While the
Windows game is closed, stage both files in a disposable Windows profile.
Start the original game, choose Continue, then open slot 04. Back up your
regular profile and leave it out of the test.

## What is written

- The numbered slot is the original 120×90, 32-bit BI_RGB thumbnail
  immediately followed by the verified Cotomi Story context. Pixels come
  from the project's manifest-bound, SHA-256-verified thumbnail. A missing,
  mismatched, or differently sized thumbnail is rejected.
- The companion native SystemObject preserves global progress fields and
  the selected bookmark's comment and time to the second. The slot's date
  uses the observed native Time fields. Other bookmarks and the quicksave
  marker are cleared because their files are not shipped. The selected
  slot is marked as newest. This is not a data or profile merge.
- Both files are written to pending files in the new directory, then
  reopened through the independent native reader. The exporter compares
  both object trees and all thumbnail pixels. It publishes the bookmark
  index last. It reads the source three files without changing them.
- Existing directories, malformed metadata, unresolved identity records,
  unsupported native scalar types and payloads above the writer budget are
  rejected. The project format and quicksave exporter are unchanged.

The exported profile is not a replacement for a live Windows system.dat:
replacing an existing original profile's index with this one would
hide that profile's other slots. ConfigDataBase export is not provided.
Compatibility proofs cover the tested game, saved route and slot.
