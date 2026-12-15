"""Private #51 retained-WeatherBack replay hook; no capture or admission authority."""
from dataclasses import dataclass
import re


@dataclass(frozen=True)
class Anchor:
    scene: str
    script: int
    wait_pc: int | None
    before_pc: int
    after_pc: int
    opcode: int
    old_stage: int
    new_stage: int
    selector: int
    kernel: int
    terminal: int
    roi: tuple[int, int, int, int]  # x, y, width, height in 640×480 client space


ANCHORS = {
    "a01-rule": Anchor("a01", 1, 1610, 1626, 1628, 0x62, 265, 999, 18, 14, 32, (0, 54, 90, 230)),
    "a01-uniform": Anchor("a01", 1, 2404, 2420, 2422, 0x62, 265, 524, 3, 0, 32, (0, 54, 90, 230)),
    "a03-uniform": Anchor("a03", 8, 168, 242, 244, 0x62, 24, 44, 3, 0, 32, (0, 44, 390, 310)),
    "btm05-uniform": Anchor("btm05_1", 21, 1052, 1068, 1070, 0x62, 54, 24, 2, 1, 16, (0, 44, 475, 396)),
    "al01-unmasked": Anchor("al01_1", 5, None, 164, 166, 0x64, 74, -3, 1, 0, 32, (0, 44, 640, 396)),
}
SAMPLES = (2, 4, 8)
NS = 1_000_000_000
ROLE_SCOPES = {"synthetic": ("original", "port"), "paired-replay": ("original", "port"),
               "port-regression": ("port-before", "port-after")}


@dataclass(frozen=True)
class Plane:
    tick: int
    stamp_ns: int                     # role-local calibrated monotonic clock
    rgb: bytes                       # opaque, scanline order, no row padding


@dataclass(frozen=True)
class Sample:
    tick: int
    fresh_outgoing: Plane            # independent fresh-bank oracle, not inferred from visible
    incoming: Plane                  # same incoming bank for both counterfactuals
    visible: Plane                   # ROI from actual display frame for this tick


@dataclass(frozen=True)
class Terminal:
    tick: int
    stamp_ns: int
    stage: int
    old_bank_present: bool
    target_presented: bool           # requires an observed clean target


@dataclass(frozen=True)
class Take:
    role: str
    build: str
    run_id: str
    event_id: str
    anchor: Anchor
    display: str
    client_size: tuple[int, int]
    input_wait_pc: int | None
    observed_release_ns: int | None  # absent only for automatic-entry anchor
    clock: str
    stage_started_ns: int
    uncertainty_ns: int
    frozen: Plane
    interior: tuple[Sample, ...]
    terminal: Terminal


class Rejected(ValueError):
    pass


def _need(condition, reason):
    if not condition:
        raise Rejected(reason)


def _uint(value, max_value):
    return type(value) is int and 0 <= value <= max_value


def _hex(value, length):
    return type(value) is str and re.fullmatch(rf"[a-f0-9]{{{length}}}", value) is not None


def _at_stamp(take, tick, stamp):
    # Correlate with one ordinary 30-Hz logical delivery, not merely an
    # overlapping frame or an invented requested timestamp.
    return _uint(stamp, (1 << 63) - 1) and abs(30 * (stamp - take.stage_started_ns) - tick * NS) \
        + 30 * take.uncertainty_ns < NS // 2


def _admit(anchor, role, take, scope):
    _need(type(take) is Take and take.role == role and take.anchor == anchor
          and take.client_size == (640, 480) and take.input_wait_pc == anchor.wait_pc
          and take.display == "normal-no-skip-no-script-rain"
          and (_hex(take.build, 40) or _hex(take.build, 64))
          and _hex(take.run_id, 32) and _hex(take.event_id, 64), "unverified_route_or_role")
    origin = take.stage_started_ns
    release = take.observed_release_ns
    clock = "calibrated-monotonic-v1" if scope == "paired-replay" else "logical-fixed-step-v1"
    _need(take.clock == clock and _uint(origin, (1 << 63) - 1) and _uint(take.uncertainty_ns, 5_000_000)
          and (release is None if anchor.wait_pc is None else _uint(release, origin)
               and origin - release <= 30 * NS), "unverified_release_or_clock")
    rgb_size = anchor.roi[2] * anchor.roi[3] * 3

    def plane(q, phase):
        _need(type(q) is Plane and type(q.tick) is int and q.tick == phase
              and type(q.rgb) is bytes and len(q.rgb) == rgb_size, "missing_bank_or_roi")
        _need(_at_stamp(take, phase, q.stamp_ns), "unaligned_plane")

    plane(take.frozen, 0)
    _need(type(take.interior) is tuple and all(type(s) is Sample and type(s.tick) is int
          for s in take.interior) and tuple(s.tick for s in take.interior) == SAMPLES, "missing_required_interior")
    for s in take.interior:
        for q in (s.fresh_outgoing, s.incoming, s.visible):
            plane(q, s.tick)
        stamps = [p.stamp_ns for p in (s.fresh_outgoing, s.incoming, s.visible)]
        _need(max(stamps) - min(stamps) + 2 * take.uncertainty_ns <= 10_000_000, "unaligned_plane_join")
    terminal = take.terminal
    _need(type(terminal) is Terminal and type(terminal.tick) is int and terminal.tick == anchor.terminal
          and terminal.stage == anchor.new_stage and terminal.old_bank_present is False
          and terminal.target_presented is True and _at_stamp(take, terminal.tick, terminal.stamp_ns),
          "unverified_terminal")
    return rgb_size


