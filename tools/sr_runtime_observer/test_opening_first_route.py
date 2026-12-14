"""Existing private-opening detectors exercised with generated RGB only."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from PIL import Image

import opening_first_route as first
import opening_pair as pair
from test_opening_pair import Host, TITLE, PAUSE, VALID, REFS, RAIN, LETTER
from test_opening_preroll import fixtures


class StartRoute(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.out = self.root / "opening"
        self.out.mkdir()
        self.refs = self.root / "refs"
        self.refs.mkdir()
        self.project = self.root / "port-project"
        self.project.mkdir()
        (self.project / "project.godot").touch()
        cp932 = self.project / "assets/codepages"
        cp932.mkdir(parents=True)
        (cp932 / "cp932.tbl").write_bytes(b"generated fixture")
        _, self.wait, self.black, _ = fixtures()
        atlas = Image.new("RGBA", (240, 352))
        atlas.paste(self.wait.crop((384, 392, 624, 464)), (0, 0))
        for name, image in (("title", TITLE), ("pause", PAUSE), ("wait", self.wait), ("wait_atlas", atlas)):
            image.save(self.refs / (name + ".png"))

    def record(self, role, cut=None, replay=False):
        first_blend = .20 if role == "original" or replay else .17
        enter = [Image.blend(TITLE, self.wait, k) for k in (first_blend, .34, .47, .60, .70)]
        exit_ = [Image.blend(self.wait, self.black, x) for x in (.26, .36, .46, .56, .66)]
        intro = enter + ([self.black] * 9 if cut == "loading" else [self.wait] * 4 + exit_)
        tail = (VALID[len(RAIN):] if cut == "rain" else
                RAIN + [PAUSE] * 8 if cut == "letter" else
                [RAIN[0]] * 8 + VALID[8:] if cut == "rain.static" else VALID)
        frames = intro + tail
        frames.extend([PAUSE] * (pair.SAMPLES - len(frames)))
        host = Host(frames)
        times = [0, 1, 2] + [v for i in range(pair.SAMPLES)
                             for v in (i * pair.STEP_NS + 2, i * pair.STEP_NS + 3)]
        with patch.object(pair.port_preflight, "check",
                          return_value={"cp932": pair.port_preflight.CP932, "fontconfig_ja": True}), \
                patch.object(pair.time, "sleep"), patch.object(pair.time, "monotonic_ns", side_effect=times):
            pair.capture(host, role, REFS, self.out / role, project=self.project)
        self.assertEqual(host.clicks, [(80, 48)])

    def cli(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = first.main(["compare"], {"SR_PRIVATE_PAIR_ROOT": str(self.root)})
        self.assertNotIn(str(self.root), out.getvalue())
        return code, json.loads(out.getvalue())

    @patch.object(pair, "SAMPLES", 46)
    def test_actual_combined_synthetic_visual_witness(self):
        self.record("original")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["side"]), (2, "NOT_RUN", "port"))
        self.record("port")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["vm_wait"], result["audio"]),
                         (0, "OBSERVED_VISUAL_PASS", "NOT_RUN", "NOT_RUN"))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_missing_loading_is_red(self):
        self.record("original")
        self.record("port", cut="loading")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]), (2, "NOT_RUN", "preroll.wait_missing"))
        # Existing opening-only comparator passes the exact same capture.
        self.assertEqual(pair.compare(self.out, REFS)["status"], "PASS")

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_missing_rain_is_red(self):
        self.record("original")
        self.record("port", cut="rain")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "preroll.rain_missing"))

    @patch.object(pair, "SAMPLES", 46)
    def test_bad_original_cannot_observe_a_port_difference(self):
        self.record("original", cut="letter")
        self.record("port", cut="rain.static")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["side"], result["first"]),
                         (2, "ENVIRONMENT_BLOCKED", "original", "letter.missing"))

    @patch.object(pair, "SAMPLES", 46)
    def test_manifest_and_references_must_be_present(self):
        self.record("original")
        self.record("port")
        (self.refs / "wait_atlas.png").unlink()
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "missing_wait_references"))
        (self.out / "port" / "manifest.json").unlink()
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["side"], result["first"]),
                         (2, "NOT_RUN", "port", "missing_capture"))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_missing_letter_is_red(self):
        self.record("original")
        self.record("port", cut="letter")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]), (2, "NOT_RUN", "letter.missing"))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_observed_static_rain_is_difference(self):
        self.record("original")
        self.record("port", cut="rain.static")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (1, "OBSERVED_VISUAL_DIFFERENCE", "rain.static"))

    @patch.object(pair, "SAMPLES", 46)
    def test_raw_prefix_replay_is_not_an_independent_pair(self):
        self.record("original")
        self.record("port", replay=True)
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "ENVIRONMENT_BLOCKED", "replayed_opening"))

    def test_disabled_capture_cannot_touch_the_window(self):
        factory, capture = Mock(), Mock()
        result = first.capture(self.root, "original", {}, window_factory=factory, capture_fn=capture)
        self.assertEqual(result["status"], "NOT_RUN")
        factory.assert_not_called()
        capture.assert_not_called()

    def test_bound_existing_owner_rejected_before_any_click(self):
        auth = self.root / "owned-auth"
        auth.touch(mode=0o600)
        env = {"SR_PRIVATE_OPENING_APPROVED": "1", "XAUTHORITY": str(auth), "DISPLAY": ":97",
               "SR_OPENING_OWNER_PID": "112", "SR_OPENING_WINDOW": "0xa1"}
        capture = Mock()

        def constructor(display, xid, depth, role, pid):
            self.assertEqual((display, xid, depth, role, pid), (":97", 161, 16, "original", 112))
            fake = object.__new__(first.OwnedOpeningWindow)
            fake.expected_pid, fake.xid = pid, xid
            fake.exact_focus = False
            fake.command = Mock(return_value="113")
            with patch.object(first.Window, "check"):
                fake.check()

        with self.assertRaisesRegex(ValueError, "wrong_window_owner"):
            first.capture(self.root, "original", env, window_factory=constructor, capture_fn=capture)
        capture.assert_not_called()

    def test_exact_focus_rejects_root_fallback_before_owner_or_input(self):
        fake = object.__new__(first.OwnedOpeningWindow)
        fake.expected_pid, fake.xid, fake.exact_focus = 112, 161, True
        fake.command = Mock(return_value="112")
        with patch.object(first.Window, "check", return_value=True):
            with self.assertRaisesRegex(ValueError, "^wrong_focus$"):
                fake.check()
        fake.command.assert_not_called()
        with patch.object(first.Window, "check", return_value=False):
            self.assertIs(fake.check(), False)
        fake.command.assert_called_once_with("getwindowpid", "161")


if __name__ == "__main__":
    unittest.main()
