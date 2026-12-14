"""Generated native-calibration controls, with no original process or assets."""
import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile
import hashlib

from PIL import Image

import hosted_opening as hosted
import native_opening_calibration as native
from test_opening_pair import TITLE, PAUSE, LETTER


class Clock:
    t = 0.

    def now(self):
        return self.t

    def sleep(self, n):
        self.t += n


def synthetic_wait(**overrides):
    fields = {0: (1, 1), 0x95C: (b"a01\0", 4), 0xDA4: (1, 4),
              0xDA8: (0x306B85E3, 4), 0xDAC: (134, 4), 0xDB0: (0, 1), 0xDB1: (0, 1)}
    for k, v in overrides.items():
        off = int(k[1:], 16)
        fields[off] = (v, fields[off][1])

    def read(addr, n):
        value, size = fields[addr-native.SNAP]
        assert size == n
        return value if isinstance(value, bytes) else value.to_bytes(n, "little")

    return read


class Calibration(unittest.TestCase):
    def setup_path(self):
        return Path(self.enterContext(tempfile.TemporaryDirectory()))

    def test_pinned_a01_state_requires_exact_first_wait(self):
        sample = native.WaitSample
        self.assertIs(native.sample_cursor(synthetic_wait()), sample.EXACT_WAIT)
        for key, value, expected in (
            ("h95c", b"a02\0", sample.ALIAS_NOT_OBSERVED),
            ("hda4", 2, sample.IDENTITY_NOT_CONFIRMED),
            ("hda8", 0, sample.IDENTITY_NOT_CONFIRMED),
            ("hdac", 133, sample.EARLIER_PC),
            ("hdac", 135, sample.LATER_PC),
            ("hdb0", 1, sample.WAIT_STATE_MISMATCH),
            ("hdb1", 1, sample.WAIT_STATE_MISMATCH),
            ("h0", 2, sample.WAIT_STATE_MISMATCH),
        ):
            with self.subTest(key=key, value=value):
                self.assertIs(native.sample_cursor(synthetic_wait(**{key: value})), expected)
        with self.assertRaises(OSError):
            native.sample_cursor(lambda _addr, _size: b"")

    def test_port_image_is_not_a_native_reference(self):
        root = self.setup_path()
        window = Mock(role="port", expected_pid=8)
        with self.assertRaisesRegex(native.CalibrationError, "native_title_unverified"):
            native.calibrate(window, SimpleNamespace(pid=8), root/"SR.exe",
                             root/"atlas.png", root/"refs", Mock())
        window.grab.assert_not_called()
        window.click.assert_not_called()
        self.assertFalse((root/"refs").exists())

    def test_title_settles_to_two_consecutive_strict_matches(self):
        clock = Clock()
        window = Mock()
        window.grab.side_effect = [LETTER, TITLE, PAUSE, TITLE, TITLE]
        checkpoint = Mock()

        def classify(frame):
            return ("neutral" if frame.tobytes() == TITLE.tobytes() else "unknown"), None

        with patch.object(native.sr_accept, "classify", side_effect=classify):
            result = native.observe_title(window, checkpoint, now=clock.now, sleep=clock.sleep)
        self.assertEqual(result.tobytes(), TITLE.tobytes())
        self.assertEqual(window.grab.call_count, 5)
        self.assertEqual(window.check.call_count, 5)
        self.assertEqual(checkpoint.call_count, 5)
        window.click.assert_not_called()

    def test_start_waits_for_exact_hover_and_only_then_presses(self):
        clock = Clock()
        window = Mock()
        window.grab.return_value = TITLE
        trace = []
        window.check.side_effect = lambda: trace.append("check")
        window.command.side_effect = lambda *args: trace.append(args)

        def sleep(delay):
            trace.append(delay)
            clock.sleep(delay)

        with patch.object(native.sr_accept, "classify", side_effect=[("neutral", None), ("hover", None)]):
            native.start_verified(window, Mock(), now=clock.now, sleep=sleep)
        self.assertEqual(trace, ["check", ("mousemove", "80", "48"), "check", .10,
                                 "check", "check", ("mousedown", "1"), .35, ("mouseup", "1")])
        window.click.assert_not_called()

    def test_no_exact_hover_means_no_mouse_button_events(self):
        clock = Clock()
        window = Mock()
        window.grab.return_value = PAUSE
        with patch.object(native.sr_accept, "classify", return_value=("unknown", None)):
            with self.assertRaisesRegex(native.CalibrationError, "^native_start_hover_unverified$"):
                native.start_verified(window, Mock(), now=clock.now, sleep=lambda _: clock.sleep(1))
        window.command.assert_called_once_with("mousemove", "80", "48")
        window.click.assert_not_called()

    def test_hover_does_not_allow_press_after_ownership_changes(self):
        window = Mock()
        window.grab.return_value = TITLE
        window.check.side_effect = [None, None, ValueError("changed receiver")]
        with patch.object(native.sr_accept, "classify", return_value=("hover", None)):
            with self.assertRaisesRegex(ValueError, "changed receiver"):
                native.start_verified(window, Mock())
        window.command.assert_called_once_with("mousemove", "80", "48")

    def test_verified_start_releases_after_hold_error(self):
        window = Mock()
        window.grab.return_value = TITLE
        with patch.object(native.sr_accept, "classify", return_value=("hover", None)):
            with self.assertRaises(InterruptedError):
                native.start_verified(window, Mock(), sleep=Mock(side_effect=InterruptedError))
        self.assertEqual([arg.args for arg in window.command.call_args_list],
                         [("mousemove", "80", "48"), ("mousedown", "1"), ("mouseup", "1")])

    def test_unsettled_title_reaches_timeout_without_sending_start(self):
        clock = Clock()
        window = Mock(role="original", expected_pid=8)
        window.grab.return_value = TITLE
        observe = native.observe_title
        with patch.object(native, "observe_title", side_effect=lambda w, check: (
                observe(w, check, now=clock.now, sleep=clock.sleep)
        )), patch.object(native, "wait_atlas", return_value=None), patch.object(
            native, "owned_wait", return_value=contextlib.nullcontext(None)
        ), patch.object(native.sr_accept, "classify", side_effect=(
            [("neutral", None)] + [("unknown", None)]*100
        )), patch.object(native, "save_refs") as save:
            with self.assertRaisesRegex(native.CalibrationError, "native_title_unverified"):
                native.calibrate(window, SimpleNamespace(pid=8), None, None, None, Mock())
        self.assertGreaterEqual(clock.t, 8)
        self.assertLess(clock.t, 8.2)
        window.click.assert_not_called()
        save.assert_not_called()

    def test_changed_scene_without_vm_reader_is_not_a_pause(self):
        clock = Clock()
        window = Mock()
        window.grab.return_value = PAUSE
        with self.assertRaisesRegex(native.CalibrationError, "^native_vm_reader_unavailable$"):
            native.observe_pause(window, TITLE, None, Mock(), now=clock.now,
                                 sleep=lambda _: clock.sleep(12))

    def test_endpoint_failures_are_distinct_without_new_acceptance(self):
        sample = native.WaitSample
        for code, image, raw_wait, visual in (
            ("native_pause_unobserved", TITLE, lambda: sample.LATER_PC, False),
            ("native_a01_alias_not_observed", LETTER, lambda: sample.ALIAS_NOT_OBSERVED, False),
            ("native_a01_identity_not_confirmed", LETTER, lambda: sample.IDENTITY_NOT_CONFIRMED, False),
            ("native_a01_earlier_pc_observed", LETTER, lambda: sample.EARLIER_PC, False),
            ("native_a01_later_pc_observed", LETTER, lambda: sample.LATER_PC, False),
            ("native_wait_state_mismatch", LETTER, lambda: sample.WAIT_STATE_MISMATCH, False),
            ("native_pause_visual_mismatch", LETTER, lambda: sample.EXACT_WAIT, False),
            ("native_pause_unstable", PAUSE, lambda: sample.EXACT_WAIT, True),
            ("native_vm_reader_unavailable", LETTER, Mock(side_effect=OSError("private")), True),
        ):
            with self.subTest(code=code):
                clock = Clock()
                window = Mock()
                window.grab.return_value = image
                with patch.object(native, "calibrated_pause", return_value=visual):
                    with self.assertRaisesRegex(native.CalibrationError, f"^{code}$"):
                        native.observe_pause(window, TITLE, raw_wait, Mock(), now=clock.now,
                                             sleep=lambda _: clock.sleep(12))

    def test_most_specific_vm_diagnostic_excludes_paint_only_acceptance(self):
        clock = Clock()
        window = Mock()
        window.grab.return_value = PAUSE
        sample = native.WaitSample
        reader = Mock(side_effect=[sample.WAIT_STATE_MISMATCH, sample.LATER_PC,
                                   sample.EARLIER_PC, sample.ALIAS_NOT_OBSERVED])
        with patch.object(native, "calibrated_pause", return_value=True) as visual:
            with self.assertRaisesRegex(native.CalibrationError, "^native_wait_state_mismatch$"):
                native.observe_pause(window, TITLE, reader, Mock(), now=clock.now,
                                     sleep=lambda _: clock.sleep(12))
        visual.assert_not_called()

    def test_hosted_public_status_only_accepts_fixed_endpoint_codes(self):
        root = self.setup_path()
        report = root/"report.json"
        for code in ("native_start_hover_unverified", "native_vm_reader_unavailable", "native_wait_not_observed",
                     "native_wait_unbracketed", "native_pause_visual_mismatch", "native_pause_unstable",
                     "native_a01_alias_not_observed", "native_a01_identity_not_confirmed",
                     "native_a01_earlier_pc_observed", "native_a01_later_pc_observed",
                     "native_wait_state_mismatch"):
            with self.subTest(code=code):
                row = {"status":"NOT_RUN", "first":code}
                report.write_text(json.dumps(row), encoding="ascii")
                self.assertEqual(hosted.published_status(2, report), ("NOT_RUN", code))
                self.assertEqual(hosted.published_status(0, report), ("NOT_RUN", "unverified"))
                report.write_text(json.dumps(dict(row, first=code+" private")), encoding="ascii")
                self.assertEqual(hosted.published_status(2, report), ("NOT_RUN", "unverified"))

    def test_pause_needs_a_stable_visible_book_and_agreeing_owned_state(self):
        clock = Clock()
        window = Mock()
        window.grab.side_effect = [LETTER, LETTER] + [PAUSE]*8
        self.assertEqual(native.observe_pause(window, TITLE, lambda: native.WaitSample.EXACT_WAIT, Mock(),
                                               now=clock.now, sleep=clock.sleep).tobytes(),
                         PAUSE.tobytes())
        clock = Clock()
        window.grab.side_effect = None
        window.grab.return_value = PAUSE
        ticks = iter([native.WaitSample.EXACT_WAIT, native.WaitSample.LATER_PC]*500)
        with self.assertRaisesRegex(native.CalibrationError, "^native_wait_unbracketed$"):
            native.observe_pause(window, TITLE, lambda: next(ticks), Mock(),
                                 now=clock.now, sleep=lambda _: clock.sleep(12))

    def test_wrong_runtime_pe_has_no_probe(self):
        root = self.setup_path()
        exe = root/"SR.exe"
        exe.write_bytes(b"x"*(native.CODE_FILE + native.RANGE))
        pin = hashlib.sha256(exe.read_bytes()).hexdigest()
        with patch.object(native.sr_accept, "EXE_SHA", pin), patch.object(native.os, "open", return_value=991), \
                patch.object(native.os, "close") as close, patch.object(native.os, "pread", return_value=b"wrong"):
            with self.assertRaisesRegex(native.CalibrationError, "native_vm_unverified"):
                with native.owned_wait(91, exe):
                    self.fail("invalid PE yielded a probe")
        close.assert_called_once_with(991)

    def test_owner_mode_rejected_without_valid_controls_before_click(self):
        root = self.setup_path()
        atlas = root/"atlas.png"
        Image.new("RGB", (240, 351)).save(atlas)
        window = Mock(role="original", expected_pid=8)
        with self.assertRaisesRegex(native.CalibrationError, "native_wait_invalid"):
            native.calibrate(window, SimpleNamespace(pid=8), root/"SR.exe",
                             atlas, root/"refs", Mock())
        window.click.assert_not_called()

    def test_raw_atlas_composite_exactly_intended_placement(self):
        root = self.setup_path()
        archive_image = Image.new("RGBA", (240, 352), (200, 10, 70, 0))
        atlas = root/"atlas.png"
        archive_image.save(atlas)
        native.save_refs(root/"refs", TITLE, PAUSE, native.wait_atlas(atlas))
        with Image.open(root/"refs"/"wait.png") as expected:
            self.assertEqual(expected.getpixel((383, 392)), (0, 0, 0))
            self.assertEqual(expected.getpixel((384, 392)), (200, 10, 70))
            self.assertEqual(expected.getpixel((623, 463)), (200, 10, 70))
            self.assertEqual(expected.getpixel((624, 463)), (0, 0, 0))
            self.assertEqual(expected.getpixel((623, 464)), (0, 0, 0))

    def test_calibration_role_cleaned_before_independent_capture(self):
        root = self.setup_path()
        archive = root/"original_zip_sha256.zip"
        archive.touch()
        calls = []
        obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))

        @contextlib.contextmanager
        def own(_obs, _run, name, role, *_):
            calls.append(("open", name, role))
            yield SimpleNamespace(pid=8), "97"
            calls.append(("close", name))

        def capture(_obs, argv, env, deadline, **kw):
            calls.append(("capture", argv[-1]))
            return 0

        with patch.object(hosted, "owned_role", own), patch.object(hosted, "private_child", capture), \
                patch.object(hosted, "restore_game", side_effect=lambda *a: calls.append(("restore",))), \
                patch("opening_first_route.OwnedOpeningWindow"), \
                patch.object(native, "calibrate", side_effect=lambda *a: calls.append(("calibrate",))), \
                patch.dict(os.environ, {"DISPLAY": ":97"}):
            result = hosted.capture_roles(obs, root, "unused", root/"game", {}, io.BytesIO(),
                                          atlas=root/"atlas.png", original_digest="dummy")
        self.assertEqual(result, 0)
        self.assertEqual(calls, [("open", "calibration", "original"), ("calibrate",),
                                  ("close", "calibration"), ("restore",),
                                  ("open", "original", "original"), ("capture", "original"),
                                  ("close", "original"), ("restore",),
                                  ("open", "port", "port"), ("capture", "port"),
                                  ("close", "port"), ("capture", "compare")])
        self.assertFalse(archive.exists())

    def test_pin_schemas_are_exclusive_checked_in_selectors(self):
        root = self.setup_path()
        pins = root/"pins.json"
        known = "f"*64
        for data in ({"original_zip_sha256": known, "references_zip_sha256": known},
                     {"original_zip_sha256": known, "reference_mode": "native-calibration"}):
            pins.write_text(json.dumps(data))
            self.assertEqual(hosted.pins(pins), data)
        for data in ({"original_zip_sha256": known},
                     {"original_zip_sha256": known, "reference_mode": "unknown"},
                     {"original_zip_sha256": known, "reference_mode": "native-calibration",
                      "references_zip_sha256": known},
                     {"original_zip_sha256": "0"*64, "reference_mode": "native-calibration"}):
            pins.write_text(json.dumps(data))
            with self.assertRaises(ValueError):
                hosted.pins(pins)

    def test_reset_removes_prior_profile_files(self):
        root = self.setup_path()
        archive = root/"original_zip_sha256.zip"
        original = b"not executable"
        with ZipFile(archive, "w") as z:
            z.writestr("SR.exe", original)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        game = root/"game"
        game.mkdir()
        (game/"created-during-calibration").touch()
        with patch.object(hosted, "ORIGINAL_PE", hashlib.sha256(original).hexdigest()):
            hosted.restore_game(root, game, digest)
        self.assertEqual(set(p.name for p in game.iterdir()), {"SR.exe"})
        self.assertEqual((game/"SR.exe").read_bytes(), original)


if __name__ == "__main__":
    unittest.main()
