"""Original-only Wine 9 presentation diagnostic; emits no captures."""
from contextlib import ExitStack
import json
from pathlib import Path
import re
import subprocess
import time

from wine_present_trace import (
    EVENT_LIMIT, FAMILIES, FRONT_INTERVALS, MAX_BRACKET_MS, MAX_TRANSITION_MS, PRESENT_FAMILIES,
    SAMPLE_LIMIT, TRACE_FAILURES, LiveTrace, Sample, valid_span,
)


ATTEMPTS = 48
PHASES = frozenset({"fixture", "wine9_verified", "receiver_bound", "title_ready",
                    "start_released", "exact_wait", "sampled", "receipt", "shm_control_unverified"})
EMPTY_TRACE = frozenset({"no_samples", "trace_incomplete", "owner_unverified",
                         "cooperative_path_unverified", "clock_unverified",
                         "events_unobserved", "trace_tail_unobserved"}) | TRACE_FAILURES
RENDERERS = frozenset({"gdi_copy_observed", "execution_unobserved"})
TRANSITIONS = frozenset({"black_onset", "colored_recovery"})
COOP = frozenset({"cooperative_fullscreen_requested", "cooperative_exclusive_requested",
                  "cooperative_normal_requested"})


def verify_wine9(env):
    # The workflow uses Ubuntu's signed Wine 9 distribution and absolute
    # binary. This check gates the fixed ABI clock read; no version text leaks.
    result = subprocess.run(["/usr/bin/wine", "--version"], env=env, check=True, timeout=4,
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL)
    return bool(re.fullmatch(rb"wine-9\.0(?: \([^\x00-\x1f\x7f]{1,120}\))?\n?", result.stdout))


def burst(cal, sampler, vm, title, checkpoint, *, now=time.monotonic, sleep=time.sleep):
    """Bounded adjacent verified brackets. Never bridge a rejected frame."""
    from PIL import Image
    from opening_x11_diagnostic import BLACK

    current, best = [], []
    attempts = black = healthy = 0
    deadline = now() + 2
    while attempts < ATTEMPTS and now() < deadline:
        checkpoint()
        if vm() is not cal.WaitSample.EXACT_WAIT:
            break
        attempts += 1
        observed = sampler(vm.wine9_tick_ms)
        if vm() is not cal.WaitSample.EXACT_WAIT:
            break
        accepted = None
        if observed is not None:
            first, last, pixels = observed
            if valid_span(first, last, MAX_BRACKET_MS):
                is_black = pixels == BLACK
                if is_black or cal.calibrated_pause(title, Image.frombytes("RGB", cal.SIZE, pixels)):
                    accepted = Sample(first, last, is_black)
                    black += int(is_black)
                    healthy += int(not is_black)
        if accepted is None:
            current = []
        else:
            if current and not valid_span(current[-1].last, accepted.first, MAX_TRANSITION_MS):
                current = []
            current.append(accepted)
            if len(current) > len(best):
                best = current[:]
        sleep(.018)
    return attempts, black, healthy, best


