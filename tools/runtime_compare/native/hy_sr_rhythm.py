"""Scalar wire for the owned, pinned Hy observer. Does not launch/attach."""
from dataclasses import dataclass
from pathlib import Path
import re

from .hy_rhythm_receipt import Judgment, Result, Row, Score, Tier, Trigger, reduce_note

SCRIPT = Path(__file__).with_name("hy_sr_rhythm.js")
EXE_SHA256 = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
STATUS = ("context_unavailable", "trial_mismatch", "phase_unobserved", "trial_unobserved",
          "predictive_input_seen")


class RhythmUnavailable(ValueError):
    """Only emits fixed diagnostics; native exception content is never forwarded."""


def decode_message(message, data, *, target: Row, mode: str) -> Result:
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
    if (type(fields) is not dict
            or fields.keys() != {"trigger", "tier", "score_before", "score_after", "motion"}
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


_QPC_INT_MAX = (1 << 63) - 1
_TRIAL = re.compile(r"[0-9a-f]{32}")
_QPC = re.compile(r"[1-9][0-9]{0,18}")
_MAX_COMMIT_MS = 55  # Same conservative observation budget as the existing first-L reducer.


def _qpc_integer(value):
    if type(value) is not str or not _QPC.fullmatch(value) or int(value) > _QPC_INT_MAX:
        raise RhythmUnavailable("rhythm_commit_clock")
    return int(value)


@dataclass(frozen=True)
class TimedCommit:
    row: Row
    frame: int
    result: Result
    frequency: int
    lower: int
    upper: int
    edge: tuple[int, int] | None = None  # Observer-local (poll ordinal, slot); not a host edge receipt.


class TimedCommitDecoder:
    """One receipt for a caller-authenticated launch and strict raw-QPC fence.

    A caller must obtain its own host QPF and fence on this Windows system and
    bind the nonce to its verified child. Packet fields are not authentication.
    No process operations, input attribution or visual claim happen here.
    """

    def __init__(self, *, trial: str, target: Row, frequency: int, fence: tuple[int, int],
                 match_buffered_edge: bool = False):
        if (type(match_buffered_edge) is not bool or type(trial) is not str or not _TRIAL.fullmatch(trial) or trial == "0" * 32
                or type(target) is not Row or any(type(v) is not int for v in
                    (target.chart, target.index, target.clock, target.lane))
                or target.chart != 1 or not 0 <= target.index < 65536
                or not 0 < target.clock <= 0x7fffffff or not 0 <= target.lane <= 7
                or type(frequency) is not int or not 0 < frequency <= _QPC_INT_MAX
                or type(fence) is not tuple or len(fence) != 2
                or any(type(v) is not int for v in fence)
                or not 0 < fence[0] < fence[1] <= _QPC_INT_MAX):
            raise RhythmUnavailable("rhythm_commit_context")
        self._trial, self._row, self._frequency, self._fence = trial, target, frequency, fence
        self._consumed = False
        self._match_buffered_edge = match_buffered_edge

    def decode(self, message, data):
        if self._consumed:
            raise RhythmUnavailable("rhythm_commit_duplicate")
        if type(message) is not dict or message.get("type") != "send" or data is not None:
            raise RhythmUnavailable("rhythm_commit_message")
        payload = message.get("payload")
        if (type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
                or type(payload["schema"]) is not int
                or payload["schema"] != (3 if self._match_buffered_edge else 2)
                or payload["event"] != "hy.rhythm.key-commit"):
            raise RhythmUnavailable("rhythm_commit_message")
        fields = payload["fields"]
        judgment = {"trigger", "tier", "score_before", "score_after", "motion"}
        required = judgment | {"trial", "generation", "frame", "target", "clock"}
        if self._match_buffered_edge:
            required.add("edge")
        if (type(fields) is not dict or fields.keys() != required
                or type(fields["trial"]) is not str or fields["trial"] != self._trial
                or type(fields["generation"]) is not int or fields["generation"] != self._row.chart
                or type(fields["frame"]) is not int or not 0 < fields["frame"] <= 0x7fffffff):
            raise RhythmUnavailable("rhythm_commit_context")
        target = fields["target"]
        if (type(target) is not dict or target.keys() != {"index", "clock", "lane"}
                or any(type(v) is not int for v in target.values())
                or (target["index"], target["clock"], target["lane"]) !=
                    (self._row.index, self._row.clock, self._row.lane)):
            raise RhythmUnavailable("rhythm_commit_context")
        clock = fields["clock"]
        if (type(clock) is not dict or clock.keys() != {"domain", "frequency", "lower", "upper"}
                or clock["domain"] != "windows.qpc"):
            raise RhythmUnavailable("rhythm_commit_clock")
        frequency, lower, upper = (_qpc_integer(clock[k]) for k in ("frequency", "lower", "upper"))
        if (frequency != self._frequency or not self._fence[0] < lower < upper < self._fence[1]
                or (upper - lower) * 1000 > frequency * _MAX_COMMIT_MS):
            raise RhythmUnavailable("rhythm_commit_clock")
        edge = None
        if self._match_buffered_edge:
            source = fields["edge"]
            if (type(source) is not dict or source.keys() != {"poll", "slot"}
                    or any(type(v) is not int for v in source.values())
                    or not 0 <= source["poll"] <= 63 or source["slot"] != 0):
                raise RhythmUnavailable("rhythm_commit_edge")
            edge = (source["poll"], source["slot"])
        result = decode_message({"type": "send", "payload": {
            "schema": 1, "event": "hy.rhythm.judgment", "fields": {k: fields[k] for k in judgment}
        }}, None, target=self._row, mode="keyboard")
        self._consumed = True
        return TimedCommit(self._row, fields["frame"], result, frequency, lower, upper, edge)
