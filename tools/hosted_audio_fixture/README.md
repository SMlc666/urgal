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
formatted PCM, the expected tone and sampled quiet before and after it. Extra, muted
or unbound streams and missing, changed or truncated evidence cannot
satisfy the generated fixture. The checks are sampled and are not a proof
that every render sample was captured.

A failed complete snapshot keeps its `NOT_RUN` result and includes a
bounded sequence of 50 ms windows (`T` qualifies as tone, `Q` is quiet,
`U` is unclassified), approximate crossing frequencies for the two
halves of the first qualifying window, and the number of frames already
written before launching the producer. These distinguish a truly absent
quiet lead from an early transient that superficially looks like the
expected tone. None changes thresholds, capture timing, evidence
requirements, or the result. No PCM leaves the test.

The recorder is not a clock witness. Pipe arrival cannot establish
the monotonic origin of PCM samples. A real-game timing adapter still needs
an owned producer, released-input bounds, validated device-stream sample
indices with uncertainty, and explicit discontinuity checks. This fixture
does not pass the #51 game-audio gate or test physical playback.

See the upstream PulseAudio [pactl JSON encoder](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/utils/pactl.c)
for the reciprocal `monitor_source` field on both endpoint kinds and why
module IDs come from the short tabular output rather than JSON.


## A quiet stream is not a missing packet

A prerecorded or gap-filled zero cannot be evidence of silence. The
reference PulseAudio [raw recorder](https://github.com/pulseaudio/pulseaudio/blob/v16.1/src/utils/pacat.c)
writes zero bytes for a hole. The separate bounded `libpulse` monitor
treats a positive-length NULL packet, overflow, a source move or
suspension, and a partial stereo frame as a failed take. The unit
control exercises both a synthetic hole and real frame bytes instead
of claiming to force a hole on the hosted runner.

The live, asset-free control plays a generated pilot followed by zero
PCM through one continuously bound virtual stream. It requires the
pilot, then two seconds of complete quiet frames in the same take.
No audio file is published, and the result neither identifies the
game's title music nor calibrates a hardware or input-release clock.
