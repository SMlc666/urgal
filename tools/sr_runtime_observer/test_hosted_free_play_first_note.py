"""Generated protected-routing tests, not an actual native/port launch."""
from contextlib import contextmanager, redirect_stdout
import io
import json
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase, mock

import hosted_free_play_pair as sidecar
import hosted_opening as hosted
import opening_free_play_first_note as note
import opening_zip_cache
from opening_free_play_pair import DIRECT, OBSERVED
from test_hosted_free_play_pair import FULL, INI, PE, archive

MODE = hosted.FREE_PLAY_FIRST_NOTE_MODE
VISIBLE = note.RESULTS[note.ART]
WRONG = note.RESULTS[note.WRONG]


def role(selector=OBSERVED, first=VISIBLE):
    return {"selector": selector, "first_note": first}


def refused(stage):
    return role(stage, sidecar.NOT_ARMED)


class Worker(TestCase):
    def run_mock(self, outcomes=None, *, duplicate_pid=False, missing_anchor=False, anchor_rc=0):
        outcomes = outcomes or {"original":(OBSERVED,VISIBLE), "port":(OBSERVED,VISIBLE)}
        calls = []
        with TemporaryDirectory() as temp, mock.patch.object(hosted,"ORIGINAL_PE",PE), \
                mock.patch.object(hosted,"ORIGINAL_WINDOW_INI",FULL):
            run = Path(temp)
            game = run/"game"
            digest = archive(run/"original_zip_sha256.zip")
            hosted.unpack(run/"original_zip_sha256.zip",game,digest)
            hosted.set_diagnostic_nosync(game)
            common = {"XDG_DATA_HOME": str(run/"generated-state")}
            report = io.BytesIO()
            stop = SimpleNamespace(checkpoint=mock.Mock())
            obs = SimpleNamespace(STOP=stop)

            def extract(owner, argv, env, seconds):
                self.assertIs(owner,obs)
                self.assertEqual(argv[-1],str(sidecar.CONTINUATION_SCRIPT))
                self.assertIn("--headless",argv)
                self.assertEqual((env["SR_FREE_PLAY_APPROVED"],env["SR_FREE_PLAY_CONTINUATION"]),("1","1"))
                self.assertNotIn("SR_FREE_PLAY_CONTINUATION",common)
                self.assertEqual(seconds,40)
                calls.append("extract")
                if anchor_rc:
                    return anchor_rc
                for member in sidecar.CONTINUATION_REFS - ({"sr_stem_atlas.png"} if missing_anchor else set()):
                    (Path(env["SR_FREE_PLAY_ANCHORS"])/member).touch()
                return 0

            @contextmanager
            def owned(owner, root, name, origin, godot, game_dir, env, *, virtual):
                self.assertIs(owner,obs)
                self.assertEqual((root,name,godot,game_dir,virtual), (run,origin,"/godot",game,origin=="original"))
                self.assertIs(env,common)
                self.assertEqual((game/"SR.ini").read_bytes(),INI.replace(b"=Full",b"=NoSync"))
                self.assertFalse((game/"SRSys.sav").exists())
                calls.append("open_"+origin)
                try:
                    yield SimpleNamespace(pid=71 if virtual or duplicate_pid else 87), 2
                finally:
                    if virtual:
                        (game/"SRSys.sav").write_bytes(b"mock role")
                    calls.append("closed_"+origin)

            def observe(window, select_ref, gameplay_ref, origin, checkpoint, *, continuation):
                self.assertTrue(continuation)
                self.assertEqual((select_ref,gameplay_ref),("selector refs","note refs"))
                self.assertIs(checkpoint,stop.checkpoint)
                self.assertIs(window,native.return_value if origin=="original" else port.return_value)
                calls.append("observe_"+origin)
                result = outcomes[origin]
                if isinstance(result, Exception):
                    raise result
                return result

            with mock.patch.dict(os.environ,{"DISPLAY":":9"}), \
                    mock.patch.object(sidecar,"VirtualOpeningWindow") as native, \
                    mock.patch.object(sidecar,"OwnedOpeningWindow") as port, \
                    mock.patch.object(sidecar,"record_scope"), mock.patch.object(sidecar,"observe_title"), \
                    mock.patch.object(sidecar.References,"load",return_value="selector refs"), \
                    mock.patch.object(note.References,"load",return_value="note refs") as load, \
                    mock.patch.object(note,"route",side_effect=observe), mock.patch.object(sidecar,"route") as short_route:
                rc = sidecar.diagnose(owned, hosted.restore_game, extract, hosted.diagnostic_nosync_ini,
                                      lambda:"confirmed",obs,run,"/godot",game,common,report,digest,
                                      hosted.MAX_ZIP,continuation=True)
                self.assertEqual(rc,2)
                short_route.assert_not_called()
                self.assertEqual(load.call_count,int(not missing_anchor and not anchor_rc))
                if "observe_original" in calls:
                    native.assert_called_once_with(":9",2,16,"original",71)
                if "observe_port" in calls:
                    port.assert_called_once_with(":9",2,24,"port",87,exact_focus=True)
                if duplicate_pid:
                    port.assert_not_called()
            return json.loads(report.getvalue()),calls

    def test_exact_mode_reextracts_clean_route_before_each_independent_role(self):
        row,calls = self.run_mock()
        self.assertEqual(row,sidecar.continuation_receipt(role(),role()))
        self.assertEqual(row["status"],"OBSERVED")
        self.assertEqual(calls,["extract","open_original","observe_original","closed_original",
                                "open_port","observe_port","closed_port"])

    def test_missing_art_distinguished_from_failed_selector_and_play_receipt(self):
        row,_ = self.run_mock({"original":(DIRECT,sidecar.NOT_ARMED),"port":(OBSERVED,WRONG)})
        self.assertEqual(row,{"status":"NOT_RUN","original":refused(DIRECT),"port":role(OBSERVED,WRONG)})
        row,_ = self.run_mock({"original":note.ContinuationRefusal("record_wrong_window_private_details"),
                               "port":note.ContinuationRefusal("record_up_not_delivered")})
        self.assertEqual(row,{"status":"NOT_RUN","original":role(OBSERVED,"gameplay_route"),
                               "port":role(OBSERVED,"play_input_unverified")})
        row,_ = self.run_mock({"original":note.ContinuationRefusal("gameplay_capture_clock"),"port":(OBSERVED,VISIBLE)})
        self.assertEqual(row["original"],role(OBSERVED,"gameplay_capture_clock"))

    def test_failed_or_incomplete_extract_never_launches_first_role(self):
        for inputs in ({"anchor_rc":2},{"missing_anchor":True}):
            row,calls = self.run_mock(**inputs)
            self.assertEqual(row,sidecar.continuation_receipt(refused("anchor_extract"),refused("anchor_extract")))
            self.assertEqual(calls,["extract"])

    def test_duplicate_pid_cannot_reuse_first_role_authority(self):
        row,calls = self.run_mock(duplicate_pid=True)
        self.assertEqual(row,sidecar.continuation_receipt(role(),refused("role_start")))
        self.assertNotIn("observe_port",calls)
        self.assertIn("closed_port",calls)

    def test_report_rejects_wrong_role_schema_duplicate_fabricated_and_unsafe_files(self):
        with TemporaryDirectory() as path:
            root = Path(path)
            report = root/"receipt"
            ready = sidecar.continuation_receipt(role(),role())
            report.write_text(json.dumps(ready))
            self.assertEqual(sidecar.published(2,report,hosted.read_report,continuation=True),ready)
            self.assertIsNone(sidecar.published(2,report,hosted.read_report))
            self.assertIsNone(sidecar.published(0,report,hosted.read_report,continuation=True))
            for document in (
                    dict(ready, port=role(OBSERVED,WRONG)), dict(ready, original=role(DIRECT,VISIBLE)),
                    dict(ready, port=role(OBSERVED,"PRIVATE RAW TEXT")), dict(ready,status="PASS"),
                    dict(ready, port=dict(role(),screen="file.png")), dict(ready, new_scope="all")):
                report.write_text(json.dumps(document))
                self.assertIsNone(sidecar.published(2,report,hosted.read_report,continuation=True))
            for text in (
                    json.dumps(ready).replace('"original":','"original": {}, "original":'),
                    json.dumps(ready).replace('"selector":','"selector": "", "selector":',1)):
                report.write_text(text)
                self.assertIsNone(sidecar.published(2,report,hosted.read_report,continuation=True))
            report.unlink()
            report.symlink_to(root/"outside")
            self.assertIsNone(sidecar.published(2,report,hosted.read_report,continuation=True))


