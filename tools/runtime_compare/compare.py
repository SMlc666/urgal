#!/usr/bin/env python3
"""Compare versioned semantic traces without starting or inspecting a process."""
import argparse
import json
import re
import sys

MAX_BYTES = 8192
MAX_STEPS = 1024
NAME = re.compile(r"[a-z][a-z0-9_.-]{0,63}\Z")
TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\Z")
SIDES = ("left", "right")
KINDS = {"bool": bool, "int": int, "str": str}


class Refused(ValueError):
    """Fixed diagnostics, never arbitrary trace content."""


def _require(ok, reason):
    if not ok:
        raise Refused(reason)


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


def compare(profile, left, right):
    result = {"profile": profile["id"], "status": "not_run",
              "counts": {"expected": len(profile["route"]), "left": None, "right": None, "compared": 0},
              "first": None}
    traces = {}
    for side, stream in zip(SIDES, (left, right)):
        try:
            traces[side] = read_trace(profile, side, stream)
        except (Refused, OSError) as err:
            result["first"] = {"kind": str(err) if isinstance(err, Refused) else "read_error", "side": side}
            return result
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
        a, b = traces["left"][i], traces["right"][i]
        wrong = sorted(k for k in a["fields"] if a["fields"][k] != b["fields"][k])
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
