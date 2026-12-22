"""Replay a bounded, independently provided semantic recording against an owned port.

The trusted caller admits the source and pins its bytes independently. A digest and
matching header do not authenticate gameplay, and replay never observes the original
live. The envelope carries independent ready/offer snapshots and unchanged v1 windows.
"""
from contextlib import contextmanager
from copy import deepcopy
from functools import partial
from hashlib import sha256
from io import BytesIO
import json
import re

from compare import (MAX_ENABLED, MAX_EXPLORE_DEPTH, NAME, Refused, _event, _explore_error,
                     _header, _json, _keys, _match, _require, _state_key, explore, read_trace)

MAX_RECORDING_BYTES = 32 * 1024
_ORIGINS = frozenset({"provided_reference", "generated_fixture"})
_REFUSALS = frozenset({
    "recording_origin", "recording_scope", "recording_size", "recording_pin",
    "recording_shape", "recording_view", "recording_edge", "recording_no_action",
})


def _ready_view(profile, view, admit_state):
    _require(_keys(view, ("state", "enabled", "terminal", "catalog_complete")), "recording_view")
    row = _event(profile, view["state"], None)
    enabled, terminal, complete = (view[k] for k in ("enabled", "terminal", "catalog_complete"))
    _require(row["event"] == "scene.ready"
             and type(enabled) is list and len(enabled) <= MAX_ENABLED
             and all(_match(NAME, name) for name in enabled)
             and len(set(enabled)) == len(enabled)
             and type(terminal) is bool and type(complete) is bool
             and (not terminal or (complete and not enabled))
             and (enabled or terminal or not complete), "recording_view")
    try:
        in_scope = admit_state(deepcopy(row))
    except Exception as err:
        raise Refused("recording_scope") from err
    _require(in_scope is True, "recording_scope")
    return view


def _load(profile, stream, pin, admit_state):
    # This bridge's first scope is semantic-only. Zero-time owned rows must
    # never count as measured time, or silent rows as sampled audio/visual.
    events = profile["events"]
    _require(set(events) == {"scene.ready", "action.accepted"}
             and events["action.accepted"] == {"fields": {"name": "str"}}
             and "max_delta_us" not in events["scene.ready"], "recording_scope")
    raw = stream.read(MAX_RECORDING_BYTES + 1)
    _require(type(raw) is bytes and len(raw) <= MAX_RECORDING_BYTES, "recording_size")
    _require(type(pin) is str and re.fullmatch(r"[0-9a-f]{64}", pin) is not None
             and sha256(raw).hexdigest() == pin, "recording_pin")
    document = _json(raw)
    _require(_keys(document, ("schema", "header", "initial", "steps", "end"))
             and type(document["schema"]) is int and document["schema"] == 1
             and document["end"] is True and type(document["steps"]) is list
             and len(document["steps"]) <= MAX_EXPLORE_DEPTH, "recording_shape")
    header = document["header"]
    _require(_header(profile, "left", header) == "ready", "adapter_unavailable")
    views, edges = [_ready_view(profile, document["initial"], admit_state)], []
    for edge in document["steps"]:
        _require(_keys(edge, ("action", "window", "ready"))
                 and _match(NAME, edge["action"]) and edge["action"] in views[-1]["enabled"]
                 and not views[-1]["terminal"], "recording_edge")
        action, window = edge["action"], edge["window"]
        target = _ready_view(profile, edge["ready"], admit_state)
        _require(type(window) is list and len(window) == 4 and window[0] == header,
                 "recording_edge")
        # The complete v1 reader checks the inner header, clock, fields,
        # newline boundaries, and terminal. No events are synthesized.
        wire = b"".join(json.dumps(row, separators=(",", ":")).encode("ascii") + b"\n" for row in window)
        rows = read_trace(profile, "left", BytesIO(wire))
        _require(len(rows) == 2 and rows[0] == {
            "event": "action.accepted", "t_us": 0, "fields": {"name": action},
        } and rows[1]["event"] == "scene.ready"
                 and _state_key(rows[1]) == _state_key(target["state"]), "recording_edge")
        edges.append((action, wire))
        views.append(target)
    _require(edges, "recording_no_action")
    return header, tuple(views), tuple(edges)


class _RecordedReference:
    def __init__(self, header, views, edges):
        self.header, self._views, self._edges = header.copy(), views, edges
        self._position = 0

    def observe(self):
        # This is a stored view, never a new observation of the original.
        return deepcopy(self._views[self._position])

    @property
    def actions(self):
        if self._position == len(self._edges):
            return {}
        action, _ = self._edges[self._position]
        return {action: partial(self._consume, self._position, action)}

    @contextmanager
    def _consume(self, position, action):
        _require(position == self._position, "explore_action_receipt")
        name, wire = self._edges[position]
        _require(action == name, "explore_action_receipt")
        self._position += 1
        yield BytesIO(wire)


def replay_recorded_reference(profile, stream, start_right, *, source, expected_sha256, admit_state):
    """Validate a closed reference path before opening any owned right session.

    `source` and `expected_sha256` come from a trusted caller's admitted
    provenance, not from the recording. `admit_state` validates the typed
    row against this adapter's scoped semantic values. Both it and
    `start_right` are code-supplied, not file-selected. A path may match while
    the overall catalog remains unverified. No native/stock launch entry point.
    """
    source_ok = type(source) is str and source in _ORIGINS
    result = {"reference_source": source if source_ok else "unverified",
              "comparison_scope": "recorded_semantic_path", "original_live": False}
    try:
        _require(source_ok, "recording_origin")
        _require(callable(admit_state), "recording_scope")
        header, views, edges = _load(profile, stream, expected_sha256, admit_state)
    except (ValueError, OSError, RecursionError) as err:
        reason = str(err) if isinstance(err, Refused) else None
        return {**result, "profile": profile["id"], "status": "not_run",
                "first": {"kind": reason if reason in _REFUSALS else _explore_error(err), "side": "left"},
                "results": [], "frontier": []}

    @contextmanager
    def start_left():
        yield _RecordedReference(header, views, edges)

    report = explore(profile, start_left, start_right, max_edges=len(edges), max_depth=len(edges),
                     report_extra_actions=True)
    for item in report["frontier"]:
        if item["kind"] == "unsupported_action":
            item["kind"] = "recorded_offer_without_window"
    if report["status"] == "pass":
        # Even complete catalogs for a single supplied path cannot establish
        # live-original or comprehensive parity from a stored recording.
        report.update(status="not_run", recorded_path_status="pass", first={"kind": "only_recorded_path"})
    return {**result, **report}
