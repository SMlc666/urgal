"""Protected routing and cleanup with an entirely generated ZIP/window."""
from contextlib import ExitStack, contextmanager, nullcontext, redirect_stdout
import io
import json
import os
from dataclasses import asdict
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase, mock

import hosted_free_play_pair as sidecar
import hosted_free_play_passive_l as passive
import hosted_opening as hosted
import hosted_port_room_route as owner
import opening_escape_x11 as transport
import opening_free_play_first_note as note
import opening_zip_cache
from opening_free_play_pair import DIRECT, OBSERVED
from opening_free_play_selector import READY
from test_hosted_free_play_pair import FULL, INI, PE, archive

MODE = passive.MODE
AUTHOR = dict(GITHUB_REPOSITORY="SMlc666/urgal",GITHUB_REF="refs/heads/main",
              GITHUB_REPOSITORY_OWNER="SMlc666",GITHUB_ACTOR="SMlc666",GITHUB_TRIGGERING_ACTOR="SMlc666",
              GITHUB_EVENT_NAME="workflow_dispatch")
ABSENT = passive.ABSENT
AFTER = passive.witness.Result("OBSERVED","SAMPLED_BOTH_SIDES","STILL_VISIBLE",ABSENT,
                              "passive_l_visible_at_left_boundary")
OCCLUDED = passive.witness.Result("OBSERVED",ABSENT,ABSENT,"UNRESOLVED","passive_l_note_unresolved")


def role(detail, selector=OBSERVED):
    return {"selector":selector,"passive_l":detail}


