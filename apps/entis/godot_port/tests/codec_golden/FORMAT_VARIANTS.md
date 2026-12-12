# Native codec format qualification

“Independently verified” means output was checked against the pinned
vendor decoder. An implementation branch or recognized header is not
evidence of output compatibility.

| Format | Independent result | Remaining limits |
| --- | --- | --- |
| Lossless ERI `0x03020000` | All 2,420 active assets / 3,148 stored frames, including RGB, Gray8, authored RGBA, gamma, Huffman, ERI-N, all 28 multi-frame assets and 50 compressed NOA members. | Pixel equality does not prove animation timing. Other games, external reference-file composition and untested palette variants are not certified. |
| Standalone lossy ERI | Not independently verified. | The port’s Arc still decoder explicitly supports lossless transformation only. MEI DCT support is not standalone ERI support. |
| Standalone MIO LOT/Gamma PCM16 | All 18,174 active files exact: 22.05 kHz mono, 44.1 kHz mono and 44.1 kHz stereo. | Other rates, Huffman and Nemesis lossy branches are not qualified by this archive sweep. |
| MIO LOT-MSS stereo PCM16 | Original MEI audio: all 835 chunks and 5,556,600 stereo frames exact. | Other standalone LOT-MSS files/entropy modes are not covered. |
| MIO lossless Huffman PCM16, 48 kHz | Win32 vendor-generated mono and stereo; both exact, each 893 samples per channel in three chunks. | Other layouts outside these fixtures not qualified. |
| MIO lossless Huffman PCM8, 32 kHz | Vendor generated and decoded valid mono/stereo files; `fa1a442` rejected both with `PCM8 is not supported`. The PCM8 candidate matches both exactly and returns the original unsigned 8-bit bytes. | Godot playback explicitly converts unsigned PCM8 to signed PCM8; it does not reinterpret native API bytes. Native PCM24/32 are unsupported. |
| Legacy MEI video | 8×8 DCT 4:1:1/RGB I/P/B display and reference hashes match the original opening under the qualified Win32 CPU26 profile, including separate forced filter verification. | The same DCT profile also supports independently witnessed video-only MEI with no SoundInf/SoundStm. An RGB 4:4:4 DCT profile is independently qualified in [SDK_FORMATS.md](SDK_FORMATS.md), including odd dimensions. DCT RGBA 4:1:1 and 4:4:4 are qualified with exact authored-alpha parity. 4:2:2, LOT and other entropy/layout profiles remain outside this native path. CPU26 is not a claim about the game's Windows runtime version or other CPU profiles. |
| NOA ERISAN | 50/50 actual members exactly unpacked against original `ERISAArchive`. | These used the standard unencrypted `0x80000010` encoding. Not evidence for encrypted containers or other contextual save streams. |

## Unmodified backup, isolated

The separately supplied original `data1.noa` is 278,776,268 bytes, SHA-256
`8956763db9c6e1559d5c19d376c6b6960bf3a629dace4ace90a39e474d88975b`.
It is **not** the active patched archive. Against the production-profile
codec at `fa1a442`, the original Win32 decoder agrees on 449/449 ERI
members and 1,177/1,177 stored frames (780 authored RGBA). The 22-second
pass left the archive unchanged. Do not sum this into the active corpus.

Reproduce in the codec-golden test directory with the Win32 ERI decoder
built as in [ERI_WITNESS.md](ERI_WITNESS.md):

```sh
python3 -B inventory.py "$BACKUP_ROOT" --input data1.noa \
  --scope original-data1-only --output "$WORK_ROOT/backup-inventory.json"
python3 -B sweep_backup_data1.py --committed-reference \
  --backup-root "$BACKUP_ROOT" --work-root "$WORK_ROOT" \
  --inventory "$WORK_ROOT/backup-inventory.json" --output "$WORK_ROOT/backup-witness" \
  --godot "$GODOT" --port-codec "$PORT_CODEC" --port-commit "$PORT_COMMIT" \
  --wibo "$WIBO" --oracle-eri "$WORK_ROOT/eri_stream_win.exe"
```

## Recreate the four ordinary MIO controls

Use the pinned vendor SDK and LLVM-MinGW from [VIDEO_WITNESS.md](VIDEO_WITNESS.md)
and the independent portable audio decoder built as in [README.md](README.md):

