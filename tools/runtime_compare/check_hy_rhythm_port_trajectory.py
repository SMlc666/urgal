"""Check the port driver's CPU submissions, without claiming native parity."""
import argparse
import json
from pathlib import Path
import sys

from compare import Refused, _json, _keys, _require
from native.hy_rhythm_receipt import Paint, Row, Trajectory, measure_visual_paints

_PREFIX = b"HY_RHYTHM_PORT_KEY="
_PROFILE = "hy-sr01-first-l-v1"
_FIELDS = ("trigger", "tier", "score_before", "score_after", "bounce_armed",
           "motion", "first_draw_dy", "submit_delta", "paint_evidence")
_END = {"return_observed", "window_elapsed", "deadline", "not_armed",
        "session_changed", "clock_or_submit_rewound", "ambiguous_same_tick"}


def _collect(stream, profile):
    line = stream.read(2049)
    _require(len(line) <= 2048 and line.startswith(_PREFIX)
             and line.endswith(b"\n") and line.count(b"\n") == 1, "receipt_boundary")
    raw = _json(line[len(_PREFIX):])
    _require(_keys(raw, _FIELDS) and raw["trigger"] == "key"
             and all(type(raw[k]) is int for k in ("tier", "score_before", "score_after"))
             and (raw["tier"], raw["score_before"], raw["score_after"]) == (3, 0, 35)
             and raw["bounce_armed"] is True, "keyed_award_unverified")
    dy = raw["first_draw_dy"]
    _require(type(dy) is int and -1 <= dy <= 16
             and type(raw["submit_delta"]) is int and raw["submit_delta"] == 1,
             "first_submit_unverified")
    expected_motion = "bounced" if dy == 16 else "stationary_first_draw" if dy == 0 else "unresolved"
    _require(raw["motion"] == expected_motion, "first_draw_contradiction")

    evidence = raw["paint_evidence"]
    _require(_keys(evidence, ("schema", "profile", "samples", "end"))
             and type(evidence["schema"]) is int and evidence["schema"] == 1
             and evidence["profile"] == _PROFILE and type(evidence["end"]) is str
             and evidence["end"] in _END and type(evidence["samples"]) is list
             and len(evidence["samples"]) <= 7, "paint_schema")
    # This identity is local to the port profile. It is never substituted
    # for an independently observed native judgment.
    anchor = profile["rows"][0]
    row = Row(0, 0, anchor["clock"], anchor["lane"])
    paints, last_tick = [], -1
    for sample in evidence["samples"]:
        _require(_keys(sample, ("tick", "submit", "dy"))
                 and all(type(v) is int for v in sample.values())
                 and last_tick < sample["tick"] <= 6
                 and 0 < sample["submit"] < 2**31 and 0 <= sample["dy"] <= 16,
                 "paint_fields")
        last_tick = sample["tick"]
        paints.append(Paint(row, sample["submit"], sample["tick"], 0, sample["dy"]))
    first = paints[0] if paints and paints[0].tick == 0 else None
    if dy >= 0:
        _require(first is not None and (first.ordinal, first.submitted_y) == (1, dy),
                 "first_draw_contradiction")
    else:
        _require(first is None, "first_draw_contradiction")
    try:
        return measure_visual_paints(row, 0, tuple(paints)), evidence["end"]
    except ValueError:
        raise Refused("paint_order_or_geometry") from None


def check(stream, profile, *, expect_flat=False):
    base = {"side": "port", "surface": "cpu_framebuffer", "native": "unresolved"}
    try:
        result, end = _collect(stream, profile)
    except Refused as error:
        return {**base, "status": "not_run", "reason": str(error)}
    observed = {**base, "trajectory": result.trajectory.value,
                "tick_zero_dy": result.tick_zero_dy,
                "qualified_ticks": result.qualified_ticks, "end": end}
    complete = (Trajectory.COMPLETE_BOUNCE, Trajectory.COMPLETE_FLAT)
    if end != "return_observed" or result.trajectory not in complete:
        return {**observed, "status": "not_run", "reason": "incomplete_window"}
    expected = Trajectory.COMPLETE_FLAT if expect_flat else Trajectory.COMPLETE_BOUNCE
    return {**observed, "status": "pass" if result.trajectory is expected else "diff"}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("port_receipt", type=Path)
    p.add_argument("--expect-flat", action="store_true",
                   help="Require a complete visible stationary sequence in a render-only negative control")
    args = p.parse_args()
    profile_path = Path(__file__).with_name("profiles") / "hy_sr_rhythm_port.json"
    try:
        profile = _json(profile_path.read_bytes())
        with args.port_receipt.open("rb") as stream:
            report = check(stream, profile, expect_flat=args.expect_flat)
    except (OSError, Refused, KeyError, IndexError, TypeError):
        report = {"status": "not_run", "reason": "file_or_profile_unavailable"}
    print(json.dumps(report, sort_keys=True))
    return {"pass": 0, "diff": 1, "not_run": 2}[report["status"]]


if __name__ == "__main__":
    sys.exit(main())