class Worker(TestCase):
    def run_roles(self, *, refused=None, cleanup_lost=False, invalid_capture=False):
        calls = []
        with TemporaryDirectory() as temp, ExitStack() as stack:
            patch = lambda obj,key,**kw: stack.enter_context(mock.patch.object(obj,key,**kw))
            patch(hosted,"ORIGINAL_PE",new=PE)
            patch(hosted,"ORIGINAL_WINDOW_INI",new=FULL)
            stack.enter_context(mock.patch.dict(os.environ,{"DISPLAY":":9"}))
            run = Path(temp)
            game = run/"game"
            digest = archive(run/"original_zip_sha256.zip")
            hosted.unpack(run/"original_zip_sha256.zip",game,digest)
            hosted.set_diagnostic_nosync(game)
            common = {"XDG_DATA_HOME": str(run/"generated-state")}
            report = io.BytesIO()
            obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=mock.Mock()),owned_anchor=mock.Mock(return_value=True))
            window_calls = []

            def extract(context, argv, env, seconds):
                self.assertEqual((argv[-1],seconds),(str(sidecar.PASSIVE_SCRIPT),40))
                self.assertEqual([env[k] for k in ("SR_FREE_PLAY_APPROVED","SR_FREE_PLAY_CONTINUATION",
                                                  "SR_FREE_PLAY_PASSIVE_PROBE","SR_FREE_PLAY_HIT_PROBE")],["1"]*4)
                for target in sidecar.PASSIVE_REFS:
                    (Path(env["SR_FREE_PLAY_ANCHORS"])/target).touch()
                calls.append("extract")
                return 0

            @contextmanager
            def owned(_obs,_run,name,source,_godot,root,_common,*,virtual):
                self.assertEqual((name,virtual),(source,source=="original"))
                self.assertEqual((root/"SR.ini").read_bytes(),INI.replace(b"=Full",b"=NoSync"))
                self.assertFalse((root/"SRSys.sav").exists())
                calls.append("open_"+source)
                try:
                    yield SimpleNamespace(pid=71 if virtual else 83), 2
                finally:
                    if virtual:
                        (root/"SRSys.sav").write_bytes(b"generated old role history")
                    calls.append("closed_"+source)

            def window(_display,xid,depth,source,pid,**kw):
                item = SimpleNamespace(role=source,depth=depth,xid=xid,expected_pid=pid)
                window_calls.append(item)
                return item

            def tear():
                calls.append("reap")
                if cleanup_lost and "closed_original" in calls:
                    return "children_still_live"
                return "confirmed"

            select = SimpleNamespace(selector=mock.Mock())
            select.selector.observe.return_value = READY
            gameplay = mock.Mock()
            gameplay.entry.play.return_value = True
            before, down, up, edge = object(), object(), object(), object()

            def delivered(window, approve, checkpoint, **kw):
                calls.append("play_"+window.role)
                proof=approve()
                self.assertIs(proof,before_frame)
                self.assertEqual(kw["target"],note.FREE_PLAY_START)
                self.assertTrue(kw["free_play_continuation"])
                return before,(down,up),[edge]

            @contextmanager
            def scope(window,*,depth):
                self.assertEqual(depth,window.depth)
                item=mock.Mock()
                yield item
                item.check.assert_called_once()

            def observe(window, refs, selected, played, verify, checkpoint, *, passive):
                calls.append("passive_"+window.role)
                self.assertIs(window,played.window)
                self.assertEqual((played.before,played.down,played.up),(before,down,up))
                self.assertTrue(passive)
                self.assertEqual((refs,selected),(gameplay,select.selector))
                verify()
                if invalid_capture and window.role == "original":
                    return {"raw":"/tmp/private/game.png"}
                return AFTER if window.role == "original" else OCCLUDED

            before_frame = note.Shot(note.Interval(1,2),object())
            patch(sidecar,"VirtualOpeningWindow",side_effect=window)
            patch(sidecar,"OwnedOpeningWindow",side_effect=window)
            patch(sidecar,"observe_title")
            patch(sidecar,"record_scope")
            patch(note,"record_scope")
            patch(note,"selector_route",side_effect=lambda win,*_: DIRECT if refused==win.role else OBSERVED)
            patch(note,"_shot",return_value=before_frame)
            # All physical commands are mocked; only the existing PLAY
            # actuator is entered once and exactly at its existing target.
            move = patch(note.Window,"command")
            act = patch(note,"actuate",side_effect=delivered)
            patch(sidecar.References,"load",return_value=select)
            patch(passive.witness.References,"load",return_value=gameplay)
            patch(owner,"_owner_scope",side_effect=scope)
            patch(transport,"record_authority")
            patch(passive.witness,"capture_after_play",side_effect=observe)
            self.assertEqual(sidecar.diagnose(owned,hosted.restore_game,extract,hosted.diagnostic_nosync_ini,
                                            tear,obs,run,"/godot",game,common,report,digest,
                                            hosted.MAX_ZIP,passive=True),2)
            self.assertEqual(act.call_count,move.call_count)
            return (json.loads(report.getvalue()) if report.getvalue() else None),calls


    def test_shared_anchor_refusals_never_launch_or_arm_roles(self):
        controls = (
            ("mkdir","anchor_directory_unverified"),
            (hosted.ChildStop.TIMEOUT,"anchor_child_timeout"),
            (hosted.ChildStop.SIGNALLED,"anchor_child_signalled"),
            (True,"anchor_child_unverified"),
            ("private path","anchor_child_unverified"),
            (2,"anchor_child_unverified"),
            *passive.ANCHOR_EXIT.items(),
            ("inventory","anchor_inventory_unverified"),
            ("selector","anchor_selector_refs_unverified"),
            ("passive","anchor_passive_refs_unverified"),
            ("stencil","anchor_passive_stencil"),
            ("score","anchor_passive_score_stencil"),
            ("score_ones","anchor_passive_score_ones"),
            ("score_higher","anchor_passive_score_higher"),
        )
        for fault,wanted in controls:
            with self.subTest(fault=fault):
                anchors = mock.MagicMock(spec=Path)
                anchors.is_symlink.return_value = False
                anchors.iterdir.return_value = [Path(p) for p in sidecar.PASSIVE_REFS
                                               if fault!="inventory" or p!="sr_clef.png"]
                if fault=="mkdir":
                    anchors.mkdir.side_effect=OSError("/private/raw/path")
                root=mock.MagicMock(spec=Path)
                root.__truediv__.return_value=anchors
                conf=mock.Mock(return_value="confirmed")
                obs=SimpleNamespace(STOP=SimpleNamespace(checkpoint=mock.Mock()))
                failure={"passive":OSError("/private/raw/path"),
                         "stencil":passive.Unobserved("passive_l_anchor_stencil"),
                         "score":passive.Unobserved("passive_l_anchor_score"),
                         "score_ones":passive.Unobserved("passive_l_anchor_score_ones"),
                         "score_higher":passive.Unobserved("passive_l_anchor_score_higher")}.get(fault)
                launch=mock.Mock(side_effect=AssertionError("role launched before shared anchors"))
                extract=mock.Mock(return_value=0 if fault in {"inventory","selector","passive","stencil","score","score_ones","score_higher"}
                                  else fault)
                report=io.BytesIO()
                with mock.patch.object(sidecar,"held_file",return_value=nullcontext((object(),None))),\
                     mock.patch.object(sidecar,"matches_pin",return_value=True),\
                     mock.patch.object(sidecar,"fresh_game"),\
                     mock.patch.object(sidecar.References,"load",
                        side_effect=ValueError("/private/raw/path") if fault=="selector" else None),\
                     mock.patch.object(passive.witness.References,"load",side_effect=failure):
                    self.assertEqual(sidecar.diagnose(launch,launch,extract,None,conf,obs,root,"/godot",
                        object(),{},report,"generated",128,passive=True),2)
                launch.assert_not_called()
                row=role(passive.result(passive.NOT_ARMED),wanted)
                self.assertEqual(json.loads(report.getvalue()),passive.receipt(row,row))
                self.assertNotIn(b"/private",report.getvalue())
                self.assertEqual(extract.call_count,0 if fault=="mkdir" else 1)

    def test_detailed_anchor_labels_only_in_passive_and_never_with_credited_role(self):
        row=role(passive.result(passive.NOT_ARMED),"anchor_hit_asset")
        self.assertEqual(passive.receipt(row,row)["coverage_credit"],"NONE")
        with self.assertRaises(ValueError):
            passive.receipt(row,role(asdict(AFTER)))
        with self.assertRaises(ValueError):
            sidecar.receipt("anchor_hit_asset","anchor_hit_asset")
        with self.assertRaises(ValueError):
            sidecar.continuation_receipt(
                {"selector":"anchor_hit_asset","first_note":sidecar.NOT_ARMED},
                {"selector":"anchor_hit_asset","first_note":sidecar.NOT_ARMED})

    def test_full_entry_flow_shares_single_play_reaps_then_reopens_fresh_port(self):
        row,calls = self.run_roles()
        self.assertEqual(row, passive.receipt(role(asdict(AFTER)),role(asdict(OCCLUDED))))
        self.assertEqual(calls,["extract","reap","open_original","play_original","passive_original","closed_original",
                                "reap","open_port","play_port","passive_port","closed_port","reap"])

    def test_refusal_cannot_arm_play_each_role_retains_its_own_result(self):
        row,calls = self.run_roles(refused="original")
        self.assertEqual(row["original"],role(passive.result(passive.NOT_ARMED),DIRECT))
        self.assertNotIn("play_original",calls)
        self.assertIn("passive_port",calls)
        row,calls = self.run_roles(invalid_capture=True)
        self.assertEqual(row["original"]["passive_l"],passive.result("passive_l_scope"))
        self.assertIn("passive_port",calls)
        self.assertNotIn("private",json.dumps(row))

    def test_unconfirmed_teardown_discards_candidate_and_blocks_relaunch(self):
        row,calls = self.run_roles(cleanup_lost=True)
        self.assertIsNone(row)
        self.assertIn("passive_original",calls)
        self.assertNotIn("open_port",calls)

    def test_handoff_refuses_wrong_window_and_one_use_is_enforced(self):
        dummy = object()
        window = SimpleNamespace(expected_pid=2)
        call = passive.Handoff(dummy,window,SimpleNamespace(pid=2),dummy,dummy)
        self.assertEqual(call(dummy,None,None,None,lambda:None),passive.result("passive_l_scope"))
        with self.assertRaises(passive.Unobserved):
            call(window,None,None,None,lambda:None)
        self.assertTrue(call.duplicate)

    def test_reports_refuse_raw_or_false_miss_crossing_and_legacy_shape(self):
        good = role(asdict(AFTER))
        with TemporaryDirectory() as temp:
            path = Path(temp)/"report.json"
            report = passive.receipt(good,good)
            path.write_text(json.dumps(report))
            self.assertEqual(sidecar.published(2,path,hosted.read_report,passive=True),report)
            self.assertIsNone(sidecar.published(2,path,hosted.read_report,continuation=True))
            for wrong in ({"native_miss":"observed"},{"approach":ABSENT},{"reason":"/tmp/raw.png"},
                          {"disappearance":"REMOVED"},{"raw":"private"}):
                report = passive.receipt(good,good)
                report["original"] = role(dict(asdict(AFTER),**wrong))
                path.write_text(json.dumps(report))
                self.assertIsNone(sidecar.published(2,path,hosted.read_report,passive=True))


