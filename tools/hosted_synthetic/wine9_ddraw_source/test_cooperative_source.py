"""Generated protocol replay and a mocked outer entry point; no Wine launch."""
from dataclasses import replace
from pathlib import Path
from unittest import TestCase
from unittest.mock import patch
import io
from contextlib import redirect_stdout

from check_wine_ddraw import DirectDrawTrace
from ddraw_execution_trace import Event
import run_visual_baseline as launcher

OWNER, WORKER = 0xab,0xcd
Q = Event(OWNER,0xcc,"queue",1,1)
C = Event(OWNER,WORKER,"copy")
R = Event(OWNER,WORKER,"worker_return")
OFF = (Q,C,Q,C,R)
TRACE = b"1.000:00ab:00cd:trace:urgalddraw:swapchain_gdi_frontbuffer_updated "
SOURCE = TRACE + b"generation 4 source color_next sysmem_valid 1."
DEST = TRACE + b"generation 4 destination owned copy true."
TITLE = {"positive":"retained_black","nosync":"next_color"}


class Receipt(TestCase):
    def replay(self, rows=((SOURCE,7),(DEST,7)), *, trace=OFF+(Q,C,R), boundary=len(OFF), phase=True, partial=False):
        from ddraw_cooperative_receipt import SourceReceipt
        proof = SourceReceipt()
        if phase:
            proof.begin(OWNER,boundary,partial=partial)
        for row,index in rows:
            proof.feed(row,index)
        return proof.receipt(trace,positive=phase)

    def test_actual_generated_api_boundary_shapes(self):
        for label,expected in ((b"color_next","source_next_color"),(b"matches_prior_black","source_prior_black"),
                               (b"other","source_other")):
            self.assertEqual(self.replay(((SOURCE.replace(b"color_next",label),7),(DEST,7))),expected)
        self.assertEqual(self.replay((),phase=False),"channel_quiet")
        self.assertEqual(self.replay(((SOURCE,7),),phase=False),"source_unverified")

    def test_owner_source_location_duplicate_wrong_phase_and_incomplete_fail_closed(self):
        variants = [(SOURCE.replace(a,b),DEST) for a,b in (
            (b":00ab:",b":00ac:"),(b":00cd:",b":00cf:"),(b"generation 4",b"generation 3"),
            (b"sysmem_valid 1",b"sysmem_valid 0"),(b"color_next",b"unverified"),
            (b"swapchain_gdi_frontbuffer_updated",b"foreign_copy"))]
        variants += [(SOURCE,DEST.replace(a,b)) for a,b in ((b"owned",b"unverified"),(b"true",b"false"))]
        variants += [(SOURCE,), (DEST,SOURCE), (SOURCE,DEST,DEST)]
        for variant in variants:
            with self.subTest(variant=variant):
                self.assertEqual(self.replay(tuple((row,7) for row in variant)),"source_unverified")
        for index in (0,5,6,8,9):
            self.assertEqual(self.replay(((SOURCE,index),(DEST,7))),"source_unverified")
        for backend in (OFF+(Q,C),OFF+(replace(Q,interval=0),C,R),OFF+(Q,C,replace(R,tid=0xcf))):
            self.assertEqual(self.replay(trace=backend),"source_unverified")
        self.assertEqual(self.replay(partial=True),"source_unverified")

    def test_transport_parser_rejects_phase_leak_after_arming(self):
        trace = DirectDrawTrace(detail=True,cooperative=True)
        trace.arm()
        trace.feed(SOURCE+b"\n")
        self.assertTrue(trace.source.tainted)


class EntryPoint(TestCase):
    def mock_entry(self, *, wrong=False, off_fail=False):
        calls = []
        def collect(child, fixture, profile, sequence, *, detail, private_runtime, cooperative):
            calls.append((sequence,profile,cooperative,child.name))
            if not cooperative:
                return "wrong_window" if off_fail and sequence=="no-withhold" else TITLE[profile]
            return (("next_color" if wrong else "retained_black"),"source_next_color") if profile=="positive" else (
                "next_color","channel_quiet")
        import tempfile
        with tempfile.TemporaryDirectory() as root, patch.object(launcher,"private_environment",return_value=Path(root)), (
             patch.object(launcher,"Runtime")),patch.object(launcher.signal,"signal"), (
             patch.object(launcher.observe,"enable_subreaper")),patch.object(launcher.visual,"collect",side_effect=collect):
            out = io.StringIO()
            with redirect_stdout(out):
                status = launcher.main(["--cooperative"])
        return status,out.getvalue(),calls

    def test_both_disabled_seal_before_instrumented_ab(self):
        status,out,calls = self.mock_entry()
        self.assertEqual(status,0)
        self.assertEqual(len(calls),8)
        self.assertEqual([on for _,_,on,_ in calls],[False]*4+[True]*4)
        self.assertEqual(len({name for *_,name in calls}),8)
        self.assertEqual(out.count(":source_next_color\n"),2)

    def test_no_probing_on_failed_disabled_oracle_or_claim_on_changed_optics(self):
        status,out,calls = self.mock_entry(off_fail=True)
        self.assertEqual(status,1)
        self.assertEqual(len(calls),4)
        self.assertIn(":not_run_disabled_control",out)
        status,out,_ = self.mock_entry(wrong=True)
        self.assertEqual(status,1)
        self.assertIn(":probe_perturbation",out)
        self.assertNotIn("source_next_color",out)
