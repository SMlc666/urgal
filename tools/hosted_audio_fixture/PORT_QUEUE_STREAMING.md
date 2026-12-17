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
Capture exists and is truly quiet in the actual live PCM descriptor before
the independent owned pipe action. Both generated markers, and the exact
landmarks and every sample between them, must be found in the same PCM
whose accepted queue positions were bracketed **after** that action; the
final queue index must cover the entire stopped PCM file. This verifies
only the generated accepted stream queue, not the first game/speaker
sample, not a lossless general sink clock, and not ENV12 identity.
