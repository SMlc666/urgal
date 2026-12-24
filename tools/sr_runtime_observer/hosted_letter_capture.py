"""Private A01 continuation sidecar; never changes paired acceptance."""

import contextlib
import os
import re
import stat
import subprocess
import time

import native_opening_calibration as cal
import opening_pair
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, sampled_interval_separations
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow, opening_refs
from opening_letter_route import (Bracket, CELL, INTERLUDE, State, TARGET, WAITS,
                                  WITNESSED_REVEAL_PC, interlude_state, measure, valid_timing, wait_state)
from opening_letter_x11 import actuate
from option_pair import Window


ROLES = ("original", "port")
STAGES = frozenset({
    "opening_prefix", "driver", "input_scope", "record_unavailable", "record_unverified",
    "record_not_server_event", "record_bad_packet", "record_wrong_client", "record_wrong_button",
    "record_wrong_receiver", "record_button_modifier", "record_sequence_unverified",
    "record_down_not_delivered", "record_up_not_delivered", "input_send", "keymap_unverified",
    "button_state_unverified", "exact_vm_wait", "wait_174", "wait_210", "wait_230",
    "wait_order", "interlude_vm_unverified", "interlude_visual_unverified", "target_wait_unverified", "input_clock", "capture_length", "capture_clock",
    "background_changed", "first_cell_unverified", "target_cell_not_blank",
    "reveal_unbracketed", "first_ink_unobserved",
})


def stopped(stage):
    return {"status": "NOT_RUN", "stage": stage if stage in STAGES else "driver"}


