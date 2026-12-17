"""No live assets or X11; exercise the scoped host orchestration."""
from contextlib import contextmanager, redirect_stdout
import io
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import hosted_opening as h
import hosted_port_natural_pc134 as mode
from opening_port_natural_pc134 import _FirstPause


class Tests(unittest.TestCase):
    def test_admission_and_defensive_worker_scope(self):
        env={**mode.seed.GITHUB_SCOPE,**mode.seed.FIXED_OPTIONS}
        self.assertIsNone(mode.authorize_outer(env,[mode.MODE]))
        self.assertTrue(mode.authorized_worker(mode.seed.GITHUB_SCOPE))
        self.assertFalse(mode.authorized_worker(env))
        for changed in ({"GITHUB_REF":"refs/heads/pr"},{"GITHUB_ACTOR":"other"},
                        {"GITHUB_TRIGGERING_ACTOR":"other"},{"GITHUB_REPOSITORY":"other/urgal"},
                        {mode.seed.MODE_NAME:"populate"},{h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},
                        {"DISPLAY":":51"},{"SR_OPENING_DRIVE_FILE_ID":"anything"}):
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                mode.authorize_outer(dict(env,**changed),[mode.MODE])
        for bad in ({mode.seed.KEY_NAME:"test-value"},{h.CACHE_ONLY_NAME:"1"},
                    {"XAUTHORITY":"/private/path"},{"SR_OPENING_REFS_DRIVE_FILE_ID":"anything"},
                    {"GITHUB_ACTOR":"other"},{"URGAL_TEST_IMPORTED_FIXTURE":"1"}):
            self.assertFalse(mode.authorized_worker(dict(mode.seed.GITHUB_SCOPE,**bad)))
        with self.assertRaises(ValueError):
            mode.authorize_outer(env,[mode.MODE,"extra"])
        with patch.dict(os.environ,{h.PORT_NATURAL_PC134_WORKER:"1",h.MATCHED_NOSYNC_WORKER:"1"},clear=True):
            with self.assertRaisesRegex(ValueError,"invalid port first pause worker"):
                h.inner(Path("/not-read"),"/not-executed")

    def test_outer_uses_cache_restore_without_lookup_or_export_and_passes_no_capability(self):
        for room,cached in ((False,False),(False,True),(True,False),(True,True)):
            with self.subTest(room=room,cached=cached), tempfile.TemporaryDirectory() as d:
                temp=Path(d).resolve()
                godot=temp/"yzk2godot-godot-4.7"/mode.seed.GODOT_NAME
                godot.parent.mkdir()
                godot.touch(mode=0o700)
                env={**mode.seed.GITHUB_SCOPE,**mode.seed.FIXED_OPTIONS,
                     "RUNNER_TEMP":str(temp),"GODOT_BIN":str(godot),mode.seed.KEY_NAME:"test-only"}
                cache=Mock(mode="restore")
                cache.restore.return_value=cached
                def worker(cmd,**kw):
                    self.assertEqual(cmd[-3],"_worker")
                    self.assertEqual(cmd[-1],str(godot))
                    raw=kw["env"]
                    self.assertEqual(raw[h.PORT_NATURAL_PC134_WORKER],"room" if room else "1")
                    self.assertEqual(raw[h.MATCHED_NOSYNC_WORKER],"1")
                    self.assertTrue(mode.authorized_worker(raw))
                    self.assertNotIn(mode.seed.KEY_NAME,raw)
                    run=Path(cmd[-2])
                    self.assertFalse(os.path.lexists(run/".seal-enabled"))
                    (run/"report.json").write_text(json.dumps(mode.actor_result(mode.ACTOR_OBSERVED,mode.ACTOR_LANDMARKS) if room else mode.result(mode.OBSERVED)))
                    return SimpleNamespace(returncode=2)
                output=io.StringIO()
                with (patch.dict(os.environ,env,clear=True),patch.object(sys,"argv",["hosted.py",mode.ROOM_MODE if room else mode.MODE]),
                      patch("opening_zip_cache.OriginalCache",return_value=cache),
                      patch("opening_evidence.publish") as seal,patch.object(h,"fetch") as fetch,
                      patch.object(h,"unpack"),patch.object(h,"set_diagnostic_nosync"),
                      patch.object(h,"pins",return_value={"reference_mode":"native-calibration","original_zip_sha256":"pinned"}),
                      patch.object(h.subprocess,"run",side_effect=worker) as launched,redirect_stdout(output)):
                    code=h.main()
                self.assertEqual(code,0 if cached else 2)
                self.assertIn("ORIGINAL_PAIR=NOT_RUN",output.getvalue())
                self.assertIn("OPENING_STORY_PORT_NATURAL_ROUTE=" if room else
                              "OPENING_STORY_PORT_NATURAL_PC134=",output.getvalue())
                self.assertNotIn("test-only",output.getvalue())
                self.assertEqual(launched.call_count,int(cached))
                cache.restore.assert_called_once()
                cache.seal.assert_not_called()
                seal.assert_not_called()
                fetch.assert_not_called()

    def test_role_keeps_one_start_and_requires_typed_viewport_receipt_and_cleanup(self):
        for case,expected in ((None,mode.OBSERVED),("visual_only","pc134_unverified"),
                              ("typed_only","pc134_unverified"),("swapped","pc134_unverified"),
                              ("teardown","owned_teardown_unverified"),("live","owned_teardown_unverified")):
            with self.subTest(case=case), tempfile.TemporaryDirectory() as d:
                run=Path(d).resolve()
                game=run/"game"
                proc=Mock(pid=os.getpid())
                proc.poll.return_value=None
                obs=SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()),owned_anchor=Mock(return_value=True))
                w=SimpleNamespace(display=":9421",xid=987,expected_pid=proc.pid,env={"XAUTHORITY":"/private/cookie"})
                starts=[]
                seen=[]
                live=True
                role_nonce=""
                window_proof=SimpleNamespace(window=w)
                local=run/"pair"/"opening"/"port"
                @contextmanager
                def owned(*args,**opts):
                    nonlocal live,role_nonce
                    self.assertEqual(args[2:4],("port","port"))
                    self.assertEqual(set(opts),{"letter_state","clear_pair_nonce","port_room_state","port_prefix_lease"})
                    self.assertTrue(opts["letter_state"] and opts["port_room_state"])
                    role_nonce=opts["clear_pair_nonce"]
                    opts["port_prefix_lease"](lambda:live)
                    with patch.dict(os.environ,DISPLAY=w.display,XAUTHORITY=w.env["XAUTHORITY"]):
                        yield proc,str(w.xid)
                    if case=="teardown":
                        raise OSError("private data")
                    if case!="live":
                        live=False
                        proc.poll.return_value=0
                def make_hook(epoch,verify_role,*,checkpoint):
                    def opening(pair,env):
                        self.assertTrue(live)
                        self.assertEqual(pair,run/"pair")
                        self.assertEqual(env["SR_OPENING_WINDOW"],str(w.xid))
                        self.assertIs(verify_role(w),epoch)
                        checkpoint()
                        starts.append(w)
                        local.mkdir(parents=True,mode=0o700)
                        local.parent.chmod(0o700)
                        (local/"private.png").touch(mode=0o600)
                        return {"status":"RECORDED_PRIVATE_VISUAL"} if case=="visual_only" else window_proof
                    return SimpleNamespace(capture_opening=opening)
                def make_gate(hook,root,nonce):
                    self.assertTrue(live)
                    self.assertEqual((root,nonce),(run,role_nonce))
                    def observe(proof,checkpoint):
                        self.assertTrue(live)
                        checkpoint()
                        seen.append(proof)
                        if case in ("typed_only","visual_only"):
                            return {"status":"OBSERVED","stage":"pc134_observed"}
                        self.assertIs(proof,window_proof)
                        return _FirstPause(w if case!="swapped" else object(),object())
                    return SimpleNamespace(observe=observe)
                worker=SimpleNamespace(owned_role=owned,ROOT=Path("/project"),
                                       matrix_drain_adopted_children=Mock(return_value="confirmed"),
                                       matrix_has_no_children=Mock(return_value=True),reset_report=h.reset_report)
                report=io.BytesIO()
                (run/"pair").mkdir(mode=0o700)
                with (patch.object(mode,"_source"),patch.object(mode,"PortNaturalStart",side_effect=make_hook),
                      patch.object(mode,"PortNaturalFirstPause",side_effect=make_gate)):
                    rc=mode.capture(worker,obs,run,Path(sys.executable).resolve(),game,{},report)
                self.assertEqual((rc,json.loads(report.getvalue())),(2,mode.result(expected)))
                self.assertEqual(len(starts),1)
                self.assertEqual(len(seen),1)
                self.assertFalse(local.exists())
                self.assertNotIn(role_nonce.encode(),report.getvalue())
                self.assertNotIn(b"/private",report.getvalue())

    def test_existing_calibration_and_restore_then_no_original_observation_or_child_status(self):
        with tempfile.TemporaryDirectory() as d:
            run=Path(d).resolve()
            game=run/"game"
            steps=[]
            obs=SimpleNamespace(STOP=SimpleNamespace(checkpoint=Mock()))
            @contextmanager
            def calibration(*args,**kwargs):
                self.assertEqual(args[2:4],("calibration","original"))
                self.assertEqual(kwargs,{"virtual":True})
                steps.append("refs_enter")
                yield SimpleNamespace(pid=123),"51"
                steps.append("refs_exit")
            with (patch.object(h,"owned_role",calibration),
                  patch("native_opening_calibration.calibrate",side_effect=lambda *_:steps.append("refs")),
                  patch("opening_first_route.VirtualOpeningWindow"),patch.dict(os.environ,DISPLAY=":9"),
                  patch.object(h,"restore_game",side_effect=lambda *a,**k:steps.append(("restore",k))),
                  patch.object(mode,"capture",side_effect=lambda *a:steps.append("port_only") or 2)):
                rc=h.capture_roles(obs,run,"godot",game,{},io.BytesIO(),atlas=run/"atlas",
                                   original_digest="pinned",matched_nosync=True,virtual=True,port_natural_pc134=True)
            self.assertEqual(rc,2)
            self.assertEqual(steps,["refs_enter","refs","refs_exit",("restore",{"nosync":True}),"port_only"])
            fixed=dict(atlas=run/"atlas",original_digest="pinned",matched_nosync=True,virtual=True,port_natural_pc134=True)
            for extra in ({"story_original_five":True},{"letter_probe":True},{"story_prefix":True},
                          {"story_room_pair":True},{"atlas":None},{"matched_nosync":False}):
                with self.assertRaisesRegex(ValueError,"wrong port first pause capture role"):
                    h.capture_roles(obs,run,"godot",game,{},io.BytesIO(),**dict(fixed,**extra))
            (run/".seal-enabled").symlink_to(run/"absent")
            with self.assertRaisesRegex(ValueError,"wrong port first pause capture role"):
                h.capture_roles(obs,run,"godot",game,{},io.BytesIO(),**fixed)

    def test_private_port_lease_does_not_activate_other_roles_or_existing_original_gate(self):
        good=dict(port_prefix_lease=lambda _:None,letter_state=True,port_room_state=True,clear_pair_nonce="1"*32)
        for name,role,extra in (
            ("port","original",{}),("calibration","port",{}),("port","port",{"virtual":True}),
            ("port","port",{"private_display_lease":lambda _:None}),
            ("port","port",{"port_actor_state":True}),("port","port",{"letter_state":False}),
            ("port","port",{"port_room_state":False}),("port","port",{"clear_pair_nonce":"injected"}),
        ):
            with self.subTest(name=name,role=role,extra=extra):
                with self.assertRaisesRegex(ValueError,"wrong private port first-pause display role"):
                    with h.owned_role(Mock(),Path("/not-read"),name,role,"godot",Path("/not-read"),{},**dict(good,**extra)):
                        self.fail("scope should refuse before opening any fixture")
        with self.assertRaisesRegex(ValueError,"wrong private original display role"):
            with h.owned_role(Mock(),Path("/not-read"),"port","port","godot",Path("/not-read"),{},
                              private_display_lease=lambda _:None):
                self.fail("existing original lease must still refuse a port role")

    def test_scoped_reducer_rejects_generic_visual_typed_or_wrong_worker_exit(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"report"
            good=mode.result(mode.OBSERVED)
            for rc,row,expected in (
                (2,good,good),(0,good,None),(124,good,None),(2,{**good,"start_pairs":True},None),
                (2,{**good,"role":"original"},None),(2,{"status":"OBSERVED","phase":"typed_pc134"},None),
                (2,{"status":"RECORDED_PRIVATE_VISUAL","side":"port"},None),
            ):
                p.write_text(json.dumps(row))
                self.assertEqual(mode.published(rc,p,json.load),expected)


if __name__=="__main__":
    unittest.main()
