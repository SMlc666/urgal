import array
import math
import sys
import unittest

import title_mix_signal as mix


def synth(signal_s, *, gain=4000, offset=0, side=1):
    data = array.array("h")
    for i in range(3 * mix.RATE):
        tick = math.tau * 440 * i / mix.RATE
        value = offset + round(gain * math.sin(tick)) if i < signal_s * mix.RATE else 0
        data.extend((0, value) if side else (value, 0))
    if sys.byteorder != "little":
        data.byteswap()
    return data.tobytes()


class TitleMix(unittest.TestCase):
    def test_only_real_quiet_or_sustained_mix_has_evidence(self):
        self.assertEqual(mix.classify_pcm(bytes(mix.MIN_CAPTURE)), mix.QUIET)
        for side in (0, 1):
            self.assertEqual(mix.classify_pcm(synth(.75, side=side)), mix.SIGNAL)
        for payload in (bytes(mix.MIN_CAPTURE - 4), bytes(mix.MAX_CAPTURE + 4),
                        bytes(mix.MIN_CAPTURE + 1), synth(.25), synth(3, gain=80),
                        synth(3, gain=0, offset=5000)):
            self.assertEqual(mix.classify_pcm(payload), mix.UNOBSERVED)

    def test_quiet_original_and_unproved_stream_are_not_parity(self):
        self.assertEqual(mix.paired_status(mix.QUIET, mix.QUIET), "NOT_RUN")
        self.assertEqual(mix.paired_status(mix.SIGNAL, mix.UNOBSERVED), "NOT_RUN")
        self.assertEqual(mix.paired_status(mix.SIGNAL, mix.QUIET), "PORT_QUIET_WHILE_NATIVE_SIGNAL")
        self.assertEqual(mix.paired_status(mix.SIGNAL, mix.SIGNAL), "BOTH_SIGNAL")
