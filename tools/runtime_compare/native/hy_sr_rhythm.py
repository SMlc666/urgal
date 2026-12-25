"""Scalar wire for the owned, pinned Hy observer. Does not launch/attach."""
from pathlib import Path

from hy_first_l_provenance import (
    BUFFERED_GREAT_REFUSALS, OBSERVED_EDGE_TICK_REFUSALS, Attempt, Edge, NativeCommit, Poll,
    buffered_great_refusal, coarse_bucket_great_observed, certify)
from .windows_game_input import FIRST_L_SUBMISSIONS, FirstLDispatch, FirstLObservedDispatch
from .hy_rhythm_receipt import Judgment, Result, Row, Score, Tier, Trigger, reduce_note

SCRIPT = Path(__file__).with_name("hy_sr_rhythm.js")
EXE_SHA256 = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
STATUS = ("context_unavailable", "trial_mismatch", "phase_unobserved", "trial_unobserved",
          "predictive_input_seen", "first_l_observer_clock_unavailable")
INSTALL_STAGES = frozenset({
    "module_scope", "profile_scope", "session_site", "perform_site", "key_site", "score_site",
    "lane_mapping", "keyboard_site", "keyboard_attach", "canvas_clock", "canvas_site",
    "canvas_draw_site", "canvas_copy_site", "canvas_unlock_site", "canvas_handoff_site",
    "canvas_attach", "rhythm_attach", "flush",
})
INSTALL_REFUSALS = frozenset({"site_ui_unavailable", "site_rhythm_unavailable",
    "site_rhythm_load_unavailable", "site_rhythm_rpc_unavailable",
    *("site_rhythm_" + phase + "_unavailable" for phase in INSTALL_STAGES)})


def install_failure(api):
    # A fixed source stage only. No exception details, code bytes or addresses.
    try:
        phase = api.install_status()
    except Exception:
        phase = None
    return "site_rhythm_" + phase + "_unavailable" if type(phase) is str and phase in INSTALL_STAGES else "site_rhythm_unavailable"


OPPORTUNITY_EVENT = "hy.rhythm.first-l-opportunity"
OPPORTUNITY_STATES = frozenset({"delivered_fresh", "missing", "transport_missing", "stale",
                                "refused", "cadence_noncomparable"})
KEYED_ADMISSION_PREFIX = "keyed_admission:"
COARSE_OBSERVATION = "coarse_bucket_unattributed"
_OBSERVATION_JOIN_STAGES = frozenset(
    f"judgment_join_{reason}" for reason in BUFFERED_GREAT_REFUSALS | {"dispatch_unavailable", "qpc_unverified"})
KEYED_RECEIPT_STAGES = _OBSERVATION_JOIN_STAGES | {
    "terminal_not_read", "producer_complete_not_read", "terminal_payload_refused",
    "judgment_join_refused", "post_join_scope_refused",
}
KEYED_FRESHNESS_REFUSALS = frozenset({"freshness_refused", "freshness_clock_unavailable", "freshness_sample_ahead",
                                      "freshness_trial_expired", "freshness_budget_exceeded"})
KEYED_HOST = KEYED_FRESHNESS_REFUSALS | {"no_callback", "decode_refused", "state_refused", "arming_refused",
                                       "duplicate_refused", "delivered_fresh"}
KEYED_SOURCE = frozenset({"unobserved", "missing", "offered", "refused", "stale",
                          "cadence_noncomparable", "foreground_refused"})
KEYED_NATIVE = frozenset({"unobserved", "native_timeout", "context_unavailable",
                          "phase_unobserved", "trial_unobserved", "first_l_observer_clock_unavailable"})
