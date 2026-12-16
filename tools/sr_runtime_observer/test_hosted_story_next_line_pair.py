"""Mocked public/worker entry, reports, and role lifetimes; no Wine, X or real input."""
from contextlib import contextmanager, nullcontext, redirect_stdout
import io
import json
import os
from pathlib import Path
import stat
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening as h
import hosted_story_next_line_pair as tail
import native_opening_calibration as cal
import opening_a01_actor_tail_bridge as bridge
import opening_a01_first_actor as actor
import opening_first_route as route
import opening_port_actor_route as port_route
from opening_escape_stable import Unobserved
from test_hosted_story_actor_pair import roles
from hosted_story_actor_motion import NOT_RUN
from opening_actor_effects import EFFECTS


BASE = Path("/__generated_authenticated_next_line__")
GAME = BASE/"game"


class TestStoryNextLinePair(unittest.TestCase):
    def test_hosted_pair_recovers_two_owned_post_teardown_results(self):
        for fault in ("none","role_termination","restore","bridge","passive","competing","duplicate"):
            with self.subTest(fault=fault):
                self.exercise_pair(fault)

    def exercise_pair(self,fault):
        report,launches,act_calls,restores = io.BytesIO(),[],[],[]
        scope = object()
        normal = roles(scope)
        for role in tail.ROLES:
            normal[role].route["effects"].update(status="OBSERVED",effects=dict.fromkeys(EFFECTS,"OBSERVED"))
        pids = {"calibration":12,"original":13,"port":14}
        closed_roles = []

        @contextmanager
        def owned(_obs,_run,name,role,*_,**options):
            launches.append((name,role,options))
            yield Mock(pid=pids[name],poll=Mock(return_value=None)),str(pids[name]+80)
            if fault == "role_termination" and name == "original":
                raise OSError("unverified original teardown/private detail")
            closed_roles.append(name)

        def restore(*args,**options):
            self.assertEqual(args,(BASE,GAME,"pinned"))
            self.assertEqual(options,{"nosync":True})
            restores.append(1)
            if len(restores) == 2 and fault == "restore":
                raise ValueError("private ZIP failure")

        def drive(role,process,xid,attempt):
            self.assertNotIn(role,closed_roles)
            self.assertIs(attempt.process,process)
            self.assertEqual(attempt.xid,int(xid))
            if role == "original" and fault == "passive":
                return {**normal[role].route,"effects":NOT_RUN.copy()}
            closed = bridge.PassiveClose(SimpleNamespace(role=role,xid=int(xid),expected_pid=process.pid),
                                          object(),None,0,None)
            attempt(closed,lambda:None,lambda:None)
            if role == "original" and fault == "duplicate":
                with self.assertRaisesRegex(Unobserved,"tail_repeat_approval"):
                    attempt(closed,lambda:None,lambda:None)
            return normal[role].route

        def original(_obs,_run,_game,process,xid,*,effects,tail):
            self.assertIs(effects,True)
            return drive("original",process,xid,tail)

        def port(_obs,_run,process,xid,*,nonce,passive,tail):
            self.assertRegex(nonce,r"^[0-9a-f]{32}$")
            self.assertTrue(callable(passive))
            return drive("port",process,xid,tail)

        def observed(closed,*_):
            role = closed.window.role
            act_calls.append(role)
            if fault == "bridge" and role == "original":
                raise Unobserved("tail_capture_cover")
            if fault == "competing" and role == "original":
                raise Unobserved("tail_input_audit")
            return tail.found(role)

        with (patch.dict(os.environ,{"DISPLAY":":7"},clear=True),
              patch.object(h,"owned_role",owned), patch.object(h,"private_child",return_value=0),
              patch.object(h,"role_receipt",return_value=0),patch.object(h,"restore_game",restore),
              patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(21,22))),
              patch.object(cal,"calibrate"),patch.object(cal,"owned_wait",return_value=nullcontext(Mock())),
              patch.object(actor,"capture",original),patch.object(port_route,"capture_port",port),
              patch.object(Path,"unlink"),patch.object(bridge,"original",observed),patch.object(bridge,"port",observed)):
            self.assertEqual(h.capture_roles(Mock(),BASE,"godot",GAME,{},report,atlas=BASE/"atlas",
                             original_digest="pinned",virtual=True,matched_nosync=True,
                             story_prefix=True,story_actor_pair=True,story_actor_tail=True),2)
        row = json.loads(report.getvalue())
        self.assertEqual(row["profile"],tail.PROFILE)
        self.assertEqual(row["coverage_credit"],"NONE")
        self.assertEqual(launches[:2],[("calibration","original",{"virtual":True}),
                                     ("original","original",{"virtual":True})])
        if fault not in ("restore","role_termination"):
            self.assertEqual([a[:2] for a in launches[2:]],[("port","port")])
            self.assertIs(launches[-1][2]["port_actor_tail_state"],True)
            self.assertEqual(row["port"],tail.found("port"))
            self.assertEqual(closed_roles,["calibration","original","port"])
        else:
            self.assertEqual(act_calls,["original"])
            self.assertEqual(len(launches),2)
        outcome = {"none":"OBSERVED_BOTH","restore":"PARTIAL","role_termination":"NOT_RUN"}.get(fault,"PARTIAL")
        self.assertEqual(row["status"],outcome)
        if fault in ("none","restore"):
            self.assertEqual(row["original"],tail.found("original"))
        else:
            self.assertEqual(row["original"]["reason"],{
                "role_termination":"role_teardown_unverified","bridge":"tail_capture_cover",
                "passive":"passive_unqualified","competing":"tail_input_audit",
                "duplicate":"tail_repeat_approval",
            }[fault])
        self.assertEqual(act_calls.count("original"),int(fault != "passive"))
        self.assertEqual(act_calls.count("port"),int(fault not in ("restore","role_termination")))
        self.assertNotIn("effects",row)
        self.assertNotIn("private",report.getvalue().decode())

    def test_worker_slot16_rejects_mixed_modes_and_unpinned_archive_before_children(self):
        env={h.STORY_PREFIX_WORKER:"16",h.MATCHED_NOSYNC_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"}
        pins={"reference_mode":"native-calibration","original_zip_sha256":"pin"}
        for bad in ({h.STORY_PREFIX_WORKER:"17"},{h.MATCHED_NOSYNC_WORKER:"0"},
                    {h.ACTOR_EFFECTS_WORKER:"1"},{h.ENV12_ARM_WORKER:"no-click"},
                    {h.PORT_ACTOR_TAIL_STATE:"1"},{"SR_OPENING_DRIVE_FILE_ID":"nonempty"},
                    {"PULSE_SERVER":"not-empty"}):
            with (patch.dict(os.environ,env|bad,clear=True),patch.object(h,"pins",return_value=pins),
                  patch.object(h,"prepare_actor_pair_game") as prep,patch.object(h,"private_child") as child,
                  self.assertRaises(ValueError)):
                h.inner(BASE,"godot")
            prep.assert_not_called()
            child.assert_not_called()
        with (patch.dict(os.environ,env,clear=True),patch.object(h,"pins",return_value=pins),
              patch.object(Path,"stat",return_value=Mock(st_mode=stat.S_IFDIR|0o700,st_uid=os.geteuid())),
              patch.object(Path,"exists",return_value=False),patch.object(Path,"is_symlink",return_value=False),
              patch.object(h,"unpack",side_effect=h.SourceFailure(h.SourceStage.PIN_MISMATCH)) as unpack,
              patch.object(h,"check_game") as check,patch.object(h,"private_child") as child,
              self.assertRaises(h.SourceFailure)):
            h.inner(BASE,"godot")
        unpack.assert_called_once_with(BASE/"original_zip_sha256.zip",GAME,"pin")
        check.assert_not_called()
        child.assert_not_called()

    def test_wrong_port_flags_refuse_before_launch(self):
        for args in ({"port_actor_tail_state":True},{"port_actor_tail_state":1},
                     {"port_actor_tail_state":True,"port_actor_state":True}):
            with (patch.object(h.subprocess,"Popen") as child, self.assertRaises(ValueError),
                  h.owned_role(Mock(),BASE,"original","original","godot",GAME,{},**args)):
                self.fail("must fail before the context starts")
            child.assert_not_called()

    def test_public_mode_refuses_unapproved_shapes_before_cache_or_launch(self):
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1"}
        for bad in ({h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},
                    {h.ACTOR_EFFECTS_INPUT:"1"},{h.ENV12_ARM_INPUT:"enabled"},
                    {"SR_OPENING_DRIVE_FILE_ID":"private"},{"SR_OPENING_REFS_DRIVE_FILE_ID":"private"},
                    {"SR_OPENING_EXPECTED_DRIVE_ID_SHA256":"private"}):
            with (patch.dict(os.environ,base|bad,clear=True),
                  patch.object(sys,"argv",["hosted_opening.py",h.STORY_ACTOR_TAIL_MODE]),
                  patch("opening_zip_cache.OriginalCache") as cache,
                  patch.object(h.subprocess,"run") as child, redirect_stdout(io.StringIO()) as out):
                self.assertEqual(h.main(),2)
            cache.assert_not_called()
            child.assert_not_called()
            self.assertIn("OPENING_STORY_ACTOR_NEXT_LINE_PAIR=",out.getvalue())
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out.getvalue())
            self.assertNotIn("private",out.getvalue())

    def test_public_entry_launches_exact_slot16_with_private_cache_and_no_seal(self):
        from opening_zip_cache import OriginalCache
        env = {h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","RUNNER_TEMP":str(BASE.parent),
               "GODOT_BIN":str(BASE/"godot")}
        good = tail._reduce({role:tail.found(role) for role in tail.ROLES})

        def worker(argv,**kwargs):
            self.assertEqual(argv[-3:],["_worker",str(BASE),str(BASE/"godot")])
            self.assertIn(h.STORY_ACTOR_PAIR_BUDGET,argv)
            child = kwargs["env"]
            self.assertEqual(child[h.STORY_PREFIX_WORKER],"16")
            self.assertEqual(child[h.MATCHED_NOSYNC_WORKER],"1")
            self.assertEqual(child["SR_OPENING_REAL_VIRTUAL"],"1")
            for key in (h.PORT_ACTOR_TAIL_STATE,h.ACTOR_EFFECTS_WORKER,h.ENV12_ARM_WORKER,
                        "SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID"):
                self.assertNotIn(key,child)
            return Mock(returncode=2)

        open_real = Path.open
        def generated_open(path,*args,**kwargs):
            return io.BytesIO(json.dumps(good).encode()) if path == BASE/"report.json" else open_real(path,*args,**kwargs)

        with (patch.dict(os.environ,env,clear=True),
              patch.object(sys,"argv",["hosted_opening.py",h.STORY_ACTOR_TAIL_MODE]),
              patch.object(h.tempfile,"TemporaryDirectory",return_value=nullcontext(str(BASE))),
              patch.object(Path,"resolve",autospec=True,side_effect=lambda p,**_:p),
              patch.object(Path,"is_file",return_value=True),patch.object(Path,"is_dir",return_value=True),
              patch.object(Path,"mkdir") as mkdir,patch.object(Path,"touch") as touch,
              patch.object(Path,"open",autospec=True,side_effect=generated_open),
              patch.object(os,"access",return_value=True),patch.object(h,"env_for",return_value={}),
              patch.object(h,"set_diagnostic_nosync") as sync,patch.object(h,"fetch") as fetch,
              patch.object(OriginalCache,"restore",return_value=True) as restore,
              patch.object(OriginalCache,"seal") as seal,patch("opening_evidence.publish") as publish,
              patch.object(h.subprocess,"run",side_effect=worker) as child,redirect_stdout(io.StringIO()) as out):
            self.assertEqual(h.main(),2)
        child.assert_called_once()
        restore.assert_called_once_with(BASE/"original_zip_sha256.zip")
        for mock in (touch,sync,fetch,seal,publish):
            mock.assert_not_called()
        self.assertIn("OPENING_STORY_ACTOR_NEXT_LINE_PAIR="+json.dumps(good,separators=(",",":")),out.getvalue())
        self.assertIn("CURSOR=story_actor_next_line_pair",out.getvalue())

    def test_public_shape_rejects_borrowed_role_old_mode_and_extra_fields(self):
        scope = object()
        sides = {role:tail.Side(scope,role,tail.found(role)) for role in tail.ROLES}
        good = tail.worker_row(sides,scope)
        self.assertEqual(good["status"],"OBSERVED_BOTH")
        path = Mock()
        path.open.side_effect = lambda *_: io.BytesIO()
        self.assertEqual(tail.published(2,path,lambda _:good),good)
        self.assertIsNone(tail.published(124,path,lambda _:good))
        self.assertEqual(tail.worker_row(sides,object()),tail.fallback())
        for changed in ({"profile":"a01_actor_motion_v2"},{"private":"opaque"},
                        {"status":"PARTIAL"},{"port":tail.found("original")},
                        {"port":{**tail.found("port"),"coverage_credit":"PASS"}}):
            self.assertIsNone(tail.published(2,path,lambda _:{**good,**changed}))
