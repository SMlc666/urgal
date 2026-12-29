#!/usr/bin/env python3
"""Compare versioned semantic traces without starting or inspecting a process."""
import argparse
from collections import Counter
from contextlib import ExitStack, contextmanager
from io import BytesIO
import hashlib
import json
import re
import sys
from time import monotonic

MAX_BYTES = 8192
MAX_STEPS = 1024
NAME = re.compile(r"[a-z][a-z0-9_.-]{0,63}\Z")
TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\Z")
SIDES = ("left", "right")
KINDS = {"bool": bool, "int": int, "str": str}


class Refused(ValueError):
    """Fixed diagnostics, never arbitrary trace content."""


def scene_state(scene, t_us=0):
    return {"event": "scene.ready", "t_us": t_us, "fields": {"scene": scene}}


def accepted_action(name):
    return {"event": "action.accepted", "t_us": 0, "fields": {"name": name}}


def _stream(*rows):
    return BytesIO(b"".join(json.dumps(row, separators=(",", ":")).encode("ascii") + b"\n" for row in rows))


def _require(ok, reason):
    if not ok:
        raise Refused(reason)


@contextmanager
def leased_action(current, activate, *args, **kwargs):
    """A code-bound callback belongs to its issuing offer, not a later reuse."""
    _require(current(), "explore_action_receipt")
    with activate(*args, **kwargs) as window:
        yield window


def _object(pairs):
    obj = dict(pairs)
    _require(len(obj) == len(pairs), "duplicate_keys")
    return obj


def _json(raw):
    try:
        return json.loads(raw.decode("utf-8"), object_pairs_hook=_object)
    except Refused:
        raise
    except (ValueError, RecursionError) as exc:
        raise Refused("invalid_json") from exc


def _keys(obj, required, optional=()):
    return (type(obj) is dict and set(required) <= obj.keys()
            and obj.keys() <= set(required) | set(optional))


def _match(pattern, value):
    return type(value) is str and pattern.fullmatch(value) is not None


def _us(v):
    return type(v) is int and 0 <= v < 2**63


def _scalar(kind, value):
    if type(value) is not KINDS[kind]:
        return False
    if kind == "str":
        return _match(TOKEN, value)
    return kind != "int" or -(2**63) <= value < 2**63


def _field_types(fields):
    return type(fields) is dict and len(fields) <= 32 and all(
        _match(NAME, k) and type(t) is str and t in KINDS for k, t in fields.items())


def _validate_state_maps(maps, events):
    _require(type(maps) is dict and maps.keys() <= set(SIDES), "state_maps_shape")
    for side in maps.values():
        _require(_keys(side, ("sources", "rules")), "state_side_shape")
        sources, rules = side["sources"], side["rules"]
        _require(type(sources) is dict and 0 < len(sources) <= 32 and all(
            _match(NAME, k) and _field_types(v) for k, v in sources.items()), "state_source_schema")
        _require(type(rules) is list and 0 < len(rules) <= 128, "state_rules_size")
        for rule in rules:
            _require(_keys(rule, ("source", "emit"), ("where", "copy", "values"))
                     and _match(NAME, rule["source"]) and rule["source"] in sources
                     and _match(NAME, rule["emit"]) and rule["emit"] in events, "state_rule_shape")
            origin, target = sources[rule["source"]], events[rule["emit"]]["fields"]
            where, copy, values = (rule.get(k, {}) for k in ("where", "copy", "values"))
            _require(type(where) is dict and all(k in origin and _scalar(origin[k], v)
                                               for k, v in where.items()), "state_rule_conditions")
            _require(type(copy) is dict and type(values) is dict and not copy.keys() & values.keys()
                     and (copy.keys() | values.keys()) == target.keys()
                     and all(type(v) is str and v in origin and origin[v] == target[k] for k,v in copy.items())
                     and all(_scalar(target[k],v) for k,v in values.items()), "state_rule_output")


def normalize_state(profile, side, row):
    """Map a typed observation to a semantic event or ignore an unselected state.

    Does not read a target or drive input. The launcher verifies the game/build
    independently; a tested build's collector fixes its own observation sites.
    """
    _require(type(side) is str and side in SIDES, "state_side_not_declared")
    mapping = profile.get("state_maps", {}).get(side)
    _require(mapping is not None, "state_side_not_declared")
    _require(_keys(row, ("event", "t_us", "fields")) and _us(row["t_us"])
             and _match(NAME, row["event"]) and row["event"] in mapping["sources"], "state_record_shape")
    fields = row["fields"]
    schema = mapping["sources"][row["event"]]
    _require(type(fields) is dict and fields.keys() == schema.keys()
             and all(_scalar(schema[k], v) for k,v in fields.items()), "state_record_fields")
    matches = [r for r in mapping["rules"] if r["source"] == row["event"] and all(
        fields[k] == v for k,v in r.get("where", {}).items())]
    _require(len(matches) <= 1, "ambiguous_state_rules")
    if not matches:
        return None
    rule = matches[0]
    selected = dict(rule.get("values", {}))
    selected.update((k,fields[v]) for k,v in rule.get("copy", {}).items())
    return {"event": rule["emit"], "t_us": row["t_us"], "fields": selected}


def load_profile(stream):
    raw = stream.read(8 * MAX_BYTES + 1)
    _require(len(raw) <= 8 * MAX_BYTES, "profile_too_large")
    p = _json(raw)
    _require(_keys(p, ("schema", "id", "left", "right", "events", "route"), ("state_maps",)),
             "profile_shape")
    _require(type(p["schema"]) is int and p["schema"] == 1, "unsupported_schema")
    _require(_match(NAME, p["id"]), "profile_id")
    for side in SIDES:
        entry = p[side]
        _require(_keys(entry, ("adapter", "fingerprint"))
                 and _match(NAME, entry["adapter"]) and _match(TOKEN, entry["fingerprint"]),
                 "profile_identity")
    events, route = p["events"], p["route"]
    _require(type(events) is dict and 0 < len(events) <= 128
             and type(route) is list and 0 < len(route) <= MAX_STEPS, "profile_size")
    for name, event in events.items():
        _require(_match(NAME, name) and _keys(event, ("fields",), ("max_delta_us",)),
                 "event_schema")
        fields = event["fields"]
        _require(_field_types(fields), "field_schema")
        _require("max_delta_us" not in event or _us(event["max_delta_us"]), "timing_schema")
    for step in route:
        _require(_keys(step, ("expect",), ("where", "then"))
                 and type(step["expect"]) is str and step["expect"] in events, "route_schema")
        where = step.get("where", {})
        fields = events[step["expect"]]["fields"]
        _require(type(where) is dict and all(k in fields and _scalar(fields[k], v)
                                           for k, v in where.items()), "route_fields")
        _require("then" not in step or _match(NAME, step["then"]), "route_action")
    if "state_maps" in p:
        _validate_state_maps(p["state_maps"], events)
    return p


def _lines(stream):
    for _ in range(2 * MAX_STEPS + 3):
        raw = stream.readline(MAX_BYTES + 1)
        if not raw:
            return
        _require(len(raw) <= MAX_BYTES and raw.endswith(b"\n"), "trace_record_boundary")
        yield _json(raw)
    _require(not stream.read(1), "trace_too_large")


