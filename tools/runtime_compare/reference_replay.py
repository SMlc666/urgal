"""Replay a bounded, independently provided recording against an owned port.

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

from compare import (MAX_ENABLED, MAX_EXPLORE_DEPTH, NAME, TOKEN, Refused, _event, _explore_error,
                     _header, _json, _keys, _match, _require, _state_key, explore, read_trace)

MAX_RECORDING_BYTES = 32 * 1024
_ORIGINS = frozenset({"provided_reference", "generated_fixture"})
_REFUSALS = frozenset({
    "recording_origin", "recording_scope", "recording_size", "recording_pin",
    "recording_shape", "recording_view", "recording_edge", "recording_no_action",
    "recording_media_coverage", "recording_initial",
})


def _ready_view(profile, view, admit_state, ready_event):
    _require(_keys(view, ("state", "enabled", "terminal", "catalog_complete")), "recording_view")
    row = _event(profile, view["state"], None)
    enabled, terminal, complete = (view[k] for k in ("enabled", "terminal", "catalog_complete"))
    _require(row["event"] == ready_event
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


def _profile_scope(profile, mode):
    events = profile["events"]
    accept = {"fields": {"name": "str"}}
    if mode == "semantic":
        _require(set(events) == {"scene.ready", "action.accepted"}
                 and events["action.accepted"] == accept
                 and "max_delta_us" not in events["scene.ready"], "recording_scope")
        return "scene.ready", None
    ready = "scene.ready" if "scene.ready" in events else "window.ready"
    ready_fields = {"scene": "str", "selection": "str"} if ready == "scene.ready" else {"page": "str"}
    event = "audio.cue" if mode == "audio" else "visual.transition"
    fields = {"cue": "str", "layer": "str"} if mode == "audio" else {"phase": "str"}
    if mode != "audio" and ready == "window.ready":
        fields["layer"] = "str"
    media = {"fields": fields}
    if mode == "visual_timing":
        spec = events.get(event, {})
        limit = spec.get("max_delta_us") if type(spec) is dict else None
        # Only the attributed intermediate CPU event is timed. Neither
        # logical ready timestamps nor audio presence bits qualify.
        _require(ready == "window.ready" and type(limit) is int and 0 <= limit <= 5_000_000,
                 "recording_scope")
        media["max_delta_us"] = limit
    _require(events == {"action.accepted": accept, ready: {"fields": ready_fields}, event: media},
             "recording_scope")
    return ready, event


def _media_binding(mode, ready_event, admit_media, before, action, target, rows, packet):
    # The caller independently admits the scoped coverage; the canonical
    # packet projection is checked separately even for observed silence/cut.
    try:
        binding = admit_media(deepcopy(before), action, deepcopy(target),
                              deepcopy(rows), deepcopy(packet))
        _require(type(binding) is tuple, "recording_media_coverage")
        if not binding:
            _require(packet is None and len(rows) == 1, "recording_media_coverage")
            return ()
        timed = mode == "visual_timing"
        _require(len(binding) == (4 if timed else 3) and all(type(x) is str for x in binding)
                 and binding[0] == ("visual" if timed else mode) and type(packet) is dict
                 and packet.get("status") == "observed", "recording_media_coverage")
        from generated_explorer_pipe import NATIVE_WINDOW_TIMING_BINDING, _audio_rows, _visual_rows
        if timed:
            # The independent caller attests the basis; a recording's
            # label alone proves nothing. Require a timed intermediate
            # witness, not just a synthetic action/ready pair.
            _require(binding == NATIVE_WINDOW_TIMING_BINDING and packet.get("clock") == binding[3]
                     and type(packet.get("mixed_us")) is int, "recording_media_coverage")
            packet = {k: v for k, v in packet.items() if k != "clock"}
        if mode == "audio":
            _require(binding[1] == "godot_software_stereo_bus_mix" and _match(NAME, binding[2]),
                     "recording_media_coverage")
            projected = _audio_rows(target["state"], packet, binding[2])
        else:
            layer = None if ready_event == "scene.ready" else "entis_native_window_cpu_composite"
            _require(binding[:3] == ("visual", layer or "hy_selector_cpu_submit", "mixed"),
                     "recording_media_coverage")
            projected = _visual_rows(target["state"], packet, layer)
        _require(tuple(rows) == projected, "recording_media_coverage")
        return binding
    except Exception as err:
        raise Refused("recording_media_coverage") from err


def _load(profile, stream, pin, admit_state, mode, admit_media, required_initial):
    ready_event, media_event = _profile_scope(profile, mode)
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
    views, edges, bindings = [_ready_view(profile, document["initial"], admit_state, ready_event)], [], []
    _require(required_initial is None or views[0]["state"]["fields"] == required_initial, "recording_initial")
    for edge in document["steps"]:
        _require(_keys(edge, ("action", "window", "ready") if mode == "semantic"
                       else ("action", "window", "ready", "media"))
                 and _match(NAME, edge["action"]) and edge["action"] in views[-1]["enabled"]
                 and not views[-1]["terminal"], "recording_edge")
        action, window = edge["action"], edge["window"]
        target = _ready_view(profile, edge["ready"], admit_state, ready_event)
        _require(type(window) is list and len(window) in ((4,) if mode == "semantic" else (4, 5)) and window[0] == header,
                 "recording_edge")
        # The complete v1 reader checks the inner header, clock, fields,
        # newline boundaries, and terminal. No events are synthesized.
        wire = b"".join(json.dumps(row, separators=(",", ":")).encode("ascii") + b"\n" for row in window)
        rows = read_trace(profile, "left", BytesIO(wire))
        _require(len(rows) in ((2,) if mode == "semantic" else (2, 3)) and rows[0] == {
            "event": "action.accepted", "t_us": 0, "fields": {"name": action},
        } and rows[-1]["event"] == ready_event
                 and all(row["event"] == media_event for row in rows[1:-1])
                 and _state_key(rows[-1]) == _state_key(target["state"]), "recording_edge")
        if mode != "semantic":
            bindings.append(_media_binding(mode, ready_event, admit_media, views[-1], action,
                                           target, rows[1:], edge["media"]))
        edges.append((action, wire))
        views.append(target)
    _require(edges, "recording_no_action")
    _require(mode == "semantic" or any(bindings), "recording_media_coverage")
    return header, tuple(views), tuple(edges), tuple(bindings)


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


class _MediaRight:
    """Require a matching code-bound observation scope before each dispatch."""
    def __init__(self, session, edges, bindings):
        self._session, self._edges, self._bindings = session, edges, bindings
        self._position = 0

    @property
    def header(self):
        return self._session.header

    def observe(self):
        return self._session.observe()

    @property
    def actions(self):
        return {name: partial(self._consume, name, callback) if callable(callback) else callback
                for name, callback in self._session.actions.items()}

    @contextmanager
    def _consume(self, name, callback):
        pos = self._position
        _require(pos < len(self._edges) and self._edges[pos][0] == name, "explore_media_coverage")
        scope = getattr(self._session, "media_binding", None)
        _require(callable(scope), "explore_media_coverage")
        binding = scope(name)
        expected = self._bindings[pos]
        _require(type(binding) is tuple and binding == expected[:3], "explore_media_coverage")
        if len(expected) == 4:
            time_basis = getattr(self._session, "media_timing_basis", None)
            _require(callable(time_basis) and time_basis(name) == expected[3], "explore_media_coverage")
        with callback() as stream:
            yield stream
        self._position += 1


def replay_recorded_reference(profile, stream, start_right, *, source, expected_sha256, admit_state,
                              mode="semantic", admit_media=None, required_initial=None, continuous=False):
    """Validate a closed reference path before opening any owned right session.

    `source` and `expected_sha256` come from a trusted caller's admitted
    provenance, not from the recording. `admit_state` validates the typed
    row against this adapter's scoped semantic values. Both it and
    `start_right` are code-supplied, not file-selected. The caller can require
    the same starting fields as its independently initialized right. A path may match while
    the overall catalog remains unverified. The opt-in audio and visual modes
    accept generated fixtures only and compare bounded presence/order.
    Visual timing also accepts independently provided recordings with the
    admitted CPU scope and matched typed-consumption time basis. It compares
    elapsed microseconds to the intermediate event, never absolute clocks,
    logical ready times, hardware presentation, or sound output.
    A trusted generated-fixture caller may request one contiguous owned run
    instead of fresh prefix replays. Its factory must attest clean teardown
    even on a refused action. This does not extend the scope of the recording.
    No native/stock launch entry point.
    """
    source_ok = type(source) is str and source in _ORIGINS
    mode_ok = type(mode) is str and mode in ("semantic", "audio", "visual", "visual_timing")
    result = {"reference_source": source if source_ok else "unverified",
              "comparison_scope": f"recorded_{mode}_path" if mode_ok else "unverified", "original_live": False}
    try:
        _require(source_ok, "recording_origin")
        _require(callable(admit_state) and type(continuous) is bool
                 and (not continuous or source == "generated_fixture"), "recording_scope")
        _require(mode_ok and (admit_media is None if mode == "semantic"
                             else (mode == "visual_timing" or source == "generated_fixture")
                             and callable(admit_media)), "recording_scope")
        header, views, edges, bindings = _load(profile, stream, expected_sha256, admit_state,
                                               mode, admit_media, required_initial)
    except (ValueError, OSError, RecursionError) as err:
        reason = str(err) if isinstance(err, Refused) else None
        return {**result, "profile": profile["id"], "status": "not_run",
                "first": {"kind": reason if reason in _REFUSALS else _explore_error(err), "side": "left"},
                "results": [], "frontier": []}

    @contextmanager
    def start_left():
        yield _RecordedReference(header, views, edges)

    @contextmanager
    def start_scoped_right():
        with start_right() as session:
            yield _MediaRight(session, edges, bindings)

    report = explore(profile, start_left, start_right if mode == "semantic" else start_scoped_right,
                     max_edges=len(edges), max_depth=len(edges), report_extra_actions=True,
                     report_event_counts=mode != "semantic", continuous=continuous)
    for item in report["frontier"]:
        if item["kind"] == "unsupported_action":
            item["kind"] = "recorded_offer_without_window"
    if report["status"] == "pass":
        # Even complete catalogs for a single supplied path cannot establish
        # live-original or comprehensive parity from a stored recording.
        report.update(status="not_run", first={"kind": "only_recorded_path"})
    # A complete observed path can match even if the owned adapter cannot
    # qualify either catalog. Every edge still needs closed evidence.
    results = report["results"]
    if len(results) == len(edges) + 1 and all(
            row.get("action_window_status", row["status"]) == "pass" for row in results[1:]):
        report["recorded_path_status"] = "pass"
    return {**result, **report}


def replay_owned_semantic_reference(engine, stream, *, reference_identity, source, expected_sha256,
                                    godot, game, project, port_tree, hy_rhythm_entry=False, entis_named_modal=False):
    """Bind an admitted recording to one ordinary, owned Godot session factory.

    Trusted code supplies the engine, verified staged game, imported Godot
    project and tree, and independent reference identity and recording pin.
    The stream never selects a program, path, adapter, or observation scope.
    Both actual right adapters report incomplete catalogs; this compares only
    typed acceptance/ready evidence, not original-live, timing, or media.
    """
    from adapters import entis_port, hy_port

    _require(type(engine) is str and engine in ("hy", "entis")
             and type(hy_rhythm_entry) is bool and (engine == "hy" or not hy_rhythm_entry)
             and type(entis_named_modal) is bool and (engine == "entis" or not entis_named_modal), "recording_scope")
    _require(_keys(reference_identity, ("adapter", "fingerprint"))
             and _match(NAME, reference_identity["adapter"])
             and _match(TOKEN, reference_identity["fingerprint"]), "recording_origin")
    _require(type(port_tree) is str and re.fullmatch(r"[0-9a-f]{40}", port_tree), "unsupported_fingerprint")

    if engine == "hy":
        adapter, events = hy_port.HY_POINTER_ADAPTER, hy_port._HY_POINTER_EVENTS
        launcher, options = hy_port.start_hy_authored_pointer_port, {"diagnostic": True}
        if hy_rhythm_entry:
            options["rhythm_entry"] = True
        initial = {"scene": "title", "selection": "none"}

        def admit_state(row):
            fields = row["fields"]
            wire = {"scene": fields["scene"]} if fields["selection"] == "none" else fields
            return hy_port._hy_pointer_state(wire, rhythm_entry=hy_rhythm_entry)["fields"] == fields
    elif entis_named_modal:
        adapter, events = entis_port.ENTIS_NAMED_MODAL_ADAPTER, entis_port._ENTIS_NAMED_MODAL_RECORDING_EVENTS
        launcher, options = entis_port.start_entis_authored_input_port, {"named_modal": True}
        initial = {"scene": "title", "modal_depth": 0, "modal_kind": "none"}

        def admit_state(row):
            return entis_port._entis_named_modal_state(row["fields"])["fields"] == row["fields"]
    else:
        adapter, events = entis_port.ENTIS_INPUT_ADAPTER, entis_port._ENTIS_INPUT_EVENTS
        launcher, options = entis_port.start_entis_authored_input_port, {"story_successor": True}
        initial = {"scene": "title", "modal_depth": 0}

        def admit_state(row):
            fields = row["fields"]
            return entis_port._entis_input_state(fields, story_successor=True)["fields"] == fields

    _require(reference_identity["adapter"] != adapter, "recording_origin")
    profile = {"schema": 1, "id": f"{engine}_owned_recorded_semantic", "left": dict(reference_identity),
               "right": {"adapter": adapter, "fingerprint": port_tree},
               "events": events, "route": [{"expect": "scene.ready"}]}
    right = partial(launcher, godot, profile, game, port_tree=port_tree, project=project, **options)
    return replay_recorded_reference(profile, stream, right, source=source, expected_sha256=expected_sha256,
                                     admit_state=admit_state, required_initial=initial)