def q7_rgb(anchor, tick, outgoing, incoming, *, rule=None):
    """Port/synthetic RGB8 reference. Not calibrated to native display pixels."""
    if anchor.kernel in (0, 1) and rule is None:
        weight = tick * (4 if anchor.kernel == 0 else 8)
        return bytes((a * (128 - weight) + b * weight) >> 7 for a, b in zip(outgoing, incoming))
    if anchor.kernel == 14 and type(rule) is bytes and len(rule) * 3 == len(outgoing):
        weights = tuple((17 * min(15, max(0, m + 8 * tick - 240)) + 1) >> 1 for m in range(256))
        return bytes((a * (128 - weights[rule[i // 3]]) + b * weights[rule[i // 3]]) >> 7
                     for i, (a, b) in enumerate(zip(outgoing, incoming)))
    raise ValueError("uncalibrated_compositor")


def _judge(take, rgb_size, compositor):
    votes = []
    for s in take.interior:
        # A faulty implementation can expose an unchanged old bank. Its
        # fresh prediction must be independently observed/replayed from the
        # admitted old weather state, clock, and generator, not its output.
        live = compositor(take, s.tick, s.fresh_outgoing.rgb, s.incoming.rgb)
        frozen = compositor(take, s.tick, take.frozen.rgb, s.incoming.rgb)
        _need(all(type(p) is bytes and len(p) == rgb_size for p in (live, frozen)), "invalid_role_compositor")
        exact_live = exact_frozen = other = 0
        for i in range(0, rgb_size, 3):
            a, b = live[i:i + 3], frozen[i:i + 3]
            if a == b:
                continue
            shown = s.visible.rgb[i:i + 3]
            if shown == a:
                exact_live += 1
            elif shown == b:
                exact_frozen += 1
            else:
                other += 1
        # All three planned phases must independently discriminate. Changes
        # where both models agree (e.g. a blinking UI) never vote.
        if other or max(exact_live, exact_frozen) < 16 or (exact_live and exact_frozen):
            votes.append("UNRESOLVED")
        else:
            votes.append("LIVE" if exact_live else "FROZEN")
    return tuple(votes)


def replay(anchor_id, scope, left, right, *, verify_take=None, compositor=None):
    """Run with external verified takes and a calibrated role-local compositor.

    The trusted caller authenticates the exact immutable Take including
    raw RGB planes, route/input/clock/terminal and compositor calibration.
    No default verifier or native producer exists.
    """
    output = {"status": "NOT_RUN", "comparison": "NOT_RUN", "matrix": "NOT_RUN", "coverage_credit": "NONE"}
    try:
        _need(type(anchor_id) is str and anchor_id in ANCHORS and type(scope) is str and scope in ROLE_SCOPES,
              "unknown_scope_or_anchor")
        _need(callable(verify_take) and callable(compositor), "missing_verified_bank_replay")
        anchor = ANCHORS[anchor_id]
        a, b = (_admit(anchor, role, take, scope) for role, take in zip(ROLE_SCOPES[scope], (left, right)))
        _need(left.build != right.build and left.run_id != right.run_id and left.event_id != right.event_id,
              "non_independent_takes")
        _need(all(verify_take(scope, t) is True for t in (left, right)), "unverified_bank_replay")
        a, b = _judge(left, a, compositor), _judge(right, b, compositor)
        live, frozen = ("LIVE",) * len(SAMPLES), ("FROZEN",) * len(SAMPLES)
        if scope == "port-regression":
            if (a, b) == (frozen, live):
                return dict(output, status="PORT_REGRESSION_REPAIRED", comparison="PASS", scope=scope, phases=SAMPLES)
        elif a == live and b in (live, frozen):
            return dict(output, status="SAMPLED_LIVE_IN_BOTH" if b == live else "SAMPLED_OUTGOING_FROZEN",
                        comparison="PASS" if b == live else "FAIL", scope=scope, phases=SAMPLES)
        return dict(output, reason="insufficient_distinguishing_interior")
    except Rejected as exc:
        reason = str(exc)
        allowed = {"unknown_scope_or_anchor", "missing_verified_bank_replay", "unverified_route_or_role",
                   "unverified_release_or_clock", "missing_bank_or_roi", "unaligned_plane",
                   "missing_required_interior", "unaligned_plane_join", "unverified_terminal",
                   "non_independent_takes", "unverified_bank_replay", "invalid_role_compositor"}
        return dict(output, reason=reason if reason in allowed else "invalid_private_replay")
    except (ValueError, TypeError, AttributeError, KeyError, OSError):
        return dict(output, reason="invalid_private_replay")
