"""Generated admission/receipt checks only; no protected data or launch."""
import os
from pathlib import Path
import stat
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import hosted_opening_port_seed as gate


class PortSeedGateTest(unittest.TestCase):
    def admissible(self):
        return {**gate.GITHUB_SCOPE,**gate.FIXED_OPTIONS,gate.KEY_NAME:"generated-not-real"}

    def test_requires_exact_owner_main_manual_cache_nosync_and_no_other_flags(self):
        env=self.admissible()
        gate.verify_scope(env,[gate.MODE])
        for key in (*gate.GITHUB_SCOPE,*gate.FIXED_OPTIONS):
            for replacement in ("","unknown"):
                with self.subTest(key=key,replacement=replacement),self.assertRaises(gate.Refused):
                    gate.verify_scope(dict(env,**{key:replacement}),[gate.MODE])
        for key in (*gate.AMBIENT,"SR_OPENING_DRIVE_FILE_ID","SR_OPENING_EXPECTED_DRIVE_ID_SHA256",
                    "SR_OPENING_REFS_DRIVE_FILE_ID","SR_OPENING_ACTOR_EFFECTS","SR_OPENING_ENV12_ARM",
                    "SR_OPENING_SEAL_ENABLED","SR_OPENING_WORKER_STORY_PREFIX"):
            with self.subTest(extra=key), self.assertRaisesRegex(gate.Refused,"extra_scope_refused"):
                gate.verify_scope(dict(env,**{key:""}),[gate.MODE])
        for args in ([],["real"],[gate.MODE,"--game","elsewhere"]):
            with self.subTest(args=args),self.assertRaisesRegex(gate.Refused,"mode_refused"):
                gate.verify_scope(env,args)

    def test_restore_miss_or_rejected_pin_never_reaches_runtime(self):
        temp,run=Path("/fixed/temp"),Path("/fixed/run")
        env=self.admissible()
        with patch.object(gate,"pins",return_value={"original_zip_sha256":"0"*64}),\
             patch.object(gate,"OriginalCache") as cache, patch.object(gate,"unpack") as unpack,\
             patch.object(gate,"check_game") as check, patch.object(gate,"set_diagnostic_nosync") as nosync,\
             patch.object(Path,"unlink") as unlink:
            cache.return_value.restore.return_value=False
            with self.assertRaisesRegex(gate.Refused,"cache_unverified"):
                gate.prepare(temp,run,env)
            cache.return_value.restore.assert_called_once_with(run/"original.zip")
            self.assertNotIn(gate.KEY_NAME,env)
            self.assertFalse(unpack.called or check.called or nosync.called or unlink.called)
            cache.return_value.restore.return_value=True
            unpack.side_effect=ValueError("pinned archive refused")
            with self.assertRaises(ValueError):
                gate.prepare(temp,run,self.admissible())
            unlink.assert_called_once_with(missing_ok=True)
            self.assertFalse(check.called or nosync.called)

    def test_source_is_only_data_and_nosync_uses_existing_exact_verifier(self):
        temp,run=Path("/fixed/temp"),Path("/fixed/run")
        node=SimpleNamespace(st_mode=stat.S_IFREG|0o700,st_uid=os.geteuid(),st_nlink=1)
        with patch.object(gate,"pins",return_value={"original_zip_sha256":"0"*64}),\
             patch.object(gate,"OriginalCache") as cache, patch.object(gate,"unpack"),\
             patch.object(gate,"check_game") as check,patch.object(gate,"set_diagnostic_nosync") as nosync,\
             patch.object(gate,"fresh_game") as fresh,patch.object(Path,"unlink") as unlink,\
             patch.object(Path,"lstat",return_value=node):
            with self.assertRaisesRegex(gate.Refused,"data_only_source_refused"):
                gate.prepare(temp,run,self.admissible())
            check.assert_called_once_with(run/"game")
            unlink.assert_called_once_with(missing_ok=True)
            self.assertFalse(nosync.called or fresh.called)
            node.st_mode=stat.S_IFREG|0o600
            self.assertEqual(gate.prepare(temp,run,self.admissible()),run/"game")
            nosync.assert_called_once_with(run/"game")
            fresh.assert_called_once_with(run/"game",gate.diagnostic_nosync_ini)
            self.assertEqual(cache.return_value.restore.call_count,2)

    def test_receipt_proves_only_exact_single_success_and_exit(self):
        clean=gate.SUCCESS
        self.assertEqual(gate.verified_result(0,clean),"seed_transferred")
        for rc,raw in ((1,clean),(2,clean),(0,clean*2),(0,b"prefix "+clean),
                       (0,clean.replace(b"1162",b"1184")),(0,b""),(0,clean.replace(b"NONE",b"ONE")),
                       (1,b"PORT_A01_GODOT_GRAPHICAL=NOT_RUN reason=secret_details\n")):
            self.assertEqual(gate.verified_result(rc,raw),"child_exit_or_report_unverified")
        self.assertEqual(gate.verified_result(1,b"PORT_A01_GODOT_GRAPHICAL=NOT_RUN reason=fixture_x_start\n"),
                         "private_display_unverified")


if __name__=="__main__":
    unittest.main()
