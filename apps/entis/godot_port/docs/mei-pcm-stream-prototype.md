# MEI PCM streaming boundary

The optional native reader owns an immutable encoded snapshot and uses the
existing preflight's SoundStm ranges. It decodes at most one chunk per pull,
prospectively budgets native scratch and two predictor states during a seek,
slices each chunk down to its declared PCM frames, and offers a borrowed
interleaved signed-16 block. Backpressure retains that block without
redecoding or advancing the sample cursor. Cancellation and failed pre-roll
discard a provisional context rather than replacing the active decoder.

Strict seeks replay from the stream start unless the caller explicitly chooses
already validated authored initializers. The original opening's 835 chunks
qualify under the current backend: all 835 selected exact in-block positions
match corrected aggregate PCM, with at most four earlier chunks needed. This
does not license using the initializer shortcut for other game, transform or
decoder profiles; use actual corpus qualification or conservative replay.

This work does not replace the existing Godot WAV playback path. Integrating it
requires a bounded sample ring with the same sample-clock epoch as video, a
low-water scheduler that prioritizes PCM without starving video anchors,
underflow metrics, and device verification for pause/seek/route-change. The
native reservation is not a hard process or GPU limit. Android NDK and actual
Android frame pacing or physical A/V measurements are distinct.

## Optional engine preview

The experimental engine preview builds a primed Godot AudioStreamGenerator
ring before exposing its playback to the AudioStreamPlayer. The clock is
`first_sample + accepted_frames - ring_occupancy`, so explicit injected
underrun silence does not advance the real-sample cursor. [The pinned
Godot implementation](https://github.com/godotengine/godot/blob/4.7-stable/servers/audio/effects/audio_stream_generator.cpp#L145-L177)
advances its built-in elapsed counter even for underrun zeros; do not use it as
the media source clock. Ring consumption is still ahead of the physical audio
device by an engine/device-dependent amount.

Native code pulls at most one codec chunk per packet operation, sends bounded
PCM16 blocks to Godot, and does not invoke engine objects from the worker.
An epoch is ready only once the replacement ring is primed. Underflow is
reported separately from decode failure; seek and close invalidate stale work.
This path supports only mono/stereo PCM16. Existing MovieSprite defaults
remain FullClip/WAV, and keep the existing FileAccess path for packed or
virtual sources.

    godot --headless --path godot_port --script res://tests/mei_pcm_generator_smoke.gd
    godot --headless --path godot_port --script res://tests/mei_pcm_playback_preview_smoke.gd -- /path/to/opening.mei

The real witness asserts PCM bytes against the aggregate decoder before they
enter the engine ring. It checks consumed generator samples and dummy-mixer
timing, not speaker output or physical A/V sync.

An explicit combined A/V preview loads the original video once and starts the
PCM reader on the same native immutable snapshot; the opening does not
aggregate audio. Video groups and PCM retain separate worker lifetimes but
charge their working buffers against the shared codec reservation. A
superseding seek first primes both the selected picture and its PCM epoch,
then commits the display and sample origin together. Measured source-clock
versus displayed PTS is not physical audio/monitor skew.

    godot --headless --path godot_port --script res://tests/mei_av_playback_preview_smoke.gd -- /path/to/opening.mei
    godot --headless --path godot_port --script res://tests/mei_av_fullstream_preview_smoke.gd -- /path/to/opening.mei

These controllers are explicit prototypes; no normal AdvPlayer scene or
default MovieSprite setting instantiates them.
