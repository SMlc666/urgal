from contextlib import contextmanager, redirect_stdout
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase, mock
from zipfile import ZipFile

import hosted_free_play_pair as sidecar
import hosted_opening as hosted
import opening_zip_cache
from opening_escape_stable import Unobserved
from opening_free_play_pair import DIRECT, OBSERVED


INI = b"[SR]\r\nFPSMode=Full\r\nMusicRank=Normal\r\n"
GAME = b"generated placeholder"
PE = sha256(GAME).hexdigest()
FULL = sha256(INI).hexdigest()
MODE = hosted.FREE_PLAY_MODE


def archive(path, save=None):
    with ZipFile(path, "w") as z:
        z.writestr("Game/SR.exe", GAME)
        z.writestr("Game/SR.ini", INI)
        if save:
            z.writestr("Game/" + save, b"fake progress")
    path.chmod(0o600)
    return sha256(path.read_bytes()).hexdigest()


class HostedSidecar(TestCase):
    def drive(self, *, refusal=False, retired=True, bad_pin=False, save=None):
        calls = []
        with TemporaryDirectory() as temp, mock.patch.object(hosted, "ORIGINAL_PE", PE), \
                mock.patch.object(hosted, "ORIGINAL_WINDOW_INI", FULL):
            root = Path(temp)
            game = root/"game"
            bundle = root/"original_zip_sha256.zip"
            digest = archive(bundle, save=save)
            hosted.unpack(bundle, game, digest)
            hosted.set_diagnostic_nosync(game)
            if bad_pin:
                bundle.write_bytes(bundle.read_bytes() + b"modified")
            out = io.BytesIO()
            common = {"XDG_DATA_HOME": str(root/"shared-parent-never-passed-to-game")}
            checkpoint = mock.Mock()
            obs = SimpleNamespace(STOP=SimpleNamespace(checkpoint=checkpoint))

            def extract(_obs, argv, env, timeout):
                self.assertEqual(argv[:1], ["/approved/godot"])
                self.assertIn("--headless", argv)
                self.assertEqual(Path(env["SR_FREE_PLAY_GAME"]), game)
                self.assertEqual(env["SR_FREE_PLAY_APPROVED"], "1")
                self.assertEqual(timeout, 40)
                for name in sidecar.EXPECTED_REFS:
                    (Path(env["SR_FREE_PLAY_ANCHORS"])/name).touch()
                calls.append("derived")
                return 0

            @contextmanager
            def owned(host, run, name, role, godot, src, env, *, virtual):
                self.assertIs(host, obs)
                self.assertEqual((name, run, src, godot), (role, root, game, "/approved/godot"))
                self.assertEqual(virtual, role == "original")
                self.assertEqual(env, common)
                self.assertEqual((game/"SR.ini").read_bytes(), INI.replace(b"=Full", b"=NoSync"))
                self.assertFalse((game/"SRSys.sav").exists())
                calls.append(f"open_{role}")
                try:
                    yield SimpleNamespace(pid=11 if virtual else 14), 2 if virtual else 3
                finally:
                    if virtual:
                        (game/"SRSys.sav").write_bytes(b"fresh role may write")
                    calls.append(f"closed_{role}")

            def route(_window, _refs, role, check):
                self.assertIs(check, checkpoint)
                calls.append(f"route_{role}")
                if refusal and role == "original":
                    raise Unobserved("record_up_not_delivered")
                return OBSERVED if role == "original" else DIRECT

            with mock.patch.dict(os.environ, {"DISPLAY": ":9"}), \
                    mock.patch.object(sidecar, "VirtualOpeningWindow") as orig, \
                    mock.patch.object(sidecar, "OwnedOpeningWindow") as port, \
                    mock.patch.object(sidecar, "observe_title"), mock.patch.object(sidecar, "record_scope"), \
                    mock.patch.object(sidecar, "route", route), mock.patch.object(sidecar.References, "load"):
                result = sidecar.diagnose(owned, hosted.restore_game, extract, hosted.diagnostic_nosync_ini,
                    mock.Mock(side_effect=["confirmed", "confirmed" if retired else "children_still_live", "confirmed"]),
                    obs, root, "/approved/godot", game, common, out, digest, hosted.MAX_ZIP)
                self.assertEqual(result, 2)
                if "route_original" in calls:
                    orig.assert_called_once_with(":9", 2, 16, "original", 11)
                if "route_port" in calls:
                    port.assert_called_once_with(":9", 3, 24, "port", 14, exact_focus=True)
            return json.loads(out.getvalue()), calls

    def test_owned_pair_distinguishes_original_and_direct_port_and_restores(self):
        row, calls = self.drive()
        self.assertEqual(row, {"status":"NOT_RUN", "original":OBSERVED, "port":DIRECT})
        self.assertEqual(calls, ["derived", "open_original", "route_original", "closed_original",
                                 "open_port", "route_port", "closed_port"])

    def test_role_refusal_still_provides_other_leg_after_cleanup(self):
        row, calls = self.drive(refusal=True)
        self.assertEqual(row, {"status":"NOT_RUN", "original":"input_unverified", "port":DIRECT})
        self.assertIn("closed_port", calls)

    def test_unreaped_role_forbids_follow_on(self):
        row, calls = self.drive(retired=False)
        self.assertEqual(row, {"status":"NOT_RUN", "original":"role_cleanup",
                               "port":"prior_role_unverified"})
        self.assertNotIn("open_port", calls)

    def test_contaminated_game_or_modified_cache_not_anchored(self):
        for kwargs, reason in (({"save":"Save/SRSYS.SAV"},"fresh_profile_unverified"),
                               ({"bad_pin":True},"archive_unverified")):
            row, calls = self.drive(**kwargs)
            self.assertEqual(row, {"status":"NOT_RUN", "original":reason, "port":reason})
            self.assertEqual(calls, [])

    def test_ini_authentication_rejects_full_changed_extra_and_symlink(self):
        for change in (INI, INI.replace(b"=Full", b"=NoSync") + b"\r\n",
                       INI.replace(b"=Full", b"=NoSync").replace(b"Normal", b"Hard"), None):
            with TemporaryDirectory() as temp, mock.patch.object(hosted, "ORIGINAL_WINDOW_INI", FULL):
                root = Path(temp)
                if change is None:
                    path = root/"outside.ini"
                    path.write_bytes(INI.replace(b"=Full", b"=NoSync"))
                    (root/"SR.ini").symlink_to(path)
                else:
                    (root/"SR.ini").write_bytes(change)
                with self.assertRaises((ValueError, OSError)):
                    sidecar.fresh_game(root, hosted.diagnostic_nosync_ini)

    def test_fresh_role_rejects_symlink_or_public_game_directory(self):
        with TemporaryDirectory() as temp, mock.patch.object(hosted, "ORIGINAL_WINDOW_INI", FULL):
            root = Path(temp)
            game = root/"real"
            game.mkdir(mode=0o700)
            (game/"SR.ini").write_bytes(INI.replace(b"=Full", b"=NoSync"))
            sidecar.fresh_game(game, hosted.diagnostic_nosync_ini)
            (root/"link").symlink_to(game, target_is_directory=True)
            with self.assertRaises(OSError):
                sidecar.fresh_game(root/"link", hosted.diagnostic_nosync_ini)
            game.chmod(0o755)
            with self.assertRaises(Unobserved):
                sidecar.fresh_game(game, hosted.diagnostic_nosync_ini)

    def test_published_read_rejects_overclaim_duplicate_unsafe_files(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            out = root/"report.json"
            ready = sidecar.receipt(OBSERVED, OBSERVED)
            out.write_text(json.dumps(ready))
            self.assertEqual(sidecar.published(2, out, hosted.read_report), ready)
            self.assertIsNone(sidecar.published(0, out, hosted.read_report))
            for row in (dict(ready, extra="PRIVATE"), dict(ready, status="PASS"),
                        dict(ready, port=DIRECT), dict(ready, port="RAW PRIVATE")):
                out.write_text(json.dumps(row))
                self.assertIsNone(sidecar.published(2, out, hosted.read_report))
            out.write_text('{"status":"OBSERVED","status":"NOT_RUN","original":"route","port":"route"}')
            self.assertIsNone(sidecar.published(2, out, hosted.read_report))
            for create in (lambda: out.symlink_to(root/"outside"),
                           lambda: os.mkfifo(out)):
                out.unlink()
                create()
                self.assertIsNone(sidecar.published(2, out, hosted.read_report))


class ProtectedMode(TestCase):
    def test_parent_cache_hit_and_miss_no_locator_gdown_seal_or_fetch(self):
        for cache_hit in (True, False):
            with self.subTest(cache_hit=cache_hit), TemporaryDirectory() as tmp:
                root = Path(tmp)
                payload = root/"synthetic.zip"
                digest = archive(payload)
                calls = []

                def cache_restore(dest):
                    if cache_hit:
                        dest.write_bytes(payload.read_bytes())
                        dest.chmod(0o600)
                    return cache_hit

                def worker(argv, **options):
                    child = Path(argv[-2])
                    self.assertEqual((child/"game"/"SR.ini").read_bytes(), INI.replace(b"=Full", b"=NoSync"))
                    self.assertFalse((child/".seal-enabled").exists())
                    self.assertNotIn("urgal-gdown", str(argv))
                    env = options["env"]
                    self.assertEqual(env[hosted.FREE_PLAY_WORKER], "1")
                    for key in ("SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_REFS_DRIVE_FILE_ID",
                                "SR_OPENING_EVIDENCE_PASSPHRASE", hosted.MATCHED_NOSYNC_WORKER):
                        self.assertNotIn(key, env)
                    (child/"report.json").write_text(json.dumps(sidecar.receipt(OBSERVED, OBSERVED)))
                    calls.append(child)
                    return SimpleNamespace(returncode=2)

                stdout = io.StringIO()
                old_umask = os.umask(0o077)
                try:
                    with mock.patch.dict(os.environ, {"RUNNER_TEMP": tmp, "GODOT_BIN": sys.executable,
                        "SR_OPENING_CACHE_ONLY":"1", "SR_OPENING_DIAGNOSTIC_NOSYNC":"1",
                        "SR_OPENING_EVIDENCE_PASSPHRASE":"0000000000000000"}, clear=True), \
                            mock.patch.object(sys,"argv",["hosted", MODE]), \
                            mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                  "original_zip_sha256":digest}), \
                            mock.patch.object(hosted,"ORIGINAL_WINDOW_INI",FULL), \
                            mock.patch.object(opening_zip_cache.OriginalCache,"restore",side_effect=cache_restore), \
                            mock.patch.object(opening_zip_cache.OriginalCache,"seal",side_effect=AssertionError("seal")), \
                            mock.patch("opening_evidence.publish",side_effect=AssertionError("publish")), \
                            mock.patch.object(hosted,"fetch",side_effect=AssertionError("fetch")), \
                            mock.patch.object(hosted.subprocess,"run",side_effect=worker), redirect_stdout(stdout):
                        self.assertEqual(hosted.main(),2)
                finally:
                    os.umask(old_umask)
                text = stdout.getvalue()
                self.assertNotIn("0000000000000000", text)
                self.assertNotIn(tmp, text)
                self.assertEqual(len(calls), int(cache_hit))
                if cache_hit:
                    self.assertFalse(calls[0].exists())
                    self.assertIn('OPENING_FREE_PLAY_SELECTOR={"status":"OBSERVED"', text)
                    self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=free_play_selector", text)
                else:
                    self.assertEqual(text, "ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified\n")

    def test_main_admission_rejects_missing_switches_locators_or_wrong_calibration(self):
        attempts = [
            ({}, "native-calibration"),
            ({"SR_OPENING_CACHE_ONLY":"1"}, "native-calibration"),
            ({"SR_OPENING_DIAGNOSTIC_NOSYNC":"1"}, "native-calibration"),
            ({"SR_OPENING_CACHE_ONLY":"1","SR_OPENING_DIAGNOSTIC_NOSYNC":"1",
              "SR_OPENING_DRIVE_FILE_ID":"PRIVATE"}, "native-calibration"),
            ({"SR_OPENING_CACHE_ONLY":"1","SR_OPENING_DIAGNOSTIC_NOSYNC":"1"}, "other"),
        ]
        for env, calibration in attempts:
            stdout=io.StringIO()
            with mock.patch.dict(os.environ,env,clear=True), mock.patch.object(sys,"argv",["hosted",MODE]), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":calibration}), \
                    mock.patch.object(hosted.subprocess,"run") as launch, redirect_stdout(stdout):
                self.assertEqual(hosted.main(),2)
                launch.assert_not_called()
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",stdout.getvalue())
            self.assertNotIn("PRIVATE",stdout.getvalue())

    def test_worker_refuses_conflicting_modes_credentials_or_seal(self):
        for env, seal in (
            ({hosted.FREE_PLAY_WORKER:"garbage"}, False),
            ({hosted.FREE_PLAY_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"}, False),
            ({hosted.FREE_PLAY_WORKER:"1","SR_OPENING_EVIDENCE_PASSPHRASE":"SECRET"}, False),
            ({hosted.FREE_PLAY_WORKER:"1"}, True),
        ):
            with TemporaryDirectory() as framework, mock.patch.dict(os.environ,env,clear=True), \
                    mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration"}), \
                    mock.patch.object(hosted,"private_child") as launch:
                run=Path(framework)
                if seal:
                    (run/".seal-enabled").symlink_to(run/"missing")
                with self.assertRaises(ValueError):
                    hosted.inner(run,"/unused")
                launch.assert_not_called()

    def test_worker_routes_only_after_editor_import_and_strips_marker(self):
        for editor_code in (0, 1):
            with self.subTest(editor_code=editor_code), TemporaryDirectory() as temp:
                root = Path(temp)
                environment = {hosted.FREE_PLAY_WORKER:"1"}
                fake_obs = mock.Mock()

                def editor(_obs, argv, env, timeout):
                    self.assertIn("--editor", argv)
                    self.assertEqual(timeout, 55)
                    self.assertNotIn(hosted.FREE_PLAY_WORKER, env)
                    self.assertNotIn(hosted.FREE_PLAY_WORKER, os.environ)
                    return editor_code

                def diagnose(*args):
                    self.assertEqual(args[6:9], (root, "/approved/godot", root/"game"))
                    self.assertNotIn(hosted.FREE_PLAY_WORKER, args[9])
                    return sidecar._write(args[10], {"original":OBSERVED, "port":OBSERVED})

                with mock.patch.dict(os.environ,environment,clear=True), \
                        mock.patch.dict(sys.modules, {"observe":fake_obs}), \
                        mock.patch.object(sys,"path",list(sys.path)), \
                        mock.patch.object(hosted,"pins",return_value={"reference_mode":"native-calibration",
                                          "original_zip_sha256":"a"*64}), \
                        mock.patch.object(hosted,"private_child",side_effect=editor) as import_editor, \
                        mock.patch.object(hosted,"check_game"), \
                        mock.patch.object(sidecar,"diagnose",side_effect=diagnose) as run, \
                        mock.patch.object(hosted,"capture_roles") as traditional:
                    self.assertEqual(hosted.inner(root, "/approved/godot"), 2)
                    import_editor.assert_called_once()
                    self.assertEqual(run.call_count, int(editor_code == 0))
                    traditional.assert_not_called()
                    stage = OBSERVED if not editor_code else "anchor_editor_import"
                    self.assertEqual(json.loads((root/"report.json").read_bytes()), sidecar.receipt(stage,stage))

    def test_workflow_input_opt_in_no_save_or_upload(self):
        data = (hosted.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        real_gate = next(line for line in data.splitlines() if f"inputs.mode == '{MODE}'" in line and "github.repository" in line)
        self.assertIn("github.ref == 'refs/heads/main'",real_gate)
        self.assertIn("github.actor == github.repository_owner",real_gate)
        self.assertIn("github.triggering_actor == github.repository_owner",real_gate)
        self.assertIn(f"inputs.mode == '{MODE}') && inputs.cache_only && inputs.diagnostic_nosync",real_gate)
        self.assertIn("environment: first-opening-approved",data)
        step=data.split("      - name: Observe the reviewed opening",1)[1]
        for key in ("SR_OPENING_DRIVE_FILE_ID:", "SR_OPENING_REFS_DRIVE_FILE_ID:", "SR_OPENING_EXPECTED_DRIVE_ID_SHA256:"):
            line = next(row for row in step.splitlines() if key in row)
            self.assertIn(f"inputs.mode != '{MODE}' &&",line)
        self.assertIn("&& !inputs.cache_only", step.split("      - name: Save verified encrypted original ZIP",1)[1])
        self.assertIn("&& !inputs.cache_only", step.split("      - name: Upload encrypted opening evidence",1)[1])
