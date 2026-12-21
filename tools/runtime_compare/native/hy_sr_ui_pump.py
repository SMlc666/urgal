"""Typed admission signal from the owned Hy 32-bit UI pump, not input or pixels."""
from pathlib import Path

from .hy_sr_dispatch import ADAPTER, EXE_SHA256, FINGERPRINT, DispatchUnavailable

SCRIPT = Path(__file__).with_name("hy_sr_ui_pump.js")
RAW_EVENT = "hy.ui.pump"
FIELD_TYPES = {"surface": "str", "start_ready": "bool"}
PROGRESS = frozenset({
    "no_pump", "pump_seen", "common_wait", "wait_context",
    "owner_verified", "title_verified", "panel_verified", "menu_verified", "start_verified", "ready",
})


def decode_message(message, data, t_us):
    """Accept only positive semantic admission and a host receipt timestamp."""
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise DispatchUnavailable("inline_message_unavailable")
    payload = message.get("payload")
    if payload == "context_unavailable":
        raise DispatchUnavailable("inline_context_unavailable")
    if (type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
            or type(payload["schema"]) is not int or payload["schema"] != 1
            or payload["event"] != RAW_EVENT):
        raise DispatchUnavailable("inline_message_unavailable")
    fields = payload["fields"]
    if (type(fields) is not dict or fields.keys() != FIELD_TYPES.keys()
            or type(fields["surface"]) is not str or fields["surface"] != "title"
            or fields["start_ready"] is not True or type(t_us) is not int or not 0 <= t_us < 2**63):
        raise DispatchUnavailable("inline_state_unavailable")
    return {"event": RAW_EVENT, "t_us": t_us, "fields": dict(fields)}


CENSUS_EVENT = "hy.ui.title_candidates"
CENSUS_REASONS = frozenset({
    "no_pump", "title_scope", "input_not_idle", "component_alias",
    "component_binding", "component_inactive", "button_binding", "geometry_unverified",
    "potential_overlap", "missing_membership", "child_vector_unverified",
    "sibling_unverified", "sample_unclosed", "generation_changed", "read_unavailable",
})


def decode_title_census(message, data, t_us):
    """Accept the separate bounded result, never promote it to an input anchor."""
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise DispatchUnavailable("inline_message_unavailable")
    payload = message.get("payload")
    if (type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
            or type(payload["schema"]) is not int or payload["schema"] != 1
            or payload["event"] != CENSUS_EVENT):
        raise DispatchUnavailable("inline_message_unavailable")
    fields = payload["fields"]
    if (type(fields) is not dict or fields.keys() != {"surface", "controls"}
            or fields["surface"] != "title" or type(fields["controls"]) is not list
            or len(fields["controls"]) != 2 or any(type(v) is not str for v in fields["controls"])
            or fields["controls"] != ["start", "free_play"]
            or type(t_us) is not int or not 0 <= t_us < 2**63):
        raise DispatchUnavailable("inline_state_unavailable")
    return {"status": "candidate_pair", "controls": list(fields["controls"])}
