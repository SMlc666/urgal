"""Optional private ENV12 accepted-record-queue reducer, not an onset oracle.

No game launcher imports this module. The producer described in
ENV12_QUEUE_BRIDGE.md must independently authenticate its inputs.
"""
import array
from dataclasses import dataclass
from pathlib import Path
import re
import sys
import time

from hosted_title_mix import Refused
from opening_env12_audio_audit import QUIET, SIGNAL, Arm, Lease, _anchors, certify
from queue_clock_probe import (AFTER, BEFORE, FRAME_BYTES, MAX_GAP_NS, OVERLAP,
                               QueueReply, Refused as QueueRefused, Span, queue_sample_span)
from title_mix_signal import BLOCK, MIN_CAPTURE

UNMAPPED = "UNMAPPED"
QUIET_COVERED = "OWNED_QUIET_QUEUE_COVERAGE"
TRACE_LIMIT = 256 * 170
FORMAT = "s16le 2ch 44100Hz"


def monotonic_namespace(*pids):
    """Call only on already process-owned actors, at admission and clean stop."""
    if (sys.platform != "linux" or not pids
            or time.get_clock_info("monotonic").implementation != "clock_gettime(CLOCK_MONOTONIC)"
            or any(type(pid) is not int or pid <= 0 for pid in pids)
            or len(pids) != 4 or len(set(pids)) != 4):
        raise Refused("env_audio_queue_clock_unsupported")
    try:
        stats = [Path(f"/proc/{pid}/ns/time").stat() for pid in pids]
    except OSError:
        raise Refused("env_audio_queue_clock_unsupported") from None
    identities = {(s.st_dev, s.st_ino) for s in stats}
    if len(identities) != 1:
        raise Refused("env_audio_queue_clock_unsupported")
    return identities.pop()


@dataclass(frozen=True)
class NativeSeal:
    # Construct at owned stream admission and immediately before signalling
    # clean stop while it is still owned. The recorder supplies no public data.
    generation: object
    lease: Lease
    namespace: tuple
    pcm_file: tuple
    capture_format: str


def key(value):
    return (type(value) is tuple and len(value) == 2
            and all(type(n) is int and n >= 0 for n in value) and value[1] > 0)


def rows(raw, lease, token, started, stopped):
    if (type(raw) is not bytes or len(raw) > TRACE_LIMIT or not raw.endswith(b"\n")):
        raise Refused("env_audio_queue_timing_unsupported")
    lines = raw.splitlines()
    if not 3 <= len(lines) <= 256:
        raise Refused("env_audio_queue_timing_unsupported")
    observed = []
    for line in lines:
        if not re.fullmatch(rb"Q(?: (?:0|[1-9][0-9]{0,19})){8}", line):
            raise Refused("env_audio_queue_timing_unsupported")
        seq, rec, src, begin, end, client, read, write = map(int, line.split()[1:])
        if (rec, src) != (lease.recorder[0], lease.endpoints[1]):
            raise Refused("env_audio_queue_custody")
        if not started <= begin < end <= stopped:
            raise Refused("env_audio_queue_timing_unsupported")
        observed.append(QueueReply(token, seq, Span(begin, end), client, read, write))
    return tuple(observed)


