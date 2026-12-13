"""Asset-free fixtures; synthetic X11 records are not game evidence."""
from itertools import count
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import cold_load_pair as pair
from test_modal_pair import load, title


def stage(next_line=False):
    im = title()
    im.paste("#356798", (45, 320, 600, 445))
    im.paste("white", (612, 452, 632, 469))
    im.paste("white", (60, 335, 180 if next_line else 515, 346))
    if next_line:
        im.paste("#ccbbaa", (205, 80, 419, 302))
        im.paste("white", (60, 364, 518, 372))
    return im


class Host:
    driver = "x11"

    def __init__(self):
        self.calls = []
        self.images = iter([im for im in [title(), load(True)] + [load(True, True)] * 5 +
                            [stage(), stage(True), stage(True)] for _ in range(2)])

    def check(self):
        pass

    def click(self, xy):
        self.calls.append(("click", *xy))

    def command(self, *args):
        self.calls.append(args)

    def grab(self):
        return next(self.images)


class ColdTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.slot = self.root / "SR00.sav"
        self.slot.write_bytes(b"SR10fixture")
        self.fixture = self.root / "fixture.sav"
        self.fixture.write_bytes(self.slot.read_bytes())
        self.refs = pair.References(title(), stage(), stage(True), pair.digest(self.slot.read_bytes()))

    def record(self, role, host=None):
        host = host or Host()
        project = Path(__file__).resolve().parents[2]
        with patch.object(pair.gesture_pair.time, "sleep"), patch.object(
                pair.gesture_pair.time, "monotonic_ns", side_effect=count(0, 400_000_000)), patch(
                "port_preflight.subprocess.check_output", return_value="en|ja"):
            pair.capture(host, role, self.refs, self.slot, self.root / role, project, fixture=self.fixture)
        return host

    def result(self):
        return pair.compare(self.root, self.refs)

    def edit(self, action, im=None, change=None, role="port"):
        folder = self.root / role
        path = folder / "manifest.json"
        doc = json.loads(path.read_bytes())
        rows = doc["events"]
        idx = next(i for i, row in enumerate(rows) if row.get("action") == action)
        if im is not None:
            key = pair.digest(im.tobytes())
            file = folder / (key + ".png")
            if not file.exists():
                im.save(file)
            rows[idx + 1]["sha256"] = key
        else:
            change(rows, idx)
        path.chmod(0o600)
        path.write_text(json.dumps(doc))

    def test_verified_sequence(self):
        self.assertEqual(self.result()["status"], "NOT_RUN")
        self.record("original")
        self.assertEqual(self.result(), {"status": "NOT_RUN", "side": "port"})
        host = self.record("port")
        self.assertEqual(host.calls, [
            ("click", 72, 73), ("click", 300, 113),
            ("mousemove", "348", "340"), ("mousedown", "1"),
            ("mousemove", "450", "295"), ("mouseup", "1"),
            ("mousemove", "348", "340"), ("mousedown", "1"), ("mouseup", "1"),
            ("mousemove", "240", "370"), ("mousedown", "1"), ("mouseup", "1")])
        self.assertEqual(self.result(), {"status": "PASS"})

    def test_bad_slot_and_clean_control(self):
        host = Host()
        for bad in (b"", b"URHYcorruption", b"SR10different"):
            self.slot.write_bytes(bad)
            with self.assertRaises(ValueError):
                self.record("port", host)
        self.assertFalse(host.calls)
        with patch.object(pair, "inspect_slot", return_value={
                "container": "SR10", "a": {"kind": 4}}):
            with self.assertRaisesRegex(ValueError, "wrong_fixture_kind"):
                pair.fixture_digest(self.slot, Path("unused"))
        self.slot.write_bytes(b"SR10fixture")
        (self.root / "SR01.sav").touch()
        with self.assertRaisesRegex(ValueError, "extra_numbered_slot"):
            self.record("original")

    def test_only_distinct_profile_copies_before_input(self):
        host = Host()
        with self.assertRaisesRegex(ValueError, "not_profile_copy"):
            pair.check_profile(self.slot, self.refs.slot_hash, self.slot)
        parent = self.root / "profile"
        parent.mkdir()
        self.slot = parent / "SR00.sav"
        self.slot.hardlink_to(self.fixture)
        with self.assertRaisesRegex(ValueError, "not_profile_copy"):
            self.record("original", host)
        self.assertFalse(host.calls)

    def test_same_bytes_replacement_is_not_a_read_only_run(self):
        host = Host()
        before = self.slot.read_bytes()
        replacement = self.root / "replacement"
        replacement.write_bytes(before)
        original = host.grab

        def replace_once():
            if replacement.exists():
                replacement.replace(self.slot)
            return original()

        host.grab = replace_once
        with self.assertRaisesRegex(ValueError, "slot_rewritten"):
            self.record("original", host)
        self.assertFalse(json.loads((self.root / "original/manifest.json").read_text())["complete"])

    def test_invalid_native_and_port_landmarks(self):
        with self.assertRaisesRegex(ValueError, "indistinct_waits"):
            pair.References(title(), stage(), stage(), self.refs.slot_hash)
        self.record("original")
        self.record("port")
        self.edit("open", load())
        self.assertEqual(self.result()["status"], "ENVIRONMENT_BLOCKED")
        self.edit("open", load(True))
        self.edit("load", stage(True), role="original")
        self.assertEqual(self.result()["status"], "ENVIRONMENT_BLOCKED")

    def test_pressed_and_canceled_load_do_not_leave_dialog(self):
        self.record("original")
        self.record("port")
        for name in ("arm", "away", "cancel", "rearm"):
            self.edit(name, stage())
            self.assertEqual(self.result()["first"], name + ".missing_dim_title")
            self.edit(name, load(True, True))

    def test_stuck_load_wrong_next_and_stale_release(self):
        self.record("original")
        self.record("port")
        for action, wrong, correct in (("load", load(True, True), stage()),
                                      ("confirm", stage(), stage(True)),
                                      ("late_release", stage(), stage(True))):
            self.edit(action, wrong)
            result = self.result()
            self.assertEqual(result["status"], "FAIL")
            self.assertTrue(result["first"].startswith(action + "."))
            self.edit(action, correct)
        missing = stage(True)
        missing.paste("black", (612, 452, 632, 472))
        self.edit("late_release", missing)
        self.assertEqual(self.result()["first"], "late_release.missing_book")
        missing = stage(True)
        missing.paste("black", (60, 356, 560, 380))
        self.edit("confirm", missing)
        self.assertEqual(self.result()["first"], "confirm.wrong_lines")

    def test_release_cannot_advance_another_line_of_same_width(self):
        self.record("original")
        self.record("port")
        moved = stage(True)
        moved.paste("black", (60, 364, 518, 372))
        moved.paste("white", (60, 370, 518, 378))
        self.assertEqual(pair.dialogue(moved), pair.dialogue(stage(True)))
        self.edit("late_release", moved)
        self.assertEqual(self.result()["first"], "late_release.line_changed")

    def test_invalid_manifest_and_role_mismatch(self):
        self.record("original")
        self.record("port")
        self.edit("cancel", change=lambda rows, i: rows[i].update(xy=[348, 340]))
        self.assertEqual(self.result()["first"], "wrong_input")
        self.edit("cancel", change=lambda rows, i: rows[i].update(xy=[450, 295]))
        self.edit("late_release", change=lambda rows, i: rows.pop(i + 1))
        self.assertEqual(self.result()["status"], "ENVIRONMENT_BLOCKED")

    def test_failed_hold_releases_button_and_retains_observation(self):
        self.record("original")
        host = Host()
        host.images = iter([title()] * 2 + [load(True)] * 2 + [load(True, True)] * 2 + [stage()])
        with self.assertRaisesRegex(ValueError, "missing_dim_title"):
            self.record("port", host)
        self.assertEqual(host.calls[-1], ("mouseup", "1"))
        self.assertEqual(self.result()["first"], "arm.missing_dim_title")


if __name__ == "__main__":
    unittest.main()
