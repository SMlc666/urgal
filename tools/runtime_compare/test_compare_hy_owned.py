from pathlib import Path
import tempfile
import unittest

from compare_hy_owned import port_pacing_receipt, settled_wait_gap


class HyWaitGapTests(unittest.TestCase):
    def test_gap_uses_only_within_side_clock_and_rounds_to_milliseconds(self):
        left = [{}, {"t_us": 1000}, {"t_us": 229499}, {"end": True}]
        right = [{}, {"t_us": 8000000}, {"t_us": 9409500}, {"end": True}]
        self.assertEqual(settled_wait_gap(left, right), {"original_ms": 228, "port_ms": 1410})

    def test_pacing_receipt_whitelists_just_one_complete_line(self):
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "godot.log"
            self.assertIsNone(port_pacing_receipt(path))
            good = "HY_PORT_PACING cell_delay_units=150 user_delay_percent=100 total_chars=23 skip_at_wait=0"
            path.write_text("private data\n" + good + "\nuntrusted output\n", encoding="utf-8")
            self.assertEqual(port_pacing_receipt(path), good)
            for payload in (good + "\n" + good, good + " sensitive", good.replace("100", "101"),
                            "x"*65536 + "\n" + good):
                path.write_text(payload, encoding="utf-8")
                self.assertIsNone(port_pacing_receipt(path))