def _header(p, side, row):
    _require(_keys(row, ("schema", "adapter", "fingerprint", "status")), "trace_header")
    _require(type(row["schema"]) is int and row["schema"] == 1, "unsupported_schema")
    for k, reason in (("adapter", "unsupported_adapter"), ("fingerprint", "unsupported_fingerprint")):
        _require(row[k] == p[side][k], reason)
    _require(row["status"] in ("ready", "unavailable"), "trace_status")
    return row["status"]


def _event(p, row, previous):
    _require(_keys(row, ("event", "t_us", "fields")), "event_record")
    name, now, fields = row["event"], row["t_us"], row["fields"]
    _require(type(name) is str and name in p["events"], "unsupported_event")
    _require(_us(now) and (now >= previous if previous is not None else now == 0),
             "trace_clock")
    schema = p["events"][name]["fields"]
    _require(type(fields) is dict and fields.keys() == schema.keys()
             and all(_scalar(schema[k], v) for k, v in fields.items()), "event_fields")
    return row


def _done(row):
    return _keys(row, ("end",)) and row["end"] is True


def read_trace(profile, side, stream):
    """Read a completed trace; an orderly short route differs from truncation."""
    rows = iter(_lines(stream))
    header = _header(profile, side, next(rows, None))
    if header == "unavailable":
        _require(next(rows, _EOF) is _EOF, "unavailable_has_records")
        raise Refused("adapter_unavailable")
    previous = None
    events = []
    for row in rows:
        if _done(row):
            # A JSON null row after the terminal is still a record.
            _require(next(rows, _EOF) is _EOF, "trace_after_end")
            return events
        events.append(_event(profile, row, previous))
        previous = row["t_us"]
    raise Refused("trace_missing_end")


_EOF = object()


def _mismatch(profile, rows, i):
    step = profile["route"][i]
    expected = step["expect"]
    if i == len(rows):
        return "missing_event", {}
    seen = rows[i]["event"]
    if seen != expected:
        # Report only the first broken waypoint, not speculative downstream diffs.
        if any(row["event"] == expected for row in rows[i + 1:]):
            kind = "wrong_order" if any(s["expect"] == seen for s in profile["route"][i + 1:]) else "unexpected_event"
        else:
            kind = "missing_event"
        return kind, {"observed": seen}
    wrong = sorted(k for k, v in step.get("where", {}).items() if rows[i]["fields"][k] != v)
    return ("wrong_payload", {"fields": wrong}) if wrong else None


def _result(profile):
    return {"profile": profile["id"], "status": "not_run",
            "counts": {"expected": len(profile["route"]), "left": None, "right": None, "compared": 0},
            "first": None}


def compare(profile, left, right):
    result = _result(profile)
    traces = {}
    for side, stream in zip(SIDES, (left, right)):
        try:
            traces[side] = read_trace(profile, side, stream)
        except (Refused, OSError) as err:
            result["first"] = {"kind": str(err) if isinstance(err, Refused) else "read_error", "side": side}
            return result
        result["counts"][side] = len(traces[side])
    return _compare_traces(profile, result, traces)


def _compare_traces(profile, result, traces, excluded_payload=(), *, structure_only=False):
    for side in SIDES:
        result["counts"][side] = len(traces[side])

    def diff(kind, i, event, **extra):
        result.update(status="diff", first={"kind": kind, "step": i, "event": event, **extra})
        return result

    for i, step in enumerate(profile["route"]):
        event = step["expect"]
        for side in SIDES:
            mismatch = _mismatch(profile, traces[side], i)
            if mismatch:
                kind, details = mismatch
                return diff(kind, i, event, side=side, **details)
        if structure_only:
            result["counts"]["compared"] += 1
            continue
        a, b = traces["left"][i], traces["right"][i]
        wrong = sorted(k for k in a["fields"] if (i, k) not in excluded_payload and a["fields"][k] != b["fields"][k])
        if wrong:
            return diff("wrong_payload", i, event, fields=wrong)
        tolerance = profile["events"][event].get("max_delta_us")
        delta = b["t_us"] - a["t_us"]
        if tolerance is not None and abs(delta) > tolerance:
            return diff("late_event", i, event, side="right" if delta > 0 else "left",
                        delta_us=abs(delta), max_delta_us=tolerance)
        result["counts"]["compared"] += 1
    for side in SIDES:
        if len(traces[side]) > len(profile["route"]):
            i = len(profile["route"])
            return diff("unexpected_event", i, traces[side][i]["event"], side=side)
    result["status"] = "pass"
    return result


def replay(profile, side, stream, actions):
    """Trusted launcher API for one owned run, not a CLI that executes profile data.

    The caller supplies a live normalized trace reader and its adapter's bound,
    code-defined actions. It owns process startup, observation timeouts and
    shutdown. Events are never supplied to or evaluated by action callables.
    """
    steps = profile["route"]
    _require(side in SIDES and type(actions) is dict and all(
        step["then"] in actions and callable(actions[step["then"]])
        for step in steps if "then" in step), "unsupported_action")
    rows = iter(_lines(stream))
    state = _header(profile, side, next(rows, None))
    _require(state == "ready", "adapter_unavailable")
    previous = None
    events = []
    for step in steps:
        row = next(rows, _EOF)
        _require(row is not _EOF and not _done(row), "replay_missing_event")
        _event(profile, row, previous)
        _require(row["event"] == step["expect"] and all(
            row["fields"][k] == v for k, v in step.get("where", {}).items()), "replay_wrong_event")
        events.append(row)
        previous = row["t_us"]
        if "then" in step:
            actions[step["then"]]()
    _require(_done(next(rows, _EOF)) and next(rows, _EOF) is _EOF, "replay_bad_terminal")
    return events


# Keep generated/live harnesses bounded independently of the fixed-route CLI.
MAX_EXPLORE_EDGES = 64
MAX_EXPLORE_DEPTH = 8
MAX_ENABLED = 96  # bounded live native catalogs, e.g. Hy configuration has >16 controls
MAX_ACTION_EVENTS = 128
MAX_EVENT_COUNT_DIFFS = 8
EXPLORE_REASONS = frozenset({
    "trace_header", "unsupported_schema", "unsupported_adapter", "unsupported_fingerprint",
    "trace_status", "adapter_unavailable", "explore_action_registry", "explore_view",
    "explore_state", "explore_enabled", "event_record", "unsupported_event", "trace_clock",
    "event_fields", "trace_missing_end", "trace_record_boundary", "trace_too_large",
    "trace_after_end", "unavailable_has_records", "duplicate_keys", "invalid_json",
    "explore_window_size", "explore_action_receipt", "explore_settlement",
    "explore_unobserved_frontier", "explore_catalog_complete", "explore_media_coverage",
})


def _explore_error(err):
    # A user-supplied adapter/stream may carry an exception message. Report
    # only known diagnostics, never raw output or an OS error message.
    reason = str(err) if isinstance(err, Refused) else None
    return reason if reason in EXPLORE_REASONS else "adapter_error"


