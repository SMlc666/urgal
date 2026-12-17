# Generated server record-queue order witness

Run `python3 -B tools/hosted_audio_fixture/queue_clock_probe.py --self-test`.
This uses only synthetic records and checks a relative-order reducer,
not a live PulseAudio clock or any game audio. A separate generated fixture
can use it; no game receipt or existing recorder is wired to it. An ENV12 monitor row remains
`clock=UNMAPPED`.

A file-size increment describes bytes already written by the recorder,
not where a frame was at the time of the user's action. For the pinned
native PulseAudio protocol v17 source, the
[record-stream queue starts at offset zero](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/pulsecore/protocol-native.c#L589-L601),
[packets use a zero-offset relative send before dropping that same queue range](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/pulsecore/protocol-native.c#L1254-L1267),
and a fresh
[record-latency reply returns the queue write/read indices](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/pulsecore/protocol-native.c#L2923-L2960).
The instance and continuity controls still have to be proved by a
future producer; a
[failed server queue push](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/pulsecore/protocol-native.c#L369-L379)
does not provide a sink-frame gap counter. A file byte is therefore an
accepted record-queue position, not a lossless sink sample clock.

For monotonic request/callback brackets on one fresh lease, an exclusive
write index at or before the target excludes it; a later index beyond it
includes it. Use the first bracket's **begin** and the later bracket's
**end**; an event near either unknown sampling instant is indeterminate.
The generated case intentionally delays client PCM visibility past the
action even though the same frame is proved to have entered the server
queue before it. Other controls cover after, overlap, foreign leases,
missing/invalid indices, an unobserved frame, and excessive transport
gap/lag. No estimate from `pa_timing_info.timestamp` (wall clock and
a synchronization heuristic) or `pa_stream_get_time` is required.

## Opt-in generated transport

The sibling `queue_monitor.c` supplies this transport without changing the
ordinary recorder. It accepts only the generated private null sink, requests
fresh timing info one operation at a time, and timestamps the invocation and
callback with `CLOCK_MONOTONIC`. The record **write** index is the boundary;
libpulse [adjusts the reported record read index for local queued bytes](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/pulse/stream.c#L1950-L1956),
so the read index is only a consistency check. v16.1 has the same
[record write-index reply](https://github.com/pulseaudio/pulseaudio/blob/v16.1/src/pulsecore/protocol-native.c#L2923-L2960).
Samples start at the newly created stream's zero origin and use its admitted
s16le/44100/stereo format. A known hole, move, suspension, overflow, corrupt
index, late reply, epoch replacement, or ownership loss is a refusal.

The driver admits exactly one owned generated producer and recorder, checks
the daemon/client/echo-child monotonic namespace, and brackets a real echo
round-trip to an independently owned helper between two generated markers.
Before uncorking, the native producer submits the complete ten-second
generated fixture and independently confirms zero playback read index and
full write index in a fresh timing reply. Move, suspension, overrun or
underrun is a producer refusal. Unlike raw `pacat --latency-msec=25`,
there is no event-loop replenishment during capture. The original
[pacat raw callback](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/utils/pacat.c#L173-L184)
queues an I/O event and
[does not report underruns without verbose mode](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/utils/pacat.c#L368-L373).
That is a possible old failure mechanism, not a diagnosis of the old runs.

The recorder retains every accepted byte in memory until termination.
Four unique stereo landmarks must share one offset, and every intervening
sample in the expected pilot must match exactly. This intentionally refuses
lossy mixing and changes of gain, channels, or alignment: it is only for the
specified generated null-sink fixture. The retained payload and the
timestamped committed prefix are checked separately. Inserting zero frames,
deleting frames, corrupting frames without a shift, truncating captured PCM,
and merely truncating the committed prefix are distinct negative controls.
The ordinary output file is still empty at the action. Neither queue
bracket is issued unless the complete witness contour is retained and
committed. Raw audio, timestamps, and topology stay in the disposable fixture.

Use the existing asset-free audio CI job, or compile with
`cc -std=c11 -Wall -Wextra -Werror -O2 tools/hosted_audio_fixture/queue_monitor.c -o "$tmp/queue-monitor" -lpulse`,
and `cc -std=c11 -Wall -Wextra -Werror -O2 tools/hosted_audio_fixture/queue_player.c -o "$tmp/queue-player" -lpulse`,
then run `python3 -B tools/hosted_audio_fixture/check_queue_clock.py --self-test`
and `python3 -B tools/hosted_audio_fixture/check_queue_clock.py "$tmp/queue-monitor" "$tmp/queue-player"`.
Neither generated outcome changes any game receipt or proves audible onset.

Even a successful live fixture would order accepted queue position
against an owned action, not identify ENV12 or measure hearing/first
mix. Product onset would separately need original and port source/mixer
anchors bound to the selected audio event, format and route-matched
no-input/game-muted controls, stable clock ownership, and a justified
bound through any render/transport buffer. A selected VM opcode or
`AudioStreamPlayer.play()`/driver enqueue by itself is not the first
rendered sample. Nothing here changes the original, port, or hardware
clock verdict.
