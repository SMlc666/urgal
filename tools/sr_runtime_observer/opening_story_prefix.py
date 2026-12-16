"""Bounded original A01 wait-to-wait route from the verified opening prefix."""
import os
import subprocess
import time

import opening_pair
import opening_story_clear

from native_opening_calibration import OwnedVmReader, owned_wait
from native_story_trigger import CLEAR_WAITS, EXTENDED_WAITS, PREFIX_WAITS
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_first_route import VirtualOpeningWindow, opening_refs
from opening_letter_route import (Bracket, FRAME_MS, GAP_MS, INTERLUDE, MAX_HOLD_MS,
                                  State, TARGET, novel_book_box, wait_state)
from opening_letter_x11 import (actuate, actuate_story_clear_hold, LONG_HOLD_CAP_MS,
                                 TIMING_STAGE, StoryClearTimingRefusal, valid_timing_reason)
from option_pair import Window


STEP_REFUSALS = frozenset((
    "story_prefix_capture_clock", "story_prefix_skipped_wait",
    "story_prefix_wait_unobserved", "story_prefix_wait_lost",
    "story_prefix_input_clock", "story_prefix_input_unverified", "story_prefix_ownership",
    "story_clear_held_coverage", "story_clear_old_ink_unobserved", "story_clear_timing_unverified", "story_clear_optical_unobserved",
))
OTHER_REFUSALS = frozenset((
    "story_prefix_opening", "story_prefix_live_scope", "story_prefix_reader",
    "story_prefix_invalid_plan", "input_scope",
))


# Pinned A01 PC248/258/268 print 25+25+3 ordinary cells between these waits.
# At authored speed 60, Config100%, 500 units/cell and 100 units/30 Hz
# logical tick give ~8.83s for text alone; 8.5s cannot cover that route.
# See OPENING_STORY_HANDOFF.md. Keep the 64s whole-route bound unchanged.
PC272_WAIT_MS = 10_000
EXTENSION_WAIT_MS = {372: 7000, 402: 6500, 424: 5000, 444: 3500}
CLEAR_WAIT_MS = {484: 10700, 504: 5000, 536: 7500}

DIAG_272 = frozenset((
    "vm_unverified", "vm_cursors_disagree", "vm_halted",
    "previous_click_wait", "previous_other_mode", "between_waits",
    "after_text_248", "after_text_258", "after_text_268",
    "target_other_mode", "later_cursor", "other_cursor",
    "target_unbracketed", "target_geometry_unverified", "target_marker_hidden",
    "target_marker_outside_grid", "target_black_frame", "target_marker_pixels_missing",
    "target_visible",
))


class Probe272:
    """Sample diagnostics on existing acquisitions only; never grant a wait."""
    def __init__(self, typed, limit):
        self.typed = typed
        self.limit = limit
        self.next_ns = 0
        self.budget = 18
        self.last = None
        self.seen = set()

    def take(self, bracket, visible):
        now = bracket.acquisition.interval.end
        if now < self.next_ns or self.budget == 0:
            return
        # Reserve the final sample for text that becomes ready near the deadline.
        if self.budget == 1 and now < self.limit - 350 * NS_MS:
            return
        self.next_ns = now + 450 * NS_MS
        self.budget -= 1
        state = bracket.before
        if isinstance(state, State) and state.pc == 272 and state == bracket.after:
            image = bracket.acquisition.image
            if visible:
                label = "target_visible"
            elif novel_book_box(state, 272) is None:
                label = "target_marker_outside_grid"
            elif image.getextrema()[1] == 0:
                label = "target_black_frame"
            else:
                label = "target_marker_pixels_missing"
        else:
            try:
                label = self.typed()
            except (OSError, ValueError, TypeError):
                label = "vm_unverified"
        self.last = label if isinstance(label, str) and label in DIAG_272 else "vm_unverified"
        self.seen.add(self.last)

    def result(self):
        if self.last is not None:
            return {"seen": sorted(self.seen), "last": self.last}
        return None