KEYED_OBSERVED = {
    "no_canvas": "unattributed_great_canvas_unverified",
    "inconclusive": "unattributed_great_motion_unverified",
    "observed_flat": "unattributed_great_flat_observed",
    "observed_excursion_return": "unattributed_great_bounce_observed",
}
KEYED_PRE_SUBMIT = frozenset({"first_l_focus_refused", "first_l_native_refused", "first_l_worker_is_gui",
                              "first_l_layout_refused", "first_l_opportunity_stale", "first_l_clock_refused"})
KEYED_OTHER_DISPATCH = frozenset({"first_l_pair_unverified", "first_l_attempt_used", "dispatch_unobserved"})
KEYED_SUBMISSION = frozenset({"unobserved", *FIRST_L_SUBMISSIONS})


class RhythmUnavailable(ValueError):
    """Only emits fixed diagnostics; native exception content is never forwarded."""


class ObservationJoinRefused(RhythmUnavailable):
    """Typed refinement of the already-refused observation, never a result."""

    def __init__(self, reason):
        super().__init__("first_l_receipt_unverified")
        stage = "judgment_join_" + reason
        self.stage = stage if stage in _OBSERVATION_JOIN_STAGES else "judgment_join_refused"


def decode_message(message, data, *, target: Row, mode: str, opportunity=False, keyed=False) -> Result:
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
                                             and fields.keys() == base | {"opportunity"})
                    or (keyed and mode == "keyboard" and fields.keys() == base | {"keyed_receipt"}))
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


def decode_opportunity(message, data, *, keyed=False, observational=False):
    """Validate the pinned SR01 sample, keeping keyed proof strictly local."""
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise RhythmUnavailable("rhythm_message_unavailable")
    p = message.get("payload")
    if (type(p) is not dict or p.keys() != {"schema", "event", "fields"}
            or type(p["schema"]) is not int or p["schema"] != 1 or p["event"] != OPPORTUNITY_EVENT):
        raise RhythmUnavailable("rhythm_message_unavailable")
    f = p["fields"]
    keys = {"worker", "sequence", "sampled_us", "previous", "current"}
    if keyed:
        keys |= {"window", "tick"}
    if observational:
        keys |= {"clock"}
        if type(f) is dict and f.get("clock") == "winmm_coarse":
            keys |= {"coarse_tick"}
    if (type(f) is not dict or f.keys() != keys
            or (observational and (not keyed or f["clock"] not in ("winmm", "winmm_coarse")))
            or ("coarse_tick" in keys and f["coarse_tick"] is not None and not _integer(f["coarse_tick"]))
            or any(type(f[k]) is not int for k in keys - {"clock", "coarse_tick"})
            or not all(0 < f[k] < 2**32 for k in ("worker", "sequence"))
            or not 0 <= f["sampled_us"] < 2**53
            or not 869395 - 1764 <= f["previous"] < f["current"] <= 869395):
        raise RhythmUnavailable("rhythm_state_unavailable")
    if keyed:
        if not 0 < f["window"] < 2**32 or not 0 <= f["tick"] < 2**32:
            raise RhythmUnavailable("rhythm_state_unavailable")
        return dict(f)
    return f["sampled_us"]


def keyed_offer_time_refusal(armed_us, sampled_us, received_us):
    """Only classify freshness of an already decoded and armed poll receipt."""
    if type(received_us) is not int or not 0 <= received_us < 2**53:
        return "freshness_clock_unavailable"
    if received_us < sampled_us:
        return "freshness_sample_ahead"
    if received_us > armed_us + 32_000_000:
        return "freshness_trial_expired"
    if received_us - sampled_us > 8000:
        return "freshness_budget_exceeded"
    return None


def _keyed_disposition(source, native):
    return (type(source) is str and type(native) is str and source in KEYED_SOURCE and native in KEYED_NATIVE
            and (native not in ("unobserved", "phase_unobserved", "first_l_observer_clock_unavailable")
                 or source == "unobserved")
            and (source not in ("missing", "cadence_noncomparable") or native == "native_timeout")
            and (source != "unobserved" or native != "native_timeout"))