def port_state(path):
    """Small atomic projection from the one launched port, no arbitrary text."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as stream:
            data = os.fstat(stream.fileno())
            if (not stat.S_ISREG(data.st_mode) or data.st_uid != os.getuid()
                    or not 1 <= data.st_size <= 32):
                return None
            raw = stream.read(33)
        if len(raw) != data.st_size:
            return None
    except OSError:
        return None
    if raw == b"interlude":
        return State(INTERLUDE, "interlude")
    row = re.fullmatch(rb"wait (134|210|230) ([0-9]{2,3}) ([0-9]{2,3})", raw)
    if row:
        pc, x, y = map(int, row.groups())
        return State(pc, "wait", (x, y))
    row = re.fullmatch(rb"reveal ([012])", raw)
    if row:
        return State(WITNESSED_REVEAL_PC, "reveal", glyphs=int(row[1]))
    return None


def route(window, state, refs, checkpoint, *, port):
    def sample():
        t0 = time.monotonic_ns()
        before = state()
        mode = "RGB" if before == State(INTERLUDE, "interlude") else "L"
        image = window.grab().convert(mode)
        after = state()
        return Bracket(Acquired(Interval(t0, time.monotonic_ns()), image), before, after)

    # Fixed background target. The normal Start observer's allowed commands
    # stay unchanged. Only this authenticated handoff may move to this point.
    record_scope(window)
    Window.command(window, "mousemove", *map(str, TARGET))
    record_scope(window)

    def settle(pc):
        first_stamp = None
        had_interlude = False
        deadline = time.monotonic_ns() + (1000 if pc == 134 else 8500) * NS_MS
        while time.monotonic_ns() < deadline:
            checkpoint()
            frame = sample()
            if pc == INTERLUDE and interlude_state(frame):
                had_interlude = True
            if (frame.before == frame.after and isinstance(frame.before, State)
                    and frame.before.kind == "wait" and frame.before.pc > pc):
                raise Unobserved("wait_order")
            if not wait_state(frame, pc):
                first_stamp = None
            elif first_stamp is None:
                first_stamp = frame.acquisition.interval.end
            elif frame.acquisition.interval.begin - first_stamp >= 80 * NS_MS:
                return
            time.sleep(.025)
        if pc == INTERLUDE:
            raise Unobserved("interlude_visual_unverified" if had_interlude else "interlude_vm_unverified")
        raise Unobserved("exact_vm_wait" if pc == 134 else "wait_" + str(pc))

    def approve(pc):
        before = state()
        lo = time.monotonic_ns()
        rgb = window.grab().convert("RGB")
        after = state()
        image = rgb if pc == INTERLUDE else rgb.convert("L")
        frame = Bracket(Acquired(Interval(lo, time.monotonic_ns()), image), before, after)
        if pc == INTERLUDE:
            if not interlude_state(frame):
                raise Unobserved("interlude_vm_unverified")
            if not wait_state(frame, pc):
                raise Unobserved("interlude_visual_unverified")
            return frame
        if not wait_state(frame, pc) or refs.observe(rgb)[0] not in ("pause", "reveal"):
            raise Unobserved("exact_vm_wait" if pc == 134 else "wait_" + str(pc))
        return frame

    for pc in WAITS:
        settle(pc)
        last = pc == WAITS[-1]
        clear, (down, up), captures = actuate(window, lambda: approve(pc), checkpoint,
                                               sample=sample if last else None)
        if not last:
            continue
        # A predicted native PC is insufficient: require two independent
        # acquisitions of the same first-only visible cell before the second.
        deadline = down.begin + 1850 * NS_MS
        while time.monotonic_ns() < deadline and len(captures) < 159:
            checkpoint()
            captures.append(sample())
            if len(captures) >= 2:
                blank = clear.acquisition.image.crop(CELL).tobytes()
                # Defer expensive full-cohort checks until two positive
                # candidates (or terminal refusal), to minimize sampling
                # interference and keep the interval provenance unchanged.
                if all(s.acquisition.image.crop(CELL).tobytes() != blank for s in captures[-2:]):
                    observed = measure(clear, down, up, captures, port=port)
                    record_scope(window)
                    return observed
            time.sleep(.010)
        measure(clear, down, up, captures, port=port)
        raise Unobserved("first_ink_unobserved")


def receipt(obs, run, game, role, process, xid):
    if role not in ROLES:
        raise ValueError("unapproved_letter_role")
    stage = "opening_prefix"
    try:
        refs = opening_refs(run/"pair")
        path = run/"pair"/"opening"/role
        opening_pair.inspect(path, role, refs, manifest_version=2,
                             analyze=lambda s, r: opening_pair.measure(s, r, first_wait_only=True))
        stage = "driver"
        original = role == "original"
        if original:
            window = VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16, role, process.pid)
            reader = cal.owned_wait(process.pid, game/"SR.exe")
        else:
            window = OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 24, role, process.pid, exact_focus=True)
            reader = contextlib.nullcontext()
        with reader as native:
            if original and native is None:
                return stopped("exact_vm_wait")
            state = native.a01_letter_continuation if original else lambda: port_state(run/"port"/"letter-state")
            return route(window, state, refs, obs.STOP.checkpoint, port=not original)
    except (ValueError, OSError, RuntimeError, KeyError, TypeError, IndexError, subprocess.SubprocessError) as e:
        return stopped(str(e) if isinstance(e, Unobserved) else stage)


def published(row):
    if type(row) is not dict or set(row) != set(ROLES):
        return None
    for side in row.values():
        if type(side) is not dict:
            return None
        if set(side) == {"status", "stage"} and side["status"] == "NOT_RUN":
            if type(side["stage"]) is not str or side["stage"] not in STAGES:
                return None
        elif (set(side) != {"status", "down_to_ink_ms", "release_to_ink_ms"} or side["status"] != "OBSERVED"
              or not valid_timing(side["down_to_ink_ms"], side["release_to_ink_ms"])):
            return None
    return row


def sampled_advisory(row, *, run_id):
    """One historical first-ink candidate with two agreeing input anchors."""
    if (type(run_id) is not str or not 1 <= len(run_id) <= 20
            or not run_id.isascii() or not run_id.isdecimal() or run_id.startswith("0")):
        return None
    admitted = published(row)
    if admitted is None or any(side["status"] != "OBSERVED" for side in admitted.values()):
        return None
    candidates = sampled_interval_separations(
        admitted["original"], admitted["port"], ("down_to_ink_ms", "release_to_ink_ms"))
    # The two brackets describe the same ink event, not two differences. A
    # variable hold could change the order under one anchor; do not conflate.
    if (candidates is None or len(candidates) != 2
            or candidates[0]["earlier_qualified_interval"] != candidates[1]["earlier_qualified_interval"]):
        return None
    down, release = candidates
    return {"status": "advisory", "scope": "historical_same_run",
            "source_run_id": run_id, "source": "hy_a01_letter_continuation_x11_nosync",
            "window": "owned_app_window_optical", "language": "unmodified_japanese_desktop",
            "anchor": "x_server_button1_down_receipt",
            "metric_semantics": "first_qualified_ink_acquisition_not_actual_onset",
            "comparison_status": "not_run", "current_build_status": "not_run",
            "candidates": [{**down, "same_ink_corroboration": {
                "anchor": "x_server_button1_release_receipt", **release}}]}
