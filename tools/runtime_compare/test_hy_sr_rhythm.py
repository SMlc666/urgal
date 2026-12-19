import unittest

from native.hy_rhythm_receipt import Motion, Row, Tier
from native.hy_sr_rhythm import RhythmUnavailable, TimedCommitDecoder, decode_message


class NativeRhythmWire(unittest.TestCase):
    def decode(self, *, mode="keyboard", data=None, **fields):
        body = dict(trigger="buffered_edge", tier=3, score_before=0,
                    score_after=35, motion="unresolved")
        return decode_message({"type": "send", "payload": {
            "schema": 1, "event": "hy.rhythm.judgment", "fields": body | fields}},
            data, mode=mode, target=Row(0, 0, 1234, 3))

    def test_first_great_good_bad_and_natural_miss(self):
        for tier, delta in ((Tier.BAD, 0), (Tier.GOOD, 8), (Tier.GREAT, 35)):
            with self.subTest(tier=tier):
                outcome = self.decode(tier=int(tier), score_after=delta)
                self.assertEqual((outcome.tier, outcome.score_delta, outcome.motion),
                                 (tier, delta, Motion.UNRESOLVED))
        self.assertEqual(self.decode(mode="natural", trigger="timeout", tier=0,
                                     score_after=0).tier, Tier.MISS)

    def test_no_wire_claims_for_motion_or_private_row_fields(self):
        for extra in (dict(motion="flat"), dict(motion="bounce"), dict(id=42),
                      dict(ptr=13), dict(tag="FAKE"), dict(data=b"x")):
            with self.subTest(extra=extra), self.assertRaises(RhythmUnavailable):
                self.decode(**extra)

    def test_mode_tier_and_score_fail_closed(self):
        for extra in (dict(tier=True), dict(tier=-1), dict(score_before=1),
                      dict(score_after=0), dict(score_after=36), dict(mode="natural"),
                      dict(trigger="immediate_edge"), dict(trigger="timeout")):
            with self.subTest(extra=extra), self.assertRaises(RhythmUnavailable):
                self.decode(**extra)

    def test_diagnostics_do_not_echo_error_or_message(self):
        for message in ({"type": "error", "description": "private"},
                        {"type": "send", "payload": "private"}):
            with self.assertRaisesRegex(RhythmUnavailable, "^rhythm_message_unavailable$"):
                decode_message(message, None, mode="natural", target=Row(0, 0, 1, 0))


