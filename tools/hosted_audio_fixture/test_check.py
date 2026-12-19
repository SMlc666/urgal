import array
import copy
import math
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check


class AudioFixtureTests(unittest.TestCase):
    def endpoints(self):
        common = {"owner_module": 4, "sample_specification": "s16le 2ch 44100Hz",
                  "driver": "module-null-sink.c", "mute": False}
        return (
            [dict(common, index=2, name="sr_audio_fixture", monitor_source="sr_audio_fixture.monitor")],
            [dict(common, index=3, name="sr_audio_fixture.monitor", monitor_source="sr_audio_fixture")],
            [{"index": 3, "name": "module-native-protocol-unix"}, {"index": 4, "name": "module-null-sink"}],
        )

    def test_only_reciprocal_owned_native_graph(self):
        good = self.endpoints()
        self.assertEqual(check.topology(*good), (2, 3))
        for kind, key, value in (
                (0, "name", "other"), (1, "index", True), (1, "owner_module", 3),
                (1, "monitor_source", "other"), (0, "monitor_source", 3),
                (0, "sample_specification", "s16le 2ch 48000Hz"),
                (1, "driver", "PipeWire")):
            with self.subTest(key=key, value=value):
                bad = copy.deepcopy(good)
                bad[kind][0][key] = value
                with self.assertRaises(ValueError):
                    check.topology(*bad)
        for i in (0, 1, 2):
            with self.subTest(extra=i):
                bad = copy.deepcopy(good)
                bad[i].append(bad[i][-1])
                with self.assertRaises(ValueError):
                    check.topology(*bad)

    def test_module_index_comes_from_short_table_not_idless_json(self):
        sink, source, before = self.endpoints()
        self.assertEqual(check.module_rows("3\tmodule-native-protocol-unix\t\t\n"
                                           "4\tmodule-null-sink\tsink_name=sr_audio_fixture\t\n"), before)
        with self.assertRaisesRegex(ValueError, "null_module"):
            check.topology(sink, source, [{"name": "module-null-sink"}])
        for raw in ("warning", "4\tmodule-null-sink\n4\tmodule-native-protocol-unix",
                    "１２\tmodule-null-sink", "4294967295\tmodule-null-sink"):
            with self.subTest(raw=raw), self.assertRaisesRegex(ValueError, "module_table"):
                check.module_rows(raw)

    def test_input_disambiguation_and_monitor_link(self):
        proc = {"index": 40, "sink": 2, "mute": False}
        monitor = {"index": 10, "source": 3, "mute": False}
        self.assertEqual(check.stream_on([proc], 2, "sink"), 40)
        self.assertEqual(check.stream_on([], 2, "sink", optional=True), None)
        self.assertEqual(check.stream_on([monitor], 3, "source"), 10)
        for rows in ([proc, proc], [dict(proc, sink=3)], [dict(proc, mute=True)], [dict(proc, mute=0)]):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                check.stream_on(rows, 2, "sink", optional=True)
        with self.assertRaises(ValueError):
            check.stream_on([], 3, "source")
        with self.assertRaises(ValueError):
            check.stream_on([dict(monitor, source=2)], 3, "source")

    def to_pcm(self, hz, lead=True, tail=True, anti=False):
        buf = array.array("h")
        for i in range(2 * check.RATE):
            silent = (lead and i < check.RATE // 4) or (tail and i >= 3 * check.RATE // 2)
            v = 0 if silent else int(9000 * math.sin(2 * math.pi * hz * i / check.RATE))
            buf.extend((v, -v if anti else v))
        if sys.byteorder != "little":
            buf.byteswap()
        return buf.tobytes()

    def test_audible_expected_role_and_observed_quiet_tail(self):
        for hz in (440, 660):
            raw = self.to_pcm(hz)
            hit, quiet = check.signal_counts(raw, hz)
            self.assertEqual((hit, quiet), (25, 15))
        a = self.to_pcm(440)
        with self.assertRaises(check.SignalMissing) as captured:
            check.signal_counts(bytes(len(a)), 440)
        self.assertEqual(captured.exception.receipt,
                         {"frames": 2 * check.RATE, "peak_rms": 0, "tone": 0, "quiet": 40,
                          "uncertain": 0, "longest": 0, "quiet_lead": 0, "quiet_tail": 0})
        for bad in (b"", a[:-1], a[:check.RATE*4], bytes(len(a)), self.to_pcm(440, tail=False),
                    self.to_pcm(440, anti=True), self.to_pcm(660)):
            with self.subTest(bytes=len(bad)), self.assertRaises(ValueError):
                check.signal_counts(bad, 440)


    def test_identical_failure_totals_can_describe_different_phase_orders(self):
        # Both in-memory controls match the overall failed Wine counts. They
        # intentionally differ in whether the long test tone had a quiet lead.
        # Neither is claimed to be the capture from the hosted job.
        block = check.RATE // 20
        half = block // 2
        clipped_pilot = [(0, half), (880, block - half)]
        pilot = [(880, 6 * block)]
        separating_quiet = [(0, 9 * block)]
        sustained_tone = [(440, 39 * block)]
        tail = [(0, 15 * block + (156086 - 70 * block))]
        before = clipped_pilot + pilot + separating_quiet + sustained_tone + tail
        after = pilot + sustained_tone + separating_quiet + clipped_pilot + tail
        for recipe, runs, halves in (
                (before, "T1,U6,Q9,T39,Q15", (0, 880)),
                (after, "U6,T39,Q9,T1,Q15", (440, 440))):
            with self.subTest(runs=runs):
                samples = array.array("h")
                for hz, count in recipe:
                    for i in range(count):
                        value = 0 if hz == 0 else int(9000 * math.sin(2 * math.pi * hz * i / check.RATE))
                        samples.extend((value, value))
                if sys.byteorder != "little":
                    samples.byteswap()
                with self.assertRaises(check.SignalMissing) as captured:
                    check.signal_counts(samples.tobytes(), 440)
                failure = captured.exception
                totals = {k: v for k, v in failure.receipt.items() if k != "peak_rms"}
                self.assertEqual(totals,
                                 {"frames": 156086, "tone": 40, "quiet": 24,
                                  "uncertain": 6, "longest": 39, "quiet_lead": 0, "quiet_tail": 15})
                self.assertAlmostEqual(failure.receipt["peak_rms"], 6375, delta=20)
                self.assertEqual(failure.runs, runs)
                for measured, expected in zip(failure.first_half_hz, halves):
                    self.assertAlmostEqual(measured, expected, delta=2)


if __name__ == "__main__":
    unittest.main()