def valid_probe_272(value):
    if type(value) is not dict or set(value) != {"seen", "last"}:
        return False
    seen, last = value["seen"], value["last"]
    return (type(seen) is list and 1 <= len(seen) <= len(DIAG_272)
            and all(type(label) is str and label in DIAG_272 for label in seen)
            and sorted(set(seen)) == seen and type(last) is str and last in seen)


class PrefixRefusal(Unobserved):
    def __init__(self, stage, expected_pc, probe=None, *, held_reason=None, timing_reason=None):
        if stage not in STEP_REFUSALS or type(expected_pc) is not int or expected_pc not in CLEAR_WAITS:
            raise ValueError("invalid fixed story prefix refusal")
        super().__init__(stage)
        self.expected_pc = expected_pc
        if probe is not None and (stage != "story_prefix_wait_unobserved" or expected_pc != 272
                                  or not valid_probe_272(probe)):
            raise ValueError("invalid fixed story probe")
        self.probe = probe
        if held_reason is not None and (stage != opening_story_clear.HELD_STAGE
                                        or expected_pc != 444
                                        or not opening_story_clear.valid_held_reason(held_reason)):
            raise ValueError("invalid held reason scope")
        self.held_reason = held_reason
        if timing_reason is not None and (stage != TIMING_STAGE or expected_pc != 444
                                          or not valid_timing_reason(timing_reason)):
            raise ValueError("invalid timing reason scope")
        self.timing_reason = timing_reason


def _cohort(sample, expected, checkpoint, *, lower, clock, sleep, limit, probe=None, allowed=PREFIX_WAITS):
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
        visible = wait_state(bracket, expected, allowed=allowed)
        if probe is not None:
            probe.take(bracket, visible)
        if not visible:
            consecutive = None
        elif consecutive is None or span.begin - previous > GAP_MS * NS_MS:
            consecutive = span.end
        elif span.begin - consecutive >= 80 * NS_MS:
            return
        previous = span.end
        sleep(.025)
    raise Unobserved("story_prefix_wait_unobserved")