def moving_span(pcm):
    """The first full existing 12-block presence cohort, not the first sound."""
    off = len(pcm) - MIN_CAPTURE
    samples = array.array("h", pcm[off:])
    if sys.byteorder != "little":
        samples.byteswap()
    count = 0
    frame_width = 2 * BLOCK
    for start in range(0, len(samples) - frame_width + 1, frame_width):
        moving = False
        for side in (0, 1):
            channel = samples[start+side:start+frame_width:2]
            if (max(channel) >= 112 and min(channel) <= -112
                    and sum(1 for v in channel if abs(v) >= 112) >= BLOCK//5):
                moving = True
                break
        count = count + 1 if moving else 0
        if count >= 12:
            first = off + ((start // 2) - (count - 1) * BLOCK) * FRAME_BYTES
            last = off + ((start // 2) + BLOCK - 1) * FRAME_BYTES
            return first, last
    raise Refused("env_audio_queue_signal_unbracketed")


class PrivateBridge:
    """One opt-in reader for one already-authorized action, never an actuator."""

    def __init__(self, scope, generation, started):
        if type(scope) is not object or type(generation) is not object or type(started) is not int or started < 0:
            raise Refused("env_audio_queue_custody")
        self.scope, self.generation, self.started = scope, generation, started
        self.approved = None
        self.proof = None
        self.used = False

    def approve(self, scope, at, namespace):
        # This hook runs in the *existing* callback, after fresh optical
        # approval and before the down edge. Calling twice poisons the arm.
        if (self.used or self.approved is not None or scope is not self.scope
                or type(at) is not int or at < self.started or not key(namespace)):
            self.used = True
            raise Refused("env_audio_queue_action")
        self.approved = at, namespace

    def bind_action(self, proof):
        # Only the existing fresh take_action callback may transfer this
        # exact result object, before the owner enters the passive tail.
        if self.used or self.approved is None or self.proof is not None:
            self.used = True
            raise Refused("env_audio_queue_action")
        try:
            scope, _, _, _ = _anchors(proof, "enabled")
            if (scope is not self.scope or not self.started <= proof.approval.begin
                    <= self.approved[0] <= proof.down.begin):
                raise Refused("env_audio_queue_action")
        except Refused:
            self.used = True
            raise
        self.proof = proof

    def finish(self, arm, initial, terminal, trace, stopped):
        if self.used or self.approved is None or self.proof is None:
            self.used = True
            raise Refused("env_audio_queue_action")
        self.used = True
        _, namespace = self.approved
        if type(arm) is not Arm or type(stopped) is not int:
            raise Refused("env_audio_queue_custody")
        if arm.proof is not self.proof or self.proof.terminal.end > stopped:
            raise Refused("env_audio_queue_action")
        result = certify(arm, "enabled")
        if result.profile.role != "port":
            raise Refused("env_audio_queue_custody")
        lease = arm.polls[0].lease
        if not (self.started <= arm.polls[0].interval.begin < arm.polls[-1].interval.end <= stopped
                and all(type(seal) is NativeSeal and seal.generation is self.generation
                        and seal.lease == lease and seal.lease.scope is self.scope
                        and seal.namespace == namespace and seal.capture_format == FORMAT
                        and key(seal.pcm_file) for seal in (initial, terminal))
                and initial.pcm_file == terminal.pcm_file):
            raise Refused("env_audio_queue_custody")
        timeline = rows(trace, lease, self.generation, self.started, stopped)
        if (timeline[0].span.begin > arm.proof.approval.begin
                or not arm.polls[-1].interval.end-MAX_GAP_NS <= timeline[-1].span.end <= stopped
                or timeline[-1].write_index < len(arm.pcm)):
            raise Refused("env_audio_queue_timing_unsupported")

        def when(offset):
            try:
                return queue_sample_span(self.generation, timeline, len(arm.pcm), offset)
            except QueueRefused:
                raise Refused("env_audio_queue_sample_unbracketed") from None

        if result.signal == QUIET:
            prior = next((r for r in reversed(timeline) if r.span.end < arm.proof.down.begin), None)
            after = next((r for r in timeline if r.span.begin > arm.proof.up.end), None)
            if (prior is None or after is None or prior.write_index <= arm.polls[0].extent
                    or when(prior.write_index-FRAME_BYTES).end >= arm.proof.down.begin
                    or when(after.write_index).begin <= arm.proof.up.end):
                raise Refused("env_audio_queue_sample_unbracketed")
            return QUIET_COVERED
        if result.signal != SIGNAL:
            raise Refused("env_audio_queue_signal_unbracketed")
        left, right = moving_span(arm.pcm)
        first, last = when(left), when(right)
        if last.end < arm.proof.down.begin:
            return BEFORE
        if first.begin > arm.proof.up.end:
            return AFTER
        return OVERLAP