class ProtectedSibling(TestCase):
    def test_main_requires_both_opt_ins_and_excludes_related_scopes_and_locators(self):
        base = {hosted.CACHE_ONLY_NAME:"1",hosted.NOSYNC_NAME:"1"}
        inputs = (({}, "native-calibration"), ({hosted.CACHE_ONLY_NAME:"1"},"native-calibration"),
                  ({hosted.NOSYNC_NAME:"1"},"native-calibration"),(base,"conventional"),
                  *((dict(base, **{key:value}),"native-calibration") for key,value in (
                     ("SR_OPENING_DRIVE_FILE_ID","PRIVATE"),("SR_OPENING_REFS_DRIVE_FILE_ID","PRIVATE"),
                     ("SR_OPENING_EXPECTED_DRIVE_ID_SHA256","PRIVATE"),
                     (hosted.ACTOR_EFFECTS_INPUT,"1"),(hosted.ENV12_ARM_INPUT,"no-click"),
                  )))
        for env, calibration in inputs:
            out = io.StringIO()
            with mock.patch.dict(os.environ,env,clear=True), mock.patch.object(sys,"argv",["hosted",MODE]), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":calibration}), \
                    mock.patch.object(hosted.subprocess,"run") as launch, redirect_stdout(out):
                self.assertEqual(hosted.main(),2)
                launch.assert_not_called()
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out.getvalue())
            self.assertNotIn("PRIVATE",out.getvalue())
            self.assertNotIn("OPENING_FREE_PLAY_FIRST_NOTE=",out.getvalue())

    def test_child_disjoint_scope_and_cold_editor_failure(self):
        marker = {hosted.FREE_PLAY_WORKER:"2"}
        for extra in ({"SR_FREE_PLAY_CONTINUATION":"1"}, {"SR_OPENING_EVIDENCE_PASSPHRASE":"PRIVATE"},
                      {hosted.STORY_PREFIX_WORKER:"11",hosted.MATCHED_NOSYNC_WORKER:"1"},
                      {hosted.ALBUM_EXIT_WORKER:"1"}, {"SR_OPENING_NATIVE_INPUT_DIAGNOSTIC":"virtual"}):
            with TemporaryDirectory() as tmp, mock.patch.dict(os.environ,marker | extra,clear=True), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration"}), \
                    mock.patch.object(hosted,"private_child") as launch:
                with self.assertRaises(ValueError):
                    hosted.inner(Path(tmp),"/godot")
                launch.assert_not_called()
        for rc in (0,1):
            with TemporaryDirectory() as tmp, mock.patch.dict(os.environ,marker,clear=True), \
                    mock.patch.object(sys,"path",list(sys.path)), mock.patch.dict(sys.modules,{"observe":mock.Mock()}), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                                                 "original_zip_sha256":"a"*64}), \
                    mock.patch.object(hosted,"check_game"), \
                    mock.patch.object(hosted,"private_child",return_value=rc) as editor, \
                    mock.patch.object(sidecar,"diagnose") as diagnose, mock.patch.object(hosted,"capture_roles") as old:
                def fake_diagnose(*args, **kwargs):
                    self.assertEqual(kwargs,{"continuation":True})
                    return sidecar._write(args[10],{"original":role(),"port":role()},continuation=True)
                diagnose.side_effect = fake_diagnose
                self.assertEqual(hosted.inner(Path(tmp),"/godot"),2)
                self.assertEqual(diagnose.call_count,int(rc==0))
                self.assertIn("--editor",editor.call_args.args[1])
                self.assertNotIn(hosted.FREE_PLAY_WORKER,editor.call_args.args[2])
                old.assert_not_called()
                expected = refused("anchor_editor_import") if rc else role()
                self.assertEqual(json.loads((Path(tmp)/"report.json").read_bytes()),
                                 sidecar.continuation_receipt(expected,expected))

    def test_cache_only_parent_no_fetch_gdown_seal_upload_or_full_pair_credit(self):
        for hit in (False,True):
            with TemporaryDirectory() as temp:
                tmp = Path(temp)
                generated = tmp/"fixture.zip"
                digest = archive(generated)
                out = io.StringIO()
                calls = []

                def restore(path):
                    if hit:
                        path.write_bytes(generated.read_bytes())
                        path.chmod(0o600)
                    return hit

                def child(argv, **kwargs):
                    self.assertNotIn("gdown",str(argv))
                    child_root = Path(argv[-2])
                    env = kwargs["env"]
                    self.assertEqual(env[hosted.FREE_PLAY_WORKER],"2")
                    for key in ("SR_OPENING_EVIDENCE_PASSPHRASE","SR_OPENING_DRIVE_FILE_ID",
                                "SR_OPENING_REFS_DRIVE_FILE_ID",hosted.MATCHED_NOSYNC_WORKER):
                        self.assertNotIn(key,env)
                    self.assertFalse((child_root/".seal-enabled").exists())
                    (child_root/"report.json").write_text(json.dumps(sidecar.continuation_receipt(role(),role())))
                    calls.append(child_root)
                    return SimpleNamespace(returncode=2)
                with mock.patch.dict(os.environ,{"RUNNER_TEMP":temp,"GODOT_BIN":sys.executable,
                        hosted.CACHE_ONLY_NAME:"1",hosted.NOSYNC_NAME:"1",
                        "SR_OPENING_EVIDENCE_PASSPHRASE":"0000000000000000"},clear=True), \
                        mock.patch.object(sys,"argv",["hosted",MODE]), mock.patch.object(hosted,"ORIGINAL_WINDOW_INI",FULL), \
                        mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                                                     "original_zip_sha256":digest}), \
                        mock.patch.object(opening_zip_cache.OriginalCache,"restore",side_effect=restore), \
                        mock.patch.object(opening_zip_cache.OriginalCache,"seal",side_effect=AssertionError("seal")), \
                        mock.patch("opening_evidence.publish",side_effect=AssertionError("publish")), \
                        mock.patch.object(hosted,"fetch",side_effect=AssertionError("fetch")), \
                        mock.patch.object(hosted.subprocess,"run",side_effect=child), redirect_stdout(out):
                    self.assertEqual(hosted.main(),2)
                text = out.getvalue()
                self.assertNotIn("0000000000000000",text)
                self.assertNotIn("OPENING_FREE_PLAY_SELECTOR=",text)
                self.assertEqual(len(calls),int(hit))
                if hit:
                    self.assertFalse(calls[0].exists())
                    self.assertIn('OPENING_FREE_PLAY_FIRST_NOTE={"status":"OBSERVED"',text)
                    self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=free_play_first_note",text)
                else:
                    self.assertEqual(text,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified\n")

    def test_workflow_sibling_owner_only_and_never_provisions_locators(self):
        path = hosted.ROOT/".github/workflows/manual-opening-draft.yml"
        script = path.read_text()
        gate = next(line for line in script.splitlines() if MODE in line and "github.repository" in line)
        for required in ("github.ref == 'refs/heads/main'", "github.actor == github.repository_owner",
                         "github.triggering_actor == github.repository_owner",
                         f"inputs.mode == '{MODE}') && inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(required,gate)
        self.assertIn("environment: first-opening-approved",script)
        self.assertIn(f"inputs.mode != '{MODE}' &&",script.split("Check source presence without fetching",1)[1].splitlines()[1])
        self.assertIn(f"inputs.mode == '{MODE}' ||",next(line for line in script.splitlines() if "OPENING_STORY_CACHE_ONLY:" in line))
        observe = script.split("Observe the reviewed opening",1)[1]
        for credential in ("SR_OPENING_DRIVE_FILE_ID:", "SR_OPENING_EXPECTED_DRIVE_ID_SHA256:", "SR_OPENING_REFS_DRIVE_FILE_ID:"):
            self.assertIn(f"inputs.mode != '{MODE}' &&",next(line for line in observe.splitlines() if credential in line))
        for operation in ("Save verified encrypted original ZIP", "Upload encrypted opening evidence"):
            self.assertIn("&& !inputs.cache_only", next(
                line for line in observe.split(operation,1)[1].splitlines() if line.lstrip().startswith("if:")
            ))