def _run(sample, owned_click, checkpoint, *, clock, sleep, diagnostic_272=None, extend=False, clear_sample=None, stop_at_clear=False, hold_click=None):
    lower = clock()
    clear = clear_sample is not None
    if (stop_at_clear and not clear) or (hold_click is not None and not stop_at_clear):
        raise Unobserved("story_prefix_invalid_plan")
    allowed = EXTENDED_WAITS if stop_at_clear else CLEAR_WAITS if clear else EXTENDED_WAITS if extend else PREFIX_WAITS
    upper = lower + (90_000 if stop_at_clear else 115_000 if clear else 90_000 if extend else 64_000) * NS_MS
    erase = None
    for position, expected in enumerate(allowed):
        budget_ms = (1600 if position == 0 else PC272_WAIT_MS if expected == 272
                     else EXTENSION_WAIT_MS.get(expected, CLEAR_WAIT_MS.get(expected, 8500)))
        limit = min(upper, clock() + budget_ms * NS_MS)
        probe = Probe272(diagnostic_272, limit) if expected == 272 and diagnostic_272 is not None else None
        long_hold = hold_click is not None and expected == 444
        try:
            _cohort(sample, expected, checkpoint, lower=lower, clock=clock, sleep=sleep, limit=limit, probe=probe, allowed=allowed)
            if position == len(allowed)-1 and not stop_at_clear:
                if clear:
                    if not opening_story_clear.valid_receipt(erase):
                        raise Unobserved("story_prefix_invalid_plan")
                    return {"status": "OBSERVED", "stage": "a01_prefix_through_536", "erase": erase}
                return "a01_prefix_through_444" if extend else "a01_prefix_through_342"  # No terminal gesture.

            def approve():
                bracket = sample()
                span = bracket.acquisition.interval
                if (not wait_state(bracket, expected, allowed=allowed)
                        or span.begin < lower or span.end > clock() or clock() >= upper):
                    raise Unobserved("story_prefix_wait_lost")
                if clear and expected == 444:
                    opening_story_clear.ink_mask(bracket.acquisition.image)
                return bracket

            try:
                if long_hold:
                    before, (down, up), frames, after = hold_click(approve)
                    immediate = [*frames, after]
                else:
                    before, (down, up), immediate = owned_click(
                        approve, **({"sample": clear_sample} if clear and expected == 444 else {}))
            except StoryClearTimingRefusal:
                raise
            except Unobserved as exc:
                stage = str(exc)
                if stage not in STEP_REFUSALS:
                    stage = ("story_prefix_ownership" if stage == "input_scope"
                             else "story_prefix_input_unverified")
                raise PrefixRefusal(stage, expected) from None
            last = before.acquisition.interval
            limit_hold = LONG_HOLD_CAP_MS if long_hold else MAX_HOLD_MS
            if (not valid(down, FRAME_MS) or not valid(up, FRAME_MS)
                    or not last.end <= down.begin < down.end <= up.begin
                    or down.begin - last.end > GAP_MS * NS_MS
                    or up.end - down.begin > limit_hold * NS_MS or up.end > clock()):
                raise Unobserved("story_prefix_input_clock")
            if clear and expected == 444:
                if long_hold and after.acquisition.interval.begin < up.end:
                    raise StoryClearTimingRefusal("post_release_order")
                try:
                    held = opening_story_clear.held_pixels(before, down, up, frames) if long_hold else None
                except opening_story_clear.HeldRefusal as exc:
                    raise PrefixRefusal(opening_story_clear.HELD_STAGE, expected,
                                        held_reason=exc.reason) from None
                erase = opening_story_clear.observe(before, down, up, immediate, clear_sample,
                                                     checkpoint, clock=clock, sleep=sleep, held=held)
                if stop_at_clear:
                    return {"status": "OBSERVED", "stage": "a01_pc444_erase", "erase": erase}
            lower = up.end
        except PrefixRefusal:
            raise
        except StoryClearTimingRefusal as exc:
            raise PrefixRefusal(TIMING_STAGE, expected,
                                timing_reason=exc.reason if long_hold else None) from None
        except Unobserved as exc:
            if str(exc) in STEP_REFUSALS:
                details = (probe.result() if probe is not None
                           and str(exc) == "story_prefix_wait_unobserved" else None)
                raise PrefixRefusal(str(exc), expected, details) from None
            raise PrefixRefusal("story_prefix_ownership", expected) from None
        except (OSError, ValueError, subprocess.SubprocessError):
            raise PrefixRefusal("story_prefix_ownership", expected) from None
    raise Unobserved("story_prefix_invalid_plan")


def observe_a01_prefix(window, native, checkpoint, *, extend=False, clear=False, stop_at_clear=False, long_hold=False):
    """Stop at the selected fixed end point, or first refusal."""
    if not isinstance(window, VirtualOpeningWindow) or not isinstance(native, OwnedVmReader):
        raise Unobserved("story_scope")
    record_scope(window)
    Window.command(window, "mousemove", *map(str, TARGET))
    record_scope(window)

    def sample():
        lo = time.monotonic_ns()
        before = native.a01_story_prefix_wait(extend=extend, clear=clear)
        # Avoid fetching an unrelated/busy frame. A matching typed state
        # still needs independent optical corroboration after it settles.
        if before is None:
            return Bracket(Acquired(Interval(lo, time.monotonic_ns()), None), None, None)
        mode = "RGB" if before.pc == INTERLUDE else "L"
        window.check()
        image = window.grab().convert(mode)
        window.check()
        after = native.a01_story_prefix_wait(extend=extend, clear=clear)
        return Bracket(Acquired(Interval(lo, time.monotonic_ns()), image), before, after)

    def clear_state(mixed):
        label = native.a01_story_clear_window()
        return label if label is not None or not mixed else native.a01_story_prefix_wait(clear=True)

    def clear_sample(mixed=False):
        lo = time.monotonic_ns()
        before = clear_state(mixed)
        window.check()
        image = window.grab().convert("L")
        window.check()
        after = clear_state(mixed)
        return Bracket(Acquired(Interval(lo,time.monotonic_ns()),image),before,after)

    def click(approve, **options):
        return actuate(window, approve, checkpoint, **options)

    def hold_click(approve):
        return actuate_story_clear_hold(window, approve, checkpoint, lambda: clear_sample(True))

    observed = _run(sample, click, checkpoint, clock=time.monotonic_ns, sleep=time.sleep,
                    diagnostic_272=native.a01_story_prefix_272_diagnostic, extend=extend,
                    clear_sample=clear_sample if clear else None, stop_at_clear=stop_at_clear,
                    hold_click=hold_click if long_hold else None)
    record_scope(window)
    return observed


