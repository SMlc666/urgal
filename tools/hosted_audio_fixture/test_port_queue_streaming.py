#!/usr/bin/env python3
"""Generated controls for startup/quiet gates; no Pulse or assets required."""
import unittest

from check_port_queue_streaming import (FRAME, LEAD_BYTES, NS, PCM_LEAD_LIMIT, RATE,
                                        read_quiet, ready_trace, wait_quiet)

MS = NS//1000


def size(ms):
    return RATE*ms//1000*FRAME


def trace(source=3, gap=False):
    rows = []
    for i, ms in enumerate(range(100,850,50),1):
        if gap and i == 7:
            continue
        rows.append(f"Q {i} 2 {source} {ms*MS} {(ms+4)*MS} {size(ms-25)} "
                    f"{size(ms-18)} {size(ms-5)}\n".encode())
    return b"".join(rows)


class Gates(unittest.TestCase):
    def test_prefix_and_time_are_not_file_arrival(self):
        gen = object()
        raw = trace()
        self.assertEqual(ready_trace(raw, size(790), 2, 3, gen, 810*MS),size(775))
        self.assertEqual(ready_trace(raw+b"Q 16 2 ", size(790), 2, 3, gen, 810*MS),size(775))
        self.assertEqual(ready_trace(raw, size(700), 2, 3, gen, 810*MS),0)
        self.assertEqual(ready_trace(raw, size(790), 2, 3, gen, 1000*MS),0)
        with self.assertRaisesRegex(ValueError,"quiet_trace_clock"):
            ready_trace(raw,size(790),2,3,gen,801*MS)
        with self.assertRaisesRegex(ValueError,"quiet_trace_shape"):
            ready_trace(trace(source=4),size(790),2,3,gen,810*MS)
        with self.assertRaisesRegex(ValueError,"quiet_trace_chain"):
            ready_trace(trace(gap=True),size(790),2,3,gen,810*MS)

    def test_preproducer_pcm_cannot_fill_active_quiet_delta(self):
        gen = object()
        def exercise(extent, timing, baseline):
            now = [810*MS]
            def grow(delay):
                now[0] += int(delay*NS)
            return wait_quiet(lambda:extent,lambda:timing,baseline=baseline,added=LEAD_BYTES,
                              recorder=2,source=3,generation=gen,until=870*MS,
                              pcm_short="quiet_pcm_short",timing_short="quiet_timing_short",
                              clock=lambda:now[0],checkpoint=lambda:None,sleep=grow)
        self.assertEqual(exercise(size(790),trace(),size(100)),(size(790),size(775)))
        with self.assertRaisesRegex(ValueError,"quiet_pcm_short"):
            exercise(size(790),trace(),size(200))
        with self.assertRaisesRegex(ValueError,"quiet_timing_short"):
            exercise(size(790),b"",size(100))
        with self.assertRaisesRegex(ValueError,"quiet_extent_shape"):
            exercise(size(790)+1,trace(),size(100))

    def test_empty_short_noisy_and_zero_are_distinct(self):
        self.assertEqual(read_quiet(bytes,size(600)),bytes(size(600)))
        cases = (
            (lambda n:b"",size(600),"quiet_pcm_eof"),
            (lambda n:bytes(n-1)+b"\x01",size(600),"preaction_not_quiet"),
            (bytes,0,"quiet_extent_shape"),
            (bytes,PCM_LEAD_LIMIT,"quiet_extent_shape"),
        )
        for source, extent, stage in cases:
            with self.subTest(stage=stage), self.assertRaisesRegex(ValueError,stage):
                read_quiet(source,extent)


if __name__ == "__main__":
    unittest.main()
