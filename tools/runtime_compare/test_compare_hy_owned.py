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


class HyVoicedRouteTests(unittest.TestCase):
    def test_opt_in_route_binds_distinct_checkpoints_without_changing_stock(self):
        from bind_hy_letter_profile import bind_port_tree, port_wait_plan, VOICED_PROFILE
        from compare import load_profile
        import io
        import json

        tree = "1" * 40
        for opts in ({}, {"advance": True}, {"adapted": True}):
            with self.assertRaises(ValueError):
                bind_port_tree(tree, voiced=True, **opts)
        stock = bind_port_tree(tree, advance=True)
        self.assertEqual([r["where"] for r in stock["route"]], [{"style": "letter"}, {"style": "message"}])
        voiced = load_profile(io.BytesIO(json.dumps(bind_port_tree(
            tree, advance=True, adapted=True, voiced=True)).encode()))
        self.assertEqual(voiced["id"], VOICED_PROFILE)
        self.assertNotEqual(voiced["left"]["adapter"], stock["left"]["adapter"])
        self.assertEqual(port_wait_plan(voiced), [(134, "novel"), (174, "message"), (210, "novel"),
                                                   (230, "novel"), (272, "novel")])
        self.assertEqual([row["where"]["checkpoint"] for row in voiced["route"]], [134,174,210,230,272])


class HyVoicedInkReceiptTests(unittest.TestCase):
    def test_exact_one_bracket_only_without_logs_or_unbounded_values(self):
        from compare_hy_owned import port_voiced_ink_receipt
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "godot.log"
            self.assertIsNone(port_voiced_ink_receipt(path))
            receipt = "HY_PORT_VOICED_CPU_INK lower_us=165000 upper_us=181000"
            path.write_text("private log\n" + receipt + "\nprivate frame log\n", encoding="utf-8")
            self.assertEqual(port_voiced_ink_receipt(path), {"lower_us": 165000, "upper_us": 181000})
            for bad in (
                receipt + "\n" + receipt,
                receipt + " image=not_a_receipt",
                receipt.replace("181000", "150000"),
                receipt.replace("181000", "2000001"),
                receipt.replace("165000", "-1"),
                "X" * 65536 + "\n" + receipt,
            ):
                with self.subTest(kind=bad[:40]):
                    path.write_text(bad, encoding="utf-8")
                    self.assertIsNone(port_voiced_ink_receipt(path))

    def test_measurement_cannot_run_an_unrelated_route(self):
        from compare_hy_owned import compare_owned
        outcome, code = compare_owned(None, None, None, None, measure_voiced=True)
        self.assertEqual(code, 2)
        self.assertEqual(outcome["first"]["kind"], "voiced_probe_requires_voiced_route")
