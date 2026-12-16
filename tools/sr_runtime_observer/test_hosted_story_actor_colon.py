"""Generated hosted command and receiver gates; no actual child/game."""
import contextlib
import io
import json
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch
import hosted_opening as h
import hosted_story_actor_colon as pub
import hosted_story_actor_motion as nat
import hosted_story_next_line_pair as tail
import native_opening_calibration as cal
import opening_a01_first_actor as actor
import opening_first_route as opening
import opening_live_actor_cadence as live
import opening_port_actor_route as port
from opening_actor_cadence import MODE
from opening_zip_cache import OriginalCache
from test_opening_live_actor_cadence import Clock, capture


class Slot17(unittest.TestCase):
    def entry(self, *, flags=None,hit=True,code=2,row=None):
        run=Path("/__generated_colon_worker__")
        env={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","RUNNER_TEMP":"/__temp__","GODOT_BIN":"/__godot__"}
        output=io.StringIO()
        def report(path,*_):
            self.assertEqual(path,run/"report.json")
            return io.BytesIO(json.dumps(pub.fallback() if row is None else row).encode())
        with patch.dict(os.environ,env|(flags or {}),clear=True), \
                patch.object(sys,"argv",["observer",h.STORY_ACTOR_COLON_MODE]), contextlib.redirect_stdout(output), \
                patch.object(Path,"resolve",autospec=True,side_effect=lambda p,**kw:p), \
                patch.object(Path,"is_dir",return_value=True),patch.object(Path,"is_file",return_value=True), \
                patch.object(Path,"mkdir"),patch.object(Path,"open",autospec=True,side_effect=report), \
                patch.object(os,"access",return_value=True),patch.object(os,"umask"), \
                patch.object(h.tempfile,"TemporaryDirectory",return_value=contextlib.nullcontext(str(run))), \
                patch.object(h,"pins",return_value={"reference_mode":"native-calibration","original_zip_sha256":"a"*64}), \
                patch.object(h,"env_for",return_value={}),patch.object(OriginalCache,"restore",return_value=hit) as restore, \
                patch.object(OriginalCache,"seal") as seal,patch("opening_evidence.publish") as upload, \
                patch.object(h,"fetch") as fetch,patch.object(h,"unpack") as unpack, \
                patch.object(h,"set_diagnostic_nosync") as prep, \
                patch.object(h.subprocess,"run",return_value=Mock(returncode=code)) as child:
            rc=h.main()
        for hook in (seal,upload,fetch,unpack,prep):
            hook.assert_not_called()
        self.assertEqual(rc,2)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN",output.getvalue())
        return output.getvalue(),restore,child

    def test_public_entry_needs_verified_cache_nosync_and_no_incidental_inputs(self):
        for bad in ({h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},{h.ACTOR_EFFECTS_INPUT:"1"},
                    {h.ENV12_ARM_INPUT:"enabled"},{"SR_OPENING_DRIVE_FILE_ID":"private-locator"},
                    {"SR_OPENING_EXPECTED_DRIVE_ID_SHA256":"private-locator"},
                    {"SR_OPENING_REFS_DRIVE_FILE_ID":"private-locator"}):
            out,restore,child=self.entry(flags=bad)
            restore.assert_not_called()
            child.assert_not_called()
            self.assertNotIn("private-locator",out)
        out,restore,child=self.entry(hit=False)
        restore.assert_called_once()
        child.assert_not_called()
        self.assertIn("source_cache_only_unverified",out)
        poison=pub.fallback()
        poison["colon"]["sample_ns"]=10
        for code,row,result in ((2,None,"story_actor_colon_cadence"),(2,poison,"opening_worker_report_unverified"),
                                (124,None,"opening_worker_timeout")):
            out,restore,child=self.entry(code=code,row=row)
            restore.assert_called_once()
            child.assert_called_once()
            self.assertIn("540s",child.call_args.args[0])
            env=child.call_args.kwargs["env"]
            self.assertEqual(env[h.STORY_PREFIX_WORKER],"17")
            self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
            self.assertNotIn(h.PORT_ACTOR_TAIL_STATE,env)
            self.assertNotIn(h.ACTOR_EFFECTS_WORKER,env)
            self.assertIn("CURSOR="+result,out)
            self.assertIn("OPENING_STORY_ACTOR_COLON_CADENCE=",out)
            self.assertNotIn("sample_ns",out)
            self.assertNotIn("OPENING_STORY_ACTOR_NEXT_LINE_PAIR=",out)
            self.assertNotIn("OPENING_STORY_ACTOR_MOTION_PAIR=",out)

    def test_direct_worker_rejects_tail_and_other_scopes_before_source(self):
        selected={h.STORY_PREFIX_WORKER:"17",h.MATCHED_NOSYNC_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"}
        for bad in ({h.PORT_ACTOR_TAIL_STATE:"0"},{h.ACTOR_EFFECTS_WORKER:"1"},
                    {h.ENV12_ARM_WORKER:"no-click"},{h.MATCHED_NOSYNC_WORKER:"0"},
                    {h.CACHE_ONLY_NAME:"1"},{"SR_OPENING_NATIVE_PRESENT_TRACE":"core"}):
            with patch.dict(os.environ,selected|bad,clear=True), \
                    patch.object(h,"prepare_actor_pair_game") as prep,patch.object(h,"private_child") as child:
                with self.assertRaises(ValueError):
                    h.inner(Path("/__unused__"),"godot")
                prep.assert_not_called()
                child.assert_not_called()

    def test_publisher_drops_impossible_or_private_receipts(self):
        row=pub.fallback()
        for extra in ({"comparison":"COMPATIBLE_IN_APERTURE"},
                      {"comparison":"DIFFERENT_IN_APERTURE","original":"QUALIFIED","port":"QUALIFIED"},
                      {"original":"unrecognized"},{"timestamps":[]},{"original":[]},):
            self.assertIsNone(pub.fixed(dict(row,colon=dict(row["colon"],**extra))))
        self.assertIsNone(pub.fixed(dict(row,coverage_credit="PASS")))
        self.assertEqual(pub.fixed(row),row)

    def test_same_worker_capture_routes_and_owned_teardown(self):
        for kind in ("match","unknown","replace","original_cleanup","port_cleanup","prefix_refused","restore_refused"):
            with self.subTest(kind=kind):
                self.capture(kind)

    def capture(self,kind):
        run=Path("/__owned_colon__")
        obs=Mock()
        report=io.BytesIO()
        events=[]
        clock=Clock()
        session=live.ColonSession(mode=MODE,clock=clock,quantum_ns=0)
        complete=session.complete
        @contextlib.contextmanager
        def owned(_obs,_run,name,role,*_args,**options):
            self.assertNotIn("port_actor_tail_state",options)
            events.append(("launch",name))
            yield Mock(pid=81 if role=="original" else 82),"91"
            events.append(("exit",name))
            if kind==role+"_cleanup" and name!="calibration":
                raise OSError("private data")
        def restore(*_args,**kw):
            self.assertEqual(kw,{"nosync":True})
            events.append(("restore",))
            if kind=="restore_refused" and events.count(("restore",))==2:
                raise OSError("private data")
        def staged(role,slot):
            self.assertIs(slot.pair,session)
            events.append(("capture",role))
            if kind=="unknown" and role=="original":
                row={"status":"OBSERVED","stage":actor.SUCCESS,"effects":nat.NOT_RUN}
            else:
                row=capture(clock,role,slot,dwell=(500 if role=="original" else 250)*live.MS)
                live._after_recorder(slot)
            live._route(slot,row)
            return dict(row) if role=="original" and kind=="replace" else row
        def original(_obs,_run,_game,_proc,_xid,*,effects,cadence):
            self.assertIs(effects,True)
            return staged("original",cadence)
        def projected(_obs,_run,_proc,_xid,*,nonce,cadence):
            self.assertRegex(nonce,r"^[0-9a-f]{32}$")
            return staged("port",cadence)
        def commit(slot,row,*,exited):
            if exited:
                self.assertEqual(events[-1],("exit",slot.role))
            return complete(slot,row,exited=exited)
        with patch.dict(os.environ,{"DISPLAY":":98"},clear=True),patch.object(h,"owned_role",owned), \
                patch.object(Path,"unlink"),patch.object(h,"restore_game",restore),patch.object(cal,"calibrate"), \
                patch.object(opening,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(1,2))), \
                patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
                patch.object(h,"private_child",return_value=0), \
                patch.object(h,"role_receipt",return_value=2 if kind=="prefix_refused" else 0), \
                patch.object(tail,"Attempt") as input_attempt,patch.object(live,"ColonSession",return_value=session), \
                patch.object(actor,"capture",original),patch.object(port,"capture_port",projected), \
                patch.object(session,"complete",side_effect=commit):
            result=h.capture_roles(obs,run,"godot",run/"game",{},report,atlas=run/"atlas",
                                   original_digest="pin",virtual=True,matched_nosync=True,
                                   story_prefix=True,story_actor_pair=True,story_actor_colon=True)
        self.assertEqual(result,2)
        input_attempt.assert_not_called()
        row=json.loads(report.getvalue())
        self.assertEqual(pub.fixed(row),row)
        self.assertNotIn("private data",str(row))
        self.assertEqual(row["colon"]["comparison"],"DIFFERENT_IN_APERTURE" if kind=="match" else "UNKNOWN")
        if kind=="unknown":
            self.assertEqual(row["colon"]["original"],live.MISSING)
            self.assertEqual(row["colon"]["port"],"QUALIFIED")
        stop=kind in ("replace","original_cleanup","prefix_refused","restore_refused")
        self.assertEqual(("launch","port") in events,not stop)
