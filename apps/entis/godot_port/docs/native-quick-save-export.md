# Exporting a native QuickSave

This is an opt-in Story save exporter. The ordinary Godot save path still
uses the existing project format. This tool never updates a Windows
profile, a saved game's slot metadata, or the input file.

Use the pinned Godot and rebuild the native codec after updating:

```sh
bash godot_port/tools/build_codec_extension.sh
godot --headless --path godot_port \
  --script res://tools/export_native_quick_save.gd \
  -- /absolute/project-save.dat /absolute/new-export-directory
```

The input must be a project-written serialized Story save. The output
directory must not exist. Once an independent reader has decoded the
temporary file and matched its projected source, the tool publishes
`QSave.dat`. Use that file only in a **separate, backed-up test profile**
and use the original game's Quick Load command; do not overwrite an
existing quicksave. In a fresh profile with no prior quicksave, the
original Quick Load command can be hidden even if the file is present:
create a disposable quicksave in that test profile first. With the game
closed, replace only that disposable file with the exported one. This
lets the original game establish its own quicksave metadata. Opening a
regular numbered slot or exporting
Windows system/config data is not part of this tool.

## Formats and limits

- Writes the observed direct Cotomi quicksave container, including the
  original absent-title section. A quicksave has no BMP thumbnail.
- Supports the observed tree of named CSX objects, arrays, signed
  32-bit integers, finite binary64 values and UTF-16 strings. Vector
  x/y/z components use native binary64 even when given integral port
  values. Unsupported nodes, aliases and cycles fail instead of silently
  changing graph identity. The writer's expanded payload cap is 512 KiB.
- The encoder uses adaptive ERISA-N literals and an explicit EOF.
  Dictionary phrases are an optimization, not required for compatibility.
  Tests check independent decoding, determinism of field order, exact EOF
  and malformed/budget refusal.
- This does not establish all game/version/route compatibility, native
  configuration writes or numbered-slot export. The real-profile test
  is intentionally separate from the asset-free CI suite.
