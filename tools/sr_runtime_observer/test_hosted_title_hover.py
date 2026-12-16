from contextlib import contextmanager
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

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

    def test_runner_socket_uses_byte_length_and_refuses_truncation(self):
        runner = Path("/home/runner/work/_temp/urgal-opening-abcdefgh")
        old = runner / "hover-original-enabled_hover" / "title-audio-original"
        short = runner / "title-audio-original"
        self.assertGreater(len(os.fsencode(old/"pulse"/"native")), 107)
        self.assertLessEqual(len(os.fsencode(opening.pulse_socket_path(short))), 107)
        with self.assertRaisesRegex(ValueError, "Pulse socket path"):
            opening.pulse_socket_path(old)
        with self.assertRaisesRegex(ValueError, "Pulse socket path"):
            opening.pulse_socket_path(Path("/") / ("é"*47))
        with self.assertRaisesRegex(ValueError, "Pulse socket path"):
            opening.pulse_socket_path(Path("not-absolute"))

    def test_pactl_cannot_substitute_for_the_owned_socket_path(self):
        directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        obs, daemon = Mock(), Mock()
        obs.leader_running.return_value = False
        with (patch.dict(os.environ, {}, clear=True),
              patch.object(opening.subprocess,"Popen",return_value=daemon),
              patch.object(opening,"owned_pulse_socket",return_value=None)):
            with self.assertRaisesRegex(RuntimeError,"owned Pulse socket unavailable"):
                with opening.native_null_sink(obs,directory):
                    self.fail("missing Unix socket cannot authorize a role")
        obs.command.assert_not_called()
        obs.terminate.assert_called_once_with(daemon)

    def test_independent_hover_arms_reuse_only_the_short_namespace(self):
        directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        seen=[]
        @contextmanager
        def owned(_obs,root,name,role,*_args,**kw):
            self.assertEqual(root, directory)
            self.assertEqual(name, "title-audio-"+role)
            self.assertTrue(kw["title_audio"])
            self.assertEqual(kw["virtual"], role=="original")
            sandbox = root / name
            sandbox.mkdir(mode=0o700)  # Same name is legal only after a complete previous teardown.
            seen.append(role)
            yield Mock(pid=55), 42
        obs,restore = Mock(),Mock()
        out=io.BytesIO()
        with (patch.dict(os.environ,{"DISPLAY":":123"},clear=True),
              patch.object(hover,"read_image"),patch.object(hover,"PortHover"),
              patch.object(hover,"VirtualOpeningWindow"),patch.object(hover,"OwnedOpeningWindow"),
              patch.object(hover,"observe_title"),patch.object(hover,"ready_neutral"),patch.object(hover,"set_disposable"),
              patch.object(hover,"sample",return_value=QUIET) as probe):
            self.assertEqual(hover.diagnose(owned,restore,Mock(return_value=0),obs,Mock(),
                directory,"fixture-godot",directory/"game",{},out,directory/"monitor","a"*64),2)
        self.assertEqual(seen,["original"]*3+["port"]*3)
        self.assertEqual(restore.call_count,6)
        self.assertEqual([call.kwargs.get("pcm_dir") for call in probe.call_args_list],
                         [directory / ("title-audio-" + role) / "tmp" for role in seen])
        self.assertFalse(any((directory/("title-audio-"+r)).exists() for r in seen))
