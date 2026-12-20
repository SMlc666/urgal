"""Private matched opening Escape sidecar; never changes paired acceptance."""
import contextlib
import subprocess
import time

import native_opening_calibration as cal
import opening_pair
from opening_escape_stable import (Acquired, CADENCE_PAIR_MS, Interval, MAX_GAP_MS,
                                  MAX_ONE_SAMPLE_MS, Unobserved, cadence_status)
from opening_escape_x11 import observe
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow, opening_refs


ROLES = ("original", "port")
STAGES = frozenset({
    "opening_prefix", "driver", "input_scope", "record_unavailable", "record_unverified",
    "record_not_server_event", "record_bad_packet", "record_wrong_client", "record_wrong_key",
    "record_wrong_receiver", "record_key_modifier", "record_sequence_unverified",
    "record_down_not_delivered", "record_up_not_delivered",
    "input_send", "input_or_baseline", "keymap_unverified", "exact_vm_wait", "first_wait_image",
    "capture_clock", "capture_length", "flat_background", "first_row_unobserved",
    "no_stable_panel", "motion_unobserved",
})
SCORES = frozenset({"first_row_ms", "settled_rows_ms", "settled_samples",
                    "distinct_motion", "background_ratio_permille", "cadence"})
CADENCE_SCORES = frozenset({"status", "blind_intervals", "max_sample_span_ms", "longest_repeat_ms"})


def result(stage):
    return {"status":"NOT_RUN", "stage":stage if stage in STAGES else "driver"}


def receipt(obs, run, game, role, process, xid):
    if role not in ROLES:
        raise ValueError("unapproved_escape_role")
    stage = "opening_prefix"
    try:
        refs = opening_refs(run/"pair")
        path = run/"pair"/"opening"/role

        def first_wait(samples, refs):
            return opening_pair.measure(samples, refs, first_wait_only=True)

        # Consume and authenticate the complete ordinary manifest before
        # issuing extra input. This is not interchangeable with a PNG hash.
        opening_pair.inspect(path, role, refs, analyze=first_wait, manifest_version=2)
        stage = "driver"
        from os import environ
        original = role == "original"
        if original:
            window = VirtualOpeningWindow(environ["DISPLAY"], int(xid), 16, role, process.pid)
            reader = cal.owned_wait(process.pid, game/"SR.exe")
        else:
            window = OwnedOpeningWindow(environ["DISPLAY"], int(xid), 24, role, process.pid, exact_focus=True)
            reader = contextlib.nullcontext()
        with reader as wait:
            def approve():
                if original and (wait is None or wait() is not cal.WaitSample.EXACT_WAIT):
                    raise Unobserved("exact_vm_wait")
                window.check()
                start = time.monotonic_ns()
                frame = window.grab().convert("RGB")
                stop = time.monotonic_ns()
                if refs.observe(frame)[0] != "pause":
                    raise Unobserved("first_wait_image")
                if original and wait() is not cal.WaitSample.EXACT_WAIT:
                    raise Unobserved("exact_vm_wait")
                return Acquired(Interval(start,stop), frame.convert("L"))
            observed = observe(window, approve, obs.STOP.checkpoint)
        if not valid_result({"status":"OBSERVED", **observed}):
            return result("driver")
        return {"status":"OBSERVED", **observed}
    except (ValueError, OSError, RuntimeError, KeyError, TypeError, IndexError, subprocess.SubprocessError) as e:
        return result(str(e) if isinstance(e, Unobserved) else stage)


def limits(row, key, lo, hi):
    n = row[key]
    return type(n) is int and lo <= n <= hi


def valid_cadence(row, envelope_ms):
    return (type(row) is dict and set(row) == CADENCE_SCORES
            and limits(row, "blind_intervals", 0, 199)
            and limits(row, "max_sample_span_ms", 1, MAX_GAP_MS + 2 * MAX_ONE_SAMPLE_MS)
            and limits(row, "longest_repeat_ms", 0, envelope_ms)
            and (row["blind_intervals"] == 0) == (row["max_sample_span_ms"] <= CADENCE_PAIR_MS)
            and row["status"] == cadence_status(row["blind_intervals"], row["longest_repeat_ms"]))


def valid_result(row):
    if type(row) is not dict:
        return False
    if set(row) == {"status", "stage"} and row["status"] == "NOT_RUN":
        return type(row["stage"]) is str and row["stage"] in STAGES
    if set(row) != (SCORES | {"status"}) or row["status"] != "OBSERVED":
        return False
    for key in ("first_row_ms", "settled_rows_ms"):
        pair = row[key]
        if (type(pair) is not list or len(pair) != 2 or not all(type(x) is int for x in pair)
                or not 0 <= pair[0] <= pair[1] <= 2000 or pair[1]-pair[0] > 260):
            return False
    return (row["first_row_ms"][1] <= row["settled_rows_ms"][1]
            and limits(row, "settled_samples", 4, 200)
            and limits(row, "distinct_motion", 3, 200)
            and limits(row, "background_ratio_permille", 0, 25500)
            and valid_cadence(row["cadence"], row["settled_rows_ms"][1] - row["first_row_ms"][0]))


def published(row):
    if type(row) is not dict or set(row) != set(ROLES) or not all(valid_result(row[k]) for k in ROLES):
        return None
    # Report per-side evidence, never convert an unobserved onset into a
    # comparator fail or report the timings as display clock measurements.
    return row
