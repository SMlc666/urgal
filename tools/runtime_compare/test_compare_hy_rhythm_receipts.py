"""Generated protocol controls only; execution is covered by the authored route."""
import io
import json
import unittest

from compare_hy_rhythm_receipts import _PROFILES, compare_receipts, same_chart


class RhythmReceiptComparison(unittest.TestCase):
    def setUp(self):
        self.native = {"trigger": "timeout", "tier": 0, "score_before": 0, "score_after": 0, "motion": "unresolved"}

    def run_pair(self, right):
        left = b"HY_RHYTHM_NATURAL=" + json.dumps(self.native).encode() + b"\n"
        if not isinstance(right, bytes):
            right = b"HY_RHYTHM_PORT=" + json.dumps(right).encode() + b"\n"
        return compare_receipts(io.BytesIO(left), io.BytesIO(right))

    def test_same_timeout_tier_and_actual_score(self):
        result = self.run_pair(self.native)
        self.assertEqual(result["status"], "pass")
        self.assertEqual(result["counts"]["compared"], 1)
        self.assertEqual(result["motion"], "unresolved")

    def test_wrong_tier_or_score_not_equal(self):
        for field, value in (("tier", 3), ("score_before", 1), ("score_after", 35)):
            with self.subTest(field=field):
                result = self.run_pair({**self.native, field: value})
                self.assertEqual(result["status"], "diff")
                self.assertEqual(result["first"]["fields"], [field])

    def test_no_terminal_receipt_or_invalid_score_not_run(self):
        for bad in (b"HY_RHYTHM_PORT=playback\n", b"", {**self.native, "score_after": False}):
            with self.subTest(bad=bad):
                self.assertEqual(self.run_pair(bad)["status"], "not_run")

    def test_separate_profiles_pin_same_count_digest_and_first_two_rows(self):
        left = json.loads((_PROFILES / "hy_sr_rhythm_natural.json").read_text(encoding="utf-8"))
        right = json.loads((_PROFILES / "hy_sr_rhythm_port.json").read_text(encoding="utf-8"))
        self.assertTrue(same_chart(left, right))
        self.assertFalse(same_chart(left, {**right, "packed_sha256": "a" * 64}))
        right["rows"][0]["lane"] += 1
        self.assertFalse(same_chart(left, right))

    def test_reused_native_source_or_ambiguous_line_not_run(self):
        raw = json.dumps(self.native).encode()
        for bad in (b"HY_RHYTHM_NATURAL=" + raw + b"\n", b"HY_RHYTHM_PORT=" + raw + b"\nHY_RHYTHM_PORT=" + raw + b"\n"):
            with self.subTest(bad=bad):
                self.assertEqual(self.run_pair(bad)["status"], "not_run")


if __name__ == "__main__":
    unittest.main()
