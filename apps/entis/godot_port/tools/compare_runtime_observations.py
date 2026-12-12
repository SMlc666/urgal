#!/usr/bin/env python3
"""Compare public, normalized observations from original and port runs.

Capturers stay separate: VM-internal events on the port must not be
fabricated for the original. This tool only matches explicitly collected
common observations. It never edits a capture or updates a baseline.
"""
import argparse
import json
import pathlib
import re
import sys

BYTE_LIMIT = 4 * 1024 * 1024
TOKEN = re.compile(r"[a-zA-Z0-9_.:-]{1,96}")
CHANNELS = frozenset({"behavior", "visual", "audio", "persistence"})


def reject_duplicate_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def load(path):
    with path.open("rb") as stream:
        data = stream.read(BYTE_LIMIT + 1)
    if len(data) > BYTE_LIMIT:
        raise ValueError("document exceeds 4 MiB")
    return json.loads(data, object_pairs_hook=reject_duplicate_keys)


def token(value):
    return isinstance(value, str) and TOKEN.fullmatch(value) is not None


def scalar(value):
    # Deliberately no floats, unchecked strings or arbitrary payload dumps.
    return type(value) is bool or (
        type(value) is int and -(2**53) < value < 2**53
    ) or token(value)


def fields(obj, keys):
    return isinstance(obj, dict) and set(obj) == set(keys.split())


def read_plan(plan):
    if not fields(plan, "schema case input_sha256 required") or plan["schema"] != 1:
        raise ValueError("invalid plan schema")
    if not token(plan["case"]) or not isinstance(plan["input_sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", plan["input_sha256"]):
        raise ValueError("missing case or input recipe SHA-256")
    required = plan["required"]
    if not isinstance(required, list) or not 0 < len(required) <= 4096:
        raise ValueError("plan requires 1–4096 ordered observations")
    seen = set()
    for item in required:
        if not fields(item, "checkpoint channel metric tolerance") or not all(token(item[k]) for k in ("checkpoint", "channel", "metric")):
            raise ValueError("invalid required observation")
        if item["channel"] not in CHANNELS:
            raise ValueError("unknown observation channel")
        tolerance = item["tolerance"]
        if type(tolerance) is not int or not 0 <= tolerance <= 2**31 - 1:
            raise ValueError("tolerance must be a nonnegative integer")
        key = observation_key(item)
        if key in seen:
            raise ValueError(f"duplicate planned observation {key}")
        seen.add(key)
    return required


def observation_key(item):
    return tuple(item[k] for k in ("checkpoint", "channel", "metric"))


def read_capture(capture, plan, engine):
    if not fields(capture, "schema case engine build input_sha256 complete observations"):
        raise ValueError(f"{engine}: invalid capture schema")
    if any(capture[k] != plan[k] for k in ("schema", "case", "input_sha256")):
        raise ValueError(f"{engine}: case/input recipe does not match plan")
    if capture["engine"] != engine or not token(capture["build"]):
        raise ValueError(f"{engine}: missing engine/build provenance")
    if capture["complete"] is not True:
        raise ValueError(f"{engine}: collector did not reach its end marker")
    observations = capture["observations"]
    if not isinstance(observations, list) or len(observations) > 4096:
        raise ValueError(f"{engine}: invalid observation count")
    for item in observations:
        if not fields(item, "checkpoint channel metric value") or not all(
            token(item[k]) for k in ("checkpoint", "channel", "metric")
        ) or item["channel"] not in CHANNELS or not scalar(item["value"]):
            raise ValueError(f"{engine}: invalid observation")
    return observations


def compare(plan, original, port):
    required = read_plan(plan)
    left = read_capture(original, plan, "original")
    right = read_capture(port, plan, "port")
    for i, spec in enumerate(required, start=1):
        key = observation_key(spec)
        for name, timeline in (("original", left), ("port", right)):
            if i > len(timeline):
                return 2, f"INCOMPLETE #{i} {key}: {name} observation missing"
            got = observation_key(timeline[i - 1])
            if got != key:
                return 2, f"INCOMPLETE #{i} {key}: {name} captured {got} out of order"
        a, b = left[i - 1]["value"], right[i - 1]["value"]
        t = spec["tolerance"]
        if t and (type(a) is not int or type(b) is not int):
            return 2, f"INCOMPLETE #{i} {key}: numeric tolerance requires integer observations"
        matches = abs(a - b) <= t if t else type(a) is type(b) and a == b
        if not matches:
            return 1, f"DIFF #{i} {key}: original={a!r} port={b!r} tolerance={t}"
    if len(left) != len(required) or len(right) != len(required):
        return 2, "INCOMPLETE: capture has additional observations absent from plan"
    return 0, f"PASS {plan['case']}: {len(required)} paired observations"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("plan", "original", "port"):
        parser.add_argument(name, type=pathlib.Path)
    args = parser.parse_args()
    try:
        code, message = compare(*(load(getattr(args, x)) for x in ("plan", "original", "port")))
    except (OSError, ValueError, RecursionError) as error:
        code, message = 2, f"INCOMPLETE: {error}"
    print(message)
    return code


if __name__ == "__main__":
    sys.exit(main())
