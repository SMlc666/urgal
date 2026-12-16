import os
import shutil
from pathlib import Path
import subprocess
import re
import stat
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

import hosted_hover_session as session


class HoverSession(unittest.TestCase):
    def test_lead_check_does_not_move_the_recorders_shared_file_offset(self):
        with tempfile.TemporaryFile() as raw:
            raw.write(bytes(session.MIN_LEAD))
            end = os.lseek(raw.fileno(), 0, os.SEEK_CUR)
            session.untouched_lead(raw.fileno(), session.MIN_LEAD)
            self.assertEqual(os.lseek(raw.fileno(), 0, os.SEEK_CUR), end)
            os.pwrite(raw.fileno(), b"\x80\x00", 80)
            with self.assertRaisesRegex(session.Refused, "hover_lead_not_quiet"):
                session.untouched_lead(raw.fileno(), session.MIN_LEAD)

    def test_only_one_hover_and_visible_edge_afterwards(self):
        m = Mock()
        states = iter([session.BEFORE,session.BEFORE,session.AFTER,session.AFTER,session.AFTER])
        gate = session.TitleEdge(lambda:next(states), m, True)
        gate.observe()
        gate.trigger_once()
        gate.observe()
        gate.observe()
        gate.finish()
        m.assert_called_once()
        with self.assertRaisesRegex(session.Refused, "hover_repeated_edge"):
            gate.trigger_once()

    def test_idle_control_never_moves_and_stale_hover_is_not_valid(self):
        m = Mock()
        quiet = session.TitleEdge(lambda:session.BEFORE,m,False)
        quiet.trigger_once()
        quiet.observe()
        quiet.finish()
        m.assert_not_called()
        bad = session.TitleEdge(lambda:session.BEFORE,m,True)
        with patch.object(session.time,"monotonic",side_effect=[1.0,1.41]):
            bad.trigger_once()
            with self.assertRaisesRegex(session.Refused,"hover_visual_edge_unverified"):
                bad.observe()

    def test_early_recorder_exit_is_scoped_and_never_scored_as_quiet(self):
        obs = Mock()
        obs.owned_anchor.return_value = False
        faulty = SimpleNamespace(returncode=None)
        def finish(proc):
            self.assertIs(proc, faulty)
            proc.returncode = 9  # positive-length NULL packet
        obs.terminate.side_effect = finish
        fixture = Mock()
        fixture.pactl.return_value = []
        fixture.launch.return_value = faulty
        node = SimpleNamespace(st_mode=stat.S_IFSOCK, st_uid=os.getuid())
        with (patch.dict(os.environ, {"PULSE_SERVER": "unix:/fake/private"}, clear=True),
              patch.object(Path,"stat",return_value=node),
              patch.object(session,"graph",return_value=(2,3)),
              patch.object(session,"ready_producer"), patch.object(session,"classify") as score):
            edge = Mock()
            with patch.object(session, "private_pcm", side_effect=lambda _path: tempfile.TemporaryFile()):
                with self.assertRaises(session.Refused) as failure:
                    session.sample(obs, fixture, "/monitor", edge, Mock(), pcm_dir=Path("/test"))
            self.assertEqual(failure.exception.stage, "monitor_hole")
            score.assert_not_called()
            edge.trigger_once.assert_not_called()
            obs.terminate.assert_called_once_with(faulty)

    def test_next_fresh_role_does_not_use_the_cached_deleted_tempdir(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        # CPython caches the first candidate, even if os.environ changes.
        # Model the three original arms followed by the first port arm.
        old = root / "title-audio-original" / "tmp"
        new = root / "title-audio-port" / "tmp"
        with patch.object(tempfile, "tempdir", None):
            for i in range(3):
                old.mkdir(parents=True, mode=0o700)
                with patch.dict(os.environ, {"TMPDIR": str(old)}):
                    self.assertEqual(tempfile.gettempdir(), str(old))
                    with session.private_pcm(old) as pcm:
                        pcm.write(bytes(3))
                    self.assertEqual(list(old.iterdir()), [])
                shutil.rmtree(old.parent)
            new.mkdir(parents=True, mode=0o700)
            with patch.dict(os.environ, {"TMPDIR": str(new)}):
                self.assertEqual(tempfile.gettempdir(), str(old))
                with self.assertRaises(FileNotFoundError):
                    with tempfile.TemporaryFile():
                        pass
                with session.private_pcm(new) as pcm:
                    pcm.write(b"generated")
                    self.assertEqual(os.fstat(pcm.fileno()).st_uid, os.getuid())
                self.assertEqual(list(new.iterdir()), [])

    def test_refuses_symlink_shared_and_relative_capture_dirs(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        other = root / "other"
        other.mkdir()
        other.chmod(0o755)
        linked = root / "linked"
        linked.symlink_to(root, target_is_directory=True)
        for bad in (Path("."), other, linked, root / "absent"):
            with self.subTest(path=bad), self.assertRaises(session.Refused) as failure:
                with session.private_pcm(bad):
                    self.fail("unowned capture storage should not be opened")
            self.assertEqual(failure.exception.stage, "hover_pcm_storage_failed")

    def test_ordinal_mapping_agrees_with_the_actual_monitor(self):
        c = Path(__file__).parents[1]/"hosted_audio_fixture"/"monitor.c"
        m = re.search(r"enum result\s*\{([^}]+)\}", c.read_text())
        self.assertIsNotNone(m)
        names = [name.strip().lower() for name in m[1].split(",")]
        self.assertEqual(names[0], "ok")
        for i, name in enumerate(names[1:], start=1):
            self.assertEqual(session.monitor_failure(i), "monitor_"+name)
        for strange in (0, -11, 51, None, False, "9"):
            self.assertEqual(session.monitor_failure(strange), "monitor_exited")

    def test_adapter_failures_cannot_fall_back_to_false_quiet(self):
        fixture = Mock()
        fixture.pactl.side_effect = subprocess.TimeoutExpired(["private", "args"], 1)
        for field, expected in (("source", "hover_source_query_failed"),
                                ("sink", "hover_producer_query_failed")):
            with self.assertRaises(session.Refused) as failure:
                session.stream_rows(fixture, field)
            self.assertEqual(failure.exception.stage, expected)
        edge = session.TitleEdge(lambda:session.BEFORE, Mock(side_effect=ValueError("private")), True)
        with self.assertRaises(session.Refused) as failure:
            edge.trigger_once()
        self.assertEqual(failure.exception.stage, "hover_move_failed")
        with self.assertRaises(session.Refused) as failure:
            with session.fixed_boundary("hover_pcm_storage_failed"):
                raise session.Refused("monitor_hole")
        self.assertEqual(failure.exception.stage, "monitor_hole")
