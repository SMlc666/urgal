"""Generated protocol replay and a mocked outer entry point; no Wine launch."""
from dataclasses import replace
from pathlib import Path
from unittest import TestCase
from unittest.mock import patch
import io
import re
import subprocess
import sys
from contextlib import redirect_stdout

import run_visual_baseline as launcher
from check_wine_ddraw import DirectDrawTrace
from ddraw_execution_trace import Event

OWNER, WORKER = 0xab,0xcd
Q = Event(OWNER,0xcc,"queue",1,1)
C = Event(OWNER,WORKER,"copy")
R = Event(OWNER,WORKER,"worker_return")
OFF = (Q,C,Q,C,R)
TRACE = b"1.000:00ab:00cd:trace:urgalddraw:swapchain_gdi_frontbuffer_updated "
SOURCE = TRACE + b"generation 4 source color_next sysmem_valid 1 layout verified."
DEST = TRACE + b"generation 4 destination owned copy true."
TITLE = {"positive":"retained_black","nosync":"next_color"}


class Receipt(TestCase):
    def replay(self, rows=((SOURCE,7),(DEST,7)), *, trace=OFF+(Q,C,R), boundary=len(OFF), phase=True, partial=False, diagnostic=False):
        from ddraw_cooperative_receipt import SourceReceipt
        proof = SourceReceipt()
        if phase:
            proof.begin(OWNER,boundary,partial=partial)
        for row,index in rows:
            proof.feed(row,index)
        return (proof.assess if diagnostic else proof.receipt)(trace,positive=phase)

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

    def test_phase_four_refusals_distinguish_missing_messages_join_and_api_predicates(self):
        cases = (
            ((), "markers_absent"),
            (((SOURCE,7),), "marker_partial"),
            (((DEST,7),(SOURCE,7)), "marker_invalid"),
            (((SOURCE,6),(DEST,7)), "marker_unjoined"),
            (((SOURCE.replace(b"color_next sysmem_valid 1 layout verified", b"unverified sysmem_valid 0 layout not_checked"),7),
              (DEST.replace(b"owned",b"unverified"),7)), "destination_unowned"),
            (((SOURCE,7),(DEST.replace(b"true",b"false"),7)), "copy_failed"),
            (((SOURCE.replace(b"color_next sysmem_valid 1 layout verified",
                              b"unverified sysmem_valid 0 layout not_checked"),7),(DEST,7)), "sysmem_invalid"),
            (((SOURCE.replace(b"color_next",b"unverified"),7),(DEST,7)), "marker_invalid"),
            (((SOURCE.replace(b"layout verified",b"layout arbitrary"),7),(DEST,7)), "marker_invalid"),
            (((SOURCE.replace(b"color_next sysmem_valid 1 layout verified",
                              b"unverified sysmem_valid 1 layout source_allocation_pointer"),7),(DEST,7)), "marker_invalid"),
            (((SOURCE.replace(b"layout verified",b"layout create_extent"),7),(DEST,7)), "marker_invalid"),
        )
        for rows,reason in cases:
            with self.subTest(reason=reason):
                self.assertEqual(self.replay(rows,diagnostic=True),("source_unverified",reason))
        self.assertEqual(self.replay(trace=OFF+(Q,C),diagnostic=True),("source_unverified","worker_unjoined"))
        self.assertEqual(self.replay(diagnostic=True),("source_next_color","verified"))
        from ddraw_cooperative_receipt import LAYOUT_FAILURES
        for reason in LAYOUT_FAILURES:
            row = SOURCE.replace(b"color_next",b"unverified").replace(b"verified.",reason.encode()+b".")
            with self.subTest(reason=reason):
                self.assertEqual(self.replay(((row,7),(DEST,7)),diagnostic=True),
                                 ("source_unverified","layout_"+reason))

    def test_lifetime_requires_exact_refusal_join_and_fixed_labels(self):
        from ddraw_cooperative_receipt import CREATION_TAG_REFUSAL, SourceReceipt
        source = SOURCE.replace(b"color_next sysmem_valid 1 layout verified",
                                b"unverified sysmem_valid 1 layout source_allocation_pointer_creation_tag")
        combined = DEST[:-1]+b" lifetime released_address_reused active back_owner."
        present = combined.replace(b"released_address_reused",b"released_before_guard_present_discard")
        unattributed = combined.replace(b"released_address_reused",b"released_before_guard_unattributed")
        for s,d,at,want in ((source,combined,7,"released_address_reused"),
                            (source,present,7,"released_before_guard_present_discard"),
                            (source,unattributed,7,"released_before_guard_unattributed"),
                            (source,present.replace(b"before_guard",b"after_guard"),7,None),
                            (SOURCE,present,7,None),
                            (source,present,8,None),
                            (SOURCE,combined,7,None),
                            (source,combined.replace(b"true",b"false"),7,None),
                            (source,combined.replace(b"back_owner",b"0x123"),7,None),
                            (source,combined.replace(b"back_owner",b"ambiguous"),7,None),
                            (source,combined.replace(b":00cd:",b":00cf:"),7,None),
                            (source,combined,8,None)):
            with self.subTest(destination=d,position=at):
                proof = SourceReceipt()
                proof.begin(OWNER,len(OFF))
                proof.feed(s,7)
                proof.feed(d,at)
                verdict = proof.assess(OFF+(Q,C,R),positive=True)
                lifetime = proof.qualified_lifetime(verdict)
                if want:
                    self.assertEqual(verdict,("source_unverified",CREATION_TAG_REFUSAL))
                    self.assertEqual(lifetime,(want,"back_owner"))
                else:
                    self.assertIsNone(lifetime)

    def test_discard_ordinal_requires_both_prior_gdi_workers(self):
        from ddraw_cooperative_receipt import CREATION_TAG_REFUSAL, SourceReceipt
        source = SOURCE.replace(b"color_next sysmem_valid 1 layout verified",
                                b"unverified sysmem_valid 1 layout source_allocation_pointer_creation_tag")
        gl = Event(OWNER,WORKER,"gl_context",3)
        fallback = Event(OWNER,WORKER,"fallback")
        gl_tail = Event(OWNER,WORKER,"gl_tail")
        other_backend = (Q,C,Q,gl,fallback,gl_tail,R)
        for earlier,want in ((OFF,True), (other_backend,False)):
            for suffix in ("first","second"):
                with self.subTest(earlier=earlier,suffix=suffix):
                    label = "released_before_guard_present_discard_"+suffix
                    dst = DEST[:-1]+b" lifetime "+label.encode()+b" active back_owner."
                    proof = SourceReceipt()
                    proof.begin(OWNER,len(earlier))
                    proof.feed(source,len(earlier)+2)
                    proof.feed(dst,len(earlier)+2)
                    verdict = proof.assess(earlier+(Q,C,R),positive=True)
                    if want:
                        self.assertEqual(verdict,("source_unverified",CREATION_TAG_REFUSAL))
                        self.assertEqual(proof.qualified_lifetime(verdict),(label,"back_owner"))
                    else:
                        self.assertEqual(verdict,("source_unverified","phase_unjoined"))
                        self.assertIsNone(proof.qualified_lifetime(verdict))

    def test_ingress_witness_requires_prior_route_and_matching_active_owner(self):
        from ddraw_cooperative_receipt import CREATION_TAG_REFUSAL, SourceReceipt
        source = SOURCE.replace(b"color_next sysmem_valid 1 layout verified",
                                b"unverified sysmem_valid 1 layout source_allocation_pointer_creation_tag")
        report = DEST[:-1]+b" lifetime released_first_ingress_active active back_owner."
        for s,d,want in ((source,report,True),
                         (SOURCE,report,False),
                         (source,report.replace(b"back_owner",b"front_owner"),False),
                         (source,report.replace(b"back_owner",b"untracked"),False),
                         (source,report.replace(b"copy true",b"copy false"),False)):
            with self.subTest(destination=d):
                proof = SourceReceipt()
                proof.begin(OWNER,len(OFF))
                proof.feed(s,7)
                proof.feed(d,7)
                verdict = proof.assess(OFF+(Q,C,R),positive=True)
                if want:
                    self.assertEqual(verdict,("source_unverified",CREATION_TAG_REFUSAL))
                    self.assertEqual(proof.qualified_lifetime(verdict),("released_first_ingress_active","back_owner"))
                else:
                    self.assertIsNone(proof.qualified_lifetime(verdict))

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
            return (("next_color" if wrong else "retained_black"),"source_next_color","verified") if profile=="positive" else (
                "next_color","channel_quiet","verified")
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
        self.assertEqual(out.count(":next_color:channel_quiet:verified\n"),2)
        self.assertEqual(out.count(":retained_black:source_next_color:verified\n"),2)

    def test_no_probing_on_failed_disabled_oracle_or_claim_on_changed_optics(self):
        status,out,calls = self.mock_entry(off_fail=True)
        self.assertEqual(status,1)
        self.assertEqual(len(calls),4)
        self.assertIn(":not_run_disabled_control",out)
        status,out,_ = self.mock_entry(wrong=True)
        self.assertEqual(status,1)
        self.assertIn(":probe_perturbation",out)
        self.assertNotIn("source_next_color",out)


