import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_opening as opening
import hosted_title_mix as title


class TitleMixHosted(unittest.TestCase):
    def test_graph_requires_unattenuated_input_and_output(self):
        f = Mock()
        levels = {"front-left":{"value":65536}, "front-right":{"value":65536}}
        sink, source = {"mute":False, "volume":levels}, {"mute":False, "volume":levels}
        f.topology.return_value = (7, 9)
        f.pactl.side_effect = lambda kind: {"sinks":[sink], "sources":[source]}[kind]
        self.assertEqual(title.graph(f), (7, 9))
        for data, field, bad in ((source, "mute", True), (sink, "volume", {}),
                                  (source, "volume", {"front-left":{"value":65535}})):
            with patch.dict(data, {field:bad}), self.assertRaises(title.Refused):
                title.graph(f)

    def test_worker_role_refuses_unverified_pulse_producer(self):
        obs, fixture, owner = Mock(), Mock(), Mock(pid=1234)
        row = {"corked": False, "properties": {"application.process.id": "4567"}}
        fixture.one.return_value = row
        fixture.stream_on.return_value = 37
        with patch.object(title.os, "getsid", return_value=1234) as sid, \
                patch.object(title.os, "getpgid", return_value=1234) as gid, \
                patch.object(title.Path, "stat", return_value=Mock(st_uid=os.getuid())) as stat:
            args = obs, fixture, [row], "sink", 9, owner
            self.assertEqual(title.stream_token(*args), (37, 4567))
            for attribute, invalid in ((sid, 567), (gid, 567), (stat, Mock(st_uid=os.getuid()+1))):
                with self.subTest(attribute=attribute):
                    value = attribute.return_value
                    attribute.return_value = invalid
                    with self.assertRaises(title.Refused):
                        title.stream_token(*args)
                    attribute.return_value = value
            for invalid in (None, {}, {"application.process.id": "0"}, {"application.process.id": 1234}):
                row["properties"] = invalid
                with self.assertRaises(title.Refused):
                    title.stream_token(*args)

    def test_publisher_does_not_promote_dual_silence_or_arbitrary_metadata(self):
        dir_ = Path(self.enterContext(tempfile.TemporaryDirectory()))
        file = dir_/"report"
        good = {"status":"BOTH_SIGNAL", "original":"SIGNAL", "port":"SIGNAL"}
        for rc, row, expected in (
            (2, good, good), (0, good, None),
            (2, {**good, "status":"PASS"}, None),
            (2, {**good, "bytes":[1,2,3]}, None),
            (2, {**good, "original":"QUIET", "port":"QUIET"}, None),
            (2, {"status":"NOT_RUN", "side":"port", "stage":"stream"},
                {"status":"NOT_RUN", "side":"port", "stage":"stream"}),
            (2, {"status":"NOT_RUN", "side":"x", "stage":"stream"}, None),
        ):
            file.write_text(json.dumps(row))
            self.assertEqual(title.published(rc, file, opening.read_report), expected)

    def test_live_mode_requires_both_flags_before_any_provisioning(self):
        for cache, nosync in (("0", "0"), ("1", "0"), ("0", "1")):
            with self.subTest(cache=cache, nosync=nosync), \
                    patch.dict(opening.os.environ, {opening.CACHE_ONLY_NAME:cache, opening.NOSYNC_NAME:nosync},
                               clear=True), \
                    patch.object(opening.sys, "argv", ["hosted_opening.py", opening.TITLE_MIX_MODE]), \
                    patch.object(opening, "pins") as pins, patch.object(opening, "fetch") as fetch, \
                    patch("sys.stdout", io.StringIO()) as result:
                self.assertEqual(opening.main(), 2)
                pins.assert_not_called()
                fetch.assert_not_called()
                self.assertEqual(result.getvalue(), "ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid\n")

    def test_cache_miss_cannot_download_launch_or_seal_title_mix(self):
        import opening_zip_cache as cache
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        for executable in ("godot", "urgal-gdown/bin/python", "urgal-opening-audio-monitor"):
            path = root/executable
            path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            path.touch(mode=0o700)
        env = {"RUNNER_TEMP":str(root), "GODOT_BIN":str(root/"godot"),
               "SR_OPENING_DRIVE_FILE_ID":"A"*24, opening.CACHE_ONLY_NAME:"1", opening.NOSYNC_NAME:"1"}
        with patch.dict(opening.os.environ, env, clear=True), \
                patch.object(opening.sys, "argv", ["hosted_opening.py", opening.TITLE_MIX_MODE]), \
                patch.object(opening, "pins", return_value={"reference_mode":"native-calibration",
                                                             "original_zip_sha256":"7"*64}), \
                patch.object(cache.OriginalCache, "restore", return_value=False) as restore, \
                patch.object(cache.OriginalCache, "seal") as seal, patch.object(opening, "fetch") as fetch, \
                patch.object(opening.subprocess, "run") as launch, patch("sys.stdout", io.StringIO()) as result:
            self.assertEqual(opening.main(), 2)
            restore.assert_called_once()
            fetch.assert_not_called()
            launch.assert_not_called()
            seal.assert_not_called()
            self.assertEqual(result.getvalue(), "ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified\n")
