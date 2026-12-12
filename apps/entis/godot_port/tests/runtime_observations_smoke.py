"""Asset-free qualification for the comparator; not original-engine evidence."""
import copy
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools"))
from compare_runtime_observations import compare, reject_duplicate_keys


class ObservationsTest(unittest.TestCase):
    def setUp(self):
        self.plan = dict(schema=1, case="transition", input_sha256="a" * 64, required=[
            dict(checkpoint="old", channel="visual", metric="sample", tolerance=0),
            dict(checkpoint="middle", channel="visual", metric="elapsed_ms", tolerance=17),
            dict(checkpoint="new", channel="behavior", metric="input_ready", tolerance=0),
        ])
        self.original = {k: v for k, v in self.plan.items() if k != "required"}
        self.original.update(engine="original", build="ref", complete=True, observations=[
            {**{k: v for k, v in spec.items() if k != "tolerance"}, "value": value}
            for spec, value in zip(self.plan["required"], [500, 290, True], strict=True)
        ])
        self.port = copy.deepcopy(self.original)
        self.port.update(engine="port", build="candidate")

    def result(self, code, marker):
        actual, message = compare(self.plan, self.original, self.port)
        self.assertEqual(code, actual, message)
        self.assertIn(marker, message)

    def test_tolerance(self):
        self.port["observations"][1]["value"] += 17
        self.result(0, "3 paired")
        self.port["observations"][1]["value"] += 1
        self.result(1, "#2")

    def test_first_divergent_value(self):
        self.port["observations"][0]["value"] += 1
        self.port["observations"][2]["value"] = False
        self.result(1, "#1")

    def test_missing_capture(self):
        self.port["observations"].pop()
        self.result(2, "#3")

    def test_out_of_order(self):
        self.port["observations"].reverse()
        self.result(2, "out of order")

    def test_type_mismatch(self):
        self.port["observations"][2]["value"] = 1
        self.result(1, "#3")

    def test_same_port_is_not_original(self):
        self.original["engine"] = "port"
        with self.assertRaisesRegex(ValueError, "provenance"):
            compare(self.plan, self.original, self.port)

    def test_never_accept_incomplete_or_wrong_input(self):
        self.port["complete"] = False
        with self.assertRaisesRegex(ValueError, "end marker"):
            compare(self.plan, self.original, self.port)
        self.port["input_sha256"] = "b" * 64
        with self.assertRaisesRegex(ValueError, "recipe"):
            compare(self.plan, self.original, self.port)

    def test_duplicate_json_key(self):
        with self.assertRaisesRegex(ValueError, "duplicate"):
            reject_duplicate_keys([("a", 1), ("a", 2)])


if __name__ == "__main__":
    unittest.main()
