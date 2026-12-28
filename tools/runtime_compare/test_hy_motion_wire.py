"""Shared original-led logical motion tests, generated source and port only."""
from contextlib import contextmanager
from hashlib import sha256
from pathlib import Path
from functools import partial
from copy import deepcopy
import json
import os
import shutil
import subprocess
import unittest
from unittest.mock import patch

from compare import Refused, explore
import hy_title_explore as adapter
from adapters import hy_port
from hy_motion_wire import FACETS, MOTION_KEYS, MOTION_UNKNOWN, MOTION_EVENT, native_rows, rows, PAINT_EVENT
from test_hy_sr_motion import _NATIVE, _NODE
from test_hy_title_explore import GeneratedControlRPC


class HyMotionWireTests(unittest.TestCase):
    def test_right_natural_refusal_reason_never_becomes_payload_evidence(self):
        from hy_motion_wire import NATURAL_EVENT, natural_rows
        def window(sample):
            port = object.__new__(hy_port.HyControlIdentityPort)
            port.control_drag = port.audio_starts = False
            port.logical_motion = True
            port._prior_scene = "song_select"
            port.natural_outcomes = {}
            state = {"event":"scene.ready","t_us":0,"fields":{"scene":"rhythm_ready","selection":"SR01"}}
            output = port._window(state,{"post_action":{"motion":sample}},"tsongselectmenu.btnplay",None)
            return output,port.natural_outcomes
        for reason in hy_port.HY_PORT_NATURAL_OUTCOMES - {"observed", "unclassified"}:
            with self.subTest(reason=reason):
                result,counts = window({"status":"unverified","reason":reason})
                self.assertEqual(result[0],natural_rows(None)[0])
                self.assertEqual(result[0]["event"],NATURAL_EVENT)
                self.assertEqual(counts,{reason:1})
        self.assertEqual(window({"status":"unverified"})[1],{"unclassified":1})
        for rejected in ({"status":"unverified","reason":"observed"},
                         {"status":"unverified","reason":"arbitrary\ntext"},
                         {"status":"unverified","reason":"clock_stalled","natural":{}},
                         {"status":"observed","reason":"clock_stalled"}):
            with self.subTest(rejected=rejected),self.assertRaises(Refused):window(rejected)

    def test_right_natural_aggregate_requires_the_existing_owned_normal_close(self):
        from types import SimpleNamespace
        port = SimpleNamespace(_closed=True,natural_outcomes={"clock_stalled":2,"observed":1})
        @contextmanager
        def factory(*, progress):
            yield port
        diag = {"port_natural_outcomes":{"clock_stalled":65534}}
        with adapter._guarded_port(factory,diag,lambda _: None):
            self.assertEqual(diag["port_natural_outcomes"],{"clock_stalled":65534})
        self.assertEqual(diag["port_natural_outcomes"],{"clock_stalled":65535,"observed":1})
        @contextmanager
        def broken(*, progress):
            yield port
            raise Refused("explore_action_receipt")
        failed = {}
        with self.assertRaises(Refused):
            with adapter._guarded_port(broken,failed,lambda _: None):pass
        self.assertNotIn("port_natural_outcomes",failed)
        # OwnedPort may reap a broken unsealed child without raising in close.
        port._closed = False
        unsealed = {}
        with adapter._guarded_port(factory,unsealed,lambda _: None):pass
        self.assertNotIn("port_natural_outcomes",unsealed)

    def test_story_window_classification_preserves_unknown_and_owned_close(self):
        from types import SimpleNamespace
        port = object.__new__(hy_port.HyControlIdentityPort)
        port.control_drag = port.audio_starts = False
        port.logical_motion = True
        port._prior_scene = "story_wait"
        port.motion_outcomes = {}
        state = {"event":"scene.ready","t_us":0,"fields":{"scene":"story_wait","selection":"none"}}
        sample = {"status":"observed","samples":{},"paint":"unverified"}
        def window(packet):
            return port._window(state,{"post_action":{"motion":packet}},"advance",None)
        unknown = (*rows({}), {"event": PAINT_EVENT,"t_us":0,"fields":{"facet":"clock","change":"unverified"}},state)
        self.assertEqual(window(sample),unknown)
        for reason in ("admission_refused","observer_unavailable","window_unobserved","closed_unqualified"):
            self.assertEqual(window({**sample,"delivery":reason}),unknown)
        actual = {"clock":{"ticks":1,"before":[2,1],"after":[3,1]}}
        self.assertEqual(window({**sample,"delivery":"closed_observed","samples":actual})[0]["fields"],
                         {"facet":"clock","update":"applied"})
        self.assertEqual(port.motion_outcomes,{k:1 for k in hy_port.HY_PORT_MOTION_OUTCOMES})
        # A separately known right paint must never be masked by an
        # otherwise unknown logical facet vector or the diagnostic label.
        painted=window({**sample,"delivery":"closed_observed","paint":"changed"})
        self.assertEqual(painted[-2]["fields"],{"facet":"clock","change":"changed"})
        self.assertEqual(painted[:-2],rows({}))
        for bad in ({**sample,"delivery":"closed_observed"},
                    {**sample,"delivery":"closed_unqualified","samples":actual},
                    {**sample,"delivery":"not_a_defined_outcome"},
                    {**sample,"delivery":"window_unobserved","paint":"changed"},
                    {**sample,"delivery":"unclassified"}):
            with self.assertRaises(Refused):window(bad)
        owned = SimpleNamespace(_closed=True,motion_outcomes=port.motion_outcomes)
        @contextmanager
        def factory(*, progress):yield owned
        diag={}
        with adapter._guarded_port(factory,diag,lambda _: None):
            self.assertNotIn("port_motion_window_outcomes",diag)
        self.assertEqual(diag["port_motion_window_outcomes"],port.motion_outcomes)
        owned._closed=False
        diag={}
        with adapter._guarded_port(factory,diag,lambda _: None):pass
        self.assertNotIn("port_motion_window_outcomes",diag)

    @unittest.skipUnless(shutil.which("node"), "generated native hook controls need Node")
    def test_original_window_classification_uses_only_existing_rpc_boundary(self):
        from types import SimpleNamespace
        from unittest.mock import Mock
        import itertools
        session = object.__new__(adapter.OriginalControlCatalog)
        session.live=SimpleNamespace(logical_motion_available=False)
        session.api=Mock()
        session.waiter=Mock(thread=None)
        session._alive=lambda: True
        session.diagnostic={}
        session.waiter.request_call.return_value=False
        unknown=native_rows(None,2)
        self.assertEqual(session._motion_rows(2),unknown)
        session.live.logical_motion_available=True
        self.assertEqual(session._motion_rows(2),unknown)
        def run(packet):
            def request(method,*args,**kwargs):
                if method==session.api.request_control_motion:return True
                if method==session.api.cancel_control_motion:return True
                return packet
            session.waiter.request_call.side_effect=request
            with patch.object(adapter,"monotonic",side_effect=itertools.count(0,.1)),patch.object(adapter,"sleep"):
                return session._motion_rows(2)
        self.assertEqual(run(None),unknown)
        sample=json.loads(subprocess.check_output(["node","-e",_NODE,str(_NATIVE),"wire_sample"],text=True))
        empty=deepcopy(sample)
        empty["clock"]=empty["rain"]={"status":"unverified"}
        for actor in empty["actors"]:actor["eye"]=actor["feather"]={"status":"unverified"}
        empty["paint"]="unverified"
        self.assertEqual(run({"generation":2,"sample":empty}),unknown)
        self.assertEqual(run({"generation":2,"sample":sample}),native_rows({"generation":2,"sample":sample},2))
        self.assertEqual(session.diagnostic["motion_window_outcomes"],{k:1 for k in
                         ("observer_unavailable","admission_refused","window_unobserved","closed_unqualified","closed_observed")})
        before=deepcopy(session.diagnostic)
        with self.assertRaises(Refused):run({"generation":3,"sample":sample})
        self.assertEqual(session.diagnostic,before)

    def test_wrong_qualified_update_and_unknown_facets(self):
        valid = {
            "clock":{"ticks":4,"before":[28,0],"after":[2,1]},
            "rain5":{"ticks":3,"before":[1],"after":[0]},
            "eye1":{"ticks":2,"before":[3009,1],"after":[3008,1]},
            "feather1":{"ticks":5,"before":[7,1],"after":[0,0]},
        }
        mapping=lambda sample: {r["fields"]["facet"]:r["fields"]["update"] for r in rows(sample)}
        actual=mapping(valid)
        self.assertEqual({name for name,value in actual.items() if value=="applied"},set(valid))
        for facet in valid:
            damaged=deepcopy(valid);damaged[facet]["after"]=damaged[facet]["before"]
            result=mapping(damaged)
            self.assertEqual(result[facet],"violates_update")
            self.assertEqual({name for name,value in result.items() if value=="unverified"},set(FACETS)-set(valid))
        # Multiple delivery ticks are not multiple actor steps.
        false_delta = deepcopy(valid)
        false_delta["feather1"]["after"]=[4,2]
        self.assertEqual(mapping(false_delta)["feather1"],"violates_update")
        for bad in ({"invented":{}},{"clock":{"ticks":True,"before":[0,1],"after":[1,1]}}):
            with self.assertRaises(Refused): rows(bad)

    def test_closed_missing_delivery_has_no_fabricated_ticks_or_other_facet(self):
        observed=rows({"rain5":{"delivery":"omitted"}})
        self.assertEqual({r["fields"]["facet"] for r in observed if r["fields"]["update"]=="violates_update"},{"rain5"})
        self.assertTrue(all(r["fields"]["update"]=="unverified" for r in observed if r["fields"]["facet"]!="rain5"))
        for bad in ({"delivery":"unknown"},{"delivery":True},{"delivery":"omitted","ticks":2},
                    {"delivery":"omitted","before":[0],"after":[0]}):
            with self.subTest(bad=bad), self.assertRaises(Refused):
                rows({"rain5":bad})

    def test_expanded_owner_mode_composes_one_profile_and_preserves_cold_guard(self):
        from unittest.mock import Mock
        from hy_motion_wire import MOTION_EVENTS
        from test_hy_title_explore import HyExplorerBootstrapTests
        test=HyExplorerBootstrapTests("test_expanded_config_audio_preserves_cold_pair_guard_and_independent_media_domains")
        ini=Mock()
        ini.review_musicu_paint_code.return_value={"status":"unavailable"}
        opened=[]
        def right_factory(*args,**kwargs):
            self.assertEqual(ini.ready.call_count,len(opened)+1)
            self.assertTrue(kwargs["audio_starts"] and kwargs["logical_motion"])
            opened.append(kwargs)
            return "generated port"
        def compare(profile,left,right,**opts):
            self.assertEqual(profile["events"],{**hy_port._HY_CONTROL_DRAG_AUDIO_EVENTS,**MOTION_EVENTS})
            self.assertIs(left.keywords["cold_ini"],ini)
            self.assertTrue(left.keywords["opening_skip"] and left.keywords["audio_starts"] and left.keywords["logical_motion"])
            self.assertEqual(opts["aligned_payload_keys"],{**hy_port._HY_CONTROL_VALUE_COMPARE["aligned_payload_keys"],
                             "hy.audio.started":("phase","channel"),**MOTION_KEYS})
            self.assertEqual(opts["unverified_payload_fields"],{**hy_port._HY_CONTROL_VALUE_COMPARE["unverified_payload_fields"],
                             **MOTION_UNKNOWN})
            self.assertEqual(opts["optional_event_domains"],hy_port._HY_AUDIO_COVERAGE_COMPARE["optional_event_domains"])
            self.assertEqual(opts["ordered_event_domains"],hy_port._HY_AUDIO_COVERAGE_COMPARE["ordered_event_domains"])
            self.assertEqual((opts["max_edges"],opts["max_depth"],opts["time_budget_seconds"]),(64,8,1200))
            self.assertTrue(opts["fair_branches"] and opts["prepare_right_first"])
            guard=right.args[0]
            self.assertEqual(guard(progress=lambda _:None),"generated port")
            ini.ready.side_effect=Refused("scope_unverified")
            with self.assertRaises(Refused):
                guard(progress=lambda _:None)
            self.assertEqual(len(opened),1)
            return {"status":"not_run","results":[]}
        with patch.object(adapter,"ColdReplayIni",return_value=ini), \
             patch.object(adapter,"start_hy_authored_control_identity_port",side_effect=right_factory):
            result,code=test.outcome(invokes=[(0,b"1"*40)]*4,explore=compare,control_identity=True,
                       opening_skip=True,control_drag=True,audio_starts=True,logical_motion=True,expanded_exploration=True)
        self.assertNotIn("failure",result)
        self.assertEqual(result["native"]["media_comparison"],"audio_starts_clock_roi_and_natural_judgment_only")
        self.assertEqual(result["native"]["rhythm_paint_code"],{"status":"unavailable"})
        ini.review_musicu_paint_code.assert_called_once_with()
        self.assertEqual(code,2)

    def test_actual_motion_producers_use_their_exact_natural_frontier_media_scope(self):
        from unittest.mock import Mock
        from frontier_hints import PROFILE_SCOPES
        from test_hy_title_explore import HyExplorerBootstrapTests
        for drag,audio in ((False,False),(True,False),(False,True),(True,True)):
            with self.subTest(drag=drag,audio=audio):
                test=HyExplorerBootstrapTests("test_expanded_config_audio_preserves_cold_pair_guard_and_independent_media_domains")
                ini=Mock();ini.review_musicu_paint_code.return_value={"status":"unavailable"}
                def compare(profile,*args,**kwargs):
                    return {"profile":profile["id"],"status":"not_run","results":[]}
                with patch.object(adapter,"ColdReplayIni",return_value=ini):
                    result,code=test.outcome(invokes=[(0,b"1"*40)]*4,explore=compare,control_identity=True,
                       opening_skip=True,control_drag=drag,audio_starts=audio,logical_motion=True,expanded_exploration=True)
                self.assertNotIn("failure",result)
                scope,labels=PROFILE_SCOPES[result["comparison"]["profile"]]
                actual=result["native"]
                self.assertEqual(actual["scope"],scope)
                self.assertEqual(actual["media_comparison"], "audio_starts_clock_roi_and_natural_judgment_only" if audio
                                 else "clock_roi_and_natural_judgment_only")
                self.assertIn(actual["media_comparison"],labels)
                self.assertEqual(code,2)

    def test_natural_occurrence_wire_has_independent_game_counters_and_no_note_content(self):
        from hy_motion_wire import native_natural_rows,NATURAL_EVENT
        receipt={"generation":7,"sample":{"ordinal":3,"tier":0,"before":[52,0,2],"after":[52,0,0],"clef":0}}
        self.assertEqual(native_natural_rows(receipt,7),
            ({"event":NATURAL_EVENT,"t_us":0,"fields":{"facet":"natural_timeout","trigger":"timeout","score":"0","gauge":"applied","streak":"0","clef":"0"}},))
        wrong=deepcopy(receipt);wrong["sample"]["after"]=[53,1,2]
        self.assertEqual(native_natural_rows(wrong,7)[0]["fields"],
                         {"facet":"natural_timeout","trigger":"timeout","score":"1","gauge":"violates_update","streak":"2","clef":"0"})
        self.assertTrue(all(x=="unverified" for k,x in native_natural_rows(None,7)[0]["fields"].items() if k!="facet"))
        for bad in ({**receipt,"generation":8},
                    {**receipt,"sample":{**receipt["sample"],"tier":1}},
                    {**receipt,"sample":{**receipt["sample"],"ordinal":True}},
                    {**receipt,"sample":{**receipt["sample"],"clef":True}},
                    {**receipt,"sample":{**receipt["sample"],"clef":7}},
                    {**receipt,"sample":{**receipt["sample"],"key":"d"}},
                    {**receipt,"sample":{**receipt["sample"],"before":[0,60,0]}}):
            with self.subTest(bad=bad),self.assertRaises(Refused):native_natural_rows(bad,7)

    @unittest.skipUnless(shutil.which("node"), "generated native hook controls need Node")
    def test_actual_native_profile_wire_is_bounded_and_generation_scoped(self):
        sample = json.loads(subprocess.check_output(["node","-e",_NODE,str(_NATIVE),"wire_sample"],text=True))
        payload={"generation":2,"sample":sample}
        actual=native_rows(payload,2)
        self.assertEqual({r["fields"]["facet"] for r in actual if r["event"]==MOTION_EVENT and r["fields"]["update"]=="applied"},
                         {"clock","rain5","eye1","feather1"})
        self.assertTrue(all(r["t_us"]==0 for r in actual))
        with self.assertRaises(Refused):native_rows(payload,3)
        payload["sample"]["actors"][1]["eye"]["after"]=[2,0]
        with self.assertRaises(Refused):native_rows(payload,2)

    @unittest.skipUnless(shutil.which("node"), "generated native hook controls need Node")
    def test_actual_closed_canvas_receipt_is_independent_and_bounded(self):
        from test_hy_sr_ui_pump import HyStoryCatalogTests
        case=HyStoryCatalogTests("test_same_owned_motion_request_observes_actual_clock_panel_and_canvas_handoff")
        packet=case.actual_clock_panel_and_canvas_handoff()
        output=native_rows(packet,2)
        self.assertEqual(output[-1],{"event":PAINT_EVENT,"t_us":0,"fields":{"facet":"clock","change":"changed"}})
        self.assertIn({"event":MOTION_EVENT,"t_us":0,"fields":{"facet":"clock","update":"applied"}},output)
        self.assertEqual(set(packet["sample"]),{"event","generation","elapsed_ticks","clock","rain","actors","paint"})
        for damaged in ("unknown_clock","unproved_stationary"):
            bad=deepcopy(packet)
            if damaged=="unknown_clock":
                bad["sample"]["clock"]={"status":"unverified"}
            else:
                bad["sample"]["paint"]="stationary"
            with self.subTest(damaged=damaged),self.assertRaises(Refused):
                native_rows(bad,2)


@unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") and shutil.which("node"),
                     "generated real Godot and native callback fixture required")
class HyMotionGeneratedPairTests(unittest.TestCase):
    def setUp(self):
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)
        self.profile=adapter.title_profile("1"*40,control_identity=True,logical_motion=True)

    def test_independent_generated_accumulator_deliveries_use_first_closed_facet(self):
        from test_compare import ROOT, _HY_CHANNEL
        project=ROOT.parent.parent
        result=subprocess.run([str(self.godot),"--headless","--audio-driver","Dummy","--path",str(project),
                               "--script","res://"+_HY_CHANNEL.script,"--","--test-owned-motion-delivery"],
                              cwd=project,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT,timeout=20)
        self.assertEqual(result.returncode,0,result.stdout[-2000:])
        self.assertIn(b"HY_GENERATED_MOTION_DELIVERY=PASS",result.stdout)

    def test_actual_port_opposite_clock_visibility_commits_changed_roi(self):
        from test_compare import _stage_hy_fixture
        from compare import read_trace
        with _stage_hy_fixture(self,system="identity_motion") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            with hy_port.start_hy_authored_control_identity_port(self.godot,self.profile,game,
                    port_tree="1"*40,dfm_source_sha=source,project=project,logical_motion=True) as port:
                with port.actions["ttitlemenu.btnstart"]() as receipt:
                    rows=read_trace(self.profile,"right",receipt)
                with port.actions["advance"]() as receipt:
                    rows=read_trace(self.profile,"right",receipt)
                self.assertEqual([row["fields"] for row in rows if row["event"]==PAINT_EVENT],
                                 [{"facet":"clock","change":"changed"}],rows)
                self.assertIn({"event":MOTION_EVENT,"t_us":0,"fields":{"facet":"clock","update":"applied"}},rows)
                self.assertGreaterEqual(port.motion_outcomes.get("closed_observed",0),1)
            port.verify_retained_close()

    def test_actual_native_canvas_and_port_handoff_share_explorer(self):
        from test_hy_sr_ui_pump import HyStoryCatalogTests
        from test_compare import _stage_hy_fixture
        case=HyStoryCatalogTests("test_same_owned_motion_request_observes_actual_clock_panel_and_canvas_handoff")
        packet=case.actual_clock_panel_and_canvas_handoff()
        sample=packet["sample"]
        seen,left=self._generated_left(sample)
        def result(report):
            return next(r for r in report["results"] if r["path"]==("ttitlemenu.btnstart","advance"))
        with _stage_hy_fixture(self,system="identity_motion") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree="1"*40,dfm_source_sha=source,project=project,logical_motion=True)
            compare=partial(explore,self.profile,left,right,max_edges=2,max_depth=2,prepare_right_first=True,
                            continuous=True,report_extra_actions=True,prune_unpaired_actions=True,
                            aligned_payload_keys=MOTION_KEYS,unverified_payload_fields=MOTION_UNKNOWN)
            edge=result(compare())
            self.assertNotEqual(edge["status"],"diff",edge)
            self.assertEqual(edge["first"]["kind"],"explore_media_coverage",edge)
            self.assertFalse(any(x["event"]==PAINT_EVENT for x in edge["payload_coverage"]["entries"]),edge)
            # Test-only alteration of the observed result closes the
            # whole shared comparison, not a guessed original picture.
            production=hy_port.motion_paint_rows
            def stationary(value):
                return production("stationary" if value=="changed" else value)
            with patch.object(hy_port,"motion_paint_rows",side_effect=stationary):
                wrong=result(compare())
            self.assertEqual(wrong["status"],"diff",wrong)
            self.assertEqual(wrong["first"]["kind"],"wrong_payload",wrong)
            self.assertEqual(wrong["first"]["event"],PAINT_EVENT,wrong)
            self.assertEqual(wrong["first"]["step"],9,wrong)
            self.assertEqual(wrong["payload_coverage"]["status"],"partial",wrong)
        self.assertTrue(any(rpc.clicks==["ttitlemenu.btnstart","tsubwinunit.meswinmousedown"] for rpc in seen))

    def _generated_left(self,sample):
        title,wait=("title","none"),("story_wait","none")
        offers={title:{"ttitlemenu.btnstart":wait},wait:{"tsubwinunit.meswinmousedown":wait}}
        seen=[]
        class GeneratedMotionRPC(GeneratedControlRPC):
            def request_control_motion(self,generation):
                return generation==self.generation and len(self.clicks)>=2
            def control_motion_result(self,generation):
                return {"generation":self.generation,"sample":deepcopy(sample)}
            def cancel_control_motion(self,generation):
                raise AssertionError("generated closed update must not time out")
        @contextmanager
        def left():
            rpc=GeneratedMotionRPC(offers);seen.append(rpc)
            waiter=adapter.ClosedOfferWaiter()
            with patch.object(adapter,"foreground_owned_client",return_value=99), \
                 patch.object(adapter,"tap_owned_client",side_effect=rpc.tap),patch.object(adapter,"sleep"):
                try:
                    yield adapter.OriginalControlCatalog(rpc.live(),self.profile,waiter)
                finally:
                    self.assertTrue(waiter.reap_after_close())
        return seen,left

    def test_native_closed_update_and_actual_raw_port_share_explorer(self):
        from test_compare import _stage_hy_fixture
        sample=json.loads(subprocess.check_output(["node","-e",_NODE,str(_NATIVE),"wire_sample"],text=True))
        seen,left=self._generated_left(sample)
        with _stage_hy_fixture(self,system="identity_motion") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree="1"*40,dfm_source_sha=source,project=project,logical_motion=True)
            report=explore(self.profile,left,right,max_edges=2,max_depth=2,prepare_right_first=True,continuous=True,
                           report_extra_actions=True,prune_unpaired_actions=True,
                           aligned_payload_keys=MOTION_KEYS,unverified_payload_fields=MOTION_UNKNOWN)
            self.assertEqual(report["status"],"not_run",report)
            edge=next(r for r in report["results"] if r["path"]==("ttitlemenu.btnstart","advance"))
            self.assertNotEqual(edge["status"],"diff",edge)
            self.assertEqual(edge["first"]["kind"],"explore_media_coverage",edge)
            self.assertEqual([x["step"] for x in edge["payload_coverage"]["entries"]],[3,4,7,8,9],edge)
            self.assertTrue(all(x["left"]==x["right"]==["update"] for x in edge["payload_coverage"]["entries"][:-1]),edge)
            self.assertEqual(edge["payload_coverage"]["entries"][-1]["event"],PAINT_EVENT)
            # Native synthetic logical-only sample deliberately does not
            # claim an actual frame. The independently drawn generated port
            # may still have a positive qualified paint receipt.
            self.assertEqual(edge["payload_coverage"]["entries"][-1]["left"],["change"])
            self.assertTrue(any(rpc.clicks==["ttitlemenu.btnstart","tsubwinunit.meswinmousedown"] for rpc in seen))
            # This test-only typed fault mutates the observed eligible
            # right phase receipt after the real product update. It does
            # not force or change any actual original/game state.
            production_rows=hy_port.motion_rows
            def frozen(sample):
                values=deepcopy(sample)
                if "feather1" in values:
                    values["feather1"]["after"]=values["feather1"]["before"]
                return production_rows(values)
            with patch.object(hy_port,"motion_rows",side_effect=frozen):
                wrong=explore(self.profile,left,right,max_edges=2,max_depth=2,prepare_right_first=True,continuous=True,
                              report_extra_actions=True,prune_unpaired_actions=True,
                              aligned_payload_keys=MOTION_KEYS,unverified_payload_fields=MOTION_UNKNOWN)
            edge=next(r for r in wrong["results"] if r["path"]==("ttitlemenu.btnstart","advance"))
            self.assertEqual(edge["status"],"diff",edge)
            self.assertEqual(edge["first"]["kind"],"wrong_payload",edge)
            self.assertEqual(edge["first"]["step"],6,edge) # same unique feather1 occurrence
            self.assertEqual(edge["payload_coverage"]["status"],"partial",edge)
            self.assertEqual(edge["first"]["event"],MOTION_EVENT,edge)
            self.assertIn("update",edge["first"]["fields"],edge)


    def test_config_audio_and_motion_remain_orthogonal_in_same_raw_profile(self):
        from test_compare import _stage_hy_fixture
        from test_hy_title_explore import GeneratedDragRPC
        from hy_motion_wire import MOTION_EVENTS
        self.profile=adapter.title_profile("1"*40,control_identity=True,control_drag=True,
                                           audio_starts=True,logical_motion=True)
        self.assertEqual(self.profile["events"], {**hy_port._HY_CONTROL_DRAG_AUDIO_EVENTS, **MOTION_EVENTS})
        from test_hy_sr_ui_pump import HyStoryCatalogTests
        logical=json.loads(subprocess.check_output(["node","-e",_NODE,str(_NATIVE),"wire_sample"],text=True))
        native_canvas=HyStoryCatalogTests("test_same_owned_motion_request_observes_actual_clock_panel_and_canvas_handoff")
        painted=native_canvas.actual_clock_panel_and_canvas_handoff()["sample"]
        motion=logical
        title,wait,config=("title","none"),("story_wait","none"),("config","none")
        field,button="tconfigmenu.bgmvslider","tconfigmenu.bgmvbtnl"
        values={field:dict(kind="drag",before=70,down=25,move=75,maximum=100,inverse=False)}
        seen=[]
        class GeneratedAllRPC(GeneratedDragRPC):
            def __init__(self):
                super().__init__(values,ordinary={button:(field,68)})
                self.offers[title]["ttitlemenu.btnstart"]=wait
                self.offers[wait]={"tsubwinunit.meswinmousedown":wait}
            def control_audio_result(self,generation,successor):
                return {"generation":generation,"successor_generation":successor,"status":"unverified"}
            def request_control_motion(self,generation):
                return generation==self.generation and self.state==wait and len(self.clicks)>=2
            def control_motion_result(self,generation):
                return {"generation":self.generation,"sample":deepcopy(motion)}
            def cancel_control_motion(self,generation):
                raise AssertionError("generated update cannot be missing")
        @contextmanager
        def left():
            rpc=GeneratedAllRPC();seen.append(rpc)
            waiter=adapter.ClosedOfferWaiter()
            with patch.object(adapter,"foreground_owned_client",return_value=99), \
                 patch.object(adapter,"tap_owned_client",side_effect=rpc.tap),patch.object(adapter,"sleep"):
                try:
                    yield adapter.OriginalControlCatalog(rpc.live(),self.profile,waiter)
                finally:
                    self.assertTrue(waiter.reap_after_close())
        opts={**hy_port._HY_CONTROL_VALUE_COMPARE,**hy_port._HY_AUDIO_COVERAGE_COMPARE}
        opts["aligned_payload_keys"]={**opts["aligned_payload_keys"],"hy.audio.started":("phase","channel"),**MOTION_KEYS}
        opts["unverified_payload_fields"]={**opts["unverified_payload_fields"],**MOTION_UNKNOWN}
        with _stage_hy_fixture(self,system="identity_motion") as (project,game):
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree="1"*40,dfm_source_sha=source,project=project,audio_starts=True,logical_motion=True)
            production_rows=hy_port.motion_rows
            def frozen(sample):
                values=deepcopy(sample)
                if "feather1" in values:
                    values["feather1"]["after"]=values["feather1"]["before"]
                return production_rows(values)
            compare=partial(explore,self.profile,left,right,max_edges=6,max_depth=2,
                            prepare_right_first=True,continuous=True,fair_branches=True,
                            report_extra_actions=True,prune_unpaired_actions=True,**opts)
            with patch.object(hy_port,"motion_rows",side_effect=frozen):
                report=compare()
            production_paint=hy_port.motion_paint_rows
            def stationary(value):
                return production_paint("stationary" if value=="changed" else value)
            motion=painted
            with patch.object(hy_port,"motion_paint_rows",side_effect=stationary):
                paint_report=compare()
        for report,event in ((report,MOTION_EVENT),(paint_report,PAINT_EVENT)):
            edges={row["path"]:row for row in report["results"]}
            conf=edges[("ttitlemenu.btnconfig",button)]
            self.assertEqual((conf["status"],conf["first"]["kind"],conf["first"]["event"]),
                             ("diff","wrong_payload","hy.config.value"),report)
            story=edges[("ttitlemenu.btnstart",)]
            # The first WAIT has no actor yet; the subsequent real advance has.
            # Unknown audio is an independent partial domain, not a masking error.
            self.assertEqual(story["domain_coverage"]["status"],"partial",report)
            advance=edges[("ttitlemenu.btnstart","advance")]
            self.assertEqual((advance["status"],advance["first"]["kind"],advance["first"]["event"]),
                             ("diff","wrong_payload",event),report)
            self.assertEqual(advance["domain_coverage"]["status"],"partial",report)
        self.assertTrue(any(button in rpc.clicks for rpc in seen))
        self.assertTrue(any("tsubwinunit.meswinmousedown" in rpc.clicks for rpc in seen))