class TimedNativeCommit(unittest.TestCase):
    trial = "0123456789abcdef" * 2
    now = 9_007_199_254_740_993

    def decoder(self, **args):
        return TimedCommitDecoder(**({
            "trial": self.trial, "target": Row(1, 0, 869395, 6), "frequency": 10_000_000,
            "fence": (self.now - 100, self.now + 1_000_000),
        } | args))

    def packet(self, *, outer=None, fields=None, clock=None, target=None):
        return {"type": "send", "payload": ({
            "schema": 2, "event": "hy.rhythm.key-commit", "fields": ({
                "trigger": "buffered_edge", "tier": 3, "score_before": 0, "score_after": 35,
                "motion": "unresolved", "trial": self.trial, "generation": 1, "frame": 2,
                "target": {"index": 0, "clock": 869395, "lane": 6} | (target or {}),
                "clock": {"domain": "windows.qpc", "frequency": "10000000",
                          "lower": str(self.now), "upper": str(self.now + 99)} | (clock or {}),
            } | (fields or {})),
        } | (outer or {}))}

    def test_exact_qpc_large_integer_with_one_consumption(self):
        receiver, packet = self.decoder(), self.packet()
        got = receiver.decode(packet, None)
        self.assertEqual((got.row, got.frame, got.result.tier, got.result.motion),
                         (Row(1, 0, 869395, 6), 2, Tier.GREAT, Motion.UNRESOLVED))
        self.assertEqual((got.frequency, got.lower, got.upper), (10_000_000, self.now, self.now + 99))
        for again in (packet, self.packet(fields={"frame": 3})):
            with self.assertRaisesRegex(RhythmUnavailable, "^rhythm_commit_duplicate$"):
                receiver.decode(again, None)

    def test_no_old_or_malformed_version_and_no_binary_envelope(self):
        for packet in (self.packet(outer={"schema": 1}), self.packet(outer={"schema": True}),
                       self.packet(outer={"event": "hy.rhythm.judgment"}), self.packet(outer={"raw": 1}),
                       {"type": "error", "description": "secret"},
                       self.packet(fields={"unexpected": "private"})):
            with self.subTest(packet=packet), self.assertRaises(RhythmUnavailable):
                self.decoder().decode(packet, None)
        with self.assertRaises(RhythmUnavailable):
            self.decoder().decode(self.packet(), b"")
        with self.assertRaises(RhythmUnavailable):
            decode_message(self.packet(), None, mode="keyboard", target=Row(1, 0, 869395, 6))

    def test_foreign_nonce_generation_row_score_and_noninteger_fields(self):
        for packet in (self.packet(fields={"trial": "f" * 32}), self.packet(fields={"generation": True}),
                       self.packet(fields={"generation": 2}), self.packet(target={"lane": 5}),
                       self.packet(target={"index": False}), self.packet(fields={"frame": 0}),
                       self.packet(fields={"score_after": 8}), self.packet(fields={"tier": 0}),
                       self.packet(fields={"trigger": "timeout"}), self.packet(fields={"motion": "bounce"})):
            with self.subTest(packet=packet), self.assertRaises(RhythmUnavailable):
                self.decoder().decode(packet, None)

    def test_wrong_domain_qpf_order_fence_precision_and_slow_interval(self):
        for clock in ({"domain": "callback_arrival"}, {"frequency": "10000001"},
                      {"frequency": 10000000}, {"lower": "0" + str(self.now)},
                      {"lower": str(self.now) + "\n"}, {"lower": self.now},
                      {"lower": str(self.now - 100)}, {"upper": str(self.now)},
                      {"upper": str(self.now - 1)}, {"upper": str(self.now + 550001)},
                      {"upper": str(self.now + 1000000)}, {"upper": str(1 << 63)}):
            with self.subTest(clock=clock), self.assertRaisesRegex(RhythmUnavailable, "^rhythm_commit_clock$"):
                self.decoder().decode(self.packet(clock=clock), None)

    def test_schema3_is_explicit_and_proves_only_private_observer_slot(self):
        packet = self.packet(outer={"schema": 3}, fields={"edge": {"poll": 2, "slot": 0}})
        receiver = self.decoder(match_buffered_edge=True)
        with self.assertRaises(RhythmUnavailable):
            receiver.decode(self.packet(), None)
        got = receiver.decode(packet, None)
        self.assertEqual(got.edge, (2, 0))
        self.assertIsNone(self.decoder().decode(self.packet(), None).edge)
        with self.assertRaises(RhythmUnavailable):
            self.decoder().decode(packet, None)
        with self.assertRaisesRegex(RhythmUnavailable, "^rhythm_commit_duplicate$"):
            receiver.decode(packet, None)
        for edge in ({"poll": False, "slot": 0}, {"poll": 64, "slot": 0}, {"poll": 0, "slot": 1}, {"poll": 0, "slot": 32},
                     {"poll": 0, "slot": 0, "tick": 1}, {"poll": 0, "slot": 0, "sequence": 1},
                     {"poll": 0, "slot": 0, "down": True}, {"poll": 0, "slot": 0, "scan": 38}):
            with self.subTest(edge=edge), self.assertRaisesRegex(RhythmUnavailable, "^rhythm_commit_edge$"):
                self.decoder(match_buffered_edge=True).decode(
                    self.packet(outer={"schema": 3}, fields={"edge": edge}), None)

    def test_authenticated_fence_context_required(self):
        for args in ({"trial": "0" * 32}, {"frequency": True}, {"fence": (0, 1)},
                     {"fence": (self.now, self.now)}, {"target": Row(2, 0, 869395, 6)}):
            with self.subTest(args=args), self.assertRaises(RhythmUnavailable):
                self.decoder(**args)


if __name__ == "__main__":
    unittest.main()
