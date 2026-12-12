# Native MEI streaming PCM

The normal MEI playback path uses only native streaming PCM. There is no
playback setting for a full-track WAV or a whole decoded audio buffer. A
matching GDExtension must expose transport ABI 1 and native batch packing;
unsupported decoders and format combinations fail explicitly. Capability,
not the platform name, is checked. Performance comparisons use a separate old baseline build rather than
a fall-through in the current player. Standalone decoding tools may still
query complete media as independent comparison evidence.

## Playback contract

- The codec consumes bounded PCM from the same immutable encoded source as
  video. Background reads combine small sound chunks within bounded work
  and packet sizes instead of relying on game frame rate. PCM8 expands to signed mixer samples only in each bounded native
  packet. Transform padding contributes no media time. Audio failures are
  reported and stop the affected playback, not played as synthetic silence.
- Packed and resource-prefixed paths use the engine's FileAccess priority.
  A detached task reads the bounded encoded file; native code retains the
  input under its admission budget and copies it once into immutable worker
  storage. Native and engine owners retire independently without publishing
  data after cancellation. Encoded material is never uploaded by the tests.
- Authored OpenMovie, playback/rewind controls and late seeks keep the exact
  owner and command-scope continuation. Staged sample and picture output
  commit together. Further work is needed on platforms and synchronous
  contexts not covered by the cooperative VM path.
- Exact looping can append the next period to the *same running mixer ring*.
  A bounded image checkpoint retains only already-published source pixels,
  their decoded reference anchor and ordered pending pictures. A separate
  monotonic mixer cursor uses actual dequeued frames, not submitted data
  or wall time, and distinguishes the old interval end from the first
  consumed frame in a new loop. The bounded ring uses adaptive low/high
  watermarks based on observed dequeue bursts and confirmed starvation.
  Retain only one bounded successor. If the exact successor cannot be ready
  by the boundary, buffer the next exact PCM range without WAV; this is not
  an uninterrupted seam. The source can legitimately have a silent tail.
- Video-only media use elapsed picture time: no audio ring or fabricated
  audio output. The guarded LOT option supports only the format subset in
  its separate proof and remains off by default.

## Release evidence and limits

- The whole original Opening under NoSkip published 2,520 stored images,
  played 5,556,600 sample frames, and recorded no underrun in the software
  mixer. This does not measure real device A/V drift or power.
- At 44.1 kHz Godot software-mixer capture, an independently decoded SDK
  witness matched 260,416 consecutive stereo frames across two real
  Opening loops [1840,1900), on the same playback object with no underrun
  or buffered restart. That operating point does not establish all very
  short loops, sample-rate conversions, suspended-device timing, or Android.
- The independent SDK cases cover PCM8 and PCM16, each in mono and stereo,
  through complete playback, exact mid-packet offsets, final partial packet,
  and EOF. In guarded LOT, the audible clip's 11,200 samples and eight seeks
  matched the independent SDK, including via packed open.
- No physical Android result or blanket source parity is inferred from
  native ARM64 builds or the Linux mixer. Keep SDK binaries, original game
  files, and private fixture-derived waveforms out of Git.

## Reproducible routes

Use a matching built GDExtension and an isolated writable project when a
test needs to build a PCK or save fixture state. Keep originals read-only.

- `native_codec_smoke.gd`: generated positive PCM/short-raster cases, PCK
  overlay precedence, bounded native admission and EOF.
- `native_mei_advplayer_stream_smoke.gd -- ORIGINAL_DIR`: actual Title/Opening
  pure PCM, cancellation, packed mixer ownership. Add `--full --noskip`
  for complete stored-image publication and exact audio drain.
- `native_mei_pcm_transport_smoke.gd -- OPENING SDK_PCM`: original source in
  actual cooperative scope, loop, seek, replay. The forced real media control
  need not have been called by the original title.
- `native_mei_pcm_cyclic_smoke.gd -- OPENING SDK_PCM` at an engine mix rate of
  44,100 Hz: capture and compare the real samples across two loop seams.
- `native_lot_sdk_preview_smoke.gd -- SDK_CLIPS...`: all pinned guarded
  filter profiles and authored seeks. Use `--packed SDK_CLIP` for an audible
  PCK path. `native_lot_pcm_stream_smoke.gd` additionally checks complete
  decoded PCM, exact seeks, admission and retirement.


### Startup on a coarse mixer

The producer may use the driver's reported output latency once, at PCM epoch
creation, as a bounded priming hint. The existing startup floor remains
unchanged for a small or absent hint. The hint never changes the physical
ring capacity, seek target, transport sample count or presentation clock.
The running mixer still adapts from real dequeues and underruns. This avoids
losing the first batch merely to learn the size of a coarse callback; it does
not reduce that backend's video presentation quantum.
