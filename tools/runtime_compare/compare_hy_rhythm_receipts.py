"""Offline first-timeout semantics of two independently verified, completed runs."""
import argparse
import io
import json
from pathlib import Path
import sys

from compare import Refused, _json, compare, load_profile

_FIELDS = {"trigger": "str", "tier": "int", "score_before": "int", "score_after": "int"}
_STAGE = "rhythm.first_timeout"
_PROFILES = Path(__file__).with_name("profiles")
_PROFILE = {
    "schema": 1,
    "id": "hy.sr.rhythm_natural",
    "left": {"adapter": "hy_sr_native_receipt", "fingerprint": "sr01-first-row-v1"},
    "right": {"adapter": "hy_sr_port_receipt", "fingerprint": "sr01-first-row-v1"},
    "events": {_STAGE: {"fields": _FIELDS}},
    "route": [{"expect": _STAGE, "where": {"trigger": "timeout"}}],
}


def same_chart(native, port):
    """Both observers own their profile; reject accidental cross-chart pairing."""
    try:
        row = native["observer"]
        return (row["mode"] == "natural" and row["tag"] == port["tag"]
                and native["pack_sha256"] == port["packed_sha256"]
                and row["count"] == port["count"]
                and [row["target"], row["next"]] == [
                    {"index": i, "clock": r["clock"], "lane": r["lane"]} for i, r in enumerate(port["rows"])
                ])
    except (KeyError, TypeError):
        return False


def _trace(stream, side):
    prefix = b"HY_RHYTHM_NATURAL=" if side == "left" else b"HY_RHYTHM_PORT="
    line = stream.read(1025)
    if len(line) > 1024 or not line.startswith(prefix) or not line.endswith(b"\n") or line.count(b"\n") != 1:
        raise Refused("receipt_boundary")
    try:
        row = _json(line[len(prefix):])
    except Refused:
        raise Refused("receipt_unavailable") from None
    if (type(row) is not dict or row.keys() != (_FIELDS.keys() | {"motion"})
            or row["motion"] != "unresolved" or row["trigger"] != "timeout"
            or any(type(row[k]) is not int or not 0 <= row[k] <= upper
                   for k, upper in (("tier", 3), ("score_before", 999999999), ("score_after", 999999999)))):
        raise Refused("receipt_fields")

    # These labels identify the receipt protocol, not provenance of a local
    # log. The acquisition commands verify their own fixture and runtime.
    rows = [
        {"schema": 1, **_PROFILE[side], "status": "ready"},
        {"event": _STAGE, "t_us": 0, "fields": {k: row[k] for k in _FIELDS}},
        {"end": True},
    ]
    return io.BytesIO("".join(json.dumps(r) + "\n" for r in rows).encode())


def compare_receipts(left, right):
    native = _json((_PROFILES / "hy_sr_rhythm_natural.json").read_bytes())
    port = _json((_PROFILES / "hy_sr_rhythm_port.json").read_bytes())
    if not same_chart(native, port):
        return {"status": "not_run", "first": {"kind": "chart_profile_mismatch"}}
    traces = []
    for side, stream in (("left", left), ("right", right)):
        try:
            traces.append(_trace(stream, side))
        except Refused as error:
            return {"status": "not_run", "first": {"side": side, "kind": str(error)}}
    profile = load_profile(io.BytesIO(json.dumps(_PROFILE).encode()))
    return {**compare(profile, *traces), "motion": "unresolved"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original_receipt", type=Path)
    parser.add_argument("port_receipt", type=Path)
    args = parser.parse_args()
    try:
        with args.original_receipt.open("rb") as left, args.port_receipt.open("rb") as right:
            result = compare_receipts(left, right)
    except OSError:
        result = {"status": "not_run", "first": {"kind": "read_error"}}
    print(json.dumps(result, sort_keys=True, separators=(",", ":")))
    return {"pass": 0, "diff": 1, "not_run": 2}[result["status"]]


if __name__ == "__main__":
    sys.exit(main())
