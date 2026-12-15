"""Generated, independent synthetic roles only; no original footage."""
import io
import json
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
import unittest

from PIL import Image
import transition_pair as pair

SOURCE = (59, 82, 95)
DEST = (113, 81, 114)
WAIT = (214, 197, 140)
HOVER = (73, 122, 182)
DIM = (15, 15, 21)
DITHER_A = (36, 74, 65)
DITHER_B = (70, 126, 147)


def doc_profile():
    return {
        "kind": "sr-transition-profile-v1", "evidence": "synthetic",
        "identity": {"profile_id": "sr01", "source_id": "title", "control_id": "start",
                     "gesture": "left-release", "destination_id": "sky"},
        "builds": {"original": "1" * 64, "port": "2" * 40}, "size": [32, 24], "gap_ms": 26,
        "regions": {"scene": [0, 0, 14, 6], "pulse": [0, 7, 8, 9], "light": [10, 7, 18, 9],
                    "dither": [0, 12, 8, 17], "button": [10, 12, 23, 16]},
        "phase_regions": ["scene"], "source": [["scene", list(SOURCE), 0, 1000, 1000]],
        "destination": [["scene", list(DEST), 0, 1000, 1000]], "interior_required": True,
        "transients": {
            "loading": [["pulse", list(WAIT), 0, 500, 1000]],
            "dim": [["light", list(DIM), 1, 500, 1000]],
            "hover": [["button", list(HOVER), 0, 500, 1000]],
            "dither": [["dither", list(DITHER_A), 0, 450, 550],
                       ["dither", list(DITHER_B), 0, 450, 550]],
        },
    }