```sh
bash erisa_video/build_mio_encoder_witness.sh "$ERISA_LZH" \
  "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
python3 -B witness_generated_mio.py --wibo "$WIBO" \
  --generator "$WORK_ROOT/mio_encode_variants_win.exe" --oracle "$WORK_ROOT/oracle-mio" \
  --oracle-metadata "$WORK_ROOT/oracle-mio.json" --godot "$GODOT" \
  --port-codec "$PORT_CODEC" --work-root "$WORK_ROOT" --output "$WORK_ROOT/pcm-variants.json"
```

Three chunks of 127, 257 and 509 nonconstant frames exercise continuation
and lead reset. The original Win32 `MIOEncoder` generates the valid
bitstreams; the portable vendor decoder must first prove it independently
round-trips the generator’s plain samples. The private working directory
is removed after use. The baseline command returns nonzero for its PCM8
limitation; the corrected candidate returns zero for all four.

## Long Gamma and video-only MEI

With the original Win32 ERISA 1.07e (pins in the build script), the
unmodified Gamma encoder and decoder agree on 344,065 ordinary symbols.
The runs are 32,767 / 32,768 / 65,535 / 65,536 / 131,073 / 16,385 / 1,
alternating zero and nonzero runs and encoding both signed extremes.
The production ERI Gamma decoder preserves partial runs across slices
of 1, 4,093, 65,537 or the entire stream; all four produce the exact
vendor bytes. The independent test also passes under ASan/UBSan.

The legal limit is established by the destination, not by an arbitrary
16-bit run cap. ERI obtains its limit from the checked block size, or
full padded image size when the operation table makes a shared stream;
MEI uses the remaining count in each independently reset scaling/motion
table and its coefficient budget. The run code is a bounded positive
Win32 integer with an implicit leading one, and neither its length nor
value controls an allocation. ERINA's Gamma escape is additionally
bounded before insertion into the MEI adaptive length tree.

An ordinary 256×256 Gray8 ERI, authored with a large flat region by the
vendor writer (12-byte ImageFrm), matches the independent RGB output.
The 64×48 350 ms video-only MEI is generated by the same Win32 writer in
movie mode without writing sound headers or chunks. The original playback
returns all seven authored I/P/B frames; the candidate matches all seven
display and reference RGB hashes. Decoder metadata reports no audio, an
empty PCM array and zero sample fields, rather than inventing silent PCM.
This is not a claim about standalone lossy ERI, palette composition, LOT
or any additional video chroma profile.

The input and output pins are in `reference_gamma_eri_mei_v1.json`.
To reproduce from this directory, use the original SDK/toolchain from
[VIDEO_WITNESS.md](VIDEO_WITNESS.md) and a built codec with its prepared
overlay directory:

```sh
bash erisa_video/build_gamma_eri_mei_witness.sh "$ERISA_LZH" \
  "$ERISA_SDK_ROOT" "$LLVM_MINGW_ROOT" "$WORK_ROOT"
# ARC_SRC is the pinned arc_unpacker src/ directory.
OVERLAY="$CODEC_BUILD/yzk-au-overlay"
c++ -std=c++17 -O1 -g -fno-omit-frame-pointer -fno-sanitize-recover=all \
  -fsanitize=address,undefined -no-pie -include cstdint \
  -I"$OVERLAY" -I"$ARC_SRC" -I../../tools/codec verify_gamma_sdk.cc \
  "$OVERLAY/dec/entis/common/gamma_decoder.cc" \
  "$ARC_SRC/dec/entis/common/base_decoder.cc" \
  "$ARC_SRC"/io/{base_bit_stream,base_stream,base_byte_stream,memory_byte_stream,msb_bit_stream}.cc \
  "$ARC_SRC"/{types,err}.cc "$ARC_SRC/algo/format.cc" -o "$WORK_ROOT/verify_gamma_sdk"
python3 -B witness_gamma_eri_mei.py --work-root "$WORK_ROOT" --wibo "$WIBO" \
  --generator "$WORK_ROOT/gamma_eri_mei_variants_win.exe" \
  --oracle-eri "$WORK_ROOT/eri_stream_win.exe" \
  --oracle-player "$WORK_ROOT/animation_stream_win.exe" \
  --gamma-checker "$WORK_ROOT/verify_gamma_sdk" --godot "$GODOT" --port-codec "$PORT_CODEC"
```

When LeakSanitizer cannot attach in a sandbox, set
`ASAN_OPTIONS=detect_leaks=0` there; address and undefined-behavior
instrumentation remain enabled. All outputs, including the generated
media and decoded bytes, remain inside an isolated scratch directory.
