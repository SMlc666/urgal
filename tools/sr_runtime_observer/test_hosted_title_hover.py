import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import hosted_opening as opening
import hosted_title_hover as hover
from opening_hover_sound import BURST, QUIET


class TitleHoverHosted(unittest.TestCase):
    def test_cache_miss_does_not_download_launch_or_save(self):
        import opening_zip_cache as cache
        folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        for name in ("godot","urgal-gdown/bin/python","urgal-opening-audio-monitor"):
            executable = folder/name
            executable.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
            executable.touch(mode=0o700)
        env = {"RUNNER_TEMP":str(folder),"GODOT_BIN":str(folder/"godot"),
               "SR_OPENING_DRIVE_FILE_ID":"A"*24,opening.CACHE_ONLY_NAME:"1",opening.NOSYNC_NAME:"1"}
        with patch.dict(opening.os.environ,env,clear=True), \
                patch.object(opening.sys,"argv",["hosted_opening.py",opening.TITLE_HOVER_MODE]), \
                patch.object(opening,"pins",return_value={"reference_mode":"native-calibration","original_zip_sha256":"1"*64}), \
                patch.object(cache.OriginalCache,"restore",return_value=False) as restore, \
                patch.object(cache.OriginalCache,"seal") as seal, \
                patch.object(opening,"fetch") as fetch, patch.object(opening.subprocess,"run") as run, \
                patch("sys.stdout",io.StringIO()) as out:
            self.assertEqual(opening.main(),2)
            restore.assert_called_once()
            for item in (fetch,run,seal):
                item.assert_not_called()
            self.assertEqual(out.getvalue(),"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified\n")

    def test_no_success_from_unverified_controls_or_unsanitized_receipt(self):
        area = Path(self.enterContext(tempfile.TemporaryDirectory()))
        report = area/"report"
        role = {"enabled_hover":BURST,"enabled_idle":QUIET,"muted_hover":QUIET}
        good = {"status":"BOTH_HOVER_BURSTS_OBSERVED","original":role,"port":role}
        for row, accepted in ((good,good),
                              ({**good,"secret":"never export"},None),
                              ({**good,"port":{**role,"enabled_idle":BURST}},None),
                              ({"status":"NOT_RUN","role":"port","arm":"enabled_hover",
                                "stage":"capture"},{"status":"NOT_RUN","role":"port","arm":"enabled_hover",
                                                     "stage":"capture"})):
            report.write_text(json.dumps(row))
            self.assertEqual(hover.published(2,report,opening.read_report),accepted)
            self.assertIsNone(hover.published(0,report,opening.read_report))

    def test_public_failure_uses_only_pinned_enum_even_for_recorder_holes(self):
        directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        report = directory/"report"
        base = dict(status="NOT_RUN", role="original", arm="enabled_hover")
        for stage, accepted in (("monitor_hole",True), ("hover_poll_gap",True),
                                ("unknown private content",False), ("monitor_52",False)):
            row = dict(base, stage=stage)
            report.write_text(json.dumps(row))
            self.assertEqual(hover.published(2,report,opening.read_report), row if accepted else None)
        report.write_text(json.dumps(dict(base, stage="monitor_hole", returncode=9)))
        self.assertIsNone(hover.published(2,report,opening.read_report))
