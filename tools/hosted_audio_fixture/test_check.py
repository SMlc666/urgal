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
            for invalid in (self.to_pcm(hz, lead=False), self.to_pcm(hz, tail=False),
                            self.to_pcm(hz, anti=True)):
                with self.subTest(hz=hz), self.assertRaises(check.SignalMissing):
                    check.signal_counts(invalid, hz)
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


    def pcm_recipe(self, recipe):
        samples = array.array("h")
        for hz, count, *phase in recipe:
            offset = phase[0] if phase else 0
            for i in range(count):
                value = 0 if hz == 0 else int(9000 * math.sin(2 * math.pi * hz * (i + offset) / check.RATE))
                samples.extend((value, value))
        if sys.byteorder != "little":
            samples.byteswap()
        return samples.tobytes()

    def test_clipped_unscored_pilot_cannot_alias_expected_tone(self):
        block = check.RATE // 20
        half = block // 2
        pilot = [(880, 6 * block)]
        separating_quiet = [(0, 9 * block)]
        sustained_tone = [(440, 39 * block)]
        tail = [(0, 15 * block + (156086 - 70 * block))]
        for clipped in ([(0, half), (880, block - half)],
                        [(880, half), (0, block - half)]):
            with self.subTest(clipped=clipped):
                # An independent calculation of the old whole-bin classifier
                # proves this incomplete pilot really aliased a 440 Hz bin.
                raw = self.pcm_recipe(clipped)
                pcm = array.array("h")
                pcm.frombytes(raw)
                if sys.byteorder != "little":
                    pcm.byteswap()
                mono = pcm[::2]
                crosses = sum(a <= 0 < b for a, b in zip(mono, mono[1:]))
                self.assertLessEqual(abs(crosses * 20 - 440), 40)
                self.assertGreater(math.sqrt(sum(v*v for v in mono) / block), 500)
                self.assertTrue(any(abs(hz - 440) > 40 for hz in check.tone_halves_hz(mono)))
                # The true sustained tone has the independently authored quiet
                # lead/tail. Only the unscored clipped pilot is now uncertain.
                before = clipped + pilot + separating_quiet + sustained_tone + tail
                self.assertEqual(check.signal_counts(self.pcm_recipe(before), 440), (39, 24))
                # Same ingredients, but quiet after rather than before the
                # sustained test tone: still strictly refused.
                after = pilot + sustained_tone + separating_quiet + clipped + tail
                with self.assertRaises(check.SignalMissing) as captured:
                    check.signal_counts(self.pcm_recipe(after), 440)
                failure = captured.exception
                totals = {k: v for k, v in failure.receipt.items() if k != "peak_rms"}
                self.assertEqual(totals,
                                 {"frames": 156086, "tone": 39, "quiet": 24,
                                  "uncertain": 7, "longest": 39, "quiet_lead": 0, "quiet_tail": 24})
                self.assertEqual(failure.runs, "U6,T39,Q9,U1,Q15")
                for measured in failure.first_half_hz:
                    self.assertAlmostEqual(measured, 440, delta=2)
                # A pilot alone is never a scored tone, even with quiet on
                # either side. Repetition cannot fabricate a contiguous tone.
                raw = self.pcm_recipe([(0, 3 * block)] + clipped * 35 + [(0, 3 * block)])
                with self.assertRaises(check.SignalMissing) as captured:
                    check.signal_counts(raw, 440)
                self.assertEqual(captured.exception.receipt["tone"], 0)

    def test_hosted_failure_shape_has_one_false_first_tone(self):
        # Scalar reconstruction, not hosted PCM: reproduce the exact old
        # reported phase order, counts, and first-tone half frequencies.
        block = check.RATE // 20
        half = block // 2
        recipe = [(880, 4 * block),
                  (880, half, 1), (0, block - half),
                  (0, 9 * block),
                  (0, half), (440, block - half),
                  (440, 39 * block),
                  (440, half), (0, block - half),
                  (0, 16 * block + (158384 - 71 * block))]
        raw = self.pcm_recipe(recipe)
        pcm = array.array("h")
        pcm.frombytes(raw)
        if sys.byteorder != "little":
            pcm.byteswap()
        states = []
        for start in range(0, len(pcm) - block * 2 + 1, block * 2):
            mono = pcm[start:start + block * 2:2]
            rms = math.sqrt(sum(v*v for v in mono) / block)
            crossings = sum(a <= 0 < b for a, b in zip(mono, mono[1:]))
            states.append("q" if rms < 25 else
                          "t" if rms >= 500 and abs(crossings * 20 - 440) <= 40 else "?")
        old = "".join(states)
        self.assertEqual(old, "?"*4 + "t" + "q"*9 + "?" + "t"*39 + "?" + "q"*16)
        self.assertEqual(check.failure_shape(old, pcm, old.index("t"), block),
                         ("U4,T1,Q9,U1,T39,U1,Q16", (840, 0)))
        self.assertEqual(check.signal_counts(raw, 440), (39, 25))

    def test_steady_440_and_660_match_every_sample_phase_of_the_bin(self):
        block = check.RATE // 20
        for hz in (440, 660):
            mono = [int(9000 * math.sin(2 * math.pi * hz * i / check.RATE))
                    for i in range(2 * block)]
            # Enumerate every offset of a full 50 ms bin (not only a fixed
            # wave phase) without rebuilding a multisecond stream per offset.
            for offset in range(block):
                frame = mono[offset:offset + block]
                crossings = sum(a <= 0 < b for a, b in zip(frame, frame[1:]))
                self.assertLessEqual(abs(crossings * 20 - hz), 40, (hz, offset))
                self.assertTrue(all(abs(half - hz) <= 40 for half in check.tone_halves_hz(frame)),
                                (hz, offset))

    def test_transient_interruptions_cannot_accumulate_a_qualifying_run(self):
        block = check.RATE // 20
        for hz in (440, 660):
            recipe = [(0, 10 * block), (hz, 10 * block), (0, block),
                      (hz, 10 * block), (0, 10 * block)]
            with self.subTest(hz=hz), self.assertRaises(check.SignalMissing) as captured:
                check.signal_counts(self.pcm_recipe(recipe), hz)
            self.assertEqual(captured.exception.receipt["tone"], 20)
            self.assertEqual(captured.exception.receipt["longest"], 10)


if __name__ == "__main__":
    unittest.main()
