"""Generated owner/source/cleanup controls; no protected assets or launch."""
from contextlib import nullcontext, redirect_stdout
import io
import os
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

import hosted_opening_port_first_edge as edge
import hosted_opening_port_seed as seed


class PortFirstProtectedTest(unittest.TestCase):
    def env(self):
        base="/synthetic/runner-temp"
        return {**seed.GITHUB_SCOPE,**seed.FIXED_OPTIONS,seed.KEY_NAME:"generated-not-real",
                "RUNNER_TEMP":base,"GODOT_BIN":f"{base}/yzk2godot-godot-4.7/{seed.GODOT_NAME}"}

    def test_exact_new_owner_manual_main_and_no_extra_scope(self):
        allowed=self.env()
        edge.verify_scope(allowed,[edge.MODE])
        for key in (*seed.GITHUB_SCOPE,*seed.FIXED_OPTIONS):
            with self.subTest(field=key),self.assertRaises(seed.Refused):
                edge.verify_scope(dict(allowed,**{key:"unknown"}),[edge.MODE])
        for key in ("SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID","URGAL_TEST_FIRST_PIPE_DIR",
                    "URGAL_TEST_FIRST_PIPE_NONCE","URGAL_TEST_FIRST_PIPE_CHALLENGE","URGAL_TEST_FIRST_PIPE_ROLE",
                    "DISPLAY","WAYLAND_DISPLAY","XAUTHORITY","URGAL_SR_DIR","WINEPREFIX","SR_OPENING_ACTOR_EFFECTS"):
            with self.subTest(extra=key),self.assertRaisesRegex(seed.Refused,"extra_scope_refused"):
                edge.verify_scope(dict(allowed,**{key:""}),[edge.MODE])
        for args in ([],[seed.MODE],[edge.MODE,"--game","unreviewed"]):
            with self.assertRaisesRegex(seed.Refused,"mode_refused"):
                edge.verify_scope(allowed,args)

    def test_failed_source_does_not_start_editor_or_graphical_child(self):
        with patch.object(Path,"resolve",autospec=True,side_effect=lambda p,**_:p),\
             patch.object(Path,"is_dir",return_value=True),patch.object(Path,"is_file",return_value=True),\
             patch.object(os,"access",return_value=True),patch.object(os,"umask"),\
             patch.object(edge.tempfile,"TemporaryDirectory",return_value=nullcontext("/synthetic/private")),\
             patch.object(seed,"prepare",side_effect=seed.Refused("cache_unverified")),\
             patch.object(edge,"run_owned") as runtime:
            with self.assertRaisesRegex(seed.Refused,"cache_unverified"):
                edge.run(self.env(),[edge.MODE])
            runtime.assert_not_called()

    def test_private_disposal_failure_cannot_export_a_report(self):
        holding=Mock()
        holding.__enter__=Mock(return_value="/synthetic/private")
        holding.__exit__=Mock(side_effect=OSError("private location must never print"))
        with patch.object(Path,"resolve",autospec=True,side_effect=lambda p,**_:p),\
             patch.object(Path,"is_dir",return_value=True),patch.object(Path,"is_file",return_value=True),\
             patch.object(os,"access",return_value=True),patch.object(os,"umask"),\
             patch.object(edge.tempfile,"TemporaryDirectory",return_value=holding),\
             patch.object(seed,"prepare",return_value=Path("/synthetic/private/game")),\
             patch.object(edge,"run_owned",return_value="one_edge_observed"):
            with self.assertRaises(OSError):
                edge.run(self.env(),[edge.MODE])
        with patch.object(edge,"run",side_effect=OSError("never print this private path")),redirect_stdout(io.StringIO()) as out:
            self.assertEqual(edge.main(),2)
        self.assertIn("PRESEED=NOT_RUN POST_SEED_GRAPHICAL=NOT_RUN",out.getvalue())
        self.assertNotIn("private path",out.getvalue())

    def test_owned_worker_requires_fixed_success_and_independent_drain(self):
        for boot,reply,drains,expected in (
            (0,edge.SUCCESS,["confirmed","confirmed"],"one_edge_observed"),
            (0,edge.SUCCESS,["confirmed","children_still_live"],"owned_children_unverified"),
            (0,seed.SUCCESS,["confirmed","confirmed"],"first_edge_unverified"),
            (0,edge.SUCCESS+b"duplicate",["confirmed","confirmed"],"first_edge_unverified"),
            (1,edge.SUCCESS,["confirmed"],"editor_bootstrap_unverified"),
            (0,edge.SUCCESS,["children_still_live"],"owned_children_unverified"),
        ):
            with self.subTest(boot=boot,drains=drains,expected=expected):
                obs=Mock()
                report=io.BytesIO()
                guard={"PATH":"/usr/bin:/bin"}

                def child(observed,argv,env,seconds,**kw):
                    self.assertIs(observed,obs)
                    self.assertIs(env,guard)
                    if not kw:
                        self.assertIn("--editor",argv)
                        self.assertNotIn("/synthetic/private/game",argv)
                        return boot
                    self.assertIn(str(edge.FIXTURE),argv)
                    self.assertEqual(argv[-4:],["--game","/synthetic/private/game","--xvfb","/usr/bin/Xvfb"])
                    self.assertIs(kw["stdout"],report)
                    report.write(reply)
                    return 0

                with patch.object(edge,"matrix_has_no_children",return_value=True),\
                     patch.object(edge,"matrix_drain_adopted_children",side_effect=drains),\
                     patch.object(edge,"private_child",side_effect=child) as proc,\
                     patch.object(seed,"private_env",return_value=guard),\
                     patch.object(seed,"handle_cancel",return_value=nullcontext()),\
                     patch.object(edge.tempfile,"TemporaryFile",return_value=report):
                    result=edge.run_owned(Path("/synthetic/private"),Path("/synthetic/private/game"),
                                          Path("/synthetic/godot"),obs)
                self.assertEqual(result,expected)
                self.assertEqual(proc.call_count,len(drains))

    def test_old_seed_and_extra_text_are_not_first_edge_and_proper_marker_requires_success(self):
        for rc,raw in ((False,edge.SUCCESS),(1,edge.SUCCESS),(2,edge.SUCCESS),(0,seed.SUCCESS),
                       (0,edge.SUCCESS*2),(2,b"PORT_A01_FIRST_LIVE=NOT_RUN stage=unlisted_detail\n"),
                       (0,edge.SUCCESS.replace(b"MODELED",b"GRAPHICAL"))):
            self.assertEqual(edge.verified_result(rc,raw),"first_edge_unverified")
        with patch.object(edge,"run",return_value="one_edge_observed"),redirect_stdout(io.StringIO()) as out:
            self.assertEqual(edge.main(),0)
        self.assertIn("PRESEED=MODELED POST_SEED_GRAPHICAL=OBSERVED ORIGINAL_PAIR=NOT_RUN",out.getvalue())


if __name__=="__main__":
    unittest.main()
