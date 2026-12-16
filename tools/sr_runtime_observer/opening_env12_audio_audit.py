"""Private ENV12 mix evidence audit. No recorder, action, or hosted entry point."""
import array
from dataclasses import dataclass
import os
from pathlib import Path
import stat
import subprocess
import sys

from hosted_title_mix import MAX_POLL_GAP, PA_VOLUME_NORM, Refused, graph, stream_token
from opening_a01_env12 import ActionProof
from opening_escape_stable import Interval, NS_MS, valid
from title_mix_signal import MIN_CAPTURE, RATE, SIGNAL, STEREO_FRAME, classify_pcm
from hosted_hover_session import monitor_failure

SECOND = RATE*STEREO_FRAME
GAP = int(MAX_POLL_GAP*1000)
MAX_POLLS = 256
MAX_BYTES = 14*SECOND
QUIET, UNMAPPED = "NEAR_QUIET", "UNMAPPED"
ARMS = ("enabled", "idle", "muted")


@dataclass(frozen=True)
class Lease:
    # Use a fresh scope object from the same owned role as ActionProof.
    scope: object
    socket: tuple
    endpoints: tuple
    producer: tuple
    recorder: tuple


@dataclass(frozen=True)
class Poll:
    interval: Interval
    lease: Lease
    extent: int


@dataclass(frozen=True)
class Profile:
    # Construct only from an independently verified disposable game
    # profile; token means the same derivation excluding VolumeSE.
    family: object
    role: str
    bgm: int
    voice: int
    rear: int
    se: int
    placement: tuple


@dataclass(frozen=True)
class IdleHold:
    # Future adapter must prove this same exact owned PC956 without
    # delivering any gesture throughout, including the lead.
    scope: object
    anchor: Interval
    last_wait: Interval


@dataclass(frozen=True)
class Arm:
    profile: Profile
    proof: ActionProof | IdleHold
    polls: tuple[Poll, ...]
    pcm: bytes
    exit_code: int


def _socket(path):
    node = path.stat(follow_symlinks=False)
    if not path.is_absolute() or not stat.S_ISSOCK(node.st_mode) or node.st_uid != os.getuid():
        raise Refused("env_audio_socket_unverified")
    return node.st_dev,node.st_ino


def owned_poll(obs,fixture,scope,receiver,recorder,extent,*,clock,server):
    """Read-only snapshot of already running admitted processes, no I/O setup.

    The future caller supplies the existing monitor file's fstat callback
    and the actual receiver/recorder processes inside their owned session.
    This query never starts a recorder, chooses a source, or issues input.
    """
    if (type(scope) is not object or not isinstance(server,str) or not server.startswith("unix:/")
            or os.environ.get("PULSE_SERVER") != server):
        raise Refused("env_audio_socket_unverified")
    start = clock()
    path = Path(server[5:])
    try:
        sock = _socket(path)
        sid,mid = graph(fixture)
    except Refused as exc:
        raise Refused("env_audio_graph_unverified" if exc.stage == "stream" else exc.stage) from None
    except (OSError,ValueError,RuntimeError):
        raise Refused("env_audio_socket_unverified") from None
    try:
        sinks = fixture.pactl("sink-inputs")
        if sinks == []:
            raise Refused("env_audio_producer_missing")
        producer = stream_token(obs,fixture,sinks,"sink",sid,receiver)
    except Refused as exc:
        raise Refused("env_audio_producer_unowned" if exc.stage == "stream" else exc.stage) from None
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
        raise Refused("env_audio_producer_unowned") from None
    try:
        sources = fixture.pactl("source-outputs")
        if sources == []:
            raise Refused("env_audio_recorder_missing")
        monitor = stream_token(obs,fixture,sources,"source",mid,recorder)
    except Refused as exc:
        raise Refused("env_audio_recorder_unowned" if exc.stage == "stream" else exc.stage) from None
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
        raise Refused("env_audio_recorder_unowned") from None
    try:
        length = extent()
        if _socket(path) != sock:
            raise Refused("env_audio_transport_changed")
    except OSError:
        raise Refused("env_audio_extent_unverified") from None
    span = Interval(start,clock())
    if not valid(span,GAP) or not _extent(length):
        raise Refused("env_audio_extent_unverified")
    return Poll(span,Lease(scope,sock,(sid,mid),producer,monitor),length)


