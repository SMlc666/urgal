import unittest

from compare_hy_owned import settled_wait_gap


class HyWaitGapTests(unittest.TestCase):
    def test_gap_uses_only_within_side_clock_and_rounds_to_milliseconds(self):
        left = [{}, {"t_us": 1000}, {"t_us": 229499}, {"end": True}]
        right = [{}, {"t_us": 8000000}, {"t_us": 9409500}, {"end": True}]
        self.assertEqual(settled_wait_gap(left, right), {"original_ms": 228, "port_ms": 1410})
