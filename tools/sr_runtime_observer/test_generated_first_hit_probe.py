"""Generated process, synthetic observations, and a separately rendered test scene."""
from contextlib import redirect_stdout
from dataclasses import replace
import io
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest import TestCase, mock, skipUnless

import generated_first_hit_probe as probe
import opening_free_play_first_hit as optics
import opening_native_first_l_offline as receipt
from opening_escape_stable import Unobserved
from test_opening_free_play_first_hit import Pixels
from test_opening_free_play_pair import frame

EXPECT = {
    "owned_press":"modeled_hit", "wrong_frame":"wrong_frame", "wrong_callback":"wrong_callback",
    "no_key":"no_key", "missed_key":"missed_key", "foreign_key":"foreign_key",
    "stale_after_call":"stale_after_call", "no_record_control":"no_record",
}


@skipUnless(sys.platform=="linux" and Path("/usr/bin/cc").is_file(),
            "requires the fixed local Linux system compiler")
class BuiltFixture(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.results=probe.collect(probe.CASES)
        cls.images=Pixels()

    def test_compiled_program_and_cli_only_return_fixed_enums(self):
        self.assertEqual({k:probe.classify(v) for k,v in self.results.items()},EXPECT)
        child=subprocess.run([sys.executable,"-B",str(Path(probe.__file__))],
                             check=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=25,
                             env={**os.environ,"SR_EXE":"/refuse/anything/SR.exe","CFLAGS":"private_secret"})
        self.assertEqual(json.loads(child.stdout),EXPECT)
        self.assertEqual(child.stderr,b"")
        self.assertNotIn(b"private_secret",child.stdout)
        self.assertNotIn(b"GFH1",child.stdout)

    def test_generated_positive_does_not_require_linux_seal_bindings(self):
        with mock.patch.dict(sys.modules,{"fcntl":None}):
            result=probe.collect(("owned_press",))
        self.assertEqual(probe.classify(result["owned_press"]),"modeled_hit")

    def test_wrong_frame_matches_payload_but_not_the_active_callback_frame(self):
        normal=self.results["owned_press"][2]
        wrong=self.results["wrong_frame"][2]
        self.assertEqual(replace(normal,exact_frame=0),wrong)
        self.assertEqual((normal.exact_frame,wrong.exact_frame),(1,0))

    def test_different_callback_and_later_state_do_not_replace_bracketed_exit(self):
        tab=self.results["wrong_callback"]
        self.assertEqual((tab[2].call,tab[3].call),(1,2))
        self.assertEqual((tab[2].exact_frame,tab[3].exact_frame),(1,1))
        after=self.results["stale_after_call"][-1]
        real=self.results["owned_press"][-1]
        self.assertEqual((after.score,after.draw),(real.score,real.draw))
        self.assertNotEqual(after.previous,real.previous)
        self.assertEqual((after.call,after.exact_frame),(0,0))
        no_record=self.results["no_record_control"][-1]
        self.assertEqual((no_record.score,no_record.draw),(real.score,real.draw))
        self.assertEqual((no_record.phase,no_record.exact_frame),(probe.CONTROL_DONE,0))

    def test_live_stack_cursor_and_previous_object_remain_distinct_until_exit(self):
        _,_,before,after=self.results["owned_press"]
        self.assertEqual((before.phase,after.phase),(probe.ENTER,probe.EXIT))
        self.assertEqual((before.current,after.current),(99300,99300))
        self.assertEqual((before.previous,after.previous),(98300,98300))
        self.assertEqual((before.slot,before.tier,after.tier,after.draw),(0,3,-1,5))

    def test_judgment_and_separate_bounce_flat_disappearance_pixels_remain_independent(self):
        r=self.images
        scenario=probe.offline_inputs(self.results["owned_press"])
        entry=[frame(t,r.first.sample(x)) for t,x in ((100,629),(162,616),(224,603))]
        approach=[frame(t,r.render(x)) for t,x in ((1810,258),(1853,247),(1886,241))]
        for mode,want in (("bounce",optics.BOUNCE),("flat",optics.FROZEN_Y),("gone",optics.NO_NOTE)):
            x=(238,232,226,219,213,205,198) if mode!="gone" else (None,)*7
            dy=(16,12,8,4,0,0,0) if mode=="bounce" else (0,)*7
            images=[frame(t,r.render(pos,off,35)) for t,pos,off in
                    zip((1916,1943,1975,2008,2040,2080,2114),x,dy,strict=True)]
            got=receipt.reconcile(r.ref,*scenario,entry,approach,images)
            self.assertEqual(got,receipt.Result("offline_fixture_consistent","great",35,want))
        wrong=[frame(t,r.render(pos,off,8)) for t,pos,off in
               zip((1916,1943,1975,2008,2040,2080,2114),x,dy,strict=True)]
        with self.assertRaisesRegex(Unobserved,"first_l_optical_score"):
            receipt.reconcile(r.ref,*scenario,entry,approach,wrong)


class Refusal(TestCase):
    def test_paths_and_extra_input_never_reach_subprocess(self):
        for args in (["SR.exe"],["/game/SR.exe"],["owned_press","/proc/self/exe"],
                     ["owned_press","owned_press"],["--exe","owned_press"]):
            output=io.StringIO()
            with redirect_stdout(output), mock.patch.object(probe.subprocess,"run") as launch:
                self.assertEqual(probe.main(args),2)
                launch.assert_not_called()
            self.assertEqual(json.loads(output.getvalue()),{"generated_first_hit":"scope_refused"})

    def test_unpinned_source_cannot_be_compiled_or_executed(self):
        if not Path("/usr/bin/cc").exists():
            self.skipTest("only test checked system compiler scope")
        with TemporaryDirectory() as d:
            source=Path(d)/"fixture.c"
            for data in (b"MZ\x00\x00",probe.SOURCE.read_bytes()+b"\n"):
                source.write_bytes(data)
                with mock.patch.object(probe,"SOURCE",source),mock.patch.object(probe.subprocess,"run") as launch:
                    with self.assertRaisesRegex(probe.Refused,"scope_refused"):
                        probe.collect(("owned_press",))
                    launch.assert_not_called()

    @skipUnless(sys.platform=="linux" and Path("/usr/bin/cc").is_file(),"requires local system compiler")
    def test_wrong_compiled_payload_or_symlink_never_launches(self):
        for linked in (False,True):
            def wrong_output(argv, **kwargs):
                self.assertEqual(argv[-1],"fixture")
                dest=Path(kwargs["cwd"])/"fixture"
                if linked:
                    dest.symlink_to("/proc/self/exe")
                else:
                    dest.write_bytes(b"MZ"+b"0"*1500)
            with mock.patch.object(probe.subprocess,"run",side_effect=wrong_output) as process:
                with self.assertRaises((OSError,probe.Refused)):
                    probe.collect(("owned_press",))
                process.assert_called_once()

    def test_private_wire_is_bounded_fixed_and_rejects_unverified_fields(self):
        for wire in (b"MZ\n",b"GFH1\nsecret-path\n",b"GFH1\n"+b"0 "*15+b"\n",b"a"*2049,
                     b"GFH1\n"+b"0 "*14+b"0"):
            with self.assertRaisesRegex(probe.Refused,"scope_refused"):
                probe.capture(wire)
        self.assertEqual(probe.classify([object()]),"scope_refused")
