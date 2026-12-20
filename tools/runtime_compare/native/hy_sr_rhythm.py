"""Scalar wire for the owned, pinned Hy observer. Does not launch/attach."""
from pathlib import Path

from .hy_rhythm_receipt import Judgment, Result, Row, Score, Tier, Trigger, reduce_note

SCRIPT = Path(__file__).with_name("hy_sr_rhythm.js")
EXE_SHA256 = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
STATUS = ("context_unavailable", "trial_mismatch", "phase_unobserved", "trial_unobserved",
          "predictive_input_seen")
OPPORTUNITY_EVENT = "hy.rhythm.first-l-opportunity"
OPPORTUNITY_STATES = frozenset({"delivered_fresh", "missing", "transport_missing", "stale",
                                "refused", "cadence_noncomparable"})


class RhythmUnavailable(ValueError):
    """Only emits fixed diagnostics; native exception content is never forwarded."""


def decode_message(message, data, *, target: Row, mode: str, opportunity=False) -> Result:
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise RhythmUnavailable("rhythm_message_unavailable")
    payload = message.get("payload")
    if type(payload) is str and payload in STATUS:
        raise RhythmUnavailable(payload)
    if (type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
            or type(payload["schema"]) is not int or payload["schema"] != 1
            or payload["event"] != "hy.rhythm.judgment"):
        raise RhythmUnavailable("rhythm_message_unavailable")
    fields = payload["fields"]
    base = {"trigger", "tier", "score_before", "score_after", "motion"}
    if (type(fields) is not dict
            or not (fields.keys() == base or (opportunity and mode == "natural"
                                             and fields.keys() == base | {"opportunity"}))
            or fields["motion"] != "unresolved" or type(fields["tier"]) is not int
            or type(fields["score_before"]) is not int or type(fields["score_after"]) is not int):
        raise RhythmUnavailable("rhythm_state_unavailable")
    try:
        trigger, tier = Trigger(fields["trigger"]), Tier(fields["tier"])
        before, after = fields["score_before"], fields["score_after"]
        if (mode not in ("natural", "keyboard")
                or trigger is not (Trigger.TIMEOUT if mode == "natural" else Trigger.BUFFERED_EDGE)
                or before != 0 or after != (0, 0, 8, 35)[tier]):
            raise ValueError()
        # The callback already required these events in sequence; placeholders
        # are local ordering labels, not fabricated native timestamps or IDs.
        return reduce_note(Judgment(target, 1, 3, trigger, tier),
                           Score(target, 1, 2, tier, before, after), ())
    except (ValueError, TypeError, IndexError, AttributeError):
        raise RhythmUnavailable("rhythm_state_unavailable") from None


def decode_opportunity(message, data):
    """Validate the pinned SR01 pre-actuation sample; return its local QPC only."""
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise RhythmUnavailable("rhythm_message_unavailable")
    p = message.get("payload")
    if (type(p) is not dict or p.keys() != {"schema", "event", "fields"}
            or type(p["schema"]) is not int or p["schema"] != 1 or p["event"] != OPPORTUNITY_EVENT):
        raise RhythmUnavailable("rhythm_message_unavailable")
    f = p["fields"]
    if (type(f) is not dict or f.keys() != {"worker", "sequence", "sampled_us", "previous", "current"}
            or any(type(v) is not int for v in f.values())
            or not all(0 < f[k] < 2**32 for k in ("worker", "sequence"))
            or not 0 <= f["sampled_us"] < 2**53
            or not 869395 - 1764 <= f["previous"] < f["current"] <= 869395):
        raise RhythmUnavailable("rhythm_state_unavailable")
    return f["sampled_us"]


def opportunity_result(source, receipt):
    """Only a matching local callback adds delivery evidence to a natural run."""
    if source == "offered":
        return receipt or "transport_missing"
    if receipt is not None:
        return "refused"
    if source in ("missing", "stale", "cadence_noncomparable"):
        return source
    return "refused"


def decode_key_window(message, data):
    """Decode passive opportunity evidence; never infer keyboard delivery or an award."""
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise RhythmUnavailable("rhythm_message_unavailable")
    payload = message.get("payload")
    if type(payload) is str and payload in STATUS:
        raise RhythmUnavailable(payload)
    if (type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
            or type(payload["schema"]) is not int or payload["schema"] != 1
            or payload["event"] != "hy.rhythm.key-window"):
        raise RhythmUnavailable("rhythm_message_unavailable")
    fields = payload["fields"]
    if (type(fields) is not dict
            or fields.keys() != {"clock_source", "best_clean_candidate", "interior_good_interval",
                                 "device_refused", "timing"}
            or fields["clock_source"] not in ("timer", "stream")
            or fields["best_clean_candidate"] not in ("none", "bad", "good", "great")
            or type(fields["interior_good_interval"]) is not bool
            or type(fields["device_refused"]) is not bool
            or fields["timing"] != "future_poll_unbounded"
            or (fields["interior_good_interval"] and fields["best_clean_candidate"] not in ("good", "great"))):
        raise RhythmUnavailable("rhythm_state_unavailable")
    return dict(fields)