def _state_key(row):
    return row["event"], tuple(sorted(row["fields"].items()))


def _discovery_view(profile, session, *, include_catalog=False):
    """Read attested stable state and enabled actions without sending input."""
    view = session.observe()
    _require(_keys(view, ("state", "enabled", "terminal"), ("catalog_complete",)), "explore_view")
    complete = view.get("catalog_complete", False)
    _require(type(complete) is bool, "explore_catalog_complete")
    # The existing trace validator requires t_us=0 for a first row.
    row = _event(profile, view["state"], None)
    _require(row["event"] != "action.accepted", "explore_state")
    enabled, terminal = view["enabled"], view["terminal"]
    _require(type(enabled) is list and len(enabled) <= MAX_ENABLED
             and all(_match(NAME, action) for action in enabled)
             and type(terminal) is bool and not (terminal and enabled), "explore_enabled")
    # A known partial view may still corroborate a closed action's state.
    # Do not turn absent evidence, or an empty complete non-leaf, into that.
    _require(enabled or terminal or (include_catalog and view.get("catalog_complete") is False),
             "explore_unobserved_frontier")
    # Preserve duplicates so they cannot collapse into a trusted singleton.
    state = _state_key(row), tuple(sorted(enabled)), terminal
    return (*state, complete) if include_catalog else state


def _same_settlement(views, *, compare_terminal=True):
    left, right = (views[side] for side in SIDES)
    return left[0] == right[0] and (not compare_terminal or left[2] == right[2])


def _recheck_views(observe, sessions, views):
    for side in SIDES:
        try:
            if observe(sessions[side]) != views[side]:
                return {"kind": "action_view_changed", "side": side}
        except (Refused, OSError) as err:
            return {"kind": _explore_error(err), "side": side}
    return None


def _catalog_issue(session, view):
    # An absent offer or a terminal assertion is only negative evidence
    # within a complete, unambiguous, code-mapped catalog.
    _, enabled, _, complete = view
    if not complete:
        return "action_catalog_incomplete"
    if len(set(enabled)) != len(enabled):
        return "action_catalog_ambiguous"
    if any(not callable(session.actions.get(name)) for name in enabled):
        return "action_catalog_unsupported"
    return None


def _extra_action_check(sessions, views):
    """Compare fresh catalogs in one scene, or return None for a proven terminal mismatch."""
    for side in SIDES:
        issue = _catalog_issue(sessions[side], views[side])
        if issue:
            return "not_run", {"kind": issue, "side": side}
    if not _same_settlement(views):
        return None
    extra = sorted(set(views["right"][1]) - set(views["left"][1]))
    if any(not callable(sessions["left"].actions.get(name)) for name in extra):
        return "not_run", {"kind": "action_catalog_unsupported", "side": "left"}
    if extra:
        return "diff", {"kind": "extra_enabled_actions", "side": "right", "actions": extra}
    return "pass", None


def _aligned_payload_pairs(traces, keys):
    # Whole-window type order plus scope-bound identities for repeats.
    # Equal totals alone cannot align missing, reordered or ambiguous rows.
    left, right = (traces[side] for side in SIDES)
    if len(left) != len(right):
        return None
    repeats = Counter(row["event"] for row in left)
    seen = set()
    for a, b in zip(left, right):
        name = a["event"]
        if name != b["event"]:
            return None
        fields = keys.get(name)
        if fields is None:
            if repeats[name] > 1:
                return None
        else:
            av, bv = (tuple(row["fields"][field] for field in fields) for row in (a, b))
            key = name, av
            if av != bv or key in seen:
                return None
            seen.add(key)
    return tuple(enumerate(zip(left[1:-1], right[1:-1]), 1))


def _aligned_payload_positions(traces, keys, excluded):
    changes = []
    for i, (a, b) in _aligned_payload_pairs(traces, keys) or ():
        wrong = tuple(sorted(k for k in a["fields"] if (i, k) not in excluded and a["fields"][k] != b["fields"][k]))
        if wrong:
            changes.append((i, a["event"], wrong))
    return tuple(changes)


def _independent_payload_positions(traces, keys, excluded):
    # Caller has already established identical full event-type order and
    # closed matching semantic boundaries. Only explicitly keyed event types
    # may have independent identity when another type remains unaligned.
    groups = {}
    for i, (a, b) in enumerate(zip(traces["left"][1:-1], traces["right"][1:-1]), 1):
        if a["event"] in keys:
            groups.setdefault(a["event"], []).append((i, a, b))
    changes = []
    for name, group in groups.items():
        identities = [tuple(row["fields"][field] for field in keys[name])
                      for _, row, _ in group]
        peer = [tuple(row["fields"][field] for field in keys[name])
                for _, _, row in group]
        if (identities != peer or len(set(identities)) != len(identities)
                or any("unverified" in identity for identity in identities)):
            continue
        for i, a, b in group:
            wrong = tuple(sorted(k for k in a["fields"] if (i, k) not in excluded
                                 and a["fields"][k] != b["fields"][k]))
            if wrong:
                changes.append((i, name, wrong))
    return tuple(sorted(changes))


def _payload_coverage(traces, declarations):
    if declarations is None:
        return ()
    gaps = {}
    for side in SIDES:
        for i, row in enumerate(traces[side][1:-1], 1):
            fields = tuple(sorted(k for k in declarations.get(row["event"], ()) if row["fields"][k] == "unverified"))
            if fields:
                gaps.setdefault((i, row["event"]), {})[side] = fields
    return tuple((i, name, fields.get("left", ()), fields.get("right", ())) for (i, name), fields in sorted(gaps.items()))


def _optional_domain_projection(traces, domains, ordered_markers=()):
    if domains is None:
        return traces, (), None
    omitted = set(domains)
    unknown = []
    for marker, members in sorted(domains.items()):
        status = {}
        for side in SIDES:
            rows = traces[side]
            names = [row["event"] for row in rows]
            marks = [i for i, name in enumerate(names) if name == marker]
            events = [i for i, name in enumerate(names) if name in members]
            # Metadata must close an independent, bounded interior domain.
            # It can never mask an action receipt or settled state.
            if (len(marks) != 1 or not 0 < marks[0] < len(rows) - 1
                    or any(i == 0 or i >= marks[0] for i in events)):
                return None, (), side
            observed = rows[marks[0]]["fields"]["status"]
            if observed not in ("observed", "unverified") or observed == "unverified" and events:
                return None, (), side
            if marker in ordered_markers and any("unverified" in rows[i]["fields"].values() for i in events):
                # An explicitly complete symbolic sequence must signal a
                # missing value with its whole-domain marker, not an
                # apparently observed unknown member.
                return None, (), side
            status[side] = observed
        if "unverified" in status.values():
            omitted.update(members)
            unknown.append((marker, status["left"], status["right"]))
    return ({side: [row for row in traces[side] if row["event"] not in omitted] for side in SIDES},
            tuple(unknown), None)


