"""Validate the narrow in-process Hy state wire, without launching a game."""
from pathlib import Path
import re

SCHEMA = 5
EXE_SHA256 = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
ADAPTER = "hy_sr_native_v1"
FINGERPRINT = "sha256:" + EXE_SHA256
SCRIPT = Path(__file__).with_name("hy_sr_dispatch.js")
RAW_EVENT = "hy.vm.dispatch"
_ALIAS = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}\Z")

FIELD_TYPES = {
    **{prefix + "_" + field: kind for prefix in ("before", "after")
       for field, kind in (("alias", "str"), ("script", "int"), ("crc", "int"),
                           ("pc", "int"), ("kind", "int"), ("halted", "bool"), ("pending", "bool"))},
    "avg_before_mode": "int", "avg_mode": "int", "yielded": "bool",
    "dbcs_enabled": "bool", "cp932_lead_table": "bool",
    "message_finished": "bool", "message_controls_known": "bool",
    "message_added_cells": "int", "message_cell_delay_units": "int", "user_delay_percent": "int",
    "message_skip_at_observation": "bool", "message_panel_visible": "bool", "message_text_visible": "bool", "message_wait_visible": "bool",
    "novel_finished": "bool", "novel_controls_known": "bool",
    "novel_panel_visible": "bool", "novel_text_visible": "bool", "novel_wait_visible": "bool",
}


class DispatchUnavailable(ValueError):
    """The native producer refused; diagnostics must not contain raw content."""


def _valid(name, kind, value):
    if kind == "str":
        return type(value) is str and _ALIAS.fullmatch(value) is not None
    if kind == "bool":
        return type(value) is bool
    if type(value) is not int:
        return False
    if name == "message_added_cells":
        return -1 <= value <= 512
    if name == "message_cell_delay_units":
        return -1 <= value <= 30000
    if name == "user_delay_percent":
        return -1 <= value <= 100
    if name.endswith("_crc"):
        return 0 <= value < 2**32
    if name.endswith(("_kind", "_mode")):
        return 0 <= value < 256
    return -(2**31) <= value < 2**31


def decode_message(message, data, t_us):
    """Convert one Frida callback to the shared normalizer's scalar source row.

    t_us is supplied by the owned host; it is not native rendering timing.
    """
    if type(message) is not dict or message.get("type") != "send" or data is not None:
        raise DispatchUnavailable("inline_message_unavailable")
    payload = message.get("payload")
    if payload == "context_unavailable":
        raise DispatchUnavailable("inline_context_unavailable")
    if (type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
            or type(payload["schema"]) is not int or payload["schema"] != SCHEMA
            or payload["event"] != RAW_EVENT):
        raise DispatchUnavailable("inline_message_unavailable")
    fields = payload["fields"]
    if (type(fields) is not dict or fields.keys() != FIELD_TYPES.keys()
            or any(not _valid(k, kind, fields[k]) for k, kind in FIELD_TYPES.items())
            or type(t_us) is not int or not 0 <= t_us < 2**63):
        raise DispatchUnavailable("inline_state_unavailable")
    return {"event": RAW_EVENT, "t_us": t_us, "fields": dict(fields)}
