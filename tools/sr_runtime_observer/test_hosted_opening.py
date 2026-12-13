import hashlib
import json
from pathlib import Path
import stat
import tempfile
import unittest
import zipfile

import hosted_opening as h


class PackageTest(unittest.TestCase):
    def isolate(self, entries, ref=False, digest=None):
        tmp = self.enterContext(tempfile.TemporaryDirectory())
        p = Path(tmp)
        bundle = p/"source.zip"
        with zipfile.ZipFile(bundle, "w") as z:
            for name,data in entries:
                z.writestr(name,data)
        h.unpack(bundle, p/"out", digest or hashlib.sha256(bundle.read_bytes()).hexdigest(), ref)
        return p/"out"

    def test_safe_scoped_extract(self):
        out = self.isolate([("game/SR.exe", b"not executable"), ("game/SR.pak", b"test"),
                            ("game/setup.exe", b"never extracted"), ("README.txt", b"outside game root")])
        self.assertEqual({p.name for p in out.iterdir()}, {"SR.exe", "SR.pak"})

    def test_escape_wrong_digest_and_links(self):
        link = zipfile.ZipInfo("link")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o755) << 16
        for entries, digest in (([("SR.exe", b"m"), ("../out", b"bad")], None),
                                ([("SR.exe", b"m"), (link, b"../elsewhere")], None),
                                ([("SR.exe", b"m")], "0"*64)):
            with self.assertRaises(ValueError):
                self.isolate(entries, digest=digest)

    def test_exact_references_and_filtered_status(self):
        self.assertEqual(len(list(self.isolate([(path, b"synthetic") for path in h.REFS], ref=True).iterdir())), 4)
        with self.assertRaises(ValueError):
            self.isolate([("title.png", b"test")], ref=True)
        self.assertEqual(h.published_status(124), ("NOT_RUN", "unverified"))

    def test_report_must_match_exit_and_expose_only_allowed_cursor(self):
        p = Path(self.enterContext(tempfile.TemporaryDirectory())) / "report.json"
        scope = "sampled_opening_visual_checkpoints"

        def evaluate(rc, **row):
            p.write_text(json.dumps(row), encoding="ascii")
            return h.published_status(rc, p)

        p.write_text("Traceback and private path", encoding="ascii")
        self.assertEqual(h.published_status(1, p), ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(1, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE",
                                  first="rain.static", raw="private"), ("DIFF", "rain.static"))
        self.assertEqual(evaluate(1, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE",
                                  first="/private/frame.png"), ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(2, scope=scope, status="NOT_RUN",
                                  first="preroll.wait_missing"), ("NOT_RUN", "preroll.wait_missing"))
        self.assertEqual(evaluate(0, scope=scope, status="OBSERVED_VISUAL_PASS",
                                  checkpoints=h.EXPECTED_CHECKPOINTS, vm_wait="NOT_RUN",
                                  audio="NOT_RUN"), ("PASS", "first_visual_pause"))
        self.assertEqual(evaluate(0, scope=scope, status="OBSERVED_VISUAL_PASS",
                                  checkpoints=h.EXPECTED_CHECKPOINTS[1:]), ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(0, status="RECORDED_PRIVATE_VISUAL", side="port"),
                         ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(0, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE",
                                  first="rain.static"), ("NOT_RUN", "unverified"))
        p.write_bytes(b"x" * (h.REPORT_MAX + 1))
        self.assertEqual(h.published_status(1, p), ("NOT_RUN", "unverified"))


if __name__ == "__main__":
    unittest.main()