def decode_keyed_terminal(message, data):
    """Diagnostic only. Missing terminal proof cannot imply a source offer."""
    p = message.get("payload") if type(message) is dict and message.get("type") == "send" else None
    if (data is not None or type(p) is not dict or p.keys() != {"schema", "event", "fields"}
            or type(p["schema"]) is not int or p["schema"] != 1 or p["event"] != "hy.rhythm.keyed-terminal"):
        return "unobserved", "unobserved"
    fields = p["fields"]
    if type(fields) is not dict or fields.keys() != {"native", "source"}:
        return "unobserved", "unobserved"
    source, native = fields["source"], fields["native"]
    if native == "unobserved" or not _keyed_disposition(source, native):
        return "unobserved", "unobserved"
    return source, native


def keyed_dispatch(result, submission):
    """Retain known request results without equating OS insertion to delivery."""
    if result is None:
        return "not_requested", "not_reached"
    if type(result) in (FirstLDispatch, FirstLObservedDispatch):
        return "submitted", "returned_full"
    if type(result) is str and result in KEYED_PRE_SUBMIT:
        return result, "pre_submit"
    reason = result if type(result) is str and result in KEYED_OTHER_DISPATCH else "dispatch_unobserved"
    return reason, submission if type(submission) is str and submission in KEYED_SUBMISSION else "unobserved"


def keyed_admission(phase):
    """Allowlisted original keyed failure crumb, never a pass or motion verdict."""
    if type(phase) is not str or not phase.startswith(KEYED_ADMISSION_PREFIX):
        return None
    values = phase[len(KEYED_ADMISSION_PREFIX):].split(":")
    if len(values) not in (5, 6):
        return None
    host, source, native, dispatch, submission = values[:5]
    qualified_submission = (
        (dispatch, submission) in (("not_requested", "not_reached"), ("submitted", "returned_full"))
        or (dispatch in KEYED_PRE_SUBMIT and submission == "pre_submit")
        or (dispatch in KEYED_OTHER_DISPATCH and submission in KEYED_SUBMISSION))
    if native in KEYED_OBSERVED.values():
        if (host, source, dispatch, submission) != ("delivered_fresh", "offered", "submitted", "returned_full"):
            return None
    elif not (host in KEYED_HOST and _keyed_disposition(source, native) and qualified_submission
            and (host not in KEYED_FRESHNESS_REFUSALS | {"no_callback"} or dispatch == "not_requested")):
        return None
    admission = {"host":host, "source":source, "native":native, "dispatch":dispatch, "submission":submission}
    if len(values) == 6:
        if values[5] == COARSE_OBSERVATION:
            if (native not in KEYED_OBSERVED.values()
                    or (host, source, dispatch, submission) != ("delivered_fresh", "offered", "submitted", "returned_full")):
                return None
            return {**admission, "clock_relation": COARSE_OBSERVATION, "host_attributed": False}
        if (values[5] not in KEYED_RECEIPT_STAGES or (host, source, native, dispatch, submission) !=
                ("delivered_fresh", "unobserved", "unobserved", "submitted", "returned_full")):
            return None
        admission["receipt_stage"] = values[5]
        if values[5].removeprefix("judgment_join_") in OBSERVED_EDGE_TICK_REFUSALS:
            # Only the typed base GREAT envelope with independently closed,
            # ordered native buffer/copy structure reached this timing-only
            # refusal. This is not a hit receipt or a comparison score.
            admission["base_score_envelope"] = {"status": "join_unverified", "tier": 3,
                                                "score_before": 0, "score_after": 35}
    return admission


def _integer(value, maximum=0xffffffff):
    return type(value) is int and 0 <= value <= maximum


def _edge(value):
    if (type(value) is not list or len(value) != 4 or value[0] != 0x26
            or type(value[0]) is not int or type(value[1]) is not bool
            or not all(_integer(x) for x in value[2:])):
        raise RhythmUnavailable("first_l_receipt_unverified")
    return Edge(*value)