@unittest.skipUnless(os.environ.get("URGAL_GENERATED_CHANNEL_GODOT") and shutil.which("node"),
                     "generated real Godot and native callback fixture required")
class HyNaturalGeneratedPairTests(unittest.TestCase):
    def setUp(self):
        self.godot=Path(os.environ["URGAL_GENERATED_CHANNEL_GODOT"]).resolve(strict=True)

    def run_pair(self,case,*,audio=False,system="identity_full",automatic=False,assisted=False,diagnostics=None,
                 full_profile=False):
        from test_hy_sr_ui_pump import HyControlCatalogTests
        from test_compare import _stage_hy_fixture
        from hy_motion_wire import NATURAL_EVENT
        self.assertTrue(not full_profile or audio)
        self.profile=adapter.title_profile("1"*40,control_identity=True,logical_motion=True,audio_starts=audio,
                                           control_drag=full_profile,audio_roles=full_profile)
        if full_profile:
            self.assertEqual(self.profile["id"],"hy_live_control_drag_audio_motion_roles")
        title,selector,playing=("title","none"),("song_select","SR01"),("rhythm_ready","SR01")
        free,play="ttitlemenu.btnfreeplay","tsongselectmenu.btnplay"
        offers={title:{free:selector},selector:{play:playing},playing:{}}
        wire=HyControlCatalogTests().natural_occurrence_episode(case)
        packet=wire["returns"][-2]
        seen=[]
        class Native(GeneratedControlRPC):
            def request_control_motion(self,generation):
                return generation==self.generation and self.state==playing
            def control_motion_result(self,generation):
                return {**packet,"generation":generation} if packet is not None else {"generation":generation,"sample":None}
            def cancel_control_motion(self,generation):
                raise AssertionError("closed generated receipt must be delivered")
            def control_audio_result(self,generation,successor):
                return {"generation":generation,"successor_generation":successor,"status":"unverified",
                        **({"roles":{"status":"unverified"}} if full_profile else {})}
        @contextmanager
        def left():
            rpc=Native(offers);seen.append(rpc);waiter=adapter.ClosedOfferWaiter()
            with patch.object(adapter,"foreground_owned_client",return_value=99), \
                 patch.object(adapter,"tap_owned_client",side_effect=rpc.tap),patch.object(adapter,"sleep"):
                try:yield adapter.OriginalControlCatalog(rpc.live(),self.profile,waiter)
                finally:self.assertTrue(waiter.reap_after_close())
        options={"aligned_payload_keys":MOTION_KEYS,"unverified_payload_fields":MOTION_UNKNOWN}
        if audio:
            options.update(hy_port._HY_AUDIO_COVERAGE_COMPARE)
        if full_profile:
            # Exactly the ordinary owner-expanded comparison options; the
            # generated left role/audio starts remain independently unknown.
            options={**hy_port._HY_CONTROL_VALUE_COMPARE,**hy_port._HY_AUDIO_ROLE_COMPARE}
            options["aligned_payload_keys"]={**options.get("aligned_payload_keys",{}),
                                              "hy.audio.started":("phase","channel"),**MOTION_KEYS}
            options["unverified_payload_fields"]={**options.get("unverified_payload_fields",{}),**MOTION_UNKNOWN}
        with _stage_hy_fixture(self,system=system) as (project,game):
            self.assertFalse(automatic and assisted)
            if automatic:
                (game/"SR.ini").write_text("[SR]\nMusicAutoMode=Auto\n",encoding="ascii")
            elif assisted:
                (game/"SR.ini").write_text("[SR]\nMusicRankMode=Easy\n",encoding="ascii")
            source=sha256((game/"FixtureRuntime.exe").read_bytes()).hexdigest()
            right=partial(hy_port.start_hy_authored_control_identity_port,self.godot,self.profile,game,
                          port_tree="1"*40,dfm_source_sha=source,project=project,logical_motion=True,audio_starts=audio,
                          **({"audio_roles":True} if full_profile else {}))
            if diagnostics is not None:
                right=partial(adapter._guarded_port,right,diagnostics,lambda _: None)
            report=explore(self.profile,left,right,max_edges=2,max_depth=2,prepare_right_first=True,
                           continuous=True,report_extra_actions=True,prune_unpaired_actions=True,**options)
        self.assertTrue(any(rpc.clicks==[free,play] for rpc in seen),report)
        return next(r for r in report["results"] if r["path"]==(free,play))

    def test_actual_play_late_intro_uses_existing_settlement_to_reach_natural_eligibility(self):
        # Same ordinary generated Play, no input/seek/selected row. A
        # legitimate long intro cannot be rejected just because the first
        # CPU submission began before a natural event could become eligible.
        diagnostics = {}
        row = self.run_pair("idle_no_dirty", system="identity_full_natural_far", diagnostics=diagnostics)
        self.assertEqual(row.get("action_window_status"), "pass", (row, diagnostics))
        self.assertEqual(diagnostics.get("port_natural_outcomes"), {"observed": 1}, diagnostics)

    def test_actual_owner_expanded_play_keeps_natural_and_role_domains_independent(self):
        from hy_motion_wire import NATURAL_EVENT
        for case,system in (("idle_no_dirty","identity_full_natural_far"),("wrong_gauge","identity_full")):
            with self.subTest(case=case):
                diagnostics={}
                row=self.run_pair(case,audio=True,system=system,full_profile=True,diagnostics=diagnostics)
                self.assertEqual(diagnostics.get("port_natural_outcomes"),{"observed":1},diagnostics)
                self.assertEqual(row["domain_coverage"]["status"],"partial",row)
                unknown=[entry for entry in row.get("payload_coverage",{}).get("entries",[])
                         if entry["event"]==NATURAL_EVENT]
                self.assertTrue(all(not entry["right"] for entry in unknown),row)
                if case=="idle_no_dirty":
                    # The real late-intro natural receipt closes, but missing
                    # independently scoped audio/role evidence is not parity.
                    self.assertFalse(unknown,row)
                    self.assertEqual((row["status"],row["first"]["kind"]),
                                     ("not_run","explore_media_coverage"),row)
                else:
                    # Unknown left clef/roles cannot hide known gauge mismatch.
                    self.assertEqual((row["status"],row["first"]["kind"],row["first"]["event"]),
                                     ("diff","wrong_payload",NATURAL_EVENT),row)
                    self.assertIn("gauge",row["first"]["fields"],row)

    def test_actual_play_distinguishes_passive_refusals_without_mapping_unknown_to_difference(self):
        from hy_motion_wire import NATURAL_EVENT
        observed = {}
        healthy = self.run_pair("idle_no_dirty",diagnostics=observed)
        self.assertEqual(healthy.get("action_window_status"),"pass",healthy)
        self.assertEqual(observed.get("port_natural_outcomes"),{"observed":1},observed)
        for system, automatic, assisted, reason in (
            ("identity_full_natural_batch",False,False,"multiple_before_submit"),
            ("identity_full_natural_none",False,True,"no_pending_manual_timeout"),
            ("identity_full",True,False,"automatic_performance"),
        ):
            with self.subTest(reason=reason):
                diagnostics = {}
                row = self.run_pair("idle_no_dirty",system=system,automatic=automatic,assisted=assisted,diagnostics=diagnostics)
                self.assertEqual((row["status"],row["first"]["kind"]),
                                 ("not_run","explore_media_coverage"),row)
                entries = row["payload_coverage"]["entries"]
                self.assertEqual(len(entries),1,row)
                self.assertEqual(entries[0]["event"],NATURAL_EVENT)
                self.assertEqual(entries[0]["left"],[])
                self.assertEqual(set(entries[0]["right"]),{"clef","gauge","score","streak","trigger"})
                self.assertEqual(diagnostics.get("port_natural_outcomes"),{reason:1},diagnostics)

    def test_actual_play_refuses_beyond_existing_settlement_bound(self):
        from hy_motion_wire import NATURAL_EVENT
        diagnostics = {}
        row = self.run_pair("idle_no_dirty", system="identity_full_natural_late", diagnostics=diagnostics)
        self.assertEqual((row["status"], row["first"]["kind"]), ("not_run", "explore_media_coverage"), (row, diagnostics))
        entries = row["payload_coverage"]["entries"]
        self.assertEqual(len(entries), 1, row)
        self.assertEqual(entries[0]["event"], NATURAL_EVENT)
        self.assertEqual(entries[0]["left"], [])
        self.assertEqual(set(entries[0]["right"]), {"clef", "gauge", "score", "streak", "trigger"})
        self.assertEqual(diagnostics.get("port_natural_outcomes"), {"manual_timeout_beyond_window": 1}, diagnostics)

    def test_actual_generic_play_natural_timeout_and_independent_counter_difference(self):
        from hy_motion_wire import NATURAL_EVENT
        healthy=self.run_pair("idle_no_dirty")
        self.assertEqual(healthy.get("action_window_status"),"pass",healthy)
        known=self.run_pair("wrong_gauge",audio=True)
        self.assertEqual((known["status"],known["first"]["kind"],known["first"]["event"]),
                         ("diff","wrong_payload",NATURAL_EVENT),known)
        self.assertIn("gauge",known["first"]["fields"],known)
        self.assertEqual(known["domain_coverage"]["status"],"partial",known)
        clef=self.run_pair("wrong_clef")
        self.assertEqual((clef["status"],clef["first"]["kind"],clef["first"]["event"]),
                         ("diff","wrong_payload",NATURAL_EVENT),clef)
        self.assertEqual(clef["first"]["fields"],["clef"],clef)
        # A missing phase does not hide an independently known score,
        # gauge or streak; no phase equality or image claim can be emitted.
        missing_clef=self.run_pair("unknown_clef")
        self.assertEqual((missing_clef["status"],missing_clef["first"]["kind"]),
                         ("not_run","explore_media_coverage"),missing_clef)
        unknown=self.run_pair("none")
        self.assertEqual((unknown["status"],unknown["first"]["kind"]),("not_run","explore_media_coverage"),unknown)