class GeneratedSubprocess(TestCase):
    def test_entry_point_filters_active_refusal_and_keeps_independent_nosync(self):
        # A disposable generated child exercises both sequences, output
        # capture, and real shell allow-listing. It cannot start Wine.
        program = """
import run_visual_baseline as bridge
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

def collect(child, fixture, profile, sequence, *, detail, private_runtime, cooperative):
    print("fixture raw path /tmp/private-file")
    if not cooperative:
        return {"positive":"retained_black","nosync":"next_color"}[profile]
    if profile == "positive":
        if sequence == "baseline":
            return ("retained_black","source_unverified","layout_source_allocation_pointer_creation_tag")
        raise bridge.visual.StageError("raw stage message /tmp/private-file")
    return ("next_color","channel_quiet","verified")

with TemporaryDirectory() as work, patch.object(bridge,"private_environment",return_value=Path(work)), \
     patch.object(bridge,"Runtime"),patch.object(bridge.observe,"enable_subreaper"), \
     patch.object(bridge.visual,"collect", side_effect=collect):
    raise SystemExit(bridge.main(["--cooperative"]))
"""
        folder = Path(__file__).resolve().parent
        raw = subprocess.run([sys.executable,"-B","-c",program], cwd=folder, capture_output=True,
                             text=True, timeout=15)
        self.assertEqual(raw.returncode,1,raw.stderr)
        self.assertNotIn("private-file",raw.stdout + raw.stderr)
        expected = [
            "SYNTH_CUSTOM_DDRAW_ACTIVE=baseline:positive:retained_black:source_unverified:layout_source_allocation_pointer_creation_tag",
            "SYNTH_CUSTOM_DDRAW_ACTIVE=baseline:nosync:next_color:channel_quiet:verified",
            "SYNTH_CUSTOM_DDRAW_ACTIVE=no-withhold:positive:not_observed:source_unverified:internal",
            "SYNTH_CUSTOM_DDRAW_ACTIVE=no-withhold:nosync:next_color:channel_quiet:verified",
        ]
        self.assertEqual([row for row in raw.stdout.splitlines() if "_ACTIVE=" in row],expected)
        self.assertEqual(raw.stdout.count(":REPRODUCED_DISABLED\n"),2)
        self.assertEqual(raw.stdout.count(":source_unverified\n"),2)
        # Use exactly the hosted relay's anchored allow-list (no chroot,
        # host Wine, Actions metadata, or install), including forged lines.
        shell = (folder/"hosted-build-noble-i386.sh").read_text().splitlines()
        line, = (row.strip() for row in shell if "-e 'SYNTH_CUSTOM_DDRAW_ACTIVE=" in row)
        relayed = subprocess.run(["bash","-c","grep -Ex " + line.removesuffix(chr(92))],
                                input=raw.stdout + expected[0] + " /tmp/secret\n"
                                + expected[1].replace("verified","/tmp/secret") + "\n",
                                capture_output=True,text=True,timeout=10,check=True)
        self.assertEqual(relayed.stdout.splitlines(),expected)

    def test_lifetime_public_line_requires_both_positive_join_and_quiet_nosync(self):
        from ddraw_cooperative_receipt import CREATION_TAG_REFUSAL
        folder = Path(__file__).resolve().parent
        line, = (r.strip() for r in (folder/"hosted-build-noble-i386.sh").read_text().splitlines()
                 if "-e 'SYNTH_CUSTOM_DDRAW_LIFETIME=" in r and "released_first_ingress_active" not in r)
        ingress_line, = (r.strip() for r in (folder/"hosted-build-noble-i386.sh").read_text().splitlines()
                         if "-e 'SYNTH_CUSTOM_DDRAW_LIFETIME=" in r and "released_first_ingress_active" in r)
        ingress = "SYNTH_CUSTOM_DDRAW_LIFETIME=baseline:positive:released_first_ingress_active:back_owner"
        ingress_relay = subprocess.run(["bash","-c","grep -Ex " + ingress_line.removesuffix(chr(92))],
                                       input="\n".join([ingress,ingress.replace("back_owner","front_owner"),""]),
                                       capture_output=True,text=True,timeout=10,check=True)
        self.assertEqual(ingress_relay.stdout.splitlines(),[ingress])
        control = "SYNTH_CUSTOM_DDRAW_LIFETIME=baseline:positive:released_before_guard_present_discard:back_owner"
        relayed = subprocess.run(["bash","-c","grep -Ex " + line.removesuffix(chr(92))],
                                 input=control+"\n"+control.replace("back_owner","0x16")+"\n"
                                 +control.replace("positive","nosync")+"\n",
                                 capture_output=True,text=True,timeout=10,check=True)
        self.assertEqual(relayed.stdout, control+"\n")
        lines = [control.replace("discard:",f"discard_{suffix}:") for suffix in ("first","second")]
        relayed = subprocess.run(["bash","-c","grep -Ex " + line.removesuffix(chr(92))],
                                 input="\n".join(lines+[control.replace("discard:","discard_third:"),""]),
                                 capture_output=True,text=True,timeout=10,check=True)
        self.assertEqual(relayed.stdout.splitlines(),lines)
        for optical,nosync,lifetime,wanted in (
                ("retained_black",("next_color","channel_quiet","verified"),
                 ("released_before_guard_present_discard","back_owner"),True),
                ("retained_black",("next_color","channel_quiet","verified"),
                 ("released_before_guard_unattributed","back_owner"),True),
                ("retained_black",("next_color","channel_quiet","verified"),("released_address_reused","back_owner"),True),
                ("next_color",("next_color","channel_quiet","verified"),("released_address_reused","back_owner"),False),
                ("retained_black",("next_color","source_unverified","marker_invalid"),("released","front_owner"),False),
                ("retained_black",("next_color","channel_quiet","verified"),("released","0x123"),False)):
            active = ("source_unverified",CREATION_TAG_REFUSAL,lifetime)
            observed = []
            report = []
            status = launcher.controlled_source(
                lambda name, **_: (optical,*active) if name == "positive" else nosync,
                lambda *row: observed.append(row), lambda *row: report.append(row))
            self.assertNotIn(status,launcher.SOURCE_KINDS)
            self.assertEqual(report,[lifetime] if wanted else [])
            if wanted:
                self.assertEqual(observed[0],("positive","retained_black","source_unverified",CREATION_TAG_REFUSAL))

    def test_exact_wine_labels_match_private_parser_and_public_relay(self):
        from ddraw_cooperative_receipt import LAYOUT_FAILURES
        folder = Path(__file__).resolve().parent
        patch_text = (folder/"wine-noble-cooperative-source.patch").read_text()
        c_labels = set(re.findall(r'^\+ +(?:\*layout|dc_info->urgal_ddraw_source.refused) = "([a-z_]+)";$',
                                  patch_text,re.M))
        c_labels.update(re.findall(r'^\+ +\*layout = .* \? "([a-z_]+)" : "verified";$',patch_text,re.M))
        header = (folder/"urgal_ddraw_source565.h").read_text()
        c_labels.update(re.findall(r'^ +return "(source_allocation_pointer_[a-z_]+)";$',header,re.M))
        self.assertEqual(c_labels,LAYOUT_FAILURES)
        line, = (row.strip() for row in (folder/"hosted-build-noble-i386.sh").read_text().splitlines()
                 if "-e 'SYNTH_CUSTOM_DDRAW_ACTIVE=" in row)
        rows = [f"SYNTH_CUSTOM_DDRAW_ACTIVE=baseline:positive:retained_black:source_unverified:layout_{label}"
                for label in sorted(LAYOUT_FAILURES)]
        scoped = subprocess.run(["bash","-c","grep -Ex " + line.removesuffix(chr(92))],
                                input="\n".join(rows)+"\n",capture_output=True,text=True,timeout=10,check=True)
        self.assertEqual(scoped.stdout.splitlines(),rows)

    def test_real_launcher_refuses_without_actions_or_runtime(self):
        folder = Path(__file__).resolve().parent
        raw = subprocess.run([sys.executable,"-B",folder/"run_visual_baseline.py","--cooperative"],
                            cwd=folder,env={},capture_output=True,text=True,timeout=15)
        self.assertEqual(raw.returncode,1,raw.stderr)
        self.assertEqual(raw.stdout.count(":not_run_disabled_control\n"),2)
        self.assertNotIn("_ACTIVE=",raw.stdout)