def decode_keyed(message, data, *, target, offer, dispatch):
    """Join the typed local native record to the strict one-dose fence."""
    fields, times, _ = _decode_keyed(message, data, target, offer, dispatch, observational=False)
    return {k: v for k, v in fields.items() if k != "keyed_receipt"}, times


HIT_PHASE_PREFIX = "hit_phase:"


def hit_phase_marker(side, value):
    """Fixed diagnostic values only; never native-pointer, timestamp or paint inference."""
    if type(value) is not str or not value.startswith(HIT_PHASE_PREFIX + side + ":"):
        return None
    values = value[len(HIT_PHASE_PREFIX + side + ":"):].split(":")
    if (side == "original" and len(values) == 2 and values[0] in ("0", "1", "2", "3", "4")
            and values[1] in ("1", "2", "3", "4", "5")):
        return {"delivered_ticks": "4_plus" if values[0] == "4" else int(values[0]),
                "post_perform_draw_state": int(values[1]), "row_paint": "unverified"}
    if (side == "godot" and len(values) == 2 and values[1] == "0" and len(values[0]) <= 5
            and values[0].isascii() and values[0].isdecimal()):
        credit = int(values[0])
        if str(credit) == values[0] and 0 <= credit <= 33333:
            return {"visual_credit_us": credit, "first_submit_ticks_after_hit": 0, "row_paint": "verified"}
    return None


def keyed_hit_phase(message):
    """Only called after independently validating the existing native join."""
    value = message["payload"]["fields"]["keyed_receipt"].get("hit_phase")
    if (type(value) is list and len(value) == 2 and _integer(value[0], 4)
            and type(value[1]) is int and 1 <= value[1] <= 5):
        return HIT_PHASE_PREFIX + "original:" + ":".join(map(str, value))
    return None


def decode_keyed_observation(message, data, *, target, offer, dispatch):
    """Return native anchor times and clock classification, never an attributable award."""
    _, times, relation = _decode_keyed(message, data, target, offer, dispatch, observational=True)
    return times, relation