OBSERVED = {"status": "OBSERVED", "stage": "a01_prefix_through_342"}
OBSERVED_EXTENDED = {"status": "OBSERVED", "stage": "a01_prefix_through_444"}


def published(rc, path, read_report, *, extend=False, clear=False):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            row = read_report(report)
        return validate_row(row, extend=extend, clear=clear)
    except (OSError, ValueError, TypeError, UnicodeError, RecursionError):
        return None


def validate_row(row, *, extend=False, clear=False):
    try:
        if clear:
            if (type(row) is dict and set(row) == {"status","stage","erase"}
                    and row["status"] == "OBSERVED" and row["stage"] == "a01_prefix_through_536"
                    and opening_story_clear.valid_receipt(row["erase"])):
                return row
        elif row == (OBSERVED_EXTENDED if extend else OBSERVED):
            return row
        if (type(row) is not dict or row.get("status") != "NOT_RUN"
                or type(row.get("stage")) is not str):
            return None
        if set(row) == {"status", "stage"} and row["stage"] in OTHER_REFUSALS:
            return row
        base = {"status", "stage", "expected_pc"}
        if (set(row) in (base, base | {"pc272_probe"}) and row["stage"] in STEP_REFUSALS
                and row["stage"] != "story_clear_held_coverage"
                and type(row["expected_pc"]) is int
                and row["expected_pc"] in (CLEAR_WAITS if clear else EXTENDED_WAITS if extend else PREFIX_WAITS)
                and (not row["stage"].startswith("story_clear_") or (clear and row["expected_pc"] == 444))):
            if "pc272_probe" not in row or (
                    row["stage"] == "story_prefix_wait_unobserved" and row["expected_pc"] == 272
                    and valid_probe_272(row["pc272_probe"])):
                return row
    except (OSError, ValueError, TypeError, UnicodeError, RecursionError):
        pass
    return None


def receipt(obs, run, game, process, xid, *, extend=False, clear=False, stop_at_clear=False, continue_route=None, long_hold=False):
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
            result = observe_a01_prefix(window, native, obs.STOP.checkpoint,
                                        **({"extend": True} if extend else {}),
                                        **({"clear": True} if clear else {}),
                                        **({"stop_at_clear": True} if stop_at_clear else {}),
                                        **({"long_hold": True} if long_hold else {}))
            if continue_route is not None:
                if not clear or stop_at_clear or extend or long_hold or not isinstance(result, dict) or result.get("stage") != "a01_prefix_through_536":
                    raise Unobserved("story_prefix_invalid_plan")
                return continue_route(window, native, obs.STOP.checkpoint)
            return result if clear else {"status": "OBSERVED", "stage": result}
    except PrefixRefusal as exc:
        row = {"status": "NOT_RUN", "stage": str(exc), "expected_pc": exc.expected_pc}
        if exc.probe is not None:
            row["pc272_probe"] = exc.probe
        if exc.held_reason is not None:
            row["held_reason"] = exc.held_reason
        if exc.timing_reason is not None:
            row["timing_reason"] = exc.timing_reason
        return row
    except Unobserved as exc:
        if str(exc) in OTHER_REFUSALS:
            stage = str(exc)
    except (ValueError, OSError, RuntimeError, KeyError, TypeError, IndexError,
            subprocess.SubprocessError):
        pass
    return {"status": "NOT_RUN", "stage": stage}
