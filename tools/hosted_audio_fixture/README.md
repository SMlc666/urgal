# Synthetic virtual audio transport

This opt-in/PR path exercises generated audio only. It does not open the
original game, alter the real opening workflow or upload audio. The i686
fixture uses WinMM through Wine and emits 440 Hz; the Godot fixture uses
AudioStreamWAV with the PulseAudio output and emits 660 Hz. Each role gets
its own temporary PulseAudio daemon, socket, null sink and monitor.
The Wine fixture emits an unscored 880 Hz preroll before the required
quiet interval, 440 Hz tone, and quiet tail so stream startup is not used
as evidence of silence. Only fixed synthetic outcomes and counts leave the job. The recorder is
joined before measuring and decoding the PCM snapshot.

The witness requires a reciprocal sink/monitor linked to the same module,
one recorder bound to that monitor, and observations of at most one
producer stream bound to that sink. It also needs enough correctly
formatted PCM, the expected tone and a sampled quiet tail. Extra, muted
or unbound streams and missing, changed or truncated evidence cannot
satisfy the generated fixture. The checks are sampled and are not a proof
that every render sample was captured.

The recorder is not a clock witness. Pipe arrival cannot establish
the monotonic origin of PCM samples. A real-game timing adapter still needs
an owned producer, released-input bounds, validated device-stream sample
indices with uncertainty, and explicit discontinuity checks. This fixture
does not pass the #51 game-audio gate or test physical playback.

See the upstream PulseAudio [pactl JSON encoder](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/utils/pactl.c)
for the reciprocal `monitor_source` field on both endpoint kinds and why
module IDs come from the short tabular output rather than JSON.
