"""Compare already admitted owned CPU phase windows, not game-process parity.

The caller owns both observations, supplies one profile plus the applicability
of both endpoints/windows, and verifies that teardown closed. A packet's
shape or scope text does not authenticate its producer. Do not pass external
recordings for this mode. The legacy mixed-frame classifier is unchanged.
"""
from io import BytesIO
import json
import re

from compare import compare

_MAX_US = 5_000_000
_MAX_SAMPLES = 48       # Match OwnedCanvasWindow.finish_phases.
_MAX_EXTENDED_SAMPLES = 96
_MAX_CHANNELS = 4
_TOKEN = re.compile(r"[a-z][a-z0-9_]{0,31}")
_CPU_BOUNDARIES = ("cpu_canvas_submit", "entis_native_window_cpu_composite")
_INCOMPLETE = ("capture_gap", "source_unavailable", "unverified")


def _name(value):
    return type(value) is str and _TOKEN.fullmatch(value) is not None


def _integer(value, low, high):
    return type(value) is int and low <= value <= high


def _complete(window, scope, rules, gap, minimum, boundary="cpu_canvas_submit", max_samples=_MAX_SAMPLES):
    if (type(window) is not dict or window.keys() !=
            {"status", "boundary", "scope", "settled_us", "channels", "samples"}
            or window["status"] != "observed" or window["boundary"] != boundary
            or window["scope"] != scope or window["channels"] != list(rules)
            or not _integer(window["settled_us"], minimum, _MAX_US)):
        return False
    samples, end = window["samples"], window["settled_us"]
    if type(samples) is not list or not 2 <= len(samples) <= max_samples:
        return False
    previous = None
    for i, row in enumerate(samples):
        if type(row) is not list or len(row) != 4:
            return False
        seq, t, duration, phases = row
        last = i + 1 == len(samples)
        if (last and duration is not None) or (not last and not _integer(duration, 0, gap)):
            return False
        if (not _integer(seq, i, i) or not _integer(t, 0 if i else -gap, end if i else 0)
                or type(phases) is not list or len(phases) != len(rules)
                or any(not _name(phase) or phase not in allowed for phase, allowed in zip(phases, rules.values()))):
            return False
        if previous is not None and t - previous[1] != previous[2]:
            return False
        previous = row
    return end - samples[-1][1] <= gap


def _trace(identity, events):
    rows = ({"schema": 1, **identity, "status": "ready"}, *events, {"end": True})
    return BytesIO(b"".join(json.dumps(row, separators=(",", ":")).encode("ascii") + b"\n" for row in rows))


def _events(samples, end, channel):
    def row(event, t, phase):
        return {"event": event, "t_us": t, "fields": {"phase": phase}}

    phase = samples[0][3][channel]
    events = [row("visual.begin", 0, phase)]
    for _, t, _, phases in samples[1:]:
        if phases[channel] != phase:
            phase = phases[channel]
            events.append(row("visual.phase", t, phase))
    return events + [row("visual.end", end, phase)]


def phase_events():
    return {f"visual.{name}": {"fields": {"phase": "str"}} for name in ("begin", "phase", "end")}


def _channel_rules(channels):
    return (type(channels) is dict and 1 <= len(channels) <= _MAX_CHANNELS
            and all(_name(name) and type(allowed) is tuple and 1 <= len(allowed) <= 8
                    and all(map(_name, allowed)) and len(set(allowed)) == len(allowed)
                    for name, allowed in channels.items()))


def _phase_action_reason(window, boundary, scope, channels, max_gap_us, max_samples):
    if (boundary not in _CPU_BOUNDARIES or not _name(scope) or not _channel_rules(channels)
            or not _integer(max_gap_us, 1, 1_000_000) or not _integer(max_samples, 2, _MAX_EXTENDED_SAMPLES)):
        return "invalid"
    if (type(window) is dict and window.keys() == {"status", "boundary", "scope", "reason"}
            and window["status"] == "incomplete" and window["boundary"] == boundary
            and window["scope"] == scope and window["reason"] in _INCOMPLETE):
        return window["reason"]
    return None if _complete(window, scope, channels, max_gap_us, 0, boundary, max_samples) else "invalid"


