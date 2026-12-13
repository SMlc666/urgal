import json
import tempfile
import unittest
from itertools import count
from pathlib import Path
from unittest.mock import Mock, patch

import acceptance_matrix as matrix
from test_modal_pair import Host, title


class MatrixTests(unittest.TestCase):
    def test_empty_matrix_is_not_a_pass(self):
        with tempfile.TemporaryDirectory() as temp:
            report = matrix.summarize(matrix.Replays(Path(temp), None), set(matrix.CASES))
            self.assertEqual(report["status"], "INCOMPLETE")
            self.assertEqual(report["counts"]["NOT_RUN"], len(matrix.CASES))
            self.assertEqual(report["scope"], "matrix")

    def test_read_actual_synthetic_capture_and_reject_its_mutation(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "refs").mkdir()
            title().save(root / "refs/title.png")
            case = "load_clean"
            path = root / "modal" / case
            path.mkdir(parents=True)
            with patch.object(matrix.modal_pair.time, "sleep"), patch.object(
                    matrix.modal_pair.time, "monotonic_ns", side_effect=count(0, 400_000_000)):
                for role in matrix.ROLES:
                    matrix.modal_pair.capture(Host(case), case, role, title(), path / role)
            replay = matrix.Replays(root, None)
            report = matrix.summarize(replay, set(matrix.CASES))
            self.assertEqual(report["cases"][case]["status"], "PASS")
            self.assertEqual(report["counts"]["NOT_RUN"], len(matrix.CASES) - 1)
            self.assertEqual(report["status"], "INCOMPLETE")
            manifest = path / "port/manifest.json"
            doc = json.loads(manifest.read_bytes())
            del doc["events"][5]
            manifest.chmod(0o600)
            manifest.write_text(json.dumps(doc))
            self.assertEqual(matrix.summarize(replay, {case})["status"], "FAIL")

    def test_selected_pass_cannot_imply_all_coverage(self):
        replay = Mock()
        replay.compare.return_value = {"status": "PHASES_MATCH"}
        report = matrix.summarize(replay, {"option_wipe"})
        self.assertEqual(report["status"], "PASS")
        self.assertEqual(report["scope"], "selected")
        self.assertEqual(report["unselected"], list(matrix.CASES[1:]))
        replay.compare.assert_called_once_with("option_wipe")

    def test_prepared_backlog_without_independent_reference_is_not_run(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for role in matrix.ROLES:
                (root / "backlog_prepared" / role).mkdir(parents=True)
            report = matrix.summarize(matrix.Replays(root, None), {"backlog_prepared"})
            self.assertEqual(report["cases"]["backlog_prepared"]["status"], "NOT_RUN")
            self.assertEqual(report["cases"]["backlog_prepared"]["history_generation"], "NOT_RUN")

    def test_failure_does_not_hide_blocked_or_not_run(self):
        replay = Mock()
        replay.compare.side_effect = ({"status": "FAIL"}, OSError("private path"),
                                      {"status": "NOT_RUN"}, {"status": "RECORDED"})
        report = matrix.summarize(replay, set(matrix.CASES[:4]))
        self.assertEqual(report["status"], "FAIL")
        self.assertEqual(report["counts"], {"PASS": 0, "FAIL": 1, "NOT_RUN": 1, "ENVIRONMENT_BLOCKED": 2})
        self.assertNotIn("private path", str(report))

    def test_link_outside_matrix_is_blocked(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "matrix"
            root.mkdir()
            other = Path(temp) / "other"
            other.mkdir()
            (root / "option_wipe").symlink_to(other)
            report = matrix.summarize(matrix.Replays(root, None), {"option_wipe"})
            self.assertEqual(report["cases"]["option_wipe"],
                             {"status": "ENVIRONMENT_BLOCKED", "first": "escaped_matrix_root"})

    def test_esc_overlay_scope_keeps_unrelated_timing_red_separate(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for role in matrix.ROLES:
                (root / "opening" / role).mkdir(parents=True)
                (root / "opening" / role / "esc.json").touch()
            replay = matrix.Replays(root, None)
            with patch.object(replay, "image"), patch.object(matrix.opening_pair, "References"), \
                    patch.object(matrix.opening_pair, "compare", side_effect=[
                        {"status": "FAIL", "differences": ["pause.timing"]},
                        {"status": "FAIL", "escape": [{}, {}], "differences": ["pause.timing"]},
                    ]):
                report = matrix.summarize(replay, {"opening_timing", "escape_overlay"})
            self.assertEqual(report["cases"]["opening_timing"]["status"], "FAIL")
            self.assertEqual(report["cases"]["escape_overlay"]["status"], "PASS")
            self.assertEqual(report["status"], "FAIL")

    def test_rhythm_visual_never_substitutes_for_audio(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for case in ("rhythm_audio", "rhythm_visual"):
                for role in matrix.ROLES:
                    (root / case / role).mkdir(parents=True)
            replay = matrix.Replays(root, None)
            trial = {"status": "NOT_RUN", "visual": "PASS"}
            with patch.object(matrix.rhythm_pair, "Profile"), patch.object(
                    matrix.rhythm_pair, "compare", return_value={
                        "status": "NOT_RUN", "visual_pair": "PASS",
                        "trials": {role: {t: trial for t in matrix.rhythm_pair.TRIALS}
                                   for role in matrix.ROLES},
                    }):
                report = matrix.summarize(replay, {"rhythm_audio", "rhythm_visual"})
            self.assertEqual(report["status"], "INCOMPLETE")
            self.assertEqual(report["cases"]["rhythm_visual"]["status"], "PASS")
            self.assertEqual(report["cases"]["rhythm_audio"]["status"], "NOT_RUN")


if __name__ == "__main__":
    unittest.main()
