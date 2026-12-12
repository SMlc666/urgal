# Still ERI explicit base composition and external lookup are distinct

There are two distinct dependency mechanisms:

- Pinned `arc_unpacker` interprets the `descript` section (UTF-16LE
  with BOM, otherwise raw text) as key/value lines and recognizes
  `#reference-file`. Its existing composition adds decoded RGB
  channel bytes to the decoded base image, with byte wrap and base
  alpha preserved. The overlap is the two image rectangles; the
  result uses the base canvas. This is upstream implementation
  evidence, **not** a verified original game/UI resolver contract.
- Original ERISA-Library 1.07e exposes caller-provided
  `SetRefPreviousFrame`/`dfDifferential` at the picture API. That
  alone does not prove how an external filename resolves, which
  archive wins, or whether an application applying the `descript`
  mechanism uses that exact API. MEI I/P/B reference ordering is
  likewise not proof of still ERI resource resolution.

The port's in-memory Arc shim deliberately returns no external base.
The independently qualified standalone DCT ERI path also requires one
opaque intra picture and no nonempty `descript`. The current 2,420 active
ERI resource inventory contains no `#reference-file` marker in either the
2,370 raw entries or the 50 SDK-unpacked compressed entries (34 frame
archive, 6 option archive, 10 title archive). The existing active corpus
parity therefore cannot verify external-base composition. It also does
not establish behavior of a dependency chain in a different title.

Before enabling a **filename resolver**, obtain an original application
anchor for its lookup and compositing policies. Keep resolution in the
resource owner's existing VFS precedence, never in the neutral parser
or an ambient working directory. Pass owned validated snapshots to the
core, reject absent/ambiguous/incompatible dependencies rather than
displaying the delta as a complete image, and bound any whole chain
and decoded surfaces under the existing ledger. Do not infer those
semantics from the independent still or movie corpus.

## Independent positive control: explicit SDK picture reference

The fixed positive harness authors two **ordinary lossless Gamma still ERI**
base/delta pairs using official ERISA-Library 1.07e. It generates two
17×13 test patterns, calculates the difference with the SDK's
`eriLLSubtractionOfFrame`, and lets the unmodified SDK
`ERIAnimationWriter::fidImage` emit each file and its single `ImageFrm`
record. The SDK writes the `descript` section with the matching base's
filename; no encoded bytes are amended after authoring. The harness reads
the output with the SDK's own `ERIFile` and then calls
`SetRefPreviousFrame` / `dfDifferential` with a decoded base of a different
pitch from the output. It verifies each resulting pixel against the
original source pattern and against unsigned byte addition with wrap.

- RGB24: all 663 channel bytes match the original target.
- RGBA32: all 884 channel bytes match, including changed alpha.
  This is specifically not the Arc `AddSimple` preserve-base-alpha rule.
- With the base files adjacent, official Entis `ericvt` CL 1.02
  decodes both tagged dependent files to *the standalone deltas*, not
  the composed images. Both BMP outputs match SDK standalone BGR/BGRA
  after normalizing orientation and dropping row padding. This converter
  version therefore provides no auto-resolution evidence. A
  `reference-file` string in the later `erisacvt.exe` is likewise not
  behavior evidence; this environment's Wibo cannot boot that executable
  due to absent Windows imports.

The purpose of the fixtures is explicit SDK picture composition. They do
not establish original game or archive lookup, differently sized canvases,
or compositing rules for other compression profiles.

### Neutral codec boundary

`decode_eri_with_reference` accepts a caller-supplied immutable top-down
straight RGBA8 base view and only the witnessed lossless Gamma still
profile (one v1 picture, RGB24 or RGBA32, 8×8 blocks, matching raster
size). The typed base format and pitch, size, opacity for RGB, and
working allocation bound are checked before use. It adds encoded
RGBA alpha precisely when the profile carries alpha. This entry point
is **not wired into the Godot/VFS resource path** and does not change
ordinary `decode_eri` or resolve the metadata text. The resource owner
must select this operation explicitly; a base passed to this function
is not a filename, and an independently encoded still is not a delta.

### Replay

Use the pinned ERISA 1.07e and LLVM-mingw setup from [VIDEO_WITNESS.md](VIDEO_WITNESS.md).
Run these commands with a fresh private scratch directory:

```bash
bash erisa_video/build_eri_reference_base.sh \
  "$ERISA_LZH" "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
(cd "$WORK_ROOT" && "$WIBO" ./eri_reference_base_win.exe)
(cd "$WORK_ROOT" && sha256sum -c "$WITNESS_SOURCE/eri_reference_base_v1.sha256")
(cd "$WORK_ROOT" && "$CORE_BUILD/codec_eri_reference_base_probe" "$WORK_ROOT")
```

`WITNESS_SOURCE` is the absolute path to this `codec_golden` directory.
`CORE_BUILD` is a standalone codec build with `YZK_CODEC_CORE_TESTS=ON`;
the probe accepts only this fixed witness layout and checks the standalone
delta, the full composed RGB/RGBA SDK pixels, and the typed API's bounds.
For the extra converter check, pin `ericvt.exe` to SHA-256
`33b73c65a9ce851c95ee4e89bf791ee2233031f42e68c3ea5257db4ba7cbef4b`
and run `"$WIBO" "$ERICVT" -d rgb-delta.eri rgb-output.bmp`
and the equivalent `rgba` command within the same scratch directory.
No SDK binaries, media, or pixel dumps are committed.
