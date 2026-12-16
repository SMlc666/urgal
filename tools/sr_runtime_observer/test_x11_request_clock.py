from dataclasses import replace
import unittest

from wine_present_trace import MASK, Sample
from x11_request_clock import Anchor, Request, associate, fit


A = Anchor(100, 600, 102, resolution=4)
Z = Anchor(230, 730, 232, resolution=4)
SAMPLES = (Sample(110, 114, False), Sample(140, 144, True), Sample(170, 174, False))


class RequestClock(unittest.TestCase):
    def test_two_round_trips_include_reported_resolution_and_quantization(self):
        self.assertEqual(fit(A, Z), (-505, -493))
        self.assertEqual(fit(replace(A, resolution=1), replace(Z, resolution=1)), (-502, -496))
        for bad in (None, replace(Z, first=220), replace(Z, resolution=5),
                    replace(Z, server=780), replace(Z, server=599),
                    replace(Z, resolution=1), Anchor(3001, 3500, 3005)):
            self.assertIsNone(fit(A, bad))

    def test_one_positive_for_each_direction_and_old_same_color_queue_ignored(self):
        result = associate(A, Z, SAMPLES, [Request(606, True), Request(624, True), Request(655, True)])
        self.assertEqual(result, {"status": "calibrated", "unique": {"black_onset": 1, "colored_recovery": 1},
                                  "ambiguous": {}})

    def test_no_midpoint_fitting_or_multiple_competing_requests(self):
        for events in ([Request(618, True)], # nominally inside, envelope straddles.
                       [Request(619, True)], # boundary exactly equal is not unique.
                       [Request(624, True), Request(629, True)],
                       [Request(624, True), Request(629, False)],
                       [Request(624, True), Request(637, False)], # competitor straddles end.
                       [Request(624, True), Request(624, True)]):
            self.assertEqual(associate(A, Z, SAMPLES, events),
                             {"status": "calibrated", "unique": {}, "ambiguous": {"black_onset": 1}})
        self.assertEqual(associate(A, Z, SAMPLES, [Request(624, False)]),
                         {"status": "calibrated", "unique": {}, "ambiguous": {}})

    def test_do_not_join_unbracketed_reordered_or_malformed_capture(self):
        for samples in ((Sample(98, 100, False), SAMPLES[1]),
                        (SAMPLES[1], SAMPLES[0]),
                        (SAMPLES[0], Sample(113, 144, True)),
                        (SAMPLES[0], Sample(225, 231, True)),
                        (SAMPLES[0], Sample(140, 144, 1))):
            self.assertEqual(associate(A, Z, samples, [Request(624, True)]),
                             {"status": "clock_unavailable"})
        for req in (Request(-1, True), Request(624, 1), None):
            self.assertEqual(associate(A, Z, SAMPLES, [req]), {"status": "clock_unavailable"})

    def test_independent_32_bit_wrap_preserves_the_same_result(self):
        def host(v):
            return (v - 112 + MASK) & MASK

        def server(v):
            return (v - 670 + MASK) & MASK

        def anchor(a):
            return Anchor(host(a.first), server(a.server), host(a.last), a.resolution)

        samples = [Sample(host(s.first), host(s.last), s.is_black) for s in SAMPLES]
        requests = [Request(server(624), True), Request(server(655), True)]
        self.assertEqual(associate(anchor(A), anchor(Z), samples, requests),
                         {"status": "calibrated", "unique": {"black_onset": 1, "colored_recovery": 1},
                          "ambiguous": {}})