def diagnose(owned_role, obs, run, godot, game, common, report, *, core=False, warnings=False, no_mit_shm=False):
    import os
    import native_opening_calibration as cal
    from opening_first_route import VirtualOpeningWindow
    from opening_x11_diagnostic import trace_sampler

    if type(no_mit_shm) is not bool or (no_mit_shm and (not warnings or core)):
        raise ValueError("invalid MIT-SHM-off presentation arm")
    trace = {"status": "no_samples"}
    copyarea = shm = shm_alignment = None
    phase = "fixture"
    attempts = black = healthy = cohort = 0
    checkpoint = obs.STOP.checkpoint
    try:
        copy_package = False
        if warnings:
            from xrecord_copyarea import verify_package, watch
            copy_package = verify_package(common)
        if verify_wine9(common):
            phase = "wine9_verified"
            live = LiveTrace(core=core, warnings=warnings)
            with owned_role(obs, run, "present-diagnostic", "original", godot, game,
                            common, virtual=True, present_trace=live,
                            **({"no_mit_shm": True} if no_mit_shm else {})) as (process, xid):
                window = VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16, "original", process.pid)
                phase = "receiver_bound"
                window.command("mousemove", "639", "479")
                with cal.owned_wait(process.pid, game/"SR.exe") as vm:
                    if vm is not None:
                        title = cal.observe_title(window, checkpoint)
                        phase = "title_ready"
                        cal.start_verified(window, checkpoint)
                        phase = "start_released"
                        deadline = time.monotonic() + 24
                        while time.monotonic() < deadline:
                            checkpoint()
                            window.check()
                            if vm() is cal.WaitSample.EXACT_WAIT:
                                phase = "exact_wait"
                                break
                            time.sleep(.10)
                        if phase == "exact_wait":
                            # Only the already cache-only worker's warning arm
                            # enables this passive, exact-package X11 observer.
                            tap = None
                            with ExitStack() as copy_scope:
                                if warnings:
                                    copyarea = shm = {"status": "unavailable"}
                                    if copy_package and vm() is cal.WaitSample.EXACT_WAIT:
                                        try:
                                            tap = copy_scope.enter_context(watch(window))
                                            tap.begin_clock(vm.wine9_tick_ms)
                                        except (OSError, ValueError, RuntimeError):
                                            pass

                                with trace_sampler(window) as sample:
                                    live.arm()
                                    attempted = burst(cal, sample, vm, title, checkpoint)
                                if tap is not None:
                                    try:
                                        tap.finish_clock(vm.wine9_tick_ms)
                                    except (OSError, ValueError, RuntimeError):
                                        pass
                            if tap is not None and vm() is cal.WaitSample.EXACT_WAIT:
                                copyarea = tap.result()
                                shm = tap.shm_result()
                                if shm["status"] == "exact_target_requests_observed":
                                    shm_alignment = tap.alignment(attempted[3])
                            attempts, black, healthy, samples = attempted
                            cohort = len(samples)
                            if cohort:
                                phase = "sampled"
                                deadline = time.monotonic() + 1
                                while True:
                                    trace = live.summarize(window.xid, samples)
                                    if (trace["status"] not in {"owner_unverified", "cooperative_path_unverified",
                                                               "events_unobserved", "trace_tail_unobserved"}
                                            or time.monotonic() >= deadline):
                                        break
                                    checkpoint()
                                    time.sleep(.025)
            if phase == "sampled" and trace["status"] == "trace_observed":
                phase = "receipt"
                if copyarea is not None:
                    trace["x11_copyarea"] = copyarea
                    trace["x11_shm"] = shm
                    if shm_alignment is not None:
                        trace["x11_shm_alignment"] = shm_alignment
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        # Do not include exception messages, raw Wine output or screenshots.
        # A failed teardown/binding cannot leave behind a positive receipt.
        if trace.get("status") == "trace_observed":
            trace = {"status": "trace_incomplete"}
    if no_mit_shm:
        # The existing Xvfb guard verified its authenticated extension list
        # before Wine boot; require the independent owned RECORD path to
        # reach a complete receipt and also report the extension unavailable.
        if phase == "receipt" and trace.get("x11_shm") == {"status": "extension_unavailable"}:
            state = "verified_absent"
        else:
            phase, state = "shm_control_unverified", "unverified"
            attempts = black = healthy = cohort = 0
            trace = {"status": "no_samples"}
    row = {"status": "NOT_RUN", "phase": phase, "attempts": attempts, "healthy": healthy,
           "black": black, "cohort": cohort, "trace": trace}
    if no_mit_shm:
        row["xvfb_mit_shm"] = state
    report.write(json.dumps(row, allow_nan=False).encode("ascii"))
    return 2


def count_map(value, keys, limit):
    return (isinstance(value, dict) and set(value) <= keys
            and all(type(n) is int and 1 <= n <= limit for n in value.values())
            and sum(value.values()) <= limit)


def x11_request_count(value, keys, maximum, *, extension=False):
    if not isinstance(value, dict):
        return None
    status = value.get("status")
    if status == "exact_target_requests_observed":
        required = {"status", "counts"}
        allowed = required | {"completion_event_requests"} if extension else required
        if not required <= set(value) <= allowed or not value["counts"] or not count_map(value["counts"], keys, maximum):
            return None
        total = sum(value["counts"].values())
        if "completion_event_requests" in value:
            n = value["completion_event_requests"]
            if type(n) is not int or not 0 <= n <= total:
                return None
        return total
    empty = ("unavailable", "exact_target_not_observed", "extension_unavailable") if extension else (
        "unavailable", "exact_target_not_observed")
    return 0 if status in empty and set(value) == {"status"} else None


def valid_alignment(report, shm, transitions):
    if (not isinstance(report, dict) or not isinstance(shm, dict)
            or shm.get("status") != "exact_target_requests_observed"):
        return False
    if report == {"status": "clock_unavailable"}:
        return True
    if report.get("status") != "calibrated" or set(report) != {"status", "unique", "ambiguous"}:
        return False
    unique, ambiguous = report["unique"], report["ambiguous"]
    for field in (unique, ambiguous):
        if not count_map(field, TRANSITIONS, sum(transitions.values())):
            return False
    return (sum(unique.values()) <= shm["counts"].get("owned_full_upload_request", 0)
            and all(unique.get(k, 0) + ambiguous.get(k, 0) <= transitions.get(k, 0) for k in TRANSITIONS))


def intervals_valid(value, events, onset, recovery):
    if not isinstance(value, dict) or set(value) != {"events", *TRANSITIONS}:
        return False
    totals = value["events"]
    front = events.get("front_write", 0)
    if not front or not count_map(totals, FRONT_INTERVALS, front) or sum(totals.values()) != front:
        return False
    for name, association in zip(("black_onset", "colored_recovery"), (onset, recovery)):
        limit = association.get("front_write", 0)
        counts = value[name]
        if not count_map(counts, FRONT_INTERVALS, limit) or sum(counts.values()) != limit:
            return False
    used = {key: sum(value[name].get(key, 0) for name in TRANSITIONS) for key in FRONT_INTERVALS}
    left = [totals.get(key, 0) - used[key] for key in ("zero", "positive")]
    # An unknown gap uses either an unknown event or (at least) one event of
    # each known category. A known gap already used one of its own events.
    return min(left) >= 0 and used["unknown"] <= totals.get("unknown", 0) + min(left)