def _ordered_domain_difference(traces, domains, ordered_markers, domain_coverage):
    # An opt-in complete symbolic sequence can differ even when repeated
    # event identities cannot be aligned. Compare the sequence itself,
    # not any purported corresponding occurrence or clock.
    unknown_markers = {marker for marker, _, _ in domain_coverage}
    for marker in ordered_markers:
        if marker in unknown_markers:
            continue
        members = domains[marker]
        left, right = (tuple(_state_key(row) for row in traces[side] if row["event"] in members)
                       for side in SIDES)
        if left != right:
            return {"kind": "domain_sequence_mismatch", "event": marker}
    return None


def _window_proof(profile, first, traces, aligned_payload_keys, excluded_payload, coverage, *,
                  raw_traces=None, domain_coverage=()):
    # Replay the same ordered typed evidence, even for a matching window.
    # Keep the verdict, including timing class/side, but not raw time values.
    # The comparison itself still enforces the declared timing tolerances.
    signature = {key: value for key, value in (first or {}).items() if key != "delta_us"}
    ordered = [[(row["event"], row["fields"]) for row in traces[side]] for side in SIDES]
    # The projection only limits comparison, never the replay checkpoint.
    evidence = ([[(row["event"], row["fields"]) for row in raw_traces[side]] for side in SIDES]
                if raw_traces is not None else ordered)
    digest = hashlib.sha256(json.dumps(evidence, sort_keys=True, separators=(",", ":")).encode()).digest()
    # If the typed sequences agree, every timed occurrence is independently
    # aligned by its position. Preserve all tolerance classifications, not just
    # the first difference: a later timing regression cannot silently drift
    # while replaying a previously differing prefix. Do not align after a
    # payload/count/order disagreement, and never require exact wall times.
    timing = ()
    if coverage is not None and ordered[0] == ordered[1]:
        timing = tuple((i, a["event"], "right" if delta > 0 else "left")
                       for i, (a, b) in enumerate(zip(traces["left"], traces["right"]))
                       if (limit := profile["events"][a["event"]].get("max_delta_us")) is not None
                       and abs(delta := b["t_us"] - a["t_us"]) > limit)
    payload = _aligned_payload_positions(traces, aligned_payload_keys, excluded_payload) \
        if first and aligned_payload_keys is not None else ()
    return signature, digest, timing, payload, coverage, domain_coverage


def _event_count_diffs(traces):
    # Count interior observations only, not their order, identity or cause.
    # The accepted-action and settled-state boundary rows are checked elsewhere.
    left, right = (Counter(row["event"] for row in traces[side][1:-1]) for side in SIDES)
    changes = [{"event": name, "left": left[name], "right": right[name]}
               for name in sorted(left.keys() | right.keys()) if left[name] != right[name]]
    return ({"entries": changes[:MAX_EVENT_COUNT_DIFFS],
             "omitted_event_types": max(0, len(changes) - MAX_EVENT_COUNT_DIFFS)} if changes else {})


def _read_action_trace(profile, side, callback):
    # A context can suppress a failed read during teardown. Each action
    # must still provide its own complete window, never stale peer/prior rows.
    rows = None
    with callback() as stream:
        rows = read_trace(profile, side, stream)
    _require(rows is not None, "explore_action_receipt")
    return rows


def _explore_action(profile, sessions, views, action, *, observe, event_counts=None, report_extra_actions=False,
                    aligned_payload_keys=None, unverified_payload_fields=None, optional_event_domains=None,
                    ordered_event_domains=()):
    callbacks = {side: sessions[side].actions.get(action) for side in SIDES}
    for side, fn in callbacks.items():
        if not callable(fn):
            return "not_run", {"kind": "unsupported_action", "side": side}, None
    for side in SIDES:
        count = views[side][1].count(action)
        if count != 1:
            if not count and report_extra_actions:
                issue = _catalog_issue(sessions[side], views[side])
                if issue:
                    return "not_run", {"kind": issue, "side": side}, None
            kind = "ambiguous_action" if count > 1 else "action_missing"
            return ("not_run" if count else "diff"), {"kind": kind, "side": side}, None

    traces, reached = {}, {}
    for side in SIDES:
        try:
            # The other side may have moved while this one was collecting.
            if observe(sessions[side]) != views[side]:
                return "not_run", {"kind": "action_view_changed", "side": side}, None
            rows = _read_action_trace(profile, side, callbacks[side])
            _require(2 <= len(rows) <= MAX_ACTION_EVENTS, "explore_window_size")
            _require(rows[0] == {"event": "action.accepted", "t_us": 0,
                                  "fields": {"name": action}}
                     and all(row["event"] != "action.accepted" for row in rows[1:]),
                     "explore_action_receipt")
            reached[side] = observe(sessions[side])
            _require(_state_key(rows[-1]) == reached[side][0], "explore_settlement")
            traces[side] = rows
        except (Refused, OSError) as err:
            return "not_run", {"kind": _explore_error(err), "side": side}, None

    raw_traces = traces
    traces, domain_coverage, bad_side = _optional_domain_projection(traces, optional_event_domains, ordered_event_domains)
    if bad_side is not None:
        return "not_run", {"kind": "explore_media_coverage", "side": bad_side}, None
    coverage = _payload_coverage(traces, unverified_payload_fields)
    excluded = ()
    structure_only = False
    if coverage or domain_coverage:
        # Never mask fields across unmatched occurrences or different
        # settlements. The accepted/settled boundaries are always strict.
        if not _same_settlement(reached, compare_terminal=not report_extra_actions):
            return "diff", {"kind": "state_mismatch"}, None
        if not _same_settlement(reached):
            # An optional domain cannot erase an independently verified
            # terminal disagreement. Unverified terminal claims still block.
            if domain_coverage and report_extra_actions:
                changed = _recheck_views(observe, sessions, reached)
                if changed is not None:
                    return "not_run", changed, None
                if _extra_action_check(sessions, reached) is None:
                    return "diff", {"kind": "state_mismatch"}, None
            return "not_run", {"kind": "explore_media_coverage"}, None
        excluded = {(i, field) for i, _, left, right in coverage for field in (*left, *right)}
        if coverage and _aligned_payload_pairs(traces, aligned_payload_keys) is None:
            # Both streams still attest actual event presence and order.
            # Compare that structure first; only explicitly keyed, wholly
            # matched groups can prove an independent payload difference.
            structure_only, coverage = True, None

    # Use observed reference event order, not a handwritten route. Never
    # substitute peer values for unavailable fields in the retained evidence.
    dynamic = {**profile, "route": [{"expect": row["event"]} for row in traces["left"]]}
    result = _compare_traces(dynamic, _result(dynamic), traces, excluded, structure_only=structure_only)
    status, first = result["status"], result["first"]
    if structure_only and status == "pass":
        # No cross-group or timing correspondence. Unknown groups remain
        # unaligned even if another independently keyed group proves a diff.
        independent = _independent_payload_positions(traces, aligned_payload_keys, excluded)
        if independent:
            i, name, wrong = independent[0]
            status, first = "diff", {"kind": "wrong_payload", "step": i, "event": name, "fields": list(wrong)}
        elif ordered_event_domains:
            # Keep the other unaligned groups unknown; report only a
            # verified complete domain sequence mismatch.
            first = _ordered_domain_difference(traces, optional_event_domains, ordered_event_domains, domain_coverage)
            if first is not None:
                status = "diff"
    if (structure_only or coverage or domain_coverage) and status == "pass":
        # Optional occurrence identity may remain unaligned even when the
        # accepted action and independently observed semantic successor
        # agree. Keep the unavailable observation explicit, but do not
        # discard that successor if its fresh view and cleanup also close.
        status, first = "not_run", {"kind": "explore_media_coverage"}
    if not _same_settlement(reached, compare_terminal=not report_extra_actions):
        return "diff", first or {"kind": "state_mismatch"}, None
    if status == "diff" or structure_only or coverage or domain_coverage or report_extra_actions:
        # The left may have moved while the right was settling. Keep any
        # already observed window diff, but don't use a stale successor.
        changed = _recheck_views(observe, sessions, reached)
        if changed is not None:
            return (status, first, None) if status == "diff" else ("not_run", changed, None)
    if report_extra_actions:
        catalog = _extra_action_check(sessions, reached)
        if catalog is None:
            return "diff", first or {"kind": "state_mismatch"}, None
    if status == "diff" and event_counts is not None:
        event_counts.update(_event_count_diffs(traces))
    # Legacy catalog mode can preserve a single closed-window discrepancy
    # when one terminal claim is unverified; do not expand it into a list.
    keys = aligned_payload_keys if not structure_only and _same_settlement(reached) else None
    checkpoint = (reached, _window_proof(profile, first, traces, keys, excluded, coverage,
                                          raw_traces=raw_traces, domain_coverage=domain_coverage))
    if report_extra_actions:
        checkpoint += (catalog,)
    return status, first, checkpoint


