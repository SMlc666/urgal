# Explicit private streaming queue recorder

This is a separate opt-in build. It is not connected to any actual game
role, launcher, current monitor selection, or hosted workflow. The
ordinary monitor and the generated delayed-output fixture are unchanged.
The existing port ENV12 receipt stays UNMAPPED.

The new executable reuses the ordinary monitor's single Pulse stream and
unbuffered PCM output to the existing private descriptor. It takes fresh
30 ms request/callback brackets from CLOCK_MONOTONIC, one request at a
time, with a nominal 55 ms period and a bounded tail. Socket inode,
stream/device indices, format, cork/suspend state, monotonic queue
indices, extent, backlog and gap are checked. On termination it freezes
PCM before issuing a final independent fresh queue query. File
visibility is never used as a timing observation. Holes, movement,
suspension, overflows, malformed read/timing indices, sink binding loss,
queue/query limits and output failures all refuse evidence.

Output and trace must be distinct, inherited, empty, writable, owned
0600 anonymous regular files. Both the original read/quiet lead and
the timing trace therefore belong to the one recorder. No diagnostic
string or timestamp is sent to stderr; structured rows go only to the
explicit private trace descriptor. The integrating owner still must
verify the daemon, receiver and recorder PIDs/time namespaces/role,
private descriptors, first/last owned Pulse lease and original input
receipt, before using the reducer. The recorder alone does not verify
the action or identify an audio source.

## Standalone generated-only exercise

From repository root, with PulseAudio, pactl, compiler, and dev headers:

    work="$(mktemp -d)"
    trap 'rm -rf -- "$work"' EXIT
    cc -std=c11 -Wall -Wextra -Werror -O2 \
       tools/hosted_audio_fixture/port_queue_monitor.c -o "$work/port-monitor" -lpulse
    "$work/port-monitor" --self-test
    # Reuse exact known generated producer with only its allowed sink
    # changed in this disposable source copy. No product audio is used.
    sed 's/^#define SINK_NAME "sr_audio_fixture"$/#define SINK_NAME "sr_probe"/' \
       tools/hosted_audio_fixture/queue_player.c > "$work/test-player.c"
    cc -std=c11 -Wall -Wextra -Werror -O2 -I tools/hosted_audio_fixture \
       "$work/test-player.c" -o "$work/test-player" -lpulse
    timeout --foreground --kill-after=12s 32s python3 -B \
       tools/hosted_audio_fixture/check_port_queue_streaming.py "$work/port-monitor" "$work/test-player"

The fixture checks aliased/named descriptors are refused without a Pulse
source-output. It then checks one private sink and one reciprocal monitor,
one admitted producer and recorder, ownership through terminal checks,
and the observer/recorder/producer/daemon/helper monotonic namespace.
The recorder is admitted before the producer uncorks. Null-sink idle before
playback is not treated as evidence of captured quiet. Pulse's
[null sink renders to its existing scheduling horizon](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/modules/module-null-sink.c#L231-L258)
and [arms its next timer at that timestamp](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/modules/module-null-sink.c#L278-L293);
the [monitor's requested latency participates in the sink's minimum](https://github.com/pulseaudio/pulseaudio/blob/v17.0/src/pulsecore/sink.c#L3139-L3154).
If the long-prebuffer producer starts first, it can pre-render a long
initial block before the short-latency monitor exists. That explains a
possible startup stall, not a claimed diagnosis of any specific old run.

Exactly one producer then joins that same recorder. At least 600 ms of
additional real frame-aligned PCM must appear under their shared lease,
be fully readable and quiet before the independently owned pipe action,
and be covered by a fresh, continuous server reply prefix. The passive
startup frames cannot fill that 600 ms requirement. Queue timing must
later prove a sample from the admitted quiet prefix was accepted before
the action; file growth alone is not used as a clock. Distinct fixed
codes classify shortage of PCM vs authoritative timing, malformed or
stale trace, EOF, nonquiet samples and failure of the independent order.
An optional generated-only comparison prepends
`--producer-first-control` to the same invocation. It uses exactly the
same quiet/origin/timing gates and never retries the alternate order. Both generated markers, and the exact
landmarks and every sample between them, must be found in the same PCM
whose accepted queue positions were bracketed **after** that action; the
final queue index must cover the entire stopped PCM file. This verifies
only the generated accepted stream queue, not the first game/speaker
sample, not a lossless general sink clock, and not ENV12 identity.