def _extent(n):
    return type(n) is int and 0 <= n <= MAX_BYTES and n%STEREO_FRAME == 0


def _quiet(raw):
    # abs(short) <= 8, with no channel- or phase-cancellation.
    pcm = array.array("h",raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    return all(-8 <= v <= 8 for v in pcm)


def _profile(p,kind):
    if (not isinstance(p,Profile) or type(p.family) is not object or p.role not in ("original","port")
            or type(p.placement) is not tuple or len(p.placement) != 2
            or any(type(v) is not int for v in p.placement) or p.placement != (0,0)
            or any(type(v) is not int for v in (p.bgm,p.voice,p.rear,p.se))
            or (p.bgm,p.voice,p.rear,p.se) != (0,0,0,0 if kind == "muted" else 100)):
        raise Refused("env_audio_profile_unverified")


def _anchors(proof,kind):
    if kind == "idle":
        if (type(proof) is not IdleHold or type(proof.scope) is not object
                or not valid(proof.anchor,55) or not valid(proof.last_wait,55)
                or proof.anchor.end >= proof.last_wait.begin):
            raise Refused("env_audio_idle_unverified")
        return proof.scope,proof.anchor.begin,proof.anchor.end,proof.anchor.end
    if type(proof) is not ActionProof or type(proof.scope) is not object:
        raise Refused("env_audio_action_unverified")
    sequence = (proof.approval,proof.down,proof.up,proof.timer,proof.terminal)
    if (not all(valid(i,55) for i in sequence) or any(a.end > b.begin for a,b in zip(sequence,sequence[1:]))
            or proof.up.end-proof.down.begin > 130*NS_MS
            or proof.approval.end+120*NS_MS < proof.down.begin
            or proof.terminal.end-proof.up.end > 8000*NS_MS):
        raise Refused("env_audio_action_unverified")
    return proof.scope,proof.approval.begin,proof.down.begin,proof.terminal.end


def _stream_gains(token,*,unity):
    if (type(token) is not tuple or len(token) != 3 or type(token[0]) is not int or token[0] < 0
            or type(token[1]) is not int or token[1] < 1):
        raise Refused("env_audio_transport_unverified")
    gains = token[2]
    if (type(gains) is not tuple or len(gains) != 2
            or any(type(side) is not tuple or len(side) != 2 or type(side[0]) is not str
                   or type(side[1]) is not int or not 1 <= side[1] <= 0x7FFFFFFF
                   or unity and side[1] != PA_VOLUME_NORM for side in gains)
            or gains[0][0] == gains[1][0]):
        raise Refused("env_audio_transport_unverified")
    return gains


def audit(arm,kind):
    """Report coverage/presence, never an audio-to-input clock mapping."""
    if kind not in ARMS or not isinstance(arm,Arm):
        raise Refused("env_audio_arm_unverified")
    _profile(arm.profile,kind)
    scope,admit_by,cut_by,terminal = _anchors(arm.proof,kind)
    if type(arm.exit_code) is not int or arm.exit_code != 0:
        raise Refused(monitor_failure(arm.exit_code))
    if type(arm.polls) is not tuple or not 3 <= len(arm.polls) <= MAX_POLLS:
        raise Refused("env_audio_poll_unverified")
    if not all(isinstance(row,Poll) for row in arm.polls):
        raise Refused("env_audio_poll_unverified")
    first,last = arm.polls[0],arm.polls[-1]
    lease = first.lease
    if not isinstance(lease,Lease) or lease.scope is not scope:
        raise Refused("env_audio_scope")
    if lease.producer is None:
        raise Refused("env_audio_producer_missing")
    if lease.recorder is None:
        raise Refused("env_audio_recorder_missing")
    producer_gains = _stream_gains(lease.producer,unity=False)
    _stream_gains(lease.recorder,unity=True)
    prior = cut = after = None
    advancing = None
    for row in arm.polls:
        if (not valid(row.interval,GAP) or not _extent(row.extent)
                or prior is not None and (not prior.interval.end <= row.interval.begin <= prior.interval.end+GAP*NS_MS
                                           or row.extent < prior.extent)):
            raise Refused("env_audio_poll_unverified")
        if not isinstance(row.lease,Lease) or row.lease.scope is not scope:
            raise Refused("env_audio_scope")
        if row.lease != lease:
            raise Refused("env_audio_transport_changed")
        if prior is None or row.extent > prior.extent:
            advancing = row.interval.end
        elif row.interval.end-advancing > GAP*NS_MS:
            raise Refused("env_audio_capture_stalled")
        prior = row
        if row.interval.end <= cut_by:
            cut = row
        if row.interval.begin >= terminal and after is None:
            after = row
    if first.interval.end >= admit_by:
        raise Refused("env_audio_late_admission")
    if kind == "idle" and arm.proof.last_wait.begin < last.interval.end:
        raise Refused("env_audio_idle_unverified")
    if cut is None or cut.interval.end-first.interval.end < 600*NS_MS or cut.extent-first.extent < 3*SECOND//5:
        raise Refused("env_audio_lead_uncovered")
    if (last.interval.end-terminal < 500*NS_MS or after is None
            or last.extent-after.extent < SECOND//4 or last.extent-cut.extent < MIN_CAPTURE):
        raise Refused("env_audio_tail_uncovered")
    if type(arm.pcm) is not bytes or len(arm.pcm) != last.extent:
        raise Refused("env_audio_extent_unverified")
    if not _quiet(arm.pcm[first.extent:cut.extent]):
        raise Refused("env_audio_background_lead")
    tail = arm.pcm[last.extent-MIN_CAPTURE:last.extent]
    signal = QUIET if _quiet(arm.pcm[cut.extent:last.extent]) else classify_pcm(tail)
    if signal not in (QUIET,SIGNAL):
        raise Refused("env_audio_signal_ambiguous")
    # The relative observation coverage is private, only used to ensure
    # the no-click and source-muted controls cover comparable spans.
    return signal,last.interval.end-cut_by,producer_gains


@dataclass(frozen=True)
class Verdict:
    """Private per-arm evidence; no PCM retained or serializable lease token."""
    kind: str
    profile: Profile
    scope: object
    signal: str
    coverage_ns: int
    producer_gains: tuple


def certify(arm,kind):
    signal,coverage,gains = audit(arm,kind)
    return Verdict(kind,arm.profile,arm.proof.scope,signal,coverage,gains)


def compare_verdicts(rows):
    """Three independently audited arms; fixed egress and unmapped clock."""
    try:
        if (type(rows) is not dict or set(rows) != set(ARMS)
                or any(type(rows[k]) is not Verdict or rows[k].kind != k for k in ARMS)):
            raise Refused("env_audio_controls_missing")
        live = rows["enabled"]
        if (any(row.profile.family is not live.profile.family or row.profile.role != live.profile.role
                or row.producer_gains != live.producer_gains for row in rows.values())
                or len({id(row.scope) for row in rows.values()}) != len(ARMS)):
            raise Refused("env_audio_controls_unmatched")
        for key in ("idle","muted"):
            if rows[key].coverage_ns+GAP*NS_MS < live.coverage_ns:
                raise Refused("env_audio_controls_unmatched")
            if rows[key].signal != QUIET:
                raise Refused("env_audio_control_signal")
        status = "ACTION_ASSOCIATED_MONITOR_SIGNAL" if live.signal == SIGNAL else "OWNED_MONITOR_NEAR_QUIET"
        return {"status":"OBSERVED","stage":status,"clock":UNMAPPED}
    except Refused as err:
        return {"status":"NOT_RUN","stage":err.stage}


def controlled_association(arms):
    try:
        if type(arms) is not dict or set(arms) != set(ARMS):
            raise Refused("env_audio_controls_missing")
        return compare_verdicts({key:certify(arms[key],key) for key in ARMS})
    except Refused as err:
        return {"status":"NOT_RUN","stage":err.stage}