def explore(profile, start_left, start_right, *, max_edges=MAX_EXPLORE_EDGES, max_depth=MAX_EXPLORE_DEPTH,
            prepare_right_first=False, report_event_counts=False, report_extra_actions=False,
            continuous=False, aligned_payload_keys=None, unverified_payload_fields=None, prune_unpaired_actions=False,
            optional_event_domains=None, ordered_event_domains=(), fair_branches=False,
            time_budget_seconds=None, frontier_hints=()):
    """Discover and compare a bounded original-led action tree.

    Only a trusted local harness calls this API. The factories return context
    managers that own a fresh, prepared reference/port session per branch.
    A session supplies its normalized v1 `header`, `observe()` (one
    validated state row at t_us=0, enabled-action list, and a
    `terminal` attestation for a known leaf), and a dict of code-bound
    zero-argument `actions`. Each action returns a context-managed v1
    trace for exactly that accepted action, closed at the next stable
    state. Its first row is `action.accepted` at t_us=0 with fields
    {"name": action}; the final row matches the fresh stable state. Adapters own
    provenance, timeouts, complete observations, and cleanup. A trusted
    caller may prepare a safely parked right side before opening the left.
    Readiness and actions still follow the left side first. Profiles do not
    select open order or supply executable actions. A differing edge can
    lead to another action only from the same independently ready state
    and with its bounded evidence reproduced on replay. No unbounded search.

    A trusted caller may opt into `continuous` for sessions that support
    multiple closed actions without restarting. A sole freshly observed
    successor can retain the pair only if it would be selected next by the
    same frontier ordering. Older paths win ties. This measures one
    contiguous execution, not reproducibility across launches. If a fresh
    pair is needed, replay still
    checks every prefix. A missing/failed prefix proof preserves its typed
    first reason and the bounded `replay_at` prefix, not a fabricated change.
    Only a different observed checkpoint is `replay_changed`.
    The entire retained segment is provisional until
    both contexts exit successfully. Trusted sessions whose ordinary close
    can return after reaping a broken process may supply verify_retained_close()
    to verify teardown before publishing new retained action checkpoints. If
    that proof fails, the unsealed segment is blocked at entry; a separately
    observed terminal action verdict without a checkpoint survives, without
    certifying its prefix or discovering descendants. Ordinary context teardown
    failures still discard the segment. No profile field opts in.

    A trusted caller can opt into `report_event_counts` for additional
    `event_count_diffs` on a fully closed, same-settlement differing edge.
    It lists only unequal interior event-type totals (reference left, port
    right), up to eight types, and how many types were omitted by that cap.
    Counts make no claim about which occurrence was missing or extra; equal
    totals do not imply equivalence. The first strict verdict is unchanged.

    A trusted harness may opt into `aligned_payload_keys` (a dictionary
    mapping event names to tuples of declared, scope-bound identity fields).
    Only complete same-state windows with identical event-type order and
    equal unique identities for every repeated type can list additional
    changed payload positions. An empty dictionary admits unique types
    only. The report contains up to eight positions and field names, never
    values, identity or inferred matches after an insertion or reorder.

    A code-supplied unverified_payload_fields declaration can opt individual
    string fields into an explicit "unverified" marker, only on untimed
    events with separately declared payload identity keys. On fully closed,
    aligned windows those fields are not_run; independent known differences
    survive. A different declared event order/count can still differ, without
    aligning those fields. When complete event-type order still agrees,
    an explicitly keyed type whose own identities are unique and match
    in order can prove a known payload difference even if another type
    is unaligned. No cross-type or timing inference, additional aligned
    payload list, or equivalence claim is made in that case.
    Unaligned optional observations alone do not
    block the semantic successor if both accepted/settled boundaries agree,
    fresh views recheck and teardown seals the action; the unavailable
    observation remains not_run and its actual typed evidence is replayed.
    This never aligns clocks or replays a manufactured value.

    A trusted caller may separately declare optional_event_domains, a
    dictionary of untimed coverage-event names to non-overlapping, untimed
    domain event types. Each closed action must carry exactly one interior
    marker per declared domain, after its domain events, with fields
    {"status": "observed"|"unverified"}. Observed may mean a known empty
    domain; unverified must carry no event in that domain on that side.
    Metadata never participates in event comparison. When either side is
    unverified, that domain alone is not_run and omitted from both comparison
    projections; all other events remain strict. The complete raw typed
    evidence is still hashed into replay proof. No marker can stand in for
    ordinary receipt/settlement, an observed event, or unknown-as-absence.

    An explicit ordered_event_domains tuple may select those optional
    coverage markers for which the caller attests a complete, untimed,
    ordered symbolic sequence of fully known rows on both sides. These
    domains cannot declare separately unverified member fields or emit
    the reserved unverified value under an observed marker; use their
    whole-domain marker instead. When another domain leaves occurrence
    alignment unavailable, unequal complete sequences can prove a domain
    discrepancy even with repeated identity keys. No individual
    occurrence, relative timing, or unverified-domain equality is inferred.

    With `report_extra_actions`, `catalog_complete: True` attests the whole
    enabled catalog and the meaning of `terminal` for the compared flow,
    not just known candidates or an ended measurement window. Both catalogs
    must qualify before comparing terminal flags or reporting an extra
    port-only offer. An explicit False allows an empty nonterminal view
    to corroborate the scene without asserting absent actions. Positive
    offers still need matching unique bindings before either side acts.
    Unverified catalogs do not erase a closed window or imply a pass.
    Replay must reproduce the catalog check; no port-only action is queued.

    With the explicit `prune_unpaired_actions` option, a freshly checked
    same-scene pair need not reopen merely to refuse a uniquely offered,
    locally bound reference action for which the peer has no code-bound
    handler. Preserve that known unsupported path on the frontier (side
    right), not a missing product action or a tested result. A partial
    catalog is no evidence of an absent offer: any callable peer handler
    stays eligible for the existing strict check. Unknown local names
    remain counted, never reported. The closed checkpoint binds this
    dispatch plan on replay; a changed registry invalidates the replay.
    Pruned paths do not consume execution budget and may leave a sole
    retained successor. New frontier evidence requires successful teardown.

    With fair_branches, prioritize newly observed action coverage before
    repeating branches with the same validated pair of typed source views
    and unique offer. Only a sealed action window contributes evidence;
    independently unverified domains remain priorities for another try.
    Within that priority, prefer fewer closed windows, then shorter paths
    and parent rotation. Every fourth action slot keeps ordinary breadth
    and parent rotation so new scopes do not crowd out shallower repeats.
    This only orders work: the same view and offer do not prove equivalent
    behavior. No path is collapsed, and every attempted context still
    replays and compares its own evidence. The default retains historical
    FIFO order. Optional frontier_hints still prioritize only freshly
    discovered paths and prefixes, without supplying actions or proof.

    time_budget_seconds is an optional bounded monotonic start budget,
    not a process timeout: stop before opening the next pair or issuing
    another replay/retained action when it expires. Finish the in-flight
    action and its required teardown; an interrupted prefix replay has
    no new result or checkpoint. Unvisited queued paths become
    time_limit frontier. The caller reserves separate time for its
    independently bounded adapter operations and cleanup.
    """
    _require(type(max_edges) is int and 0 <= max_edges <= MAX_EXPLORE_EDGES
             and type(max_depth) is int and 0 <= max_depth <= MAX_EXPLORE_DEPTH
             and type(fair_branches) is bool
             and (time_budget_seconds is None or
                  type(time_budget_seconds) is int and 1 <= time_budget_seconds <= 3600)
             and type(frontier_hints) is tuple and len(frontier_hints) <= MAX_EXPLORE_EDGES
             and all(type(path) is tuple and 0 < len(path) <= max_depth
                     and all(_match(NAME, name) for name in path) for path in frontier_hints)
             and len(set(frontier_hints)) == len(frontier_hints), "explore_budget")
    _require(profile["events"].get("action.accepted", {}).get("fields") == {"name": "str"},
             "explore_receipt_schema")
    _require(type(prepare_right_first) is bool, "explore_open_order")
    _require(type(report_event_counts) is bool, "explore_event_count_option")
    _require(type(report_extra_actions) is bool, "explore_extra_action_option")
    _require(type(continuous) is bool, "explore_continuous_option")
    _require(type(prune_unpaired_actions) is bool and (not prune_unpaired_actions or report_extra_actions),
             "explore_prune_option")
    _require(aligned_payload_keys is None or type(aligned_payload_keys) is dict and all(
        event in profile["events"] and type(fields) is tuple and bool(fields)
        and all(type(field) is str and field in profile["events"][event]["fields"] for field in fields)
        and len(set(fields)) == len(fields) for event, fields in aligned_payload_keys.items()),
        "explore_payload_keys")
    if aligned_payload_keys is not None:
        aligned_payload_keys = dict(aligned_payload_keys)
    _require(unverified_payload_fields is None or (
        type(unverified_payload_fields) is dict and aligned_payload_keys is not None and all(
            event in aligned_payload_keys and event not in ("action.accepted", "scene.ready")
            and "max_delta_us" not in profile["events"][event] and type(fields) is tuple and bool(fields)
            and all(type(field) is str and profile["events"][event]["fields"].get(field) == "str"
                    and field not in aligned_payload_keys[event] for field in fields)
            and len(set(fields)) == len(fields) for event, fields in unverified_payload_fields.items())),
        "explore_media_coverage")
    if unverified_payload_fields is not None:
        unverified_payload_fields = dict(unverified_payload_fields)
    if optional_event_domains is not None:
        _require(type(optional_event_domains) is dict
                 and 0 < len(optional_event_domains) <= MAX_EVENT_COUNT_DIFFS and all(
            marker in profile["events"] and profile["events"][marker]["fields"] == {"status": "str"}
            and "max_delta_us" not in profile["events"][marker]
            and marker not in ("action.accepted", "scene.ready")
            and type(members) is tuple and bool(members)
            and all(type(event) is str and event in profile["events"]
                    and "max_delta_us" not in profile["events"][event]
                    and event not in ("action.accepted", "scene.ready")
                    for event in members)
            for marker, members in optional_event_domains.items()), "explore_media_coverage")
        members = tuple(event for group in optional_event_domains.values() for event in group)
        _require(len(set(members)) == len(members) and not set(members).intersection(optional_event_domains)
                 and not set(optional_event_domains).intersection(aligned_payload_keys or ()),
                 "explore_media_coverage")
        optional_event_domains = dict(optional_event_domains)
    _require(type(ordered_event_domains) is tuple
             and len(ordered_event_domains) <= MAX_EVENT_COUNT_DIFFS
             and all(type(marker) is str and marker in (optional_event_domains or ())
                     and not set(optional_event_domains[marker]).intersection(unverified_payload_fields or ())
                     for marker in ordered_event_domains)
             and len(set(ordered_event_domains)) == len(ordered_event_domains), "explore_media_coverage")
    factories = {"left": start_left, "right": start_right}
    open_order = SIDES[::-1] if prepare_right_first else SIDES
    deadline = monotonic() + time_budget_seconds if time_budget_seconds is not None else None

    def expired():
        return deadline is not None and monotonic() >= deadline

    def observe(session):
        return _discovery_view(profile, session, include_catalog=report_extra_actions)

    def dispatch_plan(sessions, checkpoint):
        if checkpoint is None:
            return (), 0, ()
        enabled = checkpoint[0]["left"][1]
        known = tuple(name for name in sorted(set(enabled)) if callable(sessions["left"].actions.get(name)))
        # A partial peer catalog cannot prove missing offers. Registry
        # absence, unlike a missing/ambiguous offer, already proves this
        # trusted adapter cannot dispatch the particular known action.
        right_enabled = checkpoint[0]["right"][1]
        pruned = tuple(name for name in known if prune_unpaired_actions and enabled.count(name) == 1
                       and right_enabled.count(name) <= 1 and not callable(sessions["right"].actions.get(name)))
        return tuple(name for name in known if name not in pruned), len(set(enabled)) - len(known), pruned

    def bind_plan(sessions, checkpoint):
        return (*checkpoint, dispatch_plan(sessions, checkpoint)) if prune_unpaired_actions and checkpoint is not None else checkpoint

    def successors(sessions, checkpoint):
        # In opt-in mode use exactly the plan bound to the fresh checkpoint.
        if prune_unpaired_actions and checkpoint is not None:
            return checkpoint[3]
        return dispatch_plan(sessions, checkpoint)

    def fresh_attempt(sessions, path, event_counts):
        views = {}
        for side in SIDES:
            try:
                views[side] = observe(sessions[side])
            except (Refused, OSError) as err:
                if not path:
                    raise  # Keep the ordinary first-open failure contract.
                return "not_run", {"kind": _explore_error(err), "side": side, "replay_at": ()}, None
        if path and views != checkpoints[()][0]:
            return "not_run", {"kind": "replay_changed"}, None
        if not _same_settlement(views, compare_terminal=not report_extra_actions):
            return "diff", {"kind": "state_mismatch"}, None
        status, reason, checkpoint = "pass", None, (views, None)
        if report_extra_actions:
            changed = _recheck_views(observe, sessions, views)
            if changed is not None:
                if path:
                    # A fresh *observed* changed view is distinct from an
                    # unavailable/refused view during the replay's root.
                    changed = ({"kind": "replay_changed"} if changed["kind"] == "action_view_changed"
                               else {**changed, "replay_at": ()})
                return "not_run", changed, None
            catalog = _extra_action_check(sessions, views)
            if catalog is None:
                return "diff", {"kind": "state_mismatch"}, None
            checkpoint = bind_plan(sessions, (*checkpoint, catalog))
            if path and checkpoint != checkpoints[()]:
                return "not_run", {"kind": "replay_changed"}, None
        for step, action in enumerate(path, 1):
            # A timed-out replay prefix does not fail or certify the queued
            # descendant. Its original checkpoint was already closed.
            if expired():
                return None, None, None
            # The replay prefix remains a proof check, not a new finding.
            counts = event_counts if step == len(path) else None
            status, reason, checkpoint = _explore_action(
                profile, sessions, views, action, observe=observe, event_counts=counts,
                report_extra_actions=report_extra_actions, aligned_payload_keys=aligned_payload_keys,
                unverified_payload_fields=unverified_payload_fields, optional_event_domains=optional_event_domains,
                ordered_event_domains=ordered_event_domains)
            checkpoint = bind_plan(sessions, checkpoint)
            if checkpoint is None:
                # No new proof is not a changed proof. Preserve the typed
                # refusal (or separately observed diff), and identify the
                # actual failed replay prefix rather than its queued child.
                if step < len(path):
                    reason = {**reason, "replay_at": path[:step]}
                return status, reason, None
            if step < len(path) and checkpoint != checkpoints[path[:step]]:
                return "not_run", {"kind": "replay_changed"}, None
            views = checkpoint[0]
        return status, reason, checkpoint

    def attempt_segment(path, extra_edges):
        start_path = path
        right_preparation_pending = prepare_right_first
        outcomes = []
        retained_terminal = None
        completed = False
        stopped_replay = False
        preview_order = None
        try:
            with ExitStack() as children:
                sessions = {}
                for side in open_order:
                    sessions[side] = children.enter_context(factories[side]())
                    right_preparation_pending = False
                for side in SIDES:
                    session = sessions[side]
                    _require(_header(profile, side, session.header) == "ready", "adapter_unavailable")
                    _require(type(session.actions) is dict, "explore_action_registry")
                event_counts = {} if report_event_counts else None
                status, reason, checkpoint = fresh_attempt(sessions, path, event_counts)
                stopped_replay = status is None
                for step in range(0 if stopped_replay else extra_edges + 1):
                    actions = successors(sessions, checkpoint)
                    outcomes.append((path, event_counts, status, reason, checkpoint, actions))
                    if step == extra_edges or len(path) == max_depth or len(actions[0]) != 1 or expired():
                        break
                    action, = actions[0]
                    child = (*path, action)
                    if queue:
                        # Simulate only the priority bookkeeping that a clean
                        # close would publish. No other branch is touched.
                        if preview_order is None:
                            preview_order = order.fork()
                        preview_order.record(path, checkpoint)
                        count = len(results) + len(outcomes)
                        child_rank = preview_order.rank(child, count)
                        if (any(preview_order.rank(older, count) <= child_rank for older in queue)
                                or expired()):
                            break  # Ties go to the queue; never start after the deadline.
                    path = child
                    event_counts = {} if report_event_counts else None
                    views = checkpoint[0]
                    changed = _recheck_views(observe, sessions, views)
                    if (changed is None and prune_unpaired_actions
                            and dispatch_plan(sessions, checkpoint) != checkpoint[3]):
                        changed = {"kind": "action_view_changed"}
                    if changed is not None:
                        status, reason, checkpoint = "not_run", changed, None
                    else:
                        status, reason, checkpoint = _explore_action(
                            profile, sessions, views, action, observe=observe, event_counts=event_counts,
                            report_extra_actions=report_extra_actions, aligned_payload_keys=aligned_payload_keys,
                            unverified_payload_fields=unverified_payload_fields, optional_event_domains=optional_event_domains,
                            ordered_event_domains=ordered_event_domains)
                        checkpoint = bind_plan(sessions, checkpoint)
                        if checkpoint is None and status in ("not_run", "diff"):
                            # A current, independently observed action verdict,
                            # not a provisional checkpoint or stale successor.
                            retained_terminal = (path, None, status, reason, None, ((), 0, ()))
                completed = True
            _require(completed, "explore_action_receipt")
            # A fresh single outcome may only report a terminal refusal after
            # replaying an already sealed prefix; that is not a new checkpoint.
            # Check the actual retained evidence after both contexts have exited.
            if (stopped_replay or (continuous and any(path and checkpoint is not None for path, _, _, _, checkpoint, _ in outcomes))
                    or (prune_unpaired_actions and any(checkpoint is not None and actions[2]
                                                       for _, _, _, _, checkpoint, actions in outcomes))):
                try:
                    for side in SIDES:
                        verify_close = getattr(sessions[side], "verify_retained_close", None)
                        if verify_close is not None:
                            verify_close()
                except (Refused, OSError) as err:
                    # Reap succeeded but the cooperative close proof did not.
                    # Keep the bounded terminal refusal/diff, never any new
                    # checkpoint, payload sidecar, pass, or successor catalog.
                    blocked = [(start_path, None, "not_run", {"kind": _explore_error(err)}, None, ((), 0, ()))]
                    if retained_terminal is not None:
                        blocked.append(retained_terminal)
                    return blocked
            return None if stopped_replay else outcomes
        except (Refused, OSError) as err:
            reason = {"kind": _explore_error(err)}
            if right_preparation_pending:
                reason["side"] = "right"  # No reference process has been started.
            # No speculative descendant or evidence from a failed session.
            return [(start_path, None, "not_run", reason, None, ((), 0, ()))]

    queue, results, frontier, checkpoints = [()], [], [], {}
    stopped_for_time = False
    domains = optional_event_domains or {}

    class FrontierOrder:
        # Only sealed windows can affect the live queue. A private fork can
        # forecast the next rank, never attest proof or emit a checkpoint.
        def __init__(self):
            self.attempted_parents = Counter()
            self.scope_ids, self.source_scopes, self.witnessed = {}, {}, {}
            self.closed_windows = Counter()

        def fork(self):
            copy = FrontierOrder()
            copy.attempted_parents = self.attempted_parents.copy()
            copy.scope_ids = self.scope_ids.copy()
            copy.source_scopes = self.source_scopes.copy()
            copy.witnessed = {key: units.copy() for key, units in self.witnessed.items()}
            copy.closed_windows = self.closed_windows.copy()
            return copy

        def offer_key(self, path):
            source = self.source_scopes.get(path[:-1]) if path else None
            if source is not None and path[-1] in source[1]:
                return source[0], path[-1]
            return None  # No unique paired offer: fall back to ordinary fair exploration.

        def record(self, path, checkpoint):
            self.attempted_parents[path[:-1]] += 1
            if not fair_branches or checkpoint is None:
                return
            key = self.offer_key(path)
            if key is not None:
                self.closed_windows[key] += 1
                units = self.witnessed.setdefault(key, {"action"})
                _, _, _, _, payload, domain_gaps = checkpoint[1]
                if unverified_payload_fields and payload == ():
                    units.add("payload")
                unknown_domains = {marker for marker, _, _ in domain_gaps}
                # A known-empty domain has its own closure marker. If payload
                # is unaligned, keep its declared domains open conservatively.
                unknown_events = (set(unverified_payload_fields or ()) if payload is None else
                                  {event for _, event, _, _ in payload})
                units.update(("domain", marker) for marker, members in domains.items()
                             if marker not in unknown_domains and not unknown_events.intersection(members))
            views = tuple(checkpoint[0][side] for side in SIDES)
            scope = self.scope_ids.setdefault(views, len(self.scope_ids))
            counts = [Counter(view[1]) for view in views]
            unique = frozenset(name for name, count in counts[0].items() if count == counts[1][name] == 1)
            self.source_scopes[path] = scope, unique

        def rank(self, path, result_count):
            preferred = any(hint[:len(path)] == path for hint in frontier_hints)
            breadth = len(path), self.attempted_parents[path[:-1]] if fair_branches else 0
            # The first result is the root, so four existing results put
            # the next real action into the periodic breadth slot.
            if not fair_branches or result_count % 4 == 0:
                return not preferred, *breadth
            key = self.offer_key(path)
            return (not preferred, len(self.witnessed.get(key, ())),
                    self.closed_windows[key], *breadth)

    order = FrontierOrder()

    segment = []
    while segment or (queue and len(results) <= max_edges):
        if not segment:
            if expired():
                stopped_for_time = True
                break
            index = 0
            if fair_branches or frontier_hints:
                index = min(range(len(queue)), key=lambda i: order.rank(queue[i], len(results)))
            path = queue.pop(index)
            extra_edges = (max_edges - len(results)
                           if continuous and (not queue or fair_branches or frontier_hints) else 0)
            segment = attempt_segment(path, extra_edges)
            if segment is None:
                # We deliberately stopped replay, with no new action
                # result. Retain the same discovered target in the frontier.
                queue.insert(index, path)
                stopped_for_time = True
                break
        path, event_counts, status, reason, checkpoint, actions = segment.pop(0)
        order.record(path, checkpoint)
        result = {"path": path, "status": status, "first": reason}
        # The owned context managers must also have closed successfully.
        if checkpoint is not None and event_counts:
            result["event_count_diffs"] = event_counts
        if checkpoint is not None and path:
            _, _, timing, payload, coverage, domain_coverage = checkpoint[1]
            if domain_coverage:
                result["domain_coverage"] = {"status": "partial", "entries": [
                    {"event": marker, "left": left, "right": right}
                    for marker, left, right in domain_coverage]}
            if coverage is None:
                result["payload_coverage"] = {"status": "not_run", "reason": "unaligned_occurrences"}
            elif coverage:
                result["payload_coverage"] = {
                    "status": "partial",
                    "entries": [{"step": i, "event": event, "left": list(left), "right": list(right)}
                                for i, event, left, right in coverage[:MAX_EVENT_COUNT_DIFFS]],
                    "omitted_occurrences": max(0, len(coverage) - MAX_EVENT_COUNT_DIFFS),
                }
            if len(timing) > 1:
                result["timing_diffs"] = {
                    "entries": [{"step": i, "event": event, "side": side}
                                for i, event, side in timing[:MAX_EVENT_COUNT_DIFFS]],
                    "omitted_occurrences": max(0, len(timing) - MAX_EVENT_COUNT_DIFFS),
                }
            if payload and (len(payload) > 1 or reason["kind"] != "wrong_payload"):
                result["aligned_payload_diffs"] = {
                    "entries": [{"step": i, "event": event, "fields": list(fields)}
                                for i, event, fields in payload[:MAX_EVENT_COUNT_DIFFS]],
                    "total_occurrences": len(payload),
                    "omitted_occurrences": max(0, len(payload) - MAX_EVENT_COUNT_DIFFS),
                }
        if checkpoint is not None and report_extra_actions:
            catalog_status, catalog_reason = checkpoint[2]
            if catalog_status != "pass":
                result["extra_action_check"] = {"status": catalog_status, "first": catalog_reason}
                # These verdicts concern independently closed evidence.
                # An unavailable optional payload does not negate a proven
                # catalog difference, nor may a matching catalog certify it.
                if path and (catalog_status == "not_run" or status == "not_run"):
                    result["action_window_status"] = status
                if status == "pass" or (status == "not_run" and catalog_status == "diff"):
                    result.update(status=catalog_status, first=catalog_reason)
        results.append(result)
        if checkpoint is None:
            frontier.append({"at": path, "kind": "blocked_branch"})
            continue
        checkpoints[path] = checkpoint
        admitted, unknown, unpaired = actions
        if unknown:
            frontier.append({"at": path, "kind": "unsupported_action", "count": unknown})
        frontier.extend({"path": path + (action,), "kind": "unsupported_action", "side": "right"}
                        for action in unpaired)
        children = [path + (action,) for action in admitted]
        if len(path) == max_depth:
            frontier.extend({"path": child, "kind": "depth_limit"} for child in children)
        elif not segment:
            queue.extend(children)
    frontier.extend({"path": path, "kind": "time_limit" if stopped_for_time else "edge_limit"} for path in queue)
    statuses = {r["status"] for r in results}
    status = "diff" if "diff" in statuses else "not_run" if frontier or "not_run" in statuses else "pass"
    return {"profile": profile["id"], "status": status, "results": results, "frontier": frontier}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile")
    parser.add_argument("left")
    parser.add_argument("right")
    args = parser.parse_args(argv)
    try:
        with open(args.profile, "rb") as stream:
            profile = load_profile(stream)
        with open(args.left, "rb") as left, open(args.right, "rb") as right:
            result = compare(profile, left, right)
    except (Refused, OSError) as err:
        result = {"status": "not_run",
                  "first": {"kind": str(err) if isinstance(err, Refused) else "read_error"}}
    print(json.dumps(result, sort_keys=True, separators=(",", ":")))
    return {"pass": 0, "diff": 1, "not_run": 2}[result["status"]]


if __name__ == "__main__":
    sys.exit(main())