def published(rc, path: Path, read_report, *, no_mit_shm=False):
    """Strict whitelist before any worker value is exposed by the parent."""
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            row = read_report(report)
        fields = {"status", "phase", "attempts", "healthy", "black", "cohort", "trace"}
        if no_mit_shm:
            fields.add("xvfb_mit_shm")
        if (not isinstance(row, dict) or set(row) != fields
                or row["status"] != "NOT_RUN" or row["phase"] not in PHASES):
            return None
        if no_mit_shm:
            if row["phase"] == "receipt":
                if row["xvfb_mit_shm"] != "verified_absent":
                    return None
            elif row["phase"] != "shm_control_unverified" or row["xvfb_mit_shm"] != "unverified":
                return None
        elif row["phase"] == "shm_control_unverified":
            return None
        phase, attempts, healthy, black, cohort, trace = (row[k] for k in (
            "phase", "attempts", "healthy", "black", "cohort", "trace"))
        if (any(type(n) is not int for n in (attempts, healthy, black, cohort))
                or not 0 <= cohort <= black + healthy <= attempts <= ATTEMPTS
                or min(black, healthy) < 0
                or (phase in {"sampled", "receipt"}) != bool(cohort)
                or (phase not in {"exact_wait", "sampled", "receipt"} and attempts)
                or not isinstance(trace, dict)):
            return None
        status = trace.get("status")
        if no_mit_shm and (trace.get("x11_shm") != {"status": "extension_unavailable"}
                           if phase == "receipt" else trace != {"status": "no_samples"}):
            return None
        if status in EMPTY_TRACE:
            if set(trace) != {"status"} or phase == "receipt" or (
                    bool(cohort) != (status != "no_samples")):
                return None
        elif status == "trace_observed":
            base_keys = {"status", "renderer", *COOP, "event_counts", "transitions",
                         "black_onset_associations", "colored_recovery_associations"}
            if (phase != "receipt" or not base_keys <= set(trace) <= (base_keys | {"front_write_intervals", "x11_surface",
                                                                      "x11_copyarea", "x11_shm", "x11_shm_alignment"})
                    or trace["renderer"] not in RENDERERS
                    or any(type(trace[key]) is not bool for key in COOP)):
                return None
            events, transitions = trace["event_counts"], trace["transitions"]
            if (not count_map(events, FAMILIES, EVENT_LIMIT) or not events or
                    not count_map(transitions, TRANSITIONS, min(cohort, SAMPLE_LIMIT) - 1)):
                return None
            if "x11_surface" in trace:
                state = trace["x11_surface"]
                if (state not in ("owned_attempt", "no_owned_attempt", "target_unbound", "budget")
                        or (state == "owned_attempt") != bool(events.get("x11_surface_flush_attempt"))):
                    return None
            elif "x11_surface_flush_attempt" in events:
                return None
            budget = copyarea = shm = None
            if "x11_copyarea" in trace:
                from xrecord_copyarea import KINDS, REQUESTS_MAX
                copyarea = trace["x11_copyarea"]
                budget = x11_request_count(copyarea, KINDS, REQUESTS_MAX)
                if budget is None:
                    return None
            if "x11_shm" in trace:
                from xrecord_copyarea import REQUESTS_MAX
                from xrecord_shm import TYPES
                shm = trace["x11_shm"]
                count = x11_request_count(shm, TYPES, REQUESTS_MAX, extension=True)
                if (budget is None or count is None or budget + count > REQUESTS_MAX
                        or (copyarea["status"] == "unavailable") != (shm["status"] == "unavailable")):
                    return None
            if trace["renderer"] != ("gdi_copy_observed" if "gdi_copy" in events else "execution_unobserved"):
                return None
            onset, recovery = trace["black_onset_associations"], trace["colored_recovery_associations"]
            for associations, transition in ((onset, "black_onset"), (recovery, "colored_recovery")):
                if (not isinstance(associations, dict) or set(associations) - PRESENT_FAMILIES or
                        any(type(n) is not int or not 1 <= n <= transitions.get(transition, 0)
                            for n in associations.values())):
                    return None
            if any(onset.get(k, 0) + recovery.get(k, 0) > events.get(k, 0) for k in onset.keys() | recovery.keys()):
                return None
            if "x11_shm_alignment" in trace and not valid_alignment(
                    trace["x11_shm_alignment"], shm, transitions):
                return None
            if "front_write_intervals" in trace and not intervals_valid(
                    trace["front_write_intervals"], events, onset, recovery):
                return None
        else:
            return None
        # All keys and values above have now been typed and allowlisted.
        return "present_trace_" + phase, json.dumps(row, separators=(",", ":"), sort_keys=True)
    except (OSError, ValueError, TypeError, RecursionError):
        return None
