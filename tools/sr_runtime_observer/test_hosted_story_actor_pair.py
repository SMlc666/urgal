import contextlib
import copy
import io
import json
import os
import stat
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

import hosted_opening as h
import hosted_story_actor_pair as pair
import hosted_story_actor_motion as native
import native_opening_calibration as cal
import opening_a01_first_actor as actor
import opening_first_route as route
import opening_port_actor_passive as port
import opening_port_actor_route as port_route


def success(effects):
    return {"status":"OBSERVED","stage":actor.SUCCESS,"effects":effects}


def roles(scope):
    a=success(dict(native.NOT_RUN,status="OBSERVED",effects=dict.fromkeys(native.EFFECTS,"OBSERVED")))
    b=success(dict(port.PORT_UNOBSERVED,status="PARTIAL",effects=dict(
        blink="STATIC",feather="OBSERVED",window_rain="CHANGED_UNCLASSIFIED",colon="OBSERVED")))
    return {role:pair.owned(scope,role,row) for role,row in (("original",a),("port",b))}


def publish(row,rc=2):
    path=Mock()
    path.open.return_value=io.BytesIO(json.dumps(row).encode())
    return pair.published(rc,path,h.read_report)


class MatchingTest(unittest.TestCase):
    def test_only_one_scope_and_strict_report(self):
        scope=object()
        sides=roles(scope)
        row=pair.worker_row(sides,scope)
        self.assertEqual(row["profile"],"a01_actor_motion_v2")
        self.assertEqual(row["clock_policy"],"SAME_TYPED_VALUE_AT_ENDPOINT")
        self.assertEqual(row["matrix"],"NOT_RUN")
        self.assertEqual(row["coverage_credit"],"NONE")
        self.assertEqual(row["effects"],{
            "blink":"PORT_STATIC_IN_APERTURE","feather":"BOTH_OBSERVED_NOT_COMPARED",
            "window_rain":"PORT_CHANGED_UNCLASSIFIED","colon":"BOTH_OBSERVED_NOT_COMPARED"})
        self.assertEqual(publish(row),row)
        for bad in (dict(sides,port=roles(object())["port"]),dict(sides,port=sides["original"]),
                    dict(sides,port=sides["port"].route),{"original":sides["original"]}):
            self.assertEqual(pair.worker_row(bad,scope),pair.fallback())
        for overlay in ({"profile":"a01_actor_motion_v1"},{"matrix":"PASS"},{"stamp":"private"},
                        {"clock_policy":"EQUAL"},{"effects":dict.fromkeys(native.EFFECTS,"PORT_STATIC_IN_APERTURE")}):
            self.assertIsNone(publish(dict(row,**overlay)))
        extra=copy.deepcopy(row)
        extra["port"]["effects"]["path"]="private"
        self.assertIsNone(publish(extra))
        self.assertIsNone(publish(row,rc=124))
        self.assertIsNone(publish(row,rc=0))

    def test_role_failure_or_unrun_effect_cannot_establish_static(self):
        scope=object()
        sides=roles(scope)
        for failure in (pair.refusal("actor_pair_role_startup"),
                        success(dict(native.NOT_RUN,reason="actor_effect_native_calendar"))):
            row=pair.worker_row(dict(sides,original=pair.owned(scope,"original",failure)),scope)
            self.assertEqual(row["status"],"NOT_RUN")
            self.assertEqual(row["clock_policy"],"NOT_RUN")
            self.assertEqual(row["effects"],dict.fromkeys(native.EFFECTS,"NOT_RUN"))
            self.assertEqual(publish(row),row)
        wrong_wait=copy.deepcopy(sides["port"].route)
        wrong_wait["stage"]="a01_ordinary_through_956"
        row=pair.worker_row(dict(sides,port=pair.owned(scope,"port",wrong_wait)),scope)
        self.assertEqual(row["port"],pair.refusal())
        self.assertEqual(row["status"],"NOT_RUN")

    def test_generated_entry_roles_and_independent_restores(self):
        for control in ("both","restore","open","terminate"):
            with self.subTest(control=control):
                self.exercise_roles(control)

    def exercise_roles(self,control):
        base=Path("/__generated_actor_pair__")
        game=base/"game"
        scope=object()
        example=roles(scope)
        obs=Mock()
        report=io.BytesIO()
        calls=[]
        pid={"calibration":11,"original":12,"port":13}

        @contextlib.contextmanager
        def owned(_obs,_run,name,role,*args,**options):
            calls.append(("launch",name,role,options))
            try:
                yield Mock(pid=pid[name]),str(pid[name]+90)
            finally:
                calls.append(("exit",name))
                if control=="terminate" and name=="original":
                    raise OSError("not publicly logged")

        def restore(run,folder,digest,**options):
            self.assertEqual((run,folder,digest,options),(base,game,"digest",{"nosync":True}))
            calls.append(("fresh",))
            if control=="restore" and calls.count(("fresh",))==2:
                raise OSError("not publicly logged")

        def original(_obs,_run,_game,process,xid,*,effects=False):
            self.assertEqual((process.pid,xid,effects),(12,"102",True))
            calls.append(("capture","original"))
            return example["original"].route

        def projected(_obs,_run,process,xid,*,nonce,passive):
            self.assertEqual((process.pid,xid,passive),(13,"103",port.capture_motion))
            self.assertRegex(nonce,r"^[0-9a-f]{32}$")
            calls.append(("capture","port"))
            return example["port"].route

        if control=="open":
            receipt=Mock(side_effect=[2,0])
        else:
            receipt=Mock(return_value=0)
        with patch.dict(os.environ,{"DISPLAY":":98"},clear=True), patch.object(h,"owned_role",owned), \
                patch.object(h,"private_child",return_value=0), patch.object(h,"role_receipt",receipt), \
                patch.object(Path,"unlink"), patch.object(h,"restore_game",restore), \
                patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(4,5))), \
                patch.object(cal,"calibrate"), patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
                patch.object(actor,"capture",original), patch.object(port_route,"capture_port",projected):
            result=h.capture_roles(obs,base,"godot",game,{},report,atlas=base/"atlas",original_digest="digest",
                                   virtual=True,matched_nosync=True,story_prefix=True,story_actor_pair=True)
        self.assertEqual(result,2)
        self.assertEqual(calls[:4],[("launch","calibration","original",{"virtual":True}),
                                   ("exit","calibration"),("fresh",),("launch","original","original",{"virtual":True})])
        row=json.loads(report.getvalue())
        self.assertEqual(publish(row),row)
        if control=="both":
            self.assertEqual(row["effects"]["blink"],"PORT_STATIC_IN_APERTURE")
        else:
            self.assertEqual(row["status"],"NOT_RUN")
            self.assertEqual(row["clock_policy"],"NOT_RUN")
        self.assertEqual(calls.count(("fresh",)),2)
        port_launch=next((x for x in calls if x[:2]==("launch","port")),None)
        if control=="restore":
            self.assertIsNone(port_launch)
            self.assertEqual(row["port"],pair.refusal("actor_pair_restore_before_port"))
        else:
            self.assertLess(calls.index(("exit","original")),calls.index(port_launch))
            self.assertEqual(set(port_launch[-1]),{"letter_state","clear_pair_nonce","port_room_state","port_actor_state"})
            self.assertEqual(calls[-2:],[("capture","port"),("exit","port")])
            if control=="terminate":
                self.assertEqual(row["original"],pair.refusal("actor_pair_role_scope"))
            elif control=="open":
                self.assertEqual(row["original"],pair.refusal("actor_pair_opening_prefix"))

    def test_worker15_rejects_monitor_and_verifies_fresh_zip_before_any_child(self):
        base=Path("/__generated_actor_pair__")
        game=base/"game"
        from hosted_story_env12_monitor import PRIVATE as MONITOR
        import opening_env12_audio_capture as audio

        env={h.STORY_PREFIX_WORKER:"15",h.MATCHED_NOSYNC_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"}
        own=Mock(st_mode=stat.S_IFDIR|0o700,st_uid=os.geteuid())
        expected={"reference_mode":"native-calibration","original_zip_sha256":"pin"}
        for blocked,symlinks in (({base/MONITOR},set()),(set(),{base/MONITOR}),
                                 ({game},set()),(set(),{game})):
            with self.subTest(blocked=blocked,symlinks=symlinks), patch.dict(os.environ,env,clear=True), \
                    patch.object(h,"pins",return_value=expected), patch.object(h,"private_child") as child, \
                    patch.object(h,"unpack") as unpack, patch.object(audio,"_monitor") as monitor, \
                    patch.object(Path,"stat",return_value=own), \
                    patch.object(Path,"exists",autospec=True,side_effect=lambda p:p in blocked), \
                    patch.object(Path,"is_symlink",autospec=True,side_effect=lambda p:p in symlinks):
                with self.assertRaisesRegex(ValueError,"missing fresh actor motion pair sandbox"):
                    h.inner(base,"godot")
                unpack.assert_not_called()
                monitor.assert_not_called()
                child.assert_not_called()

        for failure in (h.SourceStage.ARCHIVE_UNREADABLE,h.SourceStage.PIN_MISMATCH):
            with self.subTest(failure=failure), patch.dict(os.environ,env,clear=True), \
                    patch.object(h,"pins",return_value=expected), patch.object(Path,"stat",return_value=own), \
                    patch.object(Path,"exists",return_value=False), patch.object(Path,"is_symlink",return_value=False), \
                    patch.object(h,"unpack",side_effect=h.SourceFailure(failure)) as unpack, \
                    patch.object(h,"check_game") as binary, patch.object(h,"set_diagnostic_nosync") as sync, \
                    patch.object(h,"private_child") as child:
                with self.assertRaises(h.SourceFailure) as refusal:
                    h.inner(base,"godot")
                self.assertIs(refusal.exception.stage,failure)
                unpack.assert_called_once_with(base/"original_zip_sha256.zip",game,"pin")
                binary.assert_not_called()
                sync.assert_not_called()
                child.assert_not_called()

        order=[]
        def editor(*_args):
            order.append("editor")
            # Abort the mock positive at the very first child boundary.
            raise AssertionError("generated editor boundary")
        with patch.dict(os.environ,env,clear=True), patch.object(h,"pins",return_value=expected), \
                patch.object(Path,"stat",return_value=own), patch.object(Path,"exists",return_value=False), \
                patch.object(Path,"is_symlink",return_value=False), patch.object(h,"env_for",return_value={}), \
                patch.object(h,"unpack",side_effect=lambda *a:order.append("digest-and-extract")), \
                patch.object(h,"check_game",side_effect=lambda *a:order.append("exe-pin")), \
                patch.object(h,"set_diagnostic_nosync",side_effect=lambda *a:order.append("nosync")), \
                patch.object(h,"private_child",side_effect=editor):
            import sys
            sys.path.insert(0,str(h.ROOT/"tools/hosted_synthetic"))
            import observe
            with patch.object(observe,"enable_subreaper"), self.assertRaisesRegex(AssertionError,"generated editor"):
                h.inner(base,"godot")
        self.assertEqual(order,["digest-and-extract","exe-pin","nosync","editor"])

    def test_worker_admission_and_role_activation_fail_before_host(self):
        base=Path("/__generated_actor_pair__")
        candidate={h.STORY_PREFIX_WORKER:"15",h.MATCHED_NOSYNC_WORKER:"1","SR_OPENING_REAL_VIRTUAL":"1"}
        for bad in ({h.MATCHED_NOSYNC_WORKER:"0"},{h.ACTOR_EFFECTS_WORKER:"1"},{h.ENV12_ARM_WORKER:"no-click"},
                    {h.CACHE_ONLY_NAME:"1"},{"SR_OPENING_DRIVE_FILE_ID":"private"},{"PULSE_SINK":"private"}):
            with patch.dict(os.environ,candidate|bad,clear=True), self.assertRaises(ValueError):
                h.inner(base,"godot")
        common={"letter_state":True,"clear_pair_nonce":"0123456789abcdef"*2,"port_room_state":True,
                "port_actor_state":True}
        for side,extra in (("original",{}),("port",{"port_env12_state":True}),("port",{"letter_state":False}),
                           ("port",{"port_room_state":False}),("port",{"title_audio":True})):
            with self.assertRaises(ValueError), h.owned_role(Mock(),base,side,side,"godot",base,{},**(common|extra)):
                self.fail("wrong scope may not start")


if __name__ == "__main__":
    unittest.main()
