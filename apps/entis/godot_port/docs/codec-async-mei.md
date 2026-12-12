# Native MEI background decoding

During a cooperative CSX OpenMovie, the VM suspends the member call after
evaluating its arguments. The result is pushed once, on the original
continuation, after a successful open (or confirmed failure). The native worker
reads the file, validates it, decodes the PCM and reconstructs the first picture.
The prepared encoded source stays in the native codec, avoiding a full packed
copy on the Godot thread. The existing Godot pool prepares one exclusive,
detached WAV resource before publication. [Godot 4.7's WAV data setter](https://github.com/godotengine/godot/blob/4.7-stable/scene/resources/audio_stream_wav.cpp#L487-L494)
takes the audio-driver lock; scene/audio-node operations stay on the main thread.
Explicit synchronous callers retain their contract.

Playback prepares one display-ordered reference group ahead, through the same
standalone scalar core as the synchronous path. Predictors and display pixels
remain distinct. Automatic rewinds supersede pending work by generation; a
completed rewind installs its picture, continuation frames and audio clock on
the SceneTree owner. A stale rewind is not publishable. Close clears rendered
and audio state immediately and cancels outstanding work; final teardown joins
the thread. Application pause freezes presentation and the owned audio stream,
and resume keeps the existing display position. The codec thread never calls
Godot APIs; only the separate detached WAV task above touches an engine resource.

The 256 MiB ceiling is a conservative codec reservation, not a hard cap on
process, renderer or device memory. It covers encoded source, working decode,
known retained video/PCM, and the packed transfer. While a canceled open is still
decoding a native audio unit, the next open waits for its reservation. The
synchronous compatibility path is retained for older extensions and unsupported
prefetch working sets. PCM is not streamed in this version, and device-level
A/V sync, physical Android pause/resume and GPU/process memory still require measurement.

Asset-free checks: run tests/run_native_media_worker_smoke.sh for standalone
threading and frame-order tests, and the native-codec allowlist for generated
valid async MEI input. With a licensed game copy, point the following at the
original opening.mei (no assets are copied into the repository):

    godot --headless --path godot_port --script res://tests/native_mei_background_open.gd -- /path/to/opening.mei
    godot --headless --path godot_port --script res://tests/native_mei_background_playback.gd -- /path/to/opening.mei
    godot --headless --path godot_port --script res://tests/native_mei_background_parity.gd -- /path/to/opening.mei

The parity script separately hashes displayed pixels, predictor pixels and PCM,
then compares B-frame seeks across filter-flag combinations. A/B against the
port is not a substitute for an independent original witness.

## Authored SeekFrame

The original method returns a raw decoder status, not the legacy HostSprite
tooling Boolean: a settled seek (including an equal-cursor no-op) returns 0.
This adapter returns a failure status for unusable targets rather than measuring
success from texture changes. The game executable's native cursor holds a
selected packet ID; the adapter therefore tracks its stream cursor separately
from the current display image. The shipped stream declares 2,521 positions but
has 2,520 stored images. An authored seek to terminal cursor 2,520 can retain
stored image 2,519 while committing the declared cursor and audio clock. This
does not change default playback's final stored frame. No original Windows
game execution verified the full seek ABI, and the shipped CSX has no direct
SeekFrame call; the new test exercises a real CSX instruction with the original
movie. Direct HostSprite calls retain their existing synchronous Boolean.

A seek keeps the requesting VM continuation and modal scope, pauses that
session's audio while the worker reconstructs, and resumes only on a
generation/owner/scope match. Stale requests from a retired entry cannot
publish. Application pause suppresses publication; close cancels the request
and returns without waiting for an already-running codec frame.

    godot --headless --path godot_port --script res://tests/native_mei_authored_seek_smoke.gd -- /path/to/opening.mei

Background open requires a loose, native filesystem path. If Godot can resolve
a PCK resource or another path the worker cannot address, the existing bounded
FileAccess path is used instead. The generated native fixture tests a packed
MEI for this fallback. The repository's Android NDK build is an ABI capability,
not an APK or device latency benchmark.
