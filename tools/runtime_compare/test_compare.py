import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from compare import Refused, compare, load_profile, replay
from demo import CASES, ROOT, demo_rows


def file_for(name):
    return ROOT / "profiles" / f"{name}.json"


def stream(*rows):
    return io.BytesIO("".join(json.dumps(r) + "\n" for r in rows).encode("utf-8"))


class ComparisonTests(unittest.TestCase):
    def fixture(self, name="hy_sr_generated"):
        with file_for(name).open("rb") as source:
            p = load_profile(source)
        return p, list(demo_rows(p, "left")), list(demo_rows(p, "right"))

    def test_cli_two_independent_profiles_use_one_comparator(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            subprocess.run([sys.executable, str(ROOT / "demo.py"), d], check=True)
            for name in CASES:
                with self.subTest(name=name):
                    p, left, right = self.fixture(name)
                    files = [folder / f"{name}.{side}.jsonl" for side in ("left", "right")]
                    proc = subprocess.run([sys.executable, str(ROOT / "compare.py"),
                                           file_for(name), *files], capture_output=True, check=True)
                    row = json.loads(proc.stdout)
                    self.assertEqual(row, compare(p, stream(*left), stream(*right)))
                    self.assertEqual(row["counts"]["compared"], len(CASES[name]))
                    self.assertEqual(row["status"], "pass")
            proc = subprocess.run([sys.executable, str(ROOT / "compare.py"),
                                   file_for("hy_sr_generated"),
                                   folder / "entis_yosuga_generated.left.jsonl",
                                   folder / "entis_yosuga_generated.right.jsonl"], capture_output=True)
            self.assertEqual(proc.returncode, 2)
            self.assertEqual(json.loads(proc.stdout)["first"], {"side": "left", "kind": "unsupported_adapter"})
            name = "entis_yosuga_generated"
            _, _, right = self.fixture(name)
            broken = folder / "missing-entis-wait.jsonl"
            broken.write_bytes(stream(*right[:-2], right[-1]).getvalue())
            proc = subprocess.run([sys.executable, str(ROOT / "compare.py"), file_for(name),
                                   folder / f"{name}.left.jsonl", broken], capture_output=True)
            self.assertEqual(proc.returncode, 1)
            self.assertEqual(json.loads(proc.stdout)["first"],
                             {"event": "dialogue.waiting", "kind": "missing_event", "step": 2,
                              "side": "right"})


    def test_missing_completed_is_not_truncated_or_unavailable(self):
        p, left, right = self.fixture()
        for observed, status, kind in (
            ([*right[:2], right[-1]], "diff", "missing_event"),
            (right[:-1], "not_run", "trace_missing_end"),
            ([{**right[0], "status": "unavailable"}], "not_run", "adapter_unavailable"),
            ([{**right[0], "status": "unavailable"}, None], "not_run", "unavailable_has_records"),
            ([*right, None], "not_run", "trace_after_end"),
        ):
            with self.subTest(kind=kind):
                result = compare(p, stream(*left), stream(*observed))
                self.assertEqual((result["status"], result["first"]["kind"], result["first"]["side"]),
                                 (status, kind, "right"))

    def test_earliest_payload_difference_beats_lateness_and_does_not_expose_value(self):
        p, left, right = self.fixture()
        right[1]["fields"]["scene"] = "PRIVATE_TOKEN"
        right[2]["t_us"] += 300000
        r = compare(p, stream(*left), stream(*right))
        self.assertEqual(r["first"], {"kind": "wrong_payload", "step": 0,
                                     "event": "scene.ready", "side": "right", "fields": ["scene"]})
        self.assertNotIn("PRIVATE_TOKEN", json.dumps(r))

    def test_semantic_payload_mismatch_and_explicit_timing_threshold(self):
        p, left, right = self.fixture()
        del p["route"][1]["where"]
        right[2]["fields"]["style"] = "dialogue"
        result = compare(p, stream(*left), stream(*right))
        self.assertEqual(result["first"], {"kind": "wrong_payload", "step": 1,
                                          "event": "dialogue.waiting", "fields": ["style"]})
        right[2]["fields"]["style"] = "letter"
        right[2]["t_us"] = left[2]["t_us"] + 30000
        self.assertEqual(compare(p, stream(*left), stream(*right))["status"], "pass")
        right[2]["t_us"] += 1
        self.assertEqual(compare(p, stream(*left), stream(*right))["first"],
                         {"kind": "late_event", "step": 1, "event": "dialogue.waiting", "side": "right",
                          "delta_us": 30001, "max_delta_us": 30000})
        right[2]["t_us"] = left[2]["t_us"] - 30001
        self.assertEqual(compare(p, stream(*left), stream(*right))["first"]["side"], "left")
        p, left, right = self.fixture("entis_yosuga_generated")
        right[3]["t_us"] += 6000000
        self.assertEqual(compare(p, stream(*left), stream(*right))["status"], "pass")

    def test_order_and_extra_events_are_distinct(self):
        p, left, right = self.fixture("entis_yosuga_generated")
        right[2], right[3] = {**right[3], "t_us": 10}, {**right[2], "t_us": 11}
        result = compare(p, stream(*left), stream(*right))
        self.assertEqual(result["first"],
                         {"kind": "wrong_order", "step": 1, "event": "menu.selection",
                          "side": "right", "observed": "dialogue.waiting"})
        p, left, right = self.fixture()
        result = compare(p, stream(*left), stream(*right[:-1], right[2], right[-1]))
        self.assertEqual(result["first"]["kind"], "unexpected_event")
        self.assertEqual(result["counts"]["right"], 3)

    def test_rejects_unsupported_build_version_and_noncanonical_counter_or_payload(self):
        p, left, right = self.fixture()
        for index, extra, kind in (
            (0, {"fingerprint": "different"}, "unsupported_fingerprint"),
            (0, {"schema": True}, "unsupported_schema"),
            (1, {"t_us": False}, "trace_clock"),
            (1, {"t_us": 1}, "trace_clock"),
            (2, {"t_us": -1}, "trace_clock"),
            (2, {"t_us": 1.0}, "trace_clock"),
            (2, {"fields": {"style": "a copied dialogue"}}, "event_fields"),
            (2, {"fields": {}}, "event_fields"),
            (2, {"event": "something.unregistered"}, "unsupported_event"),
        ):
            with self.subTest(extra=extra):
                rows = list(right)
                rows[index] = {**rows[index], **extra}
                self.assertEqual(compare(p, stream(*left), stream(*rows))["first"]["kind"], kind)

    def test_trace_bounded_and_duplicate_bad_json_rejected(self):
        p, left, _ = self.fixture()
        for raw, kind in (
            (b'{"schema":1,"schema":2}\n', "duplicate_keys"),
            (b"x" * 9000 + b"\n", "trace_record_boundary"),
            (b"9" * 7000 + b"\n", "invalid_json"),
            (b'{}', "trace_record_boundary"),
        ):
            with self.subTest(kind=kind):
                self.assertEqual(compare(p, stream(*left), io.BytesIO(raw))["first"]["kind"], kind)

    def test_profile_disallows_process_io_locations_and_non_boolean_where(self):
        p, _, _ = self.fixture("entis_yosuga_generated")
        p["left"]["address"] = 4096
        with self.assertRaisesRegex(Refused, "profile_identity"):
            load_profile(stream(p))
        del p["left"]["address"]
        p["route"][2]["where"]["can_advance"] = 1
        with self.assertRaisesRegex(Refused, "route_fields"):
            load_profile(stream(p))

    def test_replay_gates_only_registered_actions_on_expected_typed_events(self):
        p, left, right = self.fixture("entis_yosuga_generated")
        calls = []
        actions = {"select_new_game": lambda: calls.append("select"),
                   "confirm": lambda: calls.append("confirm")}
        result = replay(p, "right", stream(*right), actions)
        self.assertEqual(result, right[1:-1])
        self.assertEqual(calls, ["select", "confirm"])
        calls.clear()
        wrong = [*right]
        wrong[2] = {**wrong[2], "fields": {"entry": "load"}}
        with self.assertRaisesRegex(Refused, "replay_wrong_event"):
            replay(p, "right", stream(*wrong), actions)
        self.assertEqual(calls, ["select"])
        calls.clear()
        with self.assertRaisesRegex(Refused, "unsupported_action"):
            replay(p, "right", stream(*right), {"select_new_game": actions["select_new_game"]})
        with self.assertRaisesRegex(Refused, "unsupported_adapter"):
            replay(p, "right", stream(*left), actions)
        self.assertFalse(calls)


if __name__ == "__main__":
    unittest.main()
