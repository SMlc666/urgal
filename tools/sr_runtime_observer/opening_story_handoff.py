"""One original-only route segment, after an independently reached A01 terminal wait.

No launch, save loading/injection, skip, choice, or automatic retry. The caller
must already own the pinned original, Xvfb, and authenticated reader.
"""
import time

from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_first_route import VirtualOpeningWindow
from opening_letter_route import TARGET
from opening_letter_x11 import actuate
from option_pair import Window

A01 = "a01_terminal_wait"
A02 = "a02_first_wait"


def _transition(sample, owned_click, checkpoint, *, clock, sleep):
    def settle(expected, budget_ms, refusal):
        first = None
        deadline = clock() + budget_ms * NS_MS
        while clock() < deadline:
            checkpoint()
            stamp, span = sample()
            if stamp != expected or not valid(span, 100):
                first = None
            elif first is None:
                first = span
            elif span.begin - first.end >= 80 * NS_MS:
                return
            sleep(.025)
        raise Unobserved(refusal)

    settle(A01, 1600, "story_a01_terminal_unobserved")

    def approve():
        stamp, span = sample()
        if stamp != A01 or not valid(span, 100):
            raise Unobserved("story_a01_terminal_lost")
        return span

    before, (down, up), _ = owned_click(approve)
    if (not valid(before, 100) or not valid(down, 55) or not valid(up, 55)
            or not before.end <= down.begin < down.end <= up.begin
            or down.begin - before.end > 100 * NS_MS or up.end - down.begin > 130 * NS_MS):
        raise Unobserved("story_input_unverified")
    settle(A02, 12000, "story_a02_wait_unobserved")
    return A02


def observe_a01_to_a02(window, native, checkpoint):
    """Return only a fixed A02 label; this is not proof of an SR17 frame."""
    if not isinstance(window, VirtualOpeningWindow) or not hasattr(native, "story_landmark"):
        raise Unobserved("story_scope")
    record_scope(window)
    Window.command(window, "mousemove", *map(str, TARGET))
    record_scope(window)

    def sample():
        start = time.monotonic_ns()
        window.verify_input_boundary()
        before = native.story_landmark()
        if before not in (A01, A02):
            return None, Interval(start, time.monotonic_ns())
        image = window.grab().convert("L")
        after = native.story_landmark()
        window.verify_input_boundary()
        # Reject a black/frozen-empty surface, but do not infer dialogue style
        # or identify the scene from these pixels; that identity is VM-only.
        visible = image.size == (640, 480) and image.getextrema()[1] >= 32
        return (before if visible and before == after else None,
                Interval(start, time.monotonic_ns()))

    def click(approve):
        return actuate(window, approve, checkpoint)

    observed = _transition(sample, click, checkpoint, clock=time.monotonic_ns, sleep=time.sleep)
    record_scope(window)
    return observed
