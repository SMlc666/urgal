import array
import math
import sys
import unittest

import opening_hover_sound as cue


def capture(*regions, shortened=0):
    pcm = array.array("h", [0])*((3*cue.RATE-shortened)*2)
    for start, end, freq, amplitude in regions:
        for i in range(round(start*cue.RATE), round(end*cue.RATE)):
            value = round(amplitude*math.sin(math.tau*freq*i/cue.RATE)) if freq else amplitude
            pcm[2*i] = value
    if sys.byteorder != "little":
        pcm.byteswap()
    return pcm.tobytes()


class Hover(unittest.TestCase):
    def test_only_qualified_short_signed_signal_and_near_quiet(self):
        start = cue.RATE*4
        self.assertEqual(cue.classify(capture(), start), cue.QUIET)
        self.assertEqual(cue.classify(capture((1.14,1.34,440,1800)), start), cue.BURST)
        for bad in (capture((1.1,1.2,0,2000)), capture((1.1,1.114,440,5000)),
                    capture((1.1,2.4,440,500)), capture((.30,.40,440,100),(1.1,1.3,440,100)),
                    capture((1.02,1.2,440,1000),(1.44,1.53,440,1000)),
                    capture((2.90,2.99,440,1000)), capture((1.2,1.3,440,16)),
                    capture(shortened=1)):
            self.assertEqual(cue.classify(bad, start), cue.UNOBSERVED)

    def test_neutral_and_muted_controls_are_mandatory(self):
        role = dict(enabled_idle=cue.QUIET, muted_hover=cue.QUIET, enabled_hover=cue.BURST)
        self.assertEqual(cue.paired(dict(original=role, port=role)), "BOTH_HOVER_BURSTS_OBSERVED")
        self.assertEqual(cue.paired(dict(original=role, port={**role,"enabled_hover":cue.QUIET})),
                         "NO_PORT_BURST_OBSERVED_IN_WINDOW")
        self.assertEqual(cue.paired(dict(original=role, port={**role,"enabled_idle":cue.BURST})),
                         "NOT_RUN")
        self.assertEqual(cue.paired(dict(original=role, port={**role,"muted_hover":cue.UNOBSERVED})),
                         "NOT_RUN")
        self.assertEqual(cue.paired(dict(original=role, port={**role,"enabled_hover":cue.UNOBSERVED})),
                         "NOT_RUN")
