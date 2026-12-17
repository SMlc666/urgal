# Private port ENV12 queue bridge (no launcher or product egress)

This isolated reducer is an opt-in implementation seam, not an available
hosted mode. The ordinary enabled arm still returns its existing signal or
near-quiet stage with clock UNMAPPED. Do not rename it or start a new game
action when private timing is absent. Neither #366 nor this generated test
measures original, port, speaker, or game-audio onset.

## Existing witnesses and the incompatible pieces

- Port ownership: hosted_port_env12_monitor.py's owned ordinary-role
  continuation checks receiver/focus/projection, and the shared
  opening_env12_audio_capture.py observes one null-sink producer and one
  recorder. It attaches the native role scope and exact action proof to
  the final Arm. The source-output PID/index, reciprocal source/sink index,
  gains and socket device/inode already belong to the owned Poll lease.
- Action: opening_a01_env12.observe_once returns the identical sample
  approved by the existing XRecord callback, exactly one owned down/up
  pair, then matched Timer/Final projections. The clock comparison here
  encloses the entire down-to-up gesture; do not substitute the approval,
  the later PC994 stamp, or a clock read after taking action.
- Existing recorder: tools/hosted_audio_fixture/monitor.c's unbuffered
  output is required during the existing quiet lead and tail validation.
  The #366 generated queue_monitor.c has the wrong source allowlist
  (sr_audio_fixture.monitor vs sr_probe.monitor) and writes no PCM before
  clean stop. Feeding it into the existing arm would prevent readiness;
  running it as a second recorder would invalidate the one-recorder proof.
  Neither skipping the quiet check nor deriving sample timestamps from
  fstat is an evidence-preserving workaround.
- The native SYNTHETIC LIVE proof used an exact generated waveform to
  verify continuity. No such waveform is known for this route. A new
  product adapter can conservatively prove accepted record queue order
  only. Native Pulse record-side queue admission is not a lossless sink,
  mixer, or speaker clock, even when known holes are refused.

## Minimum future producer and call site

1. Build a separate opt-in recorder binary from the ordinary read/inspect/
   drop path, keeping unbuffered writes to the same unlinked private PCM
   descriptor. Select it only by an authorized private adapter, pin its
   mode/path exactly like the existing monitor, and require the existing
   owned sr_probe.monitor UNIX socket. Keep the ordinary recorder and
   defaults unchanged. For each fresh pa_stream_update_timing_info
   request/callback, emit the generated fixture's exact Q shape to a
   separate unlinked private trace descriptor. Never double-open a second
   source-output. Reuse the 30 ms callback and 150 ms gap bounds and verify
   s16le/44100/stereo, source/index, zero-origin, no moves/suspends/known
   holes/overflow, elapsed bounds, and clean termination. Take a legitimate
   final query at clean stop if necessary to cover the actually audited
   prefix; never extrapolate or tag a file-write as a queue query.
2. Capture process-owned Linux CLOCK_MONOTONIC time namespace fingerprints
   for observer, Pulse daemon, port producer, and recorder at admission
   and immediately before stopping the recorder, while all are still
   owned. Never infer equality from numeric timestamps. Pin initial and
   terminal NativeSeal records from actual ownership/generation, source
   sample format and device/inode of the very private PCM descriptor read
   by the ordinary audit. Do not construct a seal from a report.
3. In the same role, make one fresh PrivateBridge at recorder spawn. Call
   approve only within the already authorized approved callback, after its
   fresh optical/health checks as before. Transfer that exact freshly
   returned ActionProof once with bind_action, not a reconstruction. The
   bridge neither clicks nor allows a second approval. Keep the original
   guards and recorder lead/tail policy. After existing clean stop, feed
   the identical Arm the ordinary audit uses plus the sealed private trace.
   Do not serialize seals, scope, action proof, time values, sample
   positions, PCM, or raw trace (including diagnostic exceptions).

An accepted sustained signal returns private BEFORE / AFTER / OVERLAP for
the conservative bounds of the first 12 qualifying 50 ms blocks within
the already-classified tail. This is not first-audible-sample detection.
Near-quiet gets a distinct private result only if actual quiet frames
are bracketed around the owned action; missing samples or timing are
refusals. Movement, foreign stream, stale/lost/replayed records, detached
PCM and invalid timing fail closed. Until an actual port run exercises
those producer and adapter gates, the product remains UNMAPPED, and even
then association with ENV12 instead of another sound needs matched
no-input/muted controls and game-side source/mixer custody.

Generated tests, no Wine/game/assets (from repository root):

    PYTHONPATH=tools/hosted_audio_fixture:tools/sr_runtime_observer \
      python3 -B tools/sr_runtime_observer/test_opening_env12_queue_bridge.py