class Fixture:
    def __init__(self, profile_doc, role, omit=(), close=True, interior=True, marker=0,
                 change_phase=True, short_hover=False, interval=6):
        self.frames = {}
        self.doc = {
            "kind": "sr-transition-run-v1", "role": role, "identity": dict(profile_doc["identity"]),
            "build": profile_doc["builds"][role], "evidence": profile_doc["evidence"],
            "run_id": ("1" if role == "original" else "2") * 32, "producer": "synthetic-fixture",
            "gesture_observed": True, "command_bracket_ms": [0, 1], "frames": [],
        }
        order = [("src", -12), ("src", -6)]
        if interior:
            order += [("mid", 3 + interval * n) for n in range(8)]
        stop = order[-1][1] + (interval if interior else 15)
        if close:
            order += [("dst", stop), ("dst", stop + interval)]
        for n, (kind, at) in enumerate(order):
            im = Image.new("RGB", (32, 24), (42, 55, 81))
            im.putpixel((31, 23), (marker, 110, 140))
            boxes = profile_doc["regions"]
            if kind == "src":
                im.paste(SOURCE, boxes["scene"])
            elif kind == "dst":
                im.paste(DEST, boxes["scene"])
            else:
                im.paste((140 - marker // 4, n + 20 if change_phase else 20, 135), boxes["scene"])
                if "loading" not in omit:
                    im.paste(WAIT, boxes["pulse"])
                if "dim" not in omit:
                    im.paste(DIM, boxes["light"])
                if "hover" not in omit and (not short_hover or n <= 3):
                    im.paste(HOVER, boxes["button"])
                if "dither" not in omit:
                    for y in range(12, 17):
                        for x in range(8):
                            im.putpixel((x, y), DITHER_A if (x + y) % 2 else DITHER_B)
            self.append(im, n, at)

    def append(self, im, n, at):
        stream = io.BytesIO()
        im.save(stream, format="PNG")
        filename = f"f{n:02}.png"
        raw = stream.getvalue()
        self.frames[filename] = raw
        self.doc["frames"].append(dict(file=filename, start_ms=at, stop_ms=at + 1, sha256=pair.digest(raw)))


class Comparator(unittest.TestCase):
    def compare(self, profile=None, original=None, port=None):
        d = profile or doc_profile()
        original = original or Fixture(d, "original", marker=11)
        port = port or Fixture(d, "port", marker=33)
        return pair.compare(pair.Profile(d), original.doc, port.doc,
                            original.frames.__getitem__, port.frames.__getitem__)

    def test_independent_runs_shifted_cadence_pass_advisory_only(self):
        d = doc_profile()
        p = Fixture(d, "port", marker=33, interval=9)
        out = self.compare(d, port=p)
        self.assertEqual(out["status"], "PASS")
        self.assertEqual(out["evidence"], "synthetic")
        self.assertEqual(out["matrix"], "NOT_RUN")
        self.assertEqual({r["status"] for r in out["checks"].values()}, {"OBSERVED_IN_BOTH"})
        self.assertNotEqual(out["sampled"]["original"], out["sampled"]["port"])

    def test_each_missing_native_feature_fails_independently(self):
        d = doc_profile()
        for name in d["transients"]:
            with self.subTest(name=name):
                p = Fixture(d, "port", marker=33, omit=(name,))
                out = self.compare(d, port=p)
                self.assertEqual(out["status"], "FAIL")
                self.assertEqual(out["checks"][name]["status"], "FAIL")
                self.assertEqual({r["status"] for k, r in out["checks"].items() if k != name},
                                 {"OBSERVED_IN_BOTH"})

    def test_final_only_or_single_interior_visual_is_blocked(self):
        d = doc_profile()
        for p in (Fixture(d, "port", marker=33, interior=False),
                  Fixture(d, "port", marker=33, change_phase=False)):
            self.assertEqual(self.compare(d, port=p)["reason"], "insufficient_interior_evidence")

    def test_missing_gesture_or_destination_does_not_infer_a_verdict(self):
        d = doc_profile()
        p = Fixture(d, "port", marker=33, close=False)
        self.assertEqual(self.compare(d, port=p)["reason"], "destination_not_observed")
        p = Fixture(d, "port", marker=33)
        p.doc["gesture_observed"] = False
        self.assertEqual(self.compare(d, port=p)["reason"], "unverified_run_identity")

    def test_short_native_feature_does_not_certify_a_port_missing_it(self):
        d = doc_profile()
        a = Fixture(d, "original", marker=11, short_hover=True)
        b = Fixture(d, "port", marker=33, omit=("hover",), interval=10)
        out = self.compare(d, a, b)
        self.assertEqual(out["status"], "ENVIRONMENT_BLOCKED")
        self.assertEqual(out["checks"]["hover"]["reason"], "too_sparse_for_original_feature")

    def test_reference_missing_feature_is_not_a_port_failure(self):
        d = doc_profile()
        a = Fixture(d, "original", marker=11, omit=("dither",))
        out = self.compare(d, a)
        self.assertEqual(out["status"], "ENVIRONMENT_BLOCKED")
        self.assertEqual(out["checks"]["dither"]["reason"], "original_feature_not_bound")

    def test_renamed_and_reencoded_interiors_are_still_reused(self):
        d = doc_profile()
        a, b = Fixture(d, "original", marker=11), Fixture(d, "port", marker=11)
        for row in b.doc["frames"]:
            im = Image.open(io.BytesIO(b.frames.pop(row["file"])))
            stream = io.BytesIO()
            im.convert("RGBA").save(stream, format="PNG", compress_level=0)
            row["file"] = "new_" + row["file"]
            b.frames[row["file"]] = stream.getvalue()
            row["sha256"] = pair.digest(stream.getvalue())
        self.assertEqual(self.compare(d, a, b)["reason"], "reused_or_indistinguishable_interior_pixels")

    def test_controls_with_same_run_id_identity_or_frame_tamper_block(self):
        d = doc_profile()
        a, b = Fixture(d, "original", marker=11), Fixture(d, "port", marker=33)
        b.doc["run_id"] = a.doc["run_id"]
        self.assertEqual(self.compare(d, a, b)["reason"], "reused_run_identity")
        b.doc["run_id"] = "2" * 32
        b.doc["identity"]["control_id"] = "other"
        self.assertEqual(self.compare(d, a, b)["reason"], "unverified_run_identity")
        b.doc["identity"] = dict(d["identity"])
        b.doc["frames"][2]["sha256"] = "a" * 64
        self.assertEqual(self.compare(d, a, b)["reason"], "frame_digest_or_size_mismatch")

    def test_bad_interval_and_json_block(self):
        d = doc_profile()
        p = Fixture(d, "port", marker=33)
        p.doc["frames"][2]["start_ms"] = False
        self.assertEqual(self.compare(d, port=p)["reason"], "invalid_frame_interval")
        with self.assertRaisesRegex(ValueError, "duplicate_json_key"):
            pair.loads('{"frames":[],"frames":[1]}')

    def test_intentional_direct_cut_does_not_require_fake_interior(self):
        d = doc_profile()
        d.update(interior_required=False, transients={})
        a = Fixture(d, "original", marker=11, interior=False)
        b = Fixture(d, "port", marker=33, interior=False)
        self.assertEqual(self.compare(d, a, b)["status"], "PASS")
        c = Fixture(d, "port", marker=11, interior=False)
        self.assertEqual(self.compare(d, a, c)["scope"], "endpoints_and_phase_only")


    def test_cli_public_exit_codes_and_pinned_profile(self):
        import contextlib
        import sys
        d = doc_profile()
        a = Fixture(d, "original", marker=11)
        profile_path, original_path, port_path = map(Path, (
            "/private/profile.json", "/private/native/manifest.json", "/private/port/manifest.json"))
        profile_bytes = json.dumps(d).encode()
        for omit, close, code, expected in (
            ((), True, 0, "PASS"), (("dim",), True, 1, "FAIL"),
            ((), False, 2, "ENVIRONMENT_BLOCKED"),
        ):
            b = Fixture(d, "port", marker=33, omit=omit, close=close)
            files = {profile_path: profile_bytes, original_path: json.dumps(a.doc).encode(),
                     port_path: json.dumps(b.doc).encode()}
            for root, run in ((original_path.parent, a), (port_path.parent, b)):
                files.update({root / k: v for k, v in run.frames.items()})
            with self.subTest(expected=expected), patch.dict(sys.modules, {"option_pair":
                    SimpleNamespace(private=lambda path: path)}), patch.object(pair, "limited",
                    side_effect=lambda path, _maximum, _seen: files[path]), contextlib.redirect_stdout(io.StringIO()) as output:
                args = ["--profile", str(profile_path), "--profile-sha256", pair.digest(profile_bytes),
                        "--original", str(original_path), "--port", str(port_path)]
                self.assertEqual(pair.main(args), code)
                self.assertEqual(json.loads(output.getvalue())["status"], expected)
                broken = args.copy()
                broken[3] = "0" * 64
                output.seek(0)
                output.truncate(0)
                self.assertEqual(pair.main(broken), 2)
                self.assertEqual(json.loads(output.getvalue())["reason"], "profile_digest_mismatch")

    def test_file_guard_rejects_hardlink_even_with_different_name(self):
        import stat

        class FakePath:
            def is_symlink(self):
                return False

            def stat(self):
                return SimpleNamespace(st_dev=11, st_ino=22, st_mode=stat.S_IFREG, st_size=3)

            def open(self, _mode):
                return io.BytesIO(b"abc")

        seen = set()
        self.assertEqual(pair.limited(FakePath(), 3, seen), b"abc")
        with self.assertRaisesRegex(ValueError, "aliased_private_evidence"):
            pair.limited(FakePath(), 3, seen)


if __name__ == "__main__":
    unittest.main()