def phase_action_rows(window, *, boundary, scope, channel, phases, max_gap_us, max_samples=_MAX_SAMPLES):
    """Project one independently bound CPU track into a closed action trace."""
    if not _name(channel):
        return None, "invalid"
    reason = _phase_action_reason(window, boundary, scope, {channel: phases}, max_gap_us, max_samples)
    return (None, reason) if reason else (_events(window["samples"], window["settled_us"], 0), None)


def _logical_origins(rule, allowed, through):
    if _name(rule):
        return rule != "unverified"
    if type(rule) is not dict or not 1 <= len(rule) <= 32:
        return False
    for origin, schedule in rule.items():
        if (not _name(origin) or origin == "unverified"
                or type(schedule) is not tuple or len(schedule) != 2):
            return False
        phases, positions = schedule
        if (type(phases) is not tuple or type(positions) is not tuple
                or not 1 <= len(phases) == len(positions) <= _MAX_EXTENDED_SAMPLES
                or any(phase not in allowed for phase in phases)
                or any(a == b for a, b in zip(phases, phases[1:]))
                or not all(_integer(d, 0, through) for d in positions)
                or positions[0] != 0 or any(a >= b for a, b in zip(positions, positions[1:]))):
            return False
    return True


def _logical_spec(spec, channels):
    return (type(spec) is dict and set(spec) == {"basis", "through", "origins"}
            and _name(spec["basis"]) and _integer(spec["through"], 1, _MAX_EXTENDED_SAMPLES)
            and type(spec["origins"]) is dict and 0 < len(spec["origins"]) <= len(channels)
            and "delivery_basis" not in channels
            and all(name in channels and f"{name}_deliveries" not in channels
                    and _logical_origins(rule, channels[name], spec["through"])
                    for name, rule in spec["origins"].items()))


def _logical_tracks(samples, channels, packet, spec):
    fields = {"delivery_basis": spec["basis"]}
    fields.update({f"{track}_deliveries": "unverified" for track in spec["origins"]})
    if packet is None or packet == {"status": "unverified"}:
        return fields
    if (type(packet) is not dict or set(packet) != {"basis", "through", "origins", "ordinals"}
            or packet["basis"] != spec["basis"]
            or not _integer(packet["through"], spec["through"], spec["through"])
            or type(packet["origins"]) is not dict or set(packet["origins"]) != set(spec["origins"])
            or not all(_name(origin) for origin in packet["origins"].values())
            or type(packet["ordinals"]) is not list or len(packet["ordinals"]) != len(samples)):
        return None
    ordinals = packet["ordinals"]
    for i, ordinal in enumerate(ordinals):
        lower = max(1, ordinals[i - 1]) if i else 0
        if not _integer(ordinal, lower, spec["through"] if i else 0):
            return None
    for index, track in enumerate(channels):
        if track not in spec["origins"]:
            continue
        rule, origin = spec["origins"][track], packet["origins"][track]
        changes = [i for i, row in enumerate(samples)
                   if i == 0 or row[3][index] != samples[i - 1][3][index]]
        starts = [ordinals[i] for i in changes]
        if type(rule) is str:
            if origin != rule:
                continue
        else:
            # An independently declared local schedule, never fitted to the
            # observed first edge. Do not align unmatched phase sequences.
            schedule = rule.get(origin)
            if schedule is None or tuple(samples[i][3][index] for i in changes) != schedule[0]:
                continue
            starts = [actual - expected for actual, expected in zip(starts, schedule[1])]
        value = "d" + ".".join(map(str, starts))
        if len(value) <= 128:
            fields[f"{track}_deliveries"] = value
    return fields


