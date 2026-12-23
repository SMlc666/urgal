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


def _name(value):
    return type(value) is str and _TOKEN.fullmatch(value) is not None


def audio_cue_rows(packet, scope, stages, cues):
    """Project one already admitted episode; do not authenticate a packet's scope.

    A malformed packet is distinct from a properly closed coverage gap.
    The trusted caller supplies the stage and cue allowlists.
    """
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
        cue = entry[1]
        if cue is not None:
            if not _name(cue) or cue not in cues:
                return None, "invalid"
            rows.append({"event": f"audio.{stage}.cue", "t_us": 0, "fields": {"cue": cue}})
        rows.append({"event": "audio.stage_done", "t_us": 0, "fields": {"stage": stage}})
    return rows, None


def audio_cue_events(stages):
    return {**{f"audio.{name}.cue": {"fields": {"cue": "str"}} for name in stages},
            "audio.stage_done": {"fields": {"stage": "str"}}}


def compare_closed_audio_cues(left, right, *, scope, stages, cues):
    """Compare ordered finite cue identities, never global loudness or timing.

    Both receivers must independently close every named sampling stage, even
    the ones where the cue is quiet. The caller owns scope and cue/BGM
    separation. Stages are observation boundaries, not a list of actions to
    execute. Unsupported stages and acquisition gaps cannot prove omission.
    """
    result = {"scope": "owned_software_cue_episode", "status": "not_run"}
    if (not _name(scope) or type(stages) is not tuple or not 1 <= len(stages) <= 16
            or not all(map(_name, stages)) or len(set(stages)) != len(stages)
            or type(cues) is not tuple or not 1 <= len(cues) <= 16
            or not all(map(_name, cues)) or len(set(cues)) != len(cues)):
        return {**result, "first": {"kind": "cue_scope_unverified"}}
    windows = {}
    for side, packet in (("left", left), ("right", right)):
        windows[side], reason = audio_cue_rows(packet, scope, stages, cues)
        if reason is not None:
            return {**result, "first": {"kind": "cue_window_unverified", "side": side,
                                        "reason": "unverified" if reason == "invalid" else reason}}
    header = {"schema": 1, "adapter": "owned_software_cues", "fingerprint": scope, "status": "ready"}
    identity = {k: header[k] for k in ("adapter", "fingerprint")}
    profile = {"id": scope, "left": identity, "right": identity, "events": audio_cue_events(stages),
               "route": [{"expect": row["event"]} for row in windows["left"]]}
    return {**result, **compare(profile, *(_stream(header, *windows[side], {"end": True})
                                         for side in ("left", "right")))}
