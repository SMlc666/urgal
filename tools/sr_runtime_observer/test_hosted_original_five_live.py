"""Protected host entry and call-order controls; no game, Wine or real CI."""
from contextlib import contextmanager, nullcontext, redirect_stdout
import io
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_opening as h
import hosted_original_five as m

BASE = Path("/generated-original-five")
GAME = BASE/"game"
OWNER = {"GITHUB_REPOSITORY":"SMlc666/urgal","GITHUB_REF":"refs/heads/main",
         "GITHUB_REPOSITORY_OWNER":"SMlc666","GITHUB_ACTOR":"SMlc666",
         "GITHUB_TRIGGERING_ACTOR":"SMlc666","GITHUB_EVENT_NAME":"workflow_dispatch"}


class HostTests(unittest.TestCase):
    def test_role_order_differentiates_missing_edge_and_failed_disposal(self):
        for fault,stage in ((None,"five_edges_observed"),("edge","five_edges_unverified"),
                           ("teardown","owned_teardown_unverified"),("not_revoked","owned_teardown_unverified"),
                           ("prefix","opening_prefix_unverified"),("planner","plan_unverified"),
                           ("lease","owned_role_unverified")):
            with self.subTest(fault=fault):
                self._role_case(fault,stage)

    def _role_case(self,fault,stage):
        events = []
        worker = Mock(wraps=h)
        worker.reset_report = h.reset_report
        report, obs = io.BytesIO(),Mock()
        process = Mock(pid=411)
        window = Mock(desktop_binding=(1,88))
        live = False
        child = Mock(return_value=0)
        worker.private_child = child

        @contextmanager
        def role(*args,**kw):
            nonlocal live
            events.append("role")
            self.assertEqual(args,(obs,BASE,"original","original","godot",GAME,{}))
            self.assertIs(kw.pop("virtual"),True)
            lease = kw.pop("private_display_lease")
            self.assertEqual(kw,{})
            live = True
            if fault != "lease":
                lease(lambda: live)
            yield process,"22"
            events.append("teardown")
            live = fault == "not_revoked"
            if fault == "teardown":
                raise OSError("private-slug")

        def planner(*args):
            events.append("plan")
            if fault == "planner":
                raise ValueError("private-authored data")
            return 0,b"generated-plan"

        def attempt(proc, win, rc, payload, *, fixture_live, disposed):
            events.append("attempt")
            self.assertIs(proc,process); self.assertIs(win,window)
            self.assertEqual((rc,payload),(0,b"generated-plan"))
            self.assertTrue(fixture_live()); self.assertFalse(disposed())
            def active(*args):
                events.append("one_solve")
                self.assertTrue(fixture_live()); self.assertFalse(disposed())
                return {"generated":True}

            def seal(row,checkpoint):
                events.append("seal")
                self.assertFalse(fixture_live()); self.assertTrue(disposed())
                self.assertEqual(row,{"generated":True})
                return fault != "edge"
            return Mock(capture=active,after_teardown=seal,
                        diagnostic=lambda _ : {"reason":"input_unverified","phase":"up_receipt","edge":2})

        def verify_prefix(*args,**kw):
            events.append("prefix")
            self.assertEqual(args,(report,0,"ORIGINAL_CAPTURE"))
            self.assertEqual(kw,{"capture_side":"original"})
            return 2 if fault == "prefix" else 0

        worker.owned_role = role
        worker.role_receipt = verify_prefix
        with (patch.dict(os.environ,{"DISPLAY":":99"},clear=True),
              patch.object(m,"planner_output",side_effect=planner),
              patch.object(m,"VirtualOpeningWindow",return_value=window),
              patch("native_opening_calibration.owned_wait",return_value=nullcontext(object())),
              patch.object(m,"Attempt",side_effect=attempt)):
            self.assertEqual(m.capture(worker,obs,BASE,"godot",GAME,{},report),2)
        detail = {"reason":"input_unverified","phase":"up_receipt","edge":2} if fault == "edge" else None
        self.assertEqual(json.loads(report.getvalue()),m.result(stage,detail))
        self.assertNotIn(b"private",report.getvalue())
        expected = {
            "planner":["plan"],
            "lease":["plan","role","teardown"],
            "prefix":["plan","role","prefix","teardown"],
            "teardown":["plan","role","prefix","attempt","one_solve","teardown"],
            "not_revoked":["plan","role","prefix","attempt","one_solve","teardown"],
        }
        self.assertEqual(events,expected.get(fault,["plan","role","prefix","attempt","one_solve","teardown","seal"]))
        if fault not in ("planner","lease"):
            child.assert_called_once()
            argv,env,seconds = child.call_args.args[1:]
            self.assertEqual(argv[-2:],["capture","original"])
            self.assertEqual(seconds,70)
            self.assertEqual(env["SR_OPENING_VIRTUAL_PARENT"],"88")
            self.assertEqual(env["SR_OPENING_WINDOW"],"22")
        else:
            child.assert_not_called()

    def test_capture_roles_calibrates_restores_then_calls_original_host_only(self):
        import native_opening_calibration as cal
        obs,report=Mock(),io.BytesIO()
        events=[]
        @contextmanager
        def calibration(*args,**kwargs):
            self.assertEqual(args,(obs,BASE,"calibration","original","godot",GAME,{}))
            self.assertEqual(kwargs,{"virtual":True})
            events.append("calibration-open")
            yield Mock(pid=411),"22"
            events.append("calibration-disposed")

        def restored(*args,**kwargs):
            self.assertEqual(args,(BASE,GAME,"pin"))
            self.assertEqual(kwargs,{"nosync":True})
            events.append("restore")

        def original(*args):
            self.assertEqual(args,(h,obs,BASE,"godot",GAME,{},report))
            events.append("single-original-host")
            return 2

        valid = dict(atlas=BASE/"native-wait.png",original_digest="pin",virtual=True,
                     matched_nosync=True,story_prefix=True,story_original_five=True)
        with (patch.dict(os.environ,{"DISPLAY":":99"},clear=True),
              patch("opening_first_route.VirtualOpeningWindow",return_value=Mock()),
              patch.object(cal,"calibrate",side_effect=lambda *a,**kw:events.append("calibrate")),
              patch.object(h,"owned_role",side_effect=calibration) as scope,
              patch.object(h,"restore_game",side_effect=restored),patch.object(m,"capture",side_effect=original)):
            self.assertEqual(h.capture_roles(obs,BASE,"godot",GAME,{},report,**valid),2)
        self.assertEqual(events,["calibration-open","calibrate","calibration-disposed","restore","single-original-host"])
        scope.assert_called_once()

    def test_worker_selector_18_never_mixes_with_existing_modes_or_sources(self):
        env = {h.STORY_PREFIX_WORKER:"18",h.ORIGINAL_FIVE_WORKER:"1",h.MATCHED_NOSYNC_WORKER:"1",
               "SR_OPENING_REAL_VIRTUAL":"1"}
        pins = {"reference_mode":"native-calibration","original_zip_sha256":"pin"}
        for bad in ({h.STORY_PREFIX_WORKER:"11"},{h.ORIGINAL_FIVE_WORKER:""},{h.MATCHED_NOSYNC_WORKER:"0"},
                    {h.ACTOR_EFFECTS_WORKER:"1"},{h.ENV12_ARM_WORKER:"no-click"},
                    {h.PORT_ACTOR_TAIL_STATE:"1"},{"DISPLAY":":9"},{"PULSE_SERVER":"private"},
                    {"SR_OPENING_DRIVE_FILE_ID":"private"}):
            with (patch.dict(os.environ,env|bad,clear=True),patch.object(h,"pins",return_value=pins),
                  patch.object(h,"prepare_actor_pair_game") as prepare,patch.object(h,"private_child") as launch,
                  self.assertRaises(ValueError)):
                h.inner(BASE,"godot")
            prepare.assert_not_called(); launch.assert_not_called()
        with (patch.dict(os.environ,env,clear=True),patch.object(h,"pins",return_value=pins),
              patch.object(h,"prepare_actor_pair_game",side_effect=h.SourceFailure(h.SourceStage.PIN_MISMATCH)) as prepare,
              patch.object(h,"private_child") as launch,self.assertRaises(h.SourceFailure)):
            h.inner(BASE,"godot")
        prepare.assert_called_once_with(BASE)
        launch.assert_not_called()

    def test_regular_and_dangling_seal_marker_refused_at_both_worker_boundaries(self):
        env = {h.STORY_PREFIX_WORKER:"18",h.ORIGINAL_FIVE_WORKER:"1",h.MATCHED_NOSYNC_WORKER:"1",
               "SR_OPENING_REAL_VIRTUAL":"1"}
        pins={"reference_mode":"native-calibration","original_zip_sha256":"pin"}
        for symlink in (False,True):
            with self.subTest(symlink=symlink), tempfile.TemporaryDirectory() as folder:
                run=Path(folder)
                marker=run/".seal-enabled"
                if symlink:
                    marker.symlink_to(run/"does-not-exist")
                else:
                    marker.write_bytes(b"")
                with (patch.dict(os.environ,env,clear=True),patch.object(h,"pins",return_value=pins),
                      patch.object(h,"prepare_actor_pair_game") as prepare,patch.object(h,"private_child") as child,
                      self.assertRaises(ValueError)):
                    h.inner(run,"godot")
                prepare.assert_not_called(); child.assert_not_called()
                with patch.object(h,"owned_role") as role, self.assertRaises(ValueError):
                    h.capture_roles(Mock(),run,"godot",run/"game",{},io.BytesIO(),atlas=run/"atlas",
                                    original_digest="pin",virtual=True,matched_nosync=True,
                                    story_prefix=True,story_original_five=True)
                role.assert_not_called()

    def test_dispatch_bad_profile_never_reaches_cache_or_worker(self):
        env = OWNER|{h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1"}
        for bad in ({"GITHUB_REPOSITORY":"other/urgal"},{"GITHUB_REF":"refs/heads/not-main"},
                    {"GITHUB_ACTOR":"other"},{"GITHUB_TRIGGERING_ACTOR":"other"},{"GITHUB_EVENT_NAME":"push"},
                    {h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},{h.ACTOR_EFFECTS_INPUT:"1"},
                    {h.ENV12_ARM_INPUT:"enabled"},{"SR_OPENING_DRIVE_FILE_ID":"private"},
                    {"SR_OPENING_REFS_DRIVE_FILE_ID":"private"},{"SR_OPENING_EXPECTED_DRIVE_ID_SHA256":"private"}):
            with (patch.dict(os.environ,env|bad,clear=True),patch.object(sys,"argv",["hosted_opening.py",m.MODE]),
                  patch("opening_zip_cache.OriginalCache") as cache,patch.object(h.subprocess,"run") as child,
                  redirect_stdout(io.StringIO()) as out):
                self.assertEqual(h.main(),2)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out.getvalue())
            self.assertNotIn("private",out.getvalue())
            cache.assert_not_called(); child.assert_not_called()

    def test_cache_only_no_fallback_and_no_exports_even_on_success(self):
        for cache_mode,hit in (("restore",True),("restore",False),("populate",True),("disabled",False)):
            with self.subTest(cache_mode=cache_mode,hit=hit):
                self._dispatch(cache_mode,hit,m.result("five_edges_observed"))

    def test_only_fixed_five_observed_has_success_diagnostic_exit(self):
        for stage in ("five_edges_unverified","owned_teardown_unverified","worker_not_run"):
            with self.subTest(stage=stage):
                self._dispatch("restore",True,m.result(stage))
        for field,value in (("verified_pairs",5.0),("verified_pairs",4),("role","port")):
            with self.subTest(field=field,value=value):
                self._dispatch("restore",True,{**m.result("five_edges_observed"),field:value},accepted=False)

    def _dispatch(self,cache_mode,hit,receipt,*,accepted=True):
        from opening_zip_cache import MODE_NAME
        env = OWNER|{h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","RUNNER_TEMP":str(BASE.parent),
                     "GODOT_BIN":str(BASE/"godot"),MODE_NAME:cache_mode}
        cache = Mock(mode=cache_mode)
        cache.restore.return_value = hit

        def worker(argv,**kwargs):
            self.assertEqual(argv[-3:],["_worker",str(BASE),str(BASE/"godot")])
            self.assertIn("420s",argv)
            child = kwargs["env"]
            self.assertEqual(child,{h.STORY_PREFIX_WORKER:"18",h.ORIGINAL_FIVE_WORKER:"1",
                                   h.MATCHED_NOSYNC_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"})
            return Mock(returncode=2)
        open_real = Path.open
        def generated_open(path,*args,**kw):
            return io.BytesIO(json.dumps(receipt).encode()) if path == BASE/"report.json" else open_real(path,*args,**kw)
        with (patch.dict(os.environ,env,clear=True),patch.object(sys,"argv",["hosted_opening.py",m.MODE]),
              patch.object(h.tempfile,"TemporaryDirectory",return_value=nullcontext(str(BASE))),
              patch.object(Path,"resolve",autospec=True,side_effect=lambda p,**_:p),
              patch.object(Path,"is_file",return_value=True),patch.object(Path,"is_dir",return_value=True),
              patch.object(Path,"mkdir"),patch.object(Path,"touch") as touch,patch.object(os,"access",return_value=True),
              patch.object(Path,"open",autospec=True,side_effect=generated_open),
              patch.object(h,"env_for",return_value={}),patch.object(h,"set_diagnostic_nosync") as sync,
              patch.object(h,"fetch") as fetch,patch("opening_zip_cache.OriginalCache",return_value=cache),
              patch("opening_evidence.publish") as publish,patch.object(h.subprocess,"run",side_effect=worker) as child,
              redirect_stdout(io.StringIO()) as out):
            ok=(hit and cache_mode=="restore" and accepted
                and receipt == m.result("five_edges_observed"))
            self.assertEqual(h.main(),0 if ok else 2)
        for action in (touch,sync,fetch,cache.seal,publish):
            action.assert_not_called()
        text=out.getvalue()
        self.assertIn("ORIGINAL_PAIR=NOT_RUN",text)
        if hit and cache_mode == "restore":
            out_row=receipt if accepted else m.result("worker_not_run")
            self.assertIn("OPENING_STORY_ORIGINAL_FIVE="+json.dumps(out_row,separators=(",",":")),text)
            child.assert_called_once()
        else:
            self.assertIn("source_cache_only_unverified",text)
            self.assertNotIn("verified_pairs",text)
            child.assert_not_called()
        if cache_mode == "restore":
            cache.restore.assert_called_once_with(BASE/"original_zip_sha256.zip")
        else:
            cache.restore.assert_not_called()

    def test_report_is_original_only_fixed_and_has_no_count_on_failure(self):
        path=Mock(); path.open.side_effect=lambda *_:io.BytesIO()
        good=m.result("five_edges_observed")
        self.assertEqual(m.published(2,path,lambda _:good),good)
        self.assertIsNone(m.published(124,path,lambda _:good))
        for bad in ({"coverage_credit":"PASS"},{"role":"port"},{"private":"raw"},
                    {"verified_pairs":5.0},{"verified_pairs":6},{"stage":"owned_teardown_unverified"}):
            self.assertIsNone(m.published(2,path,lambda _:{**good,**bad}))
        fail=m.result("five_edges_unverified")
        self.assertNotIn("verified_pairs",fail)
        self.assertEqual(m.published(2,path,lambda _:fail),fail)

    def test_private_diagnostic_schema_is_exact_bounded_and_failure_only(self):
        path=Mock(); path.open.side_effect=lambda *_:io.BytesIO()
        reason={"reason":"authorization_freshness","phase":"down_receipt","edge":1}
        row=m.result("five_edges_unverified",reason)
        self.assertEqual(m.published(2,path,lambda _:row),row)
        self.assertNotIn("verified_pairs",row)
        cases=({**reason,"edge":False},{**reason,"edge":6},{**reason,"edge":1.0},{**reason,"edge":None},
               {**reason,"script":"private"},{**reason,"reason":"raw/provider/path"},
               {**reason,"phase":"trace_end"},{"reason":"trace_end_unverified","phase":"trace_end","edge":5},
               {"reason":"fixture_lease_lost","phase":None})
        for diagnostic in cases:
            self.assertIsNone(m.published(2,path,lambda _:{**row,"diagnostic":diagnostic}))
        for stage in ("five_edges_observed","owned_teardown_unverified","worker_not_run"):
            self.assertIsNone(m.published(2,path,lambda _:{**m.result(stage),"diagnostic":reason}))

    def test_prelude_reports_only_existing_validated_source_failures(self):
        from opening_a01_original_five_diagnostic import prelude
        cases = (
            ("actor_clock",{}),("actor_visibility_unobserved",{}),("env_input_unverified",{}),
            ("env_timer_unobserved",{}),("ordinary_scope",{}),("ordinary_marker_unobserved",{"expected_pc":790}),
            ("room_second_timer_unobserved",{}),("last_letter_wait_unobserved",{"expected_pc":688}),
            ("story_prefix_wait_unobserved",{"expected_pc":272}),("story_prefix_reader",{}),
        )
        for stage,extra in cases:
            with self.subTest(stage=stage):
                route={"status":"NOT_RUN","stage":stage,**extra}
                reduced={"reason":"actor_endpoint_unverified","prelude_stage":stage}
                self.assertEqual(prelude(route),reduced)
                public=m.result("five_edges_unverified",reduced)
                path=Mock(); path.open.side_effect=lambda *_:io.BytesIO()
                self.assertEqual(m.published(2,path,lambda _:public),public)
                self.assertNotIn("expected_pc",json.dumps(public))
                self.assertNotIn("verified_pairs",public)
                self.assertEqual(prelude(route,callback_observed=True),
                                 {"reason":"actor_route_after_callback_unverified","prelude_stage":stage})
        for refused in (
            {"status":"NOT_RUN","stage":"actor_clock","expected_pc":1162},
            {"status":"NOT_RUN","stage":"ordinary_marker_unobserved"},
            {"status":"NOT_RUN","stage":"ordinary_marker_unobserved","expected_pc":0},
            {"status":"NOT_RUN","stage":"last_letter_timer_unobserved","expected_pc":688},
            {"status":"NOT_RUN","stage":"room_scope","image":"private"},
            {"status":"NOT_RUN","stage":"voice/cue/unsanitized"},
        ):
            self.assertEqual(prelude(refused),{"reason":"actor_endpoint_unverified"})

    def test_landed_actor_requires_qualified_effects_shape_and_no_callback(self):
        from opening_a01_original_five_diagnostic import prelude
        from opening_a01_first_actor import SUCCESS
        from hosted_story_actor_motion import NOT_RUN, refusal
        for effects,stage in (
            (refusal("actor_effect_bracket"),"actor_effect_bracket"),
            (NOT_RUN,"passive_effects_unqualified"),
            ({**NOT_RUN,"status":"PARTIAL","effects":{
                **NOT_RUN["effects"],next(iter(NOT_RUN["effects"])):"OBSERVED"}},"passive_effects_partial"),
            ({**NOT_RUN,"status":"OBSERVED","effects":dict.fromkeys(NOT_RUN["effects"],"OBSERVED")},
             "passive_observed_without_callback"),
        ):
            row={"status":"OBSERVED","stage":SUCCESS,"effects":effects}
            self.assertEqual(prelude(row),{"reason":"passive_callback_absent","prelude_stage":stage})
            self.assertEqual(prelude(row,callback_observed=True),{"reason":"actor_route_after_callback_unverified"})
        rejected={"status":"OBSERVED","stage":SUCCESS,"effects":{**NOT_RUN,"reason":"arbitrary"}}
        self.assertEqual(prelude(rejected),{"reason":"actor_endpoint_unverified"})
        self.assertEqual(prelude({"status":"OBSERVED","stage":SUCCESS}),{"reason":"actor_endpoint_unverified"})

    def test_public_prelude_stage_never_accepts_other_route_fields_or_edge(self):
        path=Mock(); path.open.side_effect=lambda *_:io.BytesIO()
        good=m.result("five_edges_unverified",{"reason":"actor_endpoint_unverified","prelude_stage":"ordinary_scope"})
        self.assertEqual(m.published(2,path,lambda _:good),good)
        for fields in (
            {"prelude_stage":"actor_effect_calendar"}, {"prelude_stage":"story_clear_held_coverage"},
            {"prelude_stage":1162}, {"prelude_stage":None}, {"expected_pc":790},
            {"phase":"source_approval","edge":1}, {"phase":"active_anchor"}, {"edge":1},
            {"reason":"passive_callback_absent"}, {"reason":"acquisition_span"},
        ):
            forged={**good,"diagnostic":{**good["diagnostic"],**fields}}
            self.assertIsNone(m.published(2,path,lambda _:forged))

    def test_workflow_explicitly_guards_original_five_and_suppresses_all_exports(self):
        workflow=h.ROOT/".github/workflows/manual-opening-draft.yml"
        lines=workflow.read_text().splitlines()
        option=next(line for line in lines if line.strip().startswith("options: [rehearse"))
        self.assertIn(m.MODE, option)
        gate=next(line.strip() for line in lines[lines.index("  real:")+1:] if line.strip().startswith("if:"))
        for item in (m.MODE,"github.ref == 'refs/heads/main'","github.actor == github.repository_owner",
                     "github.triggering_actor == github.repository_owner","inputs.cache_only",
                     "inputs.diagnostic_nosync","!inputs.actor_effects"):
            self.assertIn(item,gate)
        excluded=f"inputs.mode != '{m.MODE}'"
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            guard=lines[lines.index(f"      - name: {step}")+1]
            self.assertIn(excluded,guard)
        for variable in ("SR_OPENING_DRIVE_FILE_ID","SR_OPENING_EXPECTED_DRIVE_ID_SHA256","SR_OPENING_REFS_DRIVE_FILE_ID"):
            self.assertTrue(any(line.strip().startswith(variable+":") and excluded in line for line in lines))
        cache=next(line for line in lines if line.strip().startswith("SR_OPENING_ORIGINAL_CACHE_MODE:"))
        self.assertIn(excluded,cache)
        self.assertIn("steps.opening_cache_restore.outputs.cache-matched-key == steps.opening_cache_key.outputs.key",cache)
        predicate = re.escape(excluded)
        hit_and_same_key = re.escape(
            "(steps.opening_cache_restore.outputs.cache-hit == 'true' && "
            "steps.opening_cache_restore.outputs.cache-matched-key == steps.opening_cache_key.outputs.key)"
        )
        # Grouped cache-only modes can share the same strict exact restore
        # gate. The original-five exclusion still must be an AND term on
        # the left of the OR with the complete hit-and-key predicate.
        term = r"inputs\.mode != '[a-z0-9-]+'"
        group = r"\(?" + rf"(?:{term} && )*" + predicate + rf"(?: && {term})*" + r"\)?"
        self.assertRegex(cache, r"\(" + group + r" \|\| " + hit_and_same_key + r"\) && \(")

    def test_wrong_private_display_roles_refuse_before_spawn(self):
        for name,side,virt,extra in (("calibration","original",True,{}),("port","port",True,{}),
                                    ("original","original",False,{}),("original","original",True,{"letter_state":True})):
            with (patch.object(h.subprocess,"Popen") as launch, self.assertRaises(ValueError),
                  h.owned_role(Mock(),BASE,name,side,"godot",GAME,{},virtual=virt,
                               private_display_lease=lambda _:None,**extra)):
                self.fail("must not open a fixture")
            launch.assert_not_called()


if __name__ == "__main__":
    unittest.main()
