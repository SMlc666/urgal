"""Reuse v1 event comparison for independently admitted owned PCM episodes.

The trusted profile supplies the stage names and allowed cue identities. A
stage with measured quiet is different from an unavailable or partial stage.
Only use observed, same-scope software windows after owned source cleanup.
No packet authenticates its source, selects a game, or claims native output.
"""
import re

from compare import compare
from title_channel import _stream

BOUNDARY = "godot_software_stereo_bus_mix"
_TOKEN = re.compile(r"[a-z][a-z0-9_]{0,31}")
_INCOMPLETE = ("capture_gap", "source_unavailable", "receiver_unverified", "unverified")
_TRANSPORT = ("playing", "quiet", "not_started", "stopped", "restarted")


def _name(value):
    return type(value) is str and _TOKEN.fullmatch(value) is not None


def audio_cue_rows(packet, scope, stages, cues):
    """Project one already admitted episode; do not authenticate a packet's scope.

    A malformed packet is distinct from a properly closed coverage gap.
    The trusted caller supplies the stage and cue allowlists.
    """
    return _audio_rows(packet, scope, stages, cues, "cue")


def _audio_rows(packet, scope, stages, values, field):
    if (type(packet) is not dict or packet.get("scope") != scope
            or packet.get("boundary") != BOUNDARY or packet.get("end") is not True):
        return None, "invalid"
    base = {"status", "scope", "boundary", "end"}
    if packet.keys() == base | {"reason"} and packet["status"] == "incomplete":
        reason = packet["reason"]
        return None, reason if type(reason) is str and reason in _INCOMPLETE else "invalid"
    if (packet.keys() != base | {"windows"} or packet["status"] != "observed"
            or type(packet["windows"]) is not list or len(packet["windows"]) != len(stages)):
        return None, "invalid"
    rows = []
    for stage, entry in zip(stages, packet["windows"]):
        if type(entry) is not list or len(entry) != 2 or entry[0] != stage:
            return None, "invalid"
        value = entry[1]
        if value is not None or field == "transport":
            if not _name(value) or value not in values:
                return None, "invalid"
            rows.append({"event": f"audio.{stage}.{field}", "t_us": 0, "fields": {field: value}})
        rows.append({"event": "audio.stage_done", "t_us": 0, "fields": {"stage": stage}})
    return rows, None


def audio_cue_events(stages):
    return _audio_events(stages, "cue")


def _audio_events(stages, field):
    return {**{f"audio.{name}.{field}": {"fields": {field: "str"}} for name in stages},
            "audio.stage_done": {"fields": {"stage": "str"}}}


def compare_closed_audio_cues(left, right, *, scope, stages, cues):
    """Compare ordered finite cue identities, never global loudness or timing.

    Both receivers must independently close every named sampling stage, even
    the ones where the cue is quiet. The caller owns scope and cue/BGM
    separation. Stages are observation boundaries, not a list of actions to
    execute. Unsupported stages and acquisition gaps cannot prove omission.
    """
    return _compare_episode(left, right, scope, stages, cues, "cue")


def compare_closed_audio_transport(left, right, *, scope, stages):
    """Compare admitted software BGM and its retained transport.

    The caller binds this scope to a source expected to continue across
    these stages; an intentional handoff belongs to another scope.
    Neither a song identity nor an unobserved playhead/interval is implied.
    """
    return _compare_episode(left, right, scope, stages, _TRANSPORT, "transport")


def _compare_episode(left, right, scope, stages, values, field):
    result = {"scope": f"owned_software_{field}_episode", "status": "not_run"}
    if (not _name(scope) or type(stages) is not tuple or not 1 <= len(stages) <= 16
            or not all(map(_name, stages)) or len(set(stages)) != len(stages)
            or type(values) is not tuple or not 1 <= len(values) <= 16
            or not all(map(_name, values)) or len(set(values)) != len(values)):
        return {**result, "first": {"kind": f"{field}_scope_unverified"}}
    windows = {}
    for side, packet in (("left", left), ("right", right)):
        windows[side], reason = _audio_rows(packet, scope, stages, values, field)
        if reason is not None:
            return {**result, "first": {"kind": f"{field}_window_unverified", "side": side,
                                        "reason": "unverified" if reason == "invalid" else reason}}
    adapter = "owned_software_cues" if field == "cue" else "owned_software_transport"
    header = {"schema": 1, "adapter": adapter, "fingerprint": scope, "status": "ready"}
    identity = {k: header[k] for k in ("adapter", "fingerprint")}
    profile = {"id": scope, "left": identity, "right": identity, "events": _audio_events(stages, field),
               "route": [{"expect": row["event"]} for row in windows["left"]]}
    return {**result, **compare(profile, *(_stream(header, *windows[side], {"end": True})
                                         for side in ("left", "right")))}