def phase_action_tracks(window, *, boundary, scope, channels, max_gap_us, max_samples=_MAX_SAMPLES,
                        logical_delivery=None):
    """Compact independent phase order, plus an optional owned logical axis.

    Repeated visible phases still need valid sample coverage. Only a trusted
    local profile may name a logical axis and admissible origin for each
    timed track. An unavailable or other origin leaves that track's timing
    unverified, never a timing difference or a discarded visual track.
    """
    logical = None
    if logical_delivery is not None:
        if not _channel_rules(channels) or not _logical_spec(logical_delivery, channels):
            return None, "invalid"
        if type(window) is dict and "logical_delivery" in window:
            if window.get("status") != "observed" or window["logical_delivery"] is None:
                return None, "invalid"
            logical = window["logical_delivery"]
            window = {k: v for k, v in window.items() if k != "logical_delivery"}
    reason = _phase_action_reason(window, boundary, scope, channels, max_gap_us, max_samples)
    if reason is not None:
        return None, reason
    tracks = {channel: ".".join(row["fields"]["phase"] for row in
                               _events(window["samples"], window["settled_us"], i)[:-1])
              for i, channel in enumerate(channels)}
    if not all(len(track) <= 128 for track in tracks.values()):
        return None, "invalid"
    if logical_delivery is not None:
        timing = _logical_tracks(window["samples"], channels, logical, logical_delivery)
        if timing is None:
            return None, "invalid"
        tracks.update(timing)
    return tracks, None


def compare_closed_canvas_phases(left, right, *, scope, channels, max_gap_us, min_window_us=0,
                                 max_delta_us=None):
    """Project proven CPU submits independently by profile channel into v1.

    channels maps each code-bound channel name to its finite allowed phases in
    declared order. This is an already bounded interval of interest, not a
    global proof of no animation. Default: order and presence only. Timing
    requires the caller to attest equivalent local anchors/time bases and
    bound uncertainty before selecting a tolerance. Do not compare arbitrary
    random idle windows: each channel must cover the same qualified episode.
    Unrelated channels never impose an ordering on one another.
    """
    result = {"status": "not_run", "scope": "owned_cpu_phase_window", "timing": "not_run",
              "channels": {}, "first": None}
    if (not _name(scope) or not _channel_rules(channels)
            or not _integer(max_gap_us, 1, 1_000_000) or not _integer(min_window_us, 0, _MAX_US)
            or (max_delta_us is not None and not _integer(max_delta_us, 0, _MAX_US))):
        return {**result, "first": {"kind": "phase_scope_unverified"}}
    for side, observed in (("left", left), ("right", right)):
        if not _complete(observed, scope, channels, max_gap_us, min_window_us):
            return {**result, "first": {"kind": "phase_window_unverified", "side": side}}
    ids = {side: {"adapter": "owned_canvas", "fingerprint": scope} for side in ("left", "right")}
    specs = phase_events()
    if max_delta_us is not None:
        specs["visual.phase"]["max_delta_us"] = max_delta_us
    for i, name in enumerate(channels):
        a, b = (_events(w["samples"], w["settled_us"], i) for w in (left, right))
        profile = {"id": scope, "events": specs, **ids, "route": [{"expect": row["event"]} for row in a]}
        compared = compare(profile, _trace(ids["left"], a), _trace(ids["right"], b))
        first = compared["first"]
        # Clock deltas are useful during private tests, not necessary in a receipt.
        result["channels"][name] = {"status": compared["status"], "first":
                                    None if first is None else {k: v for k, v in first.items()
                                                                if k not in ("delta_us", "max_delta_us")}}
    statuses = {row["status"] for row in result["channels"].values()}
    result["status"] = "not_run" if "not_run" in statuses else "diff" if "diff" in statuses else "pass"
    if result["status"] != "not_run" and max_delta_us is not None:
        result["timing"] = "compared"
    return result