def _decode_keyed(message, data, target, offer, dispatch, *, observational):
    score = decode_message(message, data, target=target, mode="keyboard", keyed=True)
    fields = message["payload"]["fields"]
    r = fields.get("keyed_receipt")
    receipt_keys = {"worker", "window", "polls", "consumed", "input_us", "judgment_us"}

    def refuse(reason):
        if observational:
            raise ObservationJoinRefused(reason)
        raise RhythmUnavailable("first_l_receipt_unverified")

    if score.tier is not Tier.GREAT or score.score_delta != 35:
        raise RhythmUnavailable("first_l_receipt_unverified")
    if type(dispatch) is not (FirstLObservedDispatch if observational else FirstLDispatch):
        refuse("dispatch_unavailable")
    if (not all(_integer(n, 2**53 - 1) for n in (dispatch.start_us, dispatch.end_us))
            or type(offer) is not dict
            or not all(_integer(offer.get(k)) for k in ("worker", "window", "sequence", "tick"))
            or not _integer(offer.get("sampled_us"), 2**53 - 1)
            or type(r) is not dict or not (r.keys() in (receipt_keys | {"clock"}, receipt_keys | {"clock", "hit_phase"})
                                           if observational else r.keys() == receipt_keys)
            or not all(_integer(r[k]) and r[k] == offer[k] for k in ("worker", "window"))
            or not all(_integer(r[k], 2**53 - 1) for k in ("input_us", "judgment_us"))):
        raise RhythmUnavailable("first_l_receipt_unverified")
    if (not dispatch.start_us < r["input_us"] < r["judgment_us"] <= dispatch.start_us + 50_000
            or not 0 <= dispatch.start_us - offer["sampled_us"] <= 8000
            or not 0 <= dispatch.end_us - dispatch.start_us <= 8000):
        refuse("qpc_unverified")
    coarse = False
    relation = None
    if observational:
        if r["clock"] not in ("winmm", "winmm_coarse") or offer.get("clock") != r["clock"]:
            raise RhythmUnavailable("first_l_receipt_unverified")
        coarse = r["clock"] == "winmm_coarse"
        if coarse != ("coarse_tick" in offer) or (coarse and offer["coarse_tick"] is not None
                                                     and not _integer(offer["coarse_tick"])):
            raise RhythmUnavailable("first_l_receipt_unverified")
    elif "clock" in offer or not _integer(dispatch.lower_tick):
        raise RhythmUnavailable("first_l_receipt_unverified")
    rows, consumed = r["polls"], r["consumed"]
    if (type(rows) is not list or not 3 <= len(rows) <= 12
            or type(consumed) is not list or len(consumed) != 4
            or not all(_integer(x) for x in consumed[:3])):
        raise RhythmUnavailable("first_l_receipt_unverified")
    polls, matching_stamp, last_us = [], None, offer["sampled_us"]
    for row in rows:
        if (type(row) is not list or len(row) != (6 if coarse else 5)
                or not all(_integer(x) for x in row[:3])
                or not _integer(row[3], 2**53 - 1) or type(row[4]) is not list or len(row[4]) > 2
                or (coarse and row[5] is not None and not _integer(row[5]))):
            raise RhythmUnavailable("first_l_receipt_unverified")
        if not last_us <= row[3] <= dispatch.start_us + 50_000:
            refuse("qpc_unverified")
        frame, ordinal, tick, last_us, edges = row[:5]
        if not observational:
            # Preserve the original strict-mode clock check.
            elapsed_ms = (tick - offer["tick"]) & 0xffffffff
            if abs(elapsed_ms * 1000 - (last_us - offer["sampled_us"])) > 2500:
                raise RhythmUnavailable("first_l_receipt_unverified")
        polls.append(Poll(1, frame, ordinal, tick, 0, tuple(_edge(e) for e in edges), row[5] if coarse else None))
        if [frame, ordinal] == consumed[:2]:
            matching_stamp = last_us
    first_poll = [offer["sequence"], 0, offer["tick"], offer["sampled_us"], []]
    if coarse:
        first_poll.append(offer["coarse_tick"])
    if rows[0] != first_poll or matching_stamp is None:
        raise RhythmUnavailable("first_l_receipt_unverified")
    if not dispatch.start_us < matching_stamp <= r["input_us"] or r["judgment_us"] > last_us:
        refuse("qpc_unverified")
    frame, ordinal, slot, edge = consumed
    commit = NativeCommit(1, frame, "buffered_edge", 3, 0, 35, 5, (ordinal, slot, _edge(edge)))
    if observational:
        # Native ticks only sanity-check the actual buffer sequence, not the host request.
        if reason := buffered_great_refusal(tuple(polls), commit):
            # Only the exact full structural before-empty refusal can be
            # refined by a measured stable coarse bucket. The host request
            # is NOT identified by equality, regardless of which path passed.
            if (reason != "edge_tick_before_empty" or not coarse
                    or matching_stamp < dispatch.end_us
                    or not coarse_bucket_great_observed(tuple(polls), commit,
                                                        dispatch.coarse_before, dispatch.coarse_after)):
                refuse(reason)
            relation = COARSE_OBSERVATION
    else:
        # The last successful drain closes the strict fence. The actual
        # request's timestamp bucket stays inconclusive.
        result = certify(Attempt(1, dispatch.lower_tick, (polls[-1].tick + 1) & 0xffffffff, True, True),
                         tuple(polls), commit)
        if not result.attributed_hit:
            raise RhythmUnavailable("first_l_receipt_unverified")
    return fields, (r["input_us"], r["judgment_us"]), relation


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
