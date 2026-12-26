"""Compare locally matched SR01 first-L final-frame traces; never reads images or sends input."""
import argparse
import json
from pathlib import Path


PROFILE = "hy_sr01_first_l"
HEADER = {"schema": 1, "profile": PROFILE, "surface": "final_game_canvas", "clock": "monotonic_us"}
SOURCES = ("original", "godot")
PREFIX = "HY_COMPOSITE_TRACE="
MAX_BYTES = 2 * 1024 * 1024
MAX_RECORDS = 4096
MAX_GAP_US = 50_000
FLAT_FOLLOWUP_US = 175_000
TIMING_REPORTING_FLOOR_US = 1_000
MAX_OBSERVATION_BOUND_US = 1_000_000  # output cap only; never changes motion qualification
_INTERIOR_TIMING = "intermediate_displacement_phase"
ANCHORS = ("input_received", "judgment", "window_end")
MAX_TAIL_PERFORMS = 64


class TraceError(ValueError):
    """Fixed diagnostic category, safe to report without input data."""


def _obj(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise TraceError("duplicate_field")
    return result


def _integer(value, low=0, high=(1 << 63) - 1):
    return type(value) is int and low <= value <= high


def read_trace(path):
    with Path(path).open("rb") as stream:
        raw = stream.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES:
        raise TraceError("trace_too_large")
    try:
        text = raw.decode("utf-8").strip()
        # A packet is convenient for a generated driver; raw JSONL is equivalent.
        if text.startswith(PREFIX) or "\n" not in text:
            packet = json.loads(text.removeprefix(PREFIX), object_pairs_hook=_obj)
            if type(packet) is not dict or "records" not in packet:
                raise TraceError("trace_packet_unverified")
            return validate({k: v for k, v in packet.items() if k != "records"}, packet["records"])
        if text.count("\n") > MAX_RECORDS:
            raise TraceError("trace_too_large")
        header, *records = (json.loads(line, object_pairs_hook=_obj) for line in text.splitlines())
        return validate(header, records)
    except (UnicodeError, json.JSONDecodeError, RecursionError) as error:
        raise TraceError("trace_json_unverified") from error


def perform_tail_entries(value):
    """Bounded actual FRAME entry/return values, not animation or display samples."""
    return (type(value) is list and len(value) <= MAX_TAIL_PERFORMS
            and all(type(entry) is list and len(entry) == 4
                    and _integer(entry[0], 0, MAX_TAIL_PERFORMS - 1)
                    and _integer(entry[1], 0, 0x7fffffff)
                    and _integer(entry[2], 0, 5) and _integer(entry[3], 1, 5)
                    for entry in value))


def row_paint_entry(value):
    return (type(value) is list and len(value) == 2
            and _integer(value[0], 0, MAX_TAIL_PERFORMS - 1) and _integer(value[1], 1, 5))


def qualified_row_paint(row, *, optical=True):
    """A fresh native row/slot paint, already attributed by the native adapter."""
    paint, entries = row.get("row_paint"), row.get("perform_tail")
    if not row_paint_entry(paint) or not perform_tail_entries(entries) or not entries:
        return False
    index, ticks, before, after = entries[-1]
    state = 5 if index == 0 else before
    return (paint == [index, state] and after == max(1, state - ticks)
            and (not optical or _integer(row.get("note_dy"), 0, 16)
                 and row["note_dy"] == 4 * (state - 1)))


def perform_tail_observation(records):
    """Optional post-judgment continuity and sparse independently qualified paints."""
    anchors = [row for row in records if row["kind"] == "anchor"]
    if ([row["name"] for row in anchors] != list(ANCHORS) or anchors[1]["score_delta"] != 35
            or any(row["kind"] == "gap" for row in records)):
        return None
    judgment = anchors[1]["t_us"]
    frames, paints, ordinal, state, post, delivered = [], [], 0, 0, False, 0
    for row in records:
        if row["kind"] != "frame":
            continue
        if row["t_us"] < judgment:
            if "perform_tail" in row or "row_paint" in row:
                return None
            continue
        entries = row.get("perform_tail")
        if not perform_tail_entries(entries) or not post and not entries:
            return None
        post = True
        for index, ticks, before, after in entries:
            if index != ordinal or before != state or ordinal >= MAX_TAIL_PERFORMS:
                return None
            ordinal, state = ordinal + 1, after
            delivered += ticks
        if "row_paint" in row:
            if not qualified_row_paint(row) or not _integer(row["t_us"] - judgment, 0, 1_000_000):
                return None
            index, paint_state = row["row_paint"]
            # Cumulative observed delivery strictly before this list's
            # draw state. Source decrements after constructing the slot.
            paints.append([row["seq"], index, paint_state, row["t_us"] - judgment,
                           delivered - entries[-1][1]])
        if entries:
            frames.append([row["seq"], entries])
    if ordinal < 2:
        return None  # At least one completed follow-up, not just the existing hit marker.
    result = {"status": "observed_completed_performs", "row_paint": "unverified",
              "frames": frames}
    if paints:
        result.update(row_paint="verified_frames", paint_frames=paints)
    return result


def validate(header, records):
    if (type(header) is not dict or header.keys() != {"source", *HEADER} or
            type(header["schema"]) is not int or header["source"] not in SOURCES or
            any(header[k] != v for k, v in HEADER.items())):
        raise TraceError("trace_header_unverified")
    if type(records) is not list or not records or len(records) > MAX_RECORDS:
        raise TraceError("trace_records_unverified")

    frames, anchors, gaps = [], {}, set()
    last_t = last_frame_t = last_seq = -1
    score = None
    for row in records:
        if type(row) is not dict or not _integer(t := row.get("t_us")):
            raise TraceError("record_unverified")
        if t < last_t or "window_end" in anchors:
            raise TraceError("record_order_unverified")
        last_t = t
        if row.get("kind") == "frame":
            base = {"t_us", "seq", "kind"}
            seq = row.get("seq")
            dy = row.get("note_dy")
            keys = row.keys() - {"perform_tail", "row_paint"} if header["source"] == "original" else row.keys()
            if (keys not in (base, base | {"note_dy"}) or not _integer(seq) or
                    ("note_dy" in row and not _integer(dy, -480, 480))):
                raise TraceError("frame_unverified")
            if seq <= last_seq or t <= last_frame_t:
                raise TraceError("frame_order_unverified")
            if seq != last_seq + 1:
                gaps.add("frame_sequence_gap")
            last_seq, last_frame_t = seq, t
            frames.append((t, dy))
        elif row.get("kind") == "anchor":
            name = row.get("name")
            base = {"kind", "name", "t_us", "action_id"}
            expected = base | {"score_delta"} if name == "judgment" else base
            if name not in ANCHORS or row.keys() != expected or row["action_id"] != "first_l":
                raise TraceError("anchor_unverified")
            if name in anchors or (anchors and ANCHORS.index(name) <= ANCHORS.index(next(reversed(anchors)))):
                raise TraceError("anchor_order_unverified")
            anchors[name] = t
            if name == "judgment":
                score = row["score_delta"]
                if not _integer(score, high=999_999_999):
                    raise TraceError("score_unverified")
        elif row.get("kind") == "gap" and row.keys() == {"kind", "t_us"}:
            gaps.add("producer_reported_gap")
        else:
            raise TraceError("record_unverified")
    if any("perform_tail" in row or "row_paint" in row for row in records) and (gaps or perform_tail_observation(records) is None):
        raise TraceError("perform_tail_unverified")
    return header["source"], frames, anchors, score, sorted(gaps)


def bounded_natural_optics(value, before, after, unmatched):
    # This is a diagnostic for a sealed trace, never a visual score
    # or a substitute for compositor evidence. Even a possible clef overlap
    # is not proof of occlusion, and no recognition bucket proves despawn.
    if (type(value) is not dict or value.keys() != {"schema", "last_pre", "post_total", "post"}
            or type(value["schema"]) is not int or value["schema"] != 1
            or type(value["post_total"]) is not int or value["post_total"] != len(after)
            or not after or type(value["post"]) is not dict or type(value["last_pre"]) is not str):
        return None
    post = value["post"]
    states = unmatched | {"matched_zero", "matched_displaced"}
    if (not post.keys() <= states or any(type(n) is not int or not 0 < n <= len(after) for n in post.values())
            or sum(post.values()) != len(after)
            or post.get("matched_zero", 0) != sum(dy == 0 for _, dy in after)
            or post.get("matched_displaced", 0) != sum(dy not in (None, 0) for _, dy in after)):
        return None
    last_pre = value["last_pre"]
    if not before:
        valid = last_pre == "no_pre_frame"
    elif before[-1][1] is None:
        valid = last_pre in unmatched
    else:
        valid = last_pre == ("matched_zero" if before[-1][1] == 0 else "matched_displaced")
    return {"last_pre": last_pre, "post": dict(post)} if valid else None


def analyze(trace):
    _, frames, anchors, score, gaps = trace
    received, judged, end = (anchors.get(name) for name in ANCHORS)
    natural = received is None and score == 0
    outcome = {"score_delta": score, "native_outcome": (
        "unverified" if score is None else "natural_miss" if natural else
        "input_unobserved" if received is None else "keyed_zero" if score == 0 else "keyed_score"),
        "motion": "inconclusive", "issues": [], "max_gap_us": None, "input_to_judgment_us": (
            judged - received if judged is not None and received is not None else None),
        "input_to_first_visual_change_us": None, "judgment_to_first_visual_change_us": None,
        "input_to_return_us": None, "judgment_to_return_us": None, "peak_note_dy": None,
        "observed_displacement_changes": [], "first_visual_bracket_us": None, "return_bracket_us": None,
        "qualified_through_judgment_us": None}

    def refuse(*why):
        outcome["issues"] = list(why)
        return outcome

    if judged is None or end is None:
        return refuse("anchor_missing", *gaps)
    if not judged < end or (received is not None and received > judged):
        return refuse("anchor_order_unverified", *gaps)
    if received is None and score != 0:
        return refuse("input_anchor_missing", *gaps)
    if gaps:
        return refuse(*gaps)

    beginning = judged if natural else received
    before = next((i for i in range(len(frames) - 1, -1, -1) if frames[i][0] < beginning), None)
    if before is None:
        return refuse("baseline_frame_missing")
    window = frames[before:]
    ticks = [t for t, _ in window] + [end]
    outcome["max_gap_us"] = max(b - a for a, b in zip(ticks, ticks[1:]))
    if not any(t >= judged for t, _ in window) or outcome["max_gap_us"] > MAX_GAP_US:
        return refuse("temporal_coverage_missing")
    if window[0][1] != 0:
        return refuse("baseline_note_unverified")
    first_unknown = next((i for i, (_, dy) in enumerate(window) if dy is None), len(window))
    missing_tail = first_unknown != len(window)
    window = window[:first_unknown]

    shifts = [(t, dy) for t, dy in window[1:] if dy]
    origin = judged if natural else received
    changes = [(t - origin, dy) for (_, previous), (t, dy) in zip(window, window[1:]) if dy != previous]
    outcome["observed_displacement_changes"] = changes
    if not shifts:
        if missing_tail:
            return refuse("note_sample_unobserved")
        if window[-1][0] - judged < FLAT_FOLLOWUP_US or sum(t >= judged for t, _ in window) < 3:
            return refuse("flat_followup_short")
        outcome.update(motion="observed_flat", peak_note_dy=0,
                       qualified_through_judgment_us=window[-1][0] - judged)
        return outcome

    def bracket(upper):
        # A change occurred after the previous unchanged observation, and no
        # later than the first changed sample. This is not a pixel submit clock.
        prior = max(t for t, _ in window if t < upper)
        return {"anchor": "judgment" if natural else "input_received",
                "after": prior - origin, "at_or_before": upper - origin}

    first = shifts[0][0]
    outcome.update(first_visual_bracket_us=bracket(first), input_to_first_visual_change_us=None if natural else first - received,
                   judgment_to_first_visual_change_us=first - judged,
                   peak_note_dy=max((dy for _, dy in shifts), key=abs))
    if first < judged:
        return refuse("visual_precedes_judgment")
    recovery = next((t for t, dy in window if t > shifts[-1][0] and dy == 0), None)
    if recovery is None or not any(t > recovery and dy == 0 for t, dy in window):
        return refuse("note_sample_unobserved" if missing_tail else "return_unverified")
    outcome.update(motion="observed_excursion_return", return_bracket_us=bracket(recovery),
                   qualified_through_judgment_us=window[-1][0] - judged,
                   input_to_return_us=None if natural else recovery - received,
                   judgment_to_return_us=recovery - judged)
    if missing_tail:
        outcome["issues"] = ["note_sample_unobserved_after_recovery"]
    return outcome


def _qualified_displacements(trace, report):
    """Known contiguous observations around judgment, including the baseline."""
    _, frames, anchors, _, _ = trace
    judgment = anchors["judgment"]
    before = max(t for t, _ in frames if t < judgment)
    through = judgment + report["qualified_through_judgment_us"]
    # analyze() qualifies only the recognized prefix. Do not skip holes or
    # extend beyond it to make a missing return sample look flat.
    return [(t - judgment, dy) for t, dy in frames if before <= t <= through]


def _aligned_displacements(a, b):
    a, b = ({t: value for t, value in samples if t >= 0} for samples in (a, b))
    return [(a[t], b[t]) for t in a.keys() & b.keys()]


def _separated_brackets(a, b):
    """Disjoint (last unchanged, first changed] observations above resolution."""
    return (abs(a[1] - b[1]) > TIMING_REPORTING_FLOOR_US and
            (a[1] <= b[0] or b[1] <= a[0]))


def _interior_phase_delay(a, b):
    """Compare phases of covered, locally anchored samples without retiming."""
    def changes(samples):
        return [(old, new, (previous, current))
                for (previous, old), (current, new) in zip(samples, samples[1:]) if old != new]

    left, right = changes(a), changes(b)
    # Don't assign timing to unrelated changes or mistake a held static
    # value for a stall. Endpoints are tested by the existing timing path.
    if len(left) < 3 or [step[:2] for step in left] != [step[:2] for step in right]:
        return False
    return any(_separated_brackets(x[2], y[2]) for x, y in zip(left[1:-1], right[1:-1]))


def compare(a, b):
    traces = {trace[0]: trace for trace in (a, b)}
    if traces.keys() != set(SOURCES):
        raise TraceError("comparison_sources_unverified")
    original, godot = (analyze(traces[name]) for name in SOURCES)

    def delta(key):
        a, b = original[key], godot[key]
        return b - a if a is not None and b is not None else None

    differences = []
    if delta("score_delta") not in (None, 0):
        differences.append("score_delta")
    if ({original["native_outcome"], godot["native_outcome"]} <= {"natural_miss", "keyed_zero", "keyed_score"}
            and original["native_outcome"] != godot["native_outcome"]):
        differences.append("native_outcome")
    visual = all(row["motion"] != "inconclusive" for row in (original, godot))
    visual_limits = []
    if visual:
        if any("note_sample_unobserved_after_recovery" in row["issues"] for row in (original, godot)):
            visual_limits.append("visual_tail_unobserved")
        if all(row["native_outcome"] == "keyed_score" and row["motion"] == "observed_flat"
               for row in (original, godot)):
            visual_limits.append("scored_bounce_unverified")

        def sampled_changes(row):
            return [dy for _, dy in row["observed_displacement_changes"]]

        left = _qualified_displacements(traces["original"], original)
        right = _qualified_displacements(traces["godot"], godot)
        motion_differs = original["motion"] != godot["motion"]
        if motion_differs or sampled_changes(original) != sampled_changes(godot):
            # Peaks, missing stages, and even motion versus flat can differ
            # just because the two samplers see different parts of one curve.
            # Do not interpolate or compare against an unknown frame.
            if any(x != y for x, y in _aligned_displacements(left, right)):
                differences.append("motion" if motion_differs else "aligned_note_displacement")
            else:
                visual_limits.append("displacement_sampling_unaligned")
    timing = {k: delta(k) for k in ("input_to_judgment_us", "input_to_first_visual_change_us",
                                    "judgment_to_first_visual_change_us", "input_to_return_us",
                                    "judgment_to_return_us")}
    timing_resolved = []
    native = timing["input_to_judgment_us"]
    if native is not None and abs(native) > TIMING_REPORTING_FLOOR_US:
        timing_resolved.append("input_to_judgment")
    if visual:
        boundary_timing = []
        for key in ("first_visual_bracket_us", "return_bracket_us"):
            a, b = original[key], godot[key]
            if (a is not None and b is not None and a["anchor"] == b["anchor"] and
                    _separated_brackets((a["after"], a["at_or_before"]), (b["after"], b["at_or_before"]))):
                boundary_timing.append(key)
        timing_resolved.extend(boundary_timing)
        if not boundary_timing and _interior_phase_delay(left, right):
            timing_resolved.append(_INTERIOR_TIMING)
    if visual and differences:
        relation = "observed_difference"
    elif visual and timing_resolved:
        relation = "observed_timing_difference"
    elif visual and not visual_limits:
        relation = "no_resolved_difference_observed"
    elif original["native_outcome"] == godot["native_outcome"] == "natural_miss":
        relation = "natural_judgment_agrees_visual_unverified"
    else:
        relation = "inconclusive"
    return {"profile": PROFILE, "relation": relation, "differences": differences,
            "original": original, "godot": godot, "godot_minus_original_us": timing,
            "resolved_timing_differences": timing_resolved, "visual_limits": visual_limits}


def summarize_keyed_observation(original_packet, godot_packet, *, include_timing_bounds=False):
    """Fixed observation labels and optional relative brackets; never grant attribution or parity."""
    def admitted(packet, side):
        if type(packet) is not dict or "records" not in packet:
            raise TraceError("trace_packet_unverified")
        trace = validate({k: v for k, v in packet.items() if k != "records"}, packet["records"])
        source, frames, anchors, score, _ = trace
        if (source != side or score != 35 or anchors.keys() != set(ANCHORS)
                or not anchors["input_received"] <= anchors["judgment"] < anchors["window_end"]
                or side == "original" and (anchors["input_received"] == anchors["judgment"]
                                           or not frames or frames[-1][0] != anchors["window_end"])):
            raise TraceError("keyed_observation_unverified")
        return trace

    original = admitted(original_packet, "original")
    observations = {"original_motion": analyze(original)["motion"], "godot_motion": "unavailable",
                    "displacement": "inconclusive", "first_change": "inconclusive", "return": "inconclusive"}
    tail = perform_tail_observation(original_packet["records"])
    if tail is not None:
        observations["original_perform_tail"] = tail
    if godot_packet is None:
        return observations
    godot = admitted(godot_packet, "godot")
    comparison = compare(original, godot)
    a, b = comparison["original"], comparison["godot"]
    observations["godot_motion"] = b["motion"]
    if any(row["motion"] == "inconclusive" or row["issues"] for row in (a, b)):
        return observations

    common = _aligned_displacements(_qualified_displacements(original, a),
                                    _qualified_displacements(godot, b))
    interior = _INTERIOR_TIMING in comparison["resolved_timing_differences"]
    if (set(comparison["differences"]) & {"motion", "aligned_note_displacement"} or
            interior and any(x != y for x, y in common)):
        observations["displacement"] = "aligned_difference_observed"
    elif not interior and any(x != 0 for x, _ in common) and all(x == y for x, y in common):
        observations["displacement"] = "aligned_samples_no_difference_observed"
    else:
        observations["displacement"] = "sampling_unaligned"

    def judgment_bracket(row, key):
        bracket = row[key]
        if bracket is None or bracket["anchor"] != "input_received":
            return None
        offset = row["input_to_judgment_us"]
        return bracket["after"] - offset, bracket["at_or_before"] - offset

    bounds = {side: {} for side in SOURCES}
    for label, key in (("first_change", "first_visual_bracket_us"), ("return", "return_bracket_us")):
        first, second = judgment_bracket(a, key), judgment_bracket(b, key)
        if first is None or second is None:
            continue
        if include_timing_bounds:
            for side, (lower, upper) in zip(SOURCES, (first, second)):
                # Private absolute clocks, note offsets and frames never leave.
                # These (after, at_or_before] bounds are producer-relative
                # observed intervals, not an interpolated animation timestamp.
                if ((-MAX_GAP_US if label == "first_change" else 0) <= lower < upper <= MAX_OBSERVATION_BOUND_US
                        and upper >= 0 and upper - lower <= MAX_GAP_US):
                    bounds[side][label] = [lower, upper]
        if first[1] > second[0] and second[1] > first[0]:
            observations[label] = "observation_brackets_overlap"
        elif abs(first[1] - second[1]) <= TIMING_REPORTING_FLOOR_US:
            observations[label] = "below_reporting_resolution"
        else:
            observations[label] = "godot_earlier" if second[1] <= first[0] else "godot_later"
    if (include_timing_bounds and all(row["motion"] == "observed_excursion_return" for row in (a, b))
            and all(row.keys() == {"first_change", "return"} and row["first_change"][1] <= row["return"][0]
                    for row in bounds.values())):
        observations["timing_bounds_us"] = {"anchor": "judgment", **bounds}
    return observations


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("trace", nargs=2, type=Path)
    args = cli.parse_args()
    try:
        result = compare(*(read_trace(p) for p in args.trace))
    except (TraceError, OSError) as error:
        print(json.dumps({"relation": "inconclusive",
                          "error": str(error) if isinstance(error, TraceError) else "trace_read_unavailable"}))
        return 2
    print(json.dumps(result, separators=(",", ":")))
    return {"observed_difference": 1, "observed_timing_difference": 1, "inconclusive": 2,
            "natural_judgment_agrees_visual_unverified": 2}.get(result["relation"], 0)


if __name__ == "__main__":
    raise SystemExit(main())
