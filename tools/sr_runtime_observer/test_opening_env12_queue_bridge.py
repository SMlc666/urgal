"""Generated-only tests through the isolated private bridge."""
from dataclasses import replace
import struct
import unittest

from opening_a01_env12 import ActionProof
from opening_env12_audio_audit import Arm, Lease, Poll, Profile, SECOND
from opening_env12_queue_bridge import (AFTER, OVERLAP, QUIET_COVERED, FORMAT,
                                       NativeSeal, PrivateBridge, Refused)
from opening_escape_stable import Interval, NS_MS


def ns(ms):
    return ms * NS_MS


def span(ms):
    return Interval(ns(ms), ns(ms+5))


def at(ms):
    return (ms * SECOND // 4000) * 4


class Fixture:
    def __init__(self, wave="after"):
        self.scope, self.generation = object(), object()
        self.clock = (7, 8)
        gains = (("left", 65536), ("right", 65536))
        self.lease = Lease(self.scope, (13, 14), (17, 18), (21, 22, gains), (24, 25, gains))
        self.proof = ActionProof(self.scope, *(span(ms) for ms in (1440,1500,1560,1900,2210)))
        self.polls = tuple(Poll(span(ms), self.lease, at(ms-80)) for ms in range(200,4601,200))
        self.pcm = bytearray(self.polls[-1].extent)
        if wave in ("after", "overlap"):
            start, end = (1800,2600) if wave == "after" else (1420,2220)
            values = struct.pack("<hhhh",800,-600,-800,600)
            self.pcm[at(start):at(end)] = values * ((at(end)-at(start))//8)
        profile = Profile(object(),"port",0,0,0,100,(0,0))
        self.arm = Arm(profile,self.proof,self.polls,bytes(self.pcm),0)
        self.seal = NativeSeal(self.generation, self.lease, self.clock, (31,32), FORMAT)
        self.trace = [
            f"Q {i} 24 18 {ns(ms)} {ns(ms+3)} {at(max(0,ms-70))} {at(max(0,ms-35))} {at(ms-20)}\n"
            for i,ms in enumerate(range(40,4641,40),1)
        ]

    def bridge(self, approve=True):
        b = PrivateBridge(self.scope,self.generation,0)
        if approve:
            b.approve(self.scope, ns(1443), self.clock)
            b.bind_action(self.proof)
        return b

    def finish(self, b=None, arm=None, initial=None, latest=None, trace=None):
        return (b or self.bridge()).finish(arm or self.arm, initial or self.seal, latest or self.seal,
            "".join(self.trace if trace is None else trace).encode("ascii"), ns(4700))


class QueueBridgeTests(unittest.TestCase):
    def test_actual_entry_after_and_overlap(self):
        self.assertEqual(Fixture().finish(), AFTER)
        self.assertEqual(Fixture("overlap").finish(), OVERLAP)

    def test_persisted_nonzero_quiet_not_missing(self):
        f = Fixture("quiet")
        f.arm = replace(f.arm, pcm=struct.pack("<hh", 7,-8) * (len(f.pcm)//4))
        self.assertEqual(f.finish(), QUIET_COVERED)
        with self.assertRaisesRegex(Refused, "env_audio_extent_unverified"):
            f.finish(arm=replace(f.arm, pcm=b""))
        with self.assertRaisesRegex(Refused, "env_audio_queue_timing_unsupported"):
            f.finish(trace=[])

    def test_swap_and_generation_loss(self):
        f = Fixture()
        for wrong in (
            replace(f.seal, generation=object()),
            replace(f.seal, lease=replace(f.lease, recorder=(28,*f.lease.recorder[1:]))),
            replace(f.seal, namespace=(7,9)),
            replace(f.seal, pcm_file=(31,33)),
            replace(f.seal, capture_format="s16le 1ch 44100Hz"),
        ):
            with self.subTest(wrong=wrong), self.assertRaisesRegex(Refused, "env_audio_queue_custody"):
                f.finish(latest=wrong)
        foreign = [line.replace(" 24 18 ", " 28 18 ") for line in f.trace]
        with self.assertRaisesRegex(Refused,"env_audio_queue_custody"):
            f.finish(trace=foreign)
        # A role generation replacement can come from the live ownership polls too.
        change = replace(f.polls[8], lease=replace(f.lease, socket=(13,15)))
        with self.assertRaisesRegex(Refused,"env_audio_transport_changed"):
            f.finish(arm=replace(f.arm, polls=(*f.polls[:8],change,*f.polls[9:])))

    def test_missing_poisoned_replayed_action(self):
        f = Fixture()
        b = f.bridge()
        self.assertEqual(f.finish(b=b), AFTER)
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            f.finish(b=b)
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            f.finish(b=f.bridge(False))
        b = f.bridge()
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            b.approve(f.scope, ns(1444), f.clock)
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            f.finish(b=b)
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            f.finish(arm=replace(f.arm, proof=replace(f.proof,scope=object())))
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            f.finish(arm=replace(f.arm, proof=replace(f.proof)))
        b = f.bridge()
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            b.bind_action(f.proof)
        with self.assertRaisesRegex(Refused, "env_audio_queue_action"):
            f.finish(b=b)

    def test_no_time_support_freshness_order_or_retained_prefix(self):
        f = Fixture()
        with self.assertRaisesRegex(Refused, "env_audio_queue_timing_unsupported"):
            f.finish(trace=f.trace[:-8])
        with self.assertRaisesRegex(Refused, "env_audio_queue_sample_unbracketed"):
            f.finish(trace=[*f.trace[:23],*f.trace[24:]])
        with self.assertRaisesRegex(Refused, "env_audio_queue_sample_unbracketed"):
            f.finish(trace=[*f.trace[:12], f.trace[12].replace(" 523000000 ", " 559000000 "), *f.trace[13:]])
        with self.assertRaisesRegex(Refused,"env_audio_queue_timing_unsupported"):
            f.finish(trace=["Q faked\n",*f.trace[1:]])


if __name__ == "__main__":
    unittest.main()
