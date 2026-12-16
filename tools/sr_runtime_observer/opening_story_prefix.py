"""Bounded original A01 wait-to-wait route from the verified opening prefix."""
import os
import subprocess
import time

import opening_pair

from native_opening_calibration import OwnedVmReader, owned_wait
from native_story_trigger import PREFIX_WAITS
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_first_route import VirtualOpeningWindow, opening_refs
from opening_letter_route import (Bracket, FRAME_MS, GAP_MS, INTERLUDE, MAX_HOLD_MS,
                                  State, TARGET, wait_state)
from opening_letter_x11 import actuate
from option_pair import Window


STEP_REFUSALS = frozenset((
    "story_prefix_capture_clock", "story_prefix_skipped_wait",
    "story_prefix_wait_unobserved", "story_prefix_wait_lost",
    "story_prefix_input_clock", "story_prefix_input_unverified", "story_prefix_ownership",
))
OTHER_REFUSALS = frozenset((
    "story_prefix_opening", "story_prefix_live_scope", "story_prefix_reader",
    "story_prefix_invalid_plan", "input_scope",
))


class PrefixRefusal(Unobserved):
    def __init__(self, stage, expected_pc):
        if stage not in STEP_REFUSALS or type(expected_pc) is not int or expected_pc not in PREFIX_WAITS:
            raise ValueError("invalid fixed story prefix refusal")
        super().__init__(stage)
        self.expected_pc = expected_pc


def _cohort(sample, expected, checkpoint, *, lower, clock, sleep, limit):
    consecutive = None
    previous = lower
    while clock() < limit:
        checkpoint()
        bracket = sample()
        span = bracket.acquisition.interval
        if (not valid(span, FRAME_MS) or span.begin < previous
                or span.end > clock()):
            raise Unobserved("story_prefix_capture_clock")
        if (bracket.before == bracket.after and isinstance(bracket.before, State)
                and bracket.before.pc > expected):
            raise Unobserved("story_prefix_skipped_wait")
        if not wait_state(bracket, expected, allowed=PREFIX_WAITS):
            consecutive = None
        elif consecutive is None or span.begin - previous > GAP_MS * NS_MS:
            consecutive = span.end
        elif span.begin - consecutive >= 80 * NS_MS:
            return
        previous = span.end
        sleep(.025)
    raise Unobserved("story_prefix_wait_unobserved")


def _run(sample, owned_click, checkpoint, *, clock, sleep):
    lower = clock()
    upper = lower + 64_000 * NS_MS
    for position, expected in enumerate(PREFIX_WAITS):
        limit = min(upper, clock() + (1600 if position == 0 else 8500) * NS_MS)
        try:
            _cohort(sample, expected, checkpoint, lower=lower, clock=clock, sleep=sleep, limit=limit)
            if position == len(PREFIX_WAITS)-1:
                return "a01_prefix_through_342"  # No terminal gesture.

            def approve():
                bracket = sample()
                span = bracket.acquisition.interval
                if (not wait_state(bracket, expected, allowed=PREFIX_WAITS)
                        or span.begin < lower or span.end > clock() or clock() >= upper):
                    raise Unobserved("story_prefix_wait_lost")
                return bracket

            try:
                before, (down, up), _ = owned_click(approve)
            except Unobserved as exc:
                stage = str(exc)
                if stage not in STEP_REFUSALS:
                    stage = ("story_prefix_ownership" if stage == "input_scope"
                             else "story_prefix_input_unverified")
                raise PrefixRefusal(stage, expected) from None
            last = before.acquisition.interval
            if (not valid(down, FRAME_MS) or not valid(up, FRAME_MS)
                    or not last.end <= down.begin < down.end <= up.begin
                    or down.begin - last.end > GAP_MS * NS_MS
                    or up.end - down.begin > MAX_HOLD_MS * NS_MS or up.end > clock()):
                raise Unobserved("story_prefix_input_clock")
            lower = up.end
        except PrefixRefusal:
            raise
        except Unobserved as exc:
            if str(exc) in STEP_REFUSALS:
                raise PrefixRefusal(str(exc), expected) from None
            raise PrefixRefusal("story_prefix_ownership", expected) from None
        except (OSError, ValueError, subprocess.SubprocessError):
            raise PrefixRefusal("story_prefix_ownership", expected) from None
    raise Unobserved("story_prefix_invalid_plan")


def observe_a01_prefix(window, native, checkpoint):
    """Seven scoped clicks maximum; stop at settled 342, or first refusal."""
    if not isinstance(window, VirtualOpeningWindow) or not isinstance(native, OwnedVmReader):
        raise Unobserved("story_scope")
    record_scope(window)
    Window.command(window, "mousemove", *map(str, TARGET))
    record_scope(window)

    def sample():
        lo = time.monotonic_ns()
        before = native.a01_story_prefix_wait()
        # Avoid fetching an unrelated/busy frame. A matching typed state
        # still needs independent optical corroboration after it settles.
        if before is None:
            return Bracket(Acquired(Interval(lo, time.monotonic_ns()), None), None, None)
        mode = "RGB" if before.pc == INTERLUDE else "L"
        window.check()
        image = window.grab().convert(mode)
        window.check()
        after = native.a01_story_prefix_wait()
        return Bracket(Acquired(Interval(lo, time.monotonic_ns()), image), before, after)

    def click(approve):
        return actuate(window, approve, checkpoint)

    observed = _run(sample, click, checkpoint, clock=time.monotonic_ns, sleep=time.sleep)
    record_scope(window)
    return observed


OBSERVED = {"status": "OBSERVED", "stage": "a01_prefix_through_342"}


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            row = read_report(report)
        if row == OBSERVED:
            return row
        if (type(row) is not dict or row.get("status") != "NOT_RUN"
                or type(row.get("stage")) is not str):
            return None
        if set(row) == {"status", "stage"} and row["stage"] in OTHER_REFUSALS:
            return row
        if (set(row) == {"status", "stage", "expected_pc"} and row["stage"] in STEP_REFUSALS
                and type(row["expected_pc"]) is int and row["expected_pc"] in PREFIX_WAITS):
            return row
    except (OSError, ValueError, TypeError, UnicodeError, RecursionError):
        pass
    return None


def receipt(obs, run, game, process, xid):
    """Adapter for the existing owned original callback; no launch or report IO."""
    stage = "story_prefix_opening"
    try:
        refs = opening_refs(run/"pair")
        captured = run/"pair"/"opening"/"original"
        opening_pair.inspect(captured, "original", refs, manifest_version=2,
                             analyze=lambda captured, refs: opening_pair.measure(
                                 captured, refs, first_wait_only=True))
        stage = "story_prefix_live_scope"
        window = VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16, "original", process.pid)
        record_scope(window)
        with owned_wait(process.pid, game/"SR.exe") as native:
            if native is None:
                raise Unobserved("story_prefix_reader")
            return {"status": "OBSERVED",
                    "stage": observe_a01_prefix(window, native, obs.STOP.checkpoint)}
    except PrefixRefusal as exc:
        return {"status": "NOT_RUN", "stage": str(exc), "expected_pc": exc.expected_pc}
    except Unobserved as exc:
        if str(exc) in OTHER_REFUSALS:
            stage = str(exc)
    except (ValueError, OSError, RuntimeError, KeyError, TypeError, IndexError,
            subprocess.SubprocessError):
        pass
    return {"status": "NOT_RUN", "stage": stage}
