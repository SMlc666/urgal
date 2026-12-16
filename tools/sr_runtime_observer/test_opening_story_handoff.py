import unittest

from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_story_handoff import A01, A02, _transition


class Route:
    def __init__(self, start=A01, end=A02, *, lost=False, stale=False, slow=False):
        self.start, self.end = start, end
        self.lost, self.stale, self.slow = lost, stale, slow
        self.now = 0
        self.attempted = self.approved = 0
        self.checks = 0

    def checkpoint(self):
        self.checks += 1

    def sleep(self, seconds):
        self.now += round(seconds * 1000) * NS_MS

    def sample(self):
        begin = self.now
        self.sleep(.101 if self.slow else .001)
        label = self.end if self.approved else self.start
        if self.lost and self.attempted:
            label = None
        return label, Interval(begin, self.now)

    def click(self, approve):
        self.attempted += 1
        before = approve()
        self.approved += 1
        begin = self.now + (101 if self.stale else 2) * NS_MS
        self.now = begin + 63 * NS_MS
        return before, (Interval(begin, begin + NS_MS),
                        Interval(self.now - NS_MS, self.now)), ()

    def run(self):
        return _transition(self.sample, self.click, self.checkpoint,
                           clock=lambda: self.now, sleep=self.sleep)


class TestStoryHandoff(unittest.TestCase):
    def reject(self, route, label, attempts, approved):
        with self.assertRaisesRegex(Unobserved, "^" + label + "$"):
            route.run()
        self.assertEqual((route.attempted, route.approved), (attempts, approved))
        self.assertGreater(route.checks, 0)

    def test_single_click_and_settled_a02(self):
        route = Route()
        self.assertEqual(route.run(), A02)
        self.assertEqual((route.attempted, route.approved), (1, 1))

    def test_does_not_click_earlier_wait_or_a02(self):
        for initial in ("a01_start_wait", A02, None):
            self.reject(Route(start=initial), "story_a01_terminal_unobserved", 0, 0)

    def test_broad_vm_sample_not_accepted(self):
        self.reject(Route(slow=True), "story_a01_terminal_unobserved", 0, 0)

    def test_loses_a01_at_approval_before_any_actuation(self):
        self.reject(Route(lost=True), "story_a01_terminal_lost", 1, 0)

    def test_stale_input_bracket_refuses_without_retry(self):
        self.reject(Route(stale=True), "story_input_unverified", 1, 1)

    def test_no_blind_second_click_and_handoff_is_not_first_wait(self):
        for endpoint in (A01, "a02_sr17_handoff", None):
            self.reject(Route(end=endpoint), "story_a02_wait_unobserved", 1, 1)