class Parent(TestCase):
    def test_admits_only_exact_owner_manual_main(self):
        for invalid in ({"GITHUB_REF":"refs/heads/other"},{"GITHUB_TRIGGERING_ACTOR":"other"},
                        {"GITHUB_ACTOR":"other"},{"GITHUB_EVENT_NAME":"pull_request"},
                        {"GITHUB_REPOSITORY":"other/urgal"},{hosted.NOSYNC_NAME:"0"},
                        {hosted.CACHE_ONLY_NAME:"0"},{"SR_OPENING_DRIVE_FILE_ID":"private"}):
            env = AUTHOR | {hosted.NOSYNC_NAME:"1",hosted.CACHE_ONLY_NAME:"1"} | invalid
            out=io.StringIO()
            with mock.patch.dict(os.environ,env,clear=True),mock.patch.object(sys,"argv",["hosted",MODE]), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration"}), \
                    mock.patch.object(hosted.subprocess,"run") as launch, redirect_stdout(out):
                self.assertEqual(hosted.main(),2)
                launch.assert_not_called()
            self.assertNotIn("private",out.getvalue())
            self.assertNotIn("OPENING_FREE_PLAY_PASSIVE_FIRST_L=",out.getvalue())

    def test_exact_restore_miss_has_no_fallback_hit_uses_own_worker_and_mode(self):
        for mode, hit in (("restore",True),("restore",False),("populate",True),("disabled",True)):
            with TemporaryDirectory() as temp, ExitStack() as stack:
                tmp=Path(temp)
                fixture=tmp/"generated.zip"
                digest=archive(fixture)
                env=AUTHOR | {"RUNNER_TEMP":temp,"GODOT_BIN":sys.executable,hosted.CACHE_ONLY_NAME:"1",
                              hosted.NOSYNC_NAME:"1","SR_OPENING_EVIDENCE_PASSPHRASE":"0000000000000000",
                              opening_zip_cache.MODE_NAME:mode}
                out=io.StringIO()
                calls=[]

                def restore(path):
                    if hit:
                        path.write_bytes(fixture.read_bytes())
                        path.chmod(0o600)
                    return hit

                def child(argv,**kw):
                    root=Path(argv[-2])
                    self.assertEqual(kw["env"][hosted.FREE_PLAY_WORKER],"3")
                    self.assertNotIn("SR_OPENING_EVIDENCE_PASSPHRASE",kw["env"])
                    self.assertFalse((root/".seal-enabled").exists())
                    witnessed=role(asdict(OCCLUDED))
                    (root/"report.json").write_text(json.dumps(passive.receipt(witnessed,witnessed)))
                    calls.append(root)
                    return SimpleNamespace(returncode=2)

                stack.enter_context(mock.patch.dict(os.environ,env,clear=True))
                stack.enter_context(mock.patch.object(sys,"argv",["hosted",MODE]))
                stack.enter_context(mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                                                                "original_zip_sha256":digest}))
                stack.enter_context(mock.patch.object(hosted,"ORIGINAL_WINDOW_INI",FULL))
                stack.enter_context(mock.patch.object(opening_zip_cache.OriginalCache,"restore",side_effect=restore))
                for obj,name in ((opening_zip_cache.OriginalCache,"seal"),(hosted,"fetch")):
                    stack.enter_context(mock.patch.object(obj,name,side_effect=AssertionError(name)))
                stack.enter_context(mock.patch("opening_evidence.publish",side_effect=AssertionError("publish")))
                stack.enter_context(mock.patch.object(hosted.subprocess,"run",side_effect=child))
                stack.enter_context(redirect_stdout(out))
                self.assertEqual(hosted.main(),2)
                success = mode=="restore" and hit
                self.assertEqual(len(calls),int(success))
                text=out.getvalue()
                self.assertNotIn("OPENING_FREE_PLAY_FIRST_NOTE=",text)
                self.assertNotIn("OPENING_FREE_PLAY_SELECTOR=",text)
                if success:
                    self.assertFalse(calls[0].exists())
                    self.assertIn("OPENING_FREE_PLAY_PASSIVE_FIRST_L=",text)
                    self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=free_play_passive_first_l",text)
                else:
                    self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified",text)

    def test_private_worker_disjoint_scope_and_editor_cleanup(self):
        marker = {hosted.FREE_PLAY_WORKER:"3"}
        for contamination in ("SR_FREE_PLAY_PASSIVE_PROBE","SR_FREE_PLAY_HIT_PROBE","DISPLAY",
                              "SR_OPENING_DRIVE_FILE_ID","SR_OPENING_EVIDENCE_PASSPHRASE",hosted.MATCHED_NOSYNC_WORKER):
            with TemporaryDirectory() as temp, mock.patch.dict(os.environ,marker | {contamination:"1"},clear=True), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration"}), \
                    mock.patch.object(hosted,"private_child") as boot:
                with self.assertRaises(ValueError):
                    hosted.inner(Path(temp),"/godot")
                boot.assert_not_called()
        worker = mock.Mock()
        for code,reaped in ((0,"confirmed"),(1,"confirmed"),(1,"children_still_live")):
            with TemporaryDirectory() as temp, mock.patch.dict(os.environ,marker,clear=True), \
                    mock.patch.object(sys,"path",list(sys.path)),mock.patch.dict(sys.modules,{"observe":worker}), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                                               "original_zip_sha256":"a"*64}), \
                    mock.patch.object(hosted,"private_child",return_value=code),mock.patch.object(hosted,"check_game"), \
                    mock.patch.object(hosted,"matrix_drain_adopted_children",return_value=reaped), \
                    mock.patch.object(sidecar,"diagnose",return_value=2) as diagnose:
                self.assertEqual(hosted.inner(Path(temp),"/godot"),2)
                raw=(Path(temp)/"report.json").read_bytes()
                if code == 0:
                    diagnose.assert_called_once()
                    self.assertEqual(diagnose.call_args.kwargs,{"passive":True})
                else:
                    diagnose.assert_not_called()
                    if reaped == "confirmed":
                        self.assertEqual(json.loads(raw)["original"]["selector"],"anchor_editor_import")
                    else:
                        self.assertEqual(raw,b"")

    def test_workflow_only_exact_cache_match_and_no_locators_save_or_upload(self):
        text=(hosted.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        gate=next(l for l in text.splitlines() if MODE in l and "github.repository" in l)
        for term in ("github.ref == 'refs/heads/main'","github.actor == github.repository_owner",
                     "github.triggering_actor == github.repository_owner",
                     f"inputs.mode == '{MODE}') && inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(term,gate)
        mode=next(l for l in text.splitlines() if "SR_OPENING_ORIGINAL_CACHE_MODE:" in l)
        self.assertIn(f"inputs.mode != '{MODE}'",mode)
        self.assertIn("outputs.cache-hit == 'true'",mode)
        self.assertIn("outputs.cache-matched-key == steps.opening_cache_key.outputs.key",mode)
        for key in ("Check source presence without fetching","Save verified encrypted original ZIP",
                    "Upload encrypted opening evidence"):
            self.assertIn(f"inputs.mode != '{MODE}'",text.split(key,1)[1].splitlines()[1])
        observe=text.split("Observe the reviewed opening",1)[1]
        for key in ("SR_OPENING_DRIVE_FILE_ID:","SR_OPENING_EXPECTED_DRIVE_ID_SHA256:","SR_OPENING_REFS_DRIVE_FILE_ID:"):
            self.assertIn(f"inputs.mode != '{MODE}'",next(l for l in observe.splitlines() if key in l))
