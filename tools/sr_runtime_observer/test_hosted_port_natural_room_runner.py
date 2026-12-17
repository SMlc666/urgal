"""Asset-free #160 reproduction: real worker scope, scrub, and bounded report."""
import contextlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening as runner
import hosted_port_natural_pc134 as room


class RunnerTests(unittest.TestCase):
    def test_actual_inner_and_owned_calibration_scrub_keep_admitted_room_once(self):
        run=Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        godot="/pinned/godot"
        order=[]
        @contextlib.contextmanager
        def display(_sandbox,depth):
            self.assertEqual(depth,16)
            self.assertFalse(room.authorized_worker(os.environ))
            self.assertFalse(set(room.seed.GITHUB_SCOPE).intersection(os.environ))
            os.environ.update(DISPLAY=":9",XAUTHORITY="/private/cookie")
            yield
        def restore(*_args,**kwargs):
            self.assertEqual(kwargs,{"nosync":True})
            order.append("restore")
        def take(_h,_obs,got_run,got_godot,game,common,report,*,to_room,actor):
            self.assertEqual((got_run,got_godot,game,to_room),(run,godot,run/"game",True))
            self.assertIs(actor,True)
            # This exact check refused before the patch; the room code must
            # accept prior scoped authorization, not rehydrate this env.
            self.assertFalse(room.authorized_worker(os.environ))
            self.assertFalse(set(room.seed.GITHUB_SCOPE).intersection(common))
            order.append("admitted-after-calibration")
            report.write(json.dumps(room.actor_result("pc790_unverified",["pc134"])).encode())
            return 2
        obs=SimpleNamespace(enable_subreaper=Mock(),STOP=SimpleNamespace(checkpoint=Mock()),
                            isolated_display=display,terminate=Mock())
        env={**room.seed.GITHUB_SCOPE,runner.MATCHED_NOSYNC_WORKER:"1",
             runner.PORT_NATURAL_PC134_WORKER:"room","SR_OPENING_REAL_VIRTUAL":"1"}
        with (patch.dict(os.environ,env,clear=True),patch.dict(sys.modules,observe=obs),patch.object(sys,"path",sys.path[:]),
              patch.object(runner,"pins",return_value={"reference_mode":"native-calibration","original_zip_sha256":"pinned"}),
              patch.object(runner,"private_child",return_value=0),patch.object(runner,"check_game"),
              patch.object(runner,"native_null_sink",side_effect=lambda *_:contextlib.nullcontext()),
              patch.object(runner,"subprocess",SimpleNamespace(Popen=Mock(return_value=SimpleNamespace(pid=702)),
                  DEVNULL=-3,SubprocessError=room.SubprocessError)),
              patch.object(runner,"role_window",return_value="315"),patch("wine_virtual_desktop.configure"),
              patch("opening_first_route.VirtualOpeningWindow"),
              patch("native_opening_calibration.calibrate",side_effect=lambda *_:order.append("calibrate")),
              patch.object(runner,"restore_game",side_effect=restore),patch.object(room,"_capture",side_effect=take)):
            self.assertEqual(runner.inner(run,godot),2)
        self.assertEqual(order,["calibrate","restore","admitted-after-calibration"])
        self.assertEqual(json.loads((run/"report.json").read_bytes())["stage"],"pc790_unverified")
        obs.terminate.assert_called_once()

    def test_no_admission_or_scrubbed_input_rejected_before_role(self):
        run=Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        opts=dict(atlas=run/"atlas",original_digest="pinned",matched_nosync=True,virtual=True,
                  port_natural_pc134=True,port_natural_room=True)
        with patch.object(runner,"owned_role") as owned:
            with self.assertRaisesRegex(ValueError,"wrong natural port room admission"):
                runner.capture_roles(None,run,"godot",run/"game",{},io.BytesIO(),**opts)
            incompatible=room.admit_room(room.seed.GITHUB_SCOPE,run,"other_godot")
            with self.assertRaisesRegex(ValueError,"wrong natural port room admission"):
                runner.capture_roles(None,run,"godot",run/"game",{},io.BytesIO(),**opts,
                                     room_admission=incompatible)
            owned.assert_not_called()

    def test_private_room_report_requires_real_exit_and_exact_bounded_receipt(self):
        path=Path(self.enterContext(tempfile.TemporaryDirectory()))/"report.json"
        def parse(rc=2):
            return room.room_worker_result(rc,path,runner.read_report,limit=runner.REPORT_MAX)
        def put(data):
            path.write_bytes(data)
            path.chmod(0o600)
        success=room.result(room.ROOM_OBSERVED,room=True)
        self.assertEqual(parse()["stage"],"room_worker_report_missing")
        for state,data in (
            ("room_worker_report_missing",b""),
            ("room_worker_report_invalid",b'{"bad":"secret-text"}'),
            ("room_worker_report_invalid",b'{"stage":"bogus","stage":"pc790_observed"}'),
            ("room_worker_report_invalid",b"x"*(runner.REPORT_MAX+1)),
            ("room_editor_unverified",b'{"status":"NOT_RUN","first":"driver_startup"}'),
            ("room_calibration_unverified",b'{"status":"NOT_RUN","first":"native_wait_invalid","opening_phase":"CALIBRATION"}'),
            ("room_restore_unverified",b'{"status":"NOT_RUN","first":"opening_stage_failed","opening_phase":"RESTORE_AFTER_CALIBRATION"}'),
            ("room_restore_unverified",b'{"status":"NOT_RUN","first":"source_diagnostic_nosync_ini_unverified","opening_phase":"RESTORE_AFTER_CALIBRATION"}'),
            ("room_worker_report_invalid",b'{"status":"NOT_RUN","first":"secret-text","opening_phase":"CALIBRATION"}'),
            ("room_worker_report_invalid",json.dumps(room.result(room.OBSERVED)).encode()),
            ("room_worker_report_invalid",json.dumps(room.result("room_worker_timeout",room=True)).encode()),
            ("room_prefix_unverified",json.dumps(room.result("room_prefix_unverified",room=True)).encode()),
            ("pc790_observed",json.dumps(success).encode()),
        ):
            with self.subTest(state=state):
                put(data)
                row=parse()
                self.assertEqual(row["stage"],state)
                self.assertEqual(row["status"],"OBSERVED" if state==room.ROOM_OBSERVED else "NOT_RUN")
                self.assertNotIn("secret-text",json.dumps(row))
        for rc in (False,True,0,1,-9,137,124):
            expected="room_worker_timeout" if rc==124 else "room_worker_untrusted_exit"
            self.assertEqual(parse(rc),room.result(expected,room=True))
        path.chmod(0o644)
        self.assertEqual(parse()["stage"],"room_worker_report_invalid")
        path.unlink()
        path.symlink_to("unverified")
        self.assertEqual(parse()["stage"],"room_worker_report_unavailable")


    def test_actor_public_receipt_cannot_infer_endpoint_from_room_or_relabel_order(self):
        path=Path(self.enterContext(tempfile.TemporaryDirectory()))/"report.json"
        good=room.actor_result(room.ACTOR_OBSERVED,room.ACTOR_LANDMARKS)
        partial=room.actor_result("actor_env_unverified",["pc134","pc790","pc956"])
        cases=[
            (good,room.ACTOR_OBSERVED),
            (partial,"actor_env_unverified"),
            (room.result(room.ROOM_OBSERVED,room=True),"room_worker_report_invalid"),
            ({**good,"start_pairs":True},"room_worker_report_invalid"),
            ({**good,"terminal_input":"click"},"room_worker_report_invalid"),
            ({**good,"landmarks":["pc134","pc790"]},"room_worker_report_invalid"),
            ({**good,"landmarks":list(reversed(room.ACTOR_LANDMARKS))},"room_worker_report_invalid"),
            ({**good,"landmarks":["pc134"]*5},"room_worker_report_invalid"),
            ({**partial,"landmarks":partial["landmarks"]+["pc1162"]},"room_worker_report_invalid"),
            ({**partial,"landmarks":[],"raw":"secret-text"},"room_worker_report_invalid"),
            (room.actor_result("owned_teardown_unverified"),"owned_teardown_unverified"),
            ({"status":"NOT_RUN","first":"driver_startup"},"room_editor_unverified"),
        ]
        for row,stage in cases:
            with self.subTest(stage=stage,row=row):
                path.write_text(json.dumps(row))
                path.chmod(0o600)
                reported=room.room_worker_result(2,path,runner.read_report,limit=runner.REPORT_MAX,actor=True)
                self.assertEqual(reported["stage"],stage)
                self.assertEqual(reported["profile"],room.ACTOR_PROFILE)
                self.assertNotIn("secret-text",json.dumps(reported))
        self.assertEqual(room.room_worker_result(124,path,runner.read_report,limit=runner.REPORT_MAX,actor=True),
                         room.actor_result("room_worker_timeout"))
