"""Asset-free tests; no Wine process, X display, package install or cold receipt."""
import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import run_visual_baseline as bridge
import check_wine_ddraw as visual
import observe

BLACK = "agree:root=black:desktop=black:client=black"
WORKER = "queued:backend=gdi_copy_entry:worker_return=yes:gl_tail=unobserved"


class Visual(unittest.TestCase):
    def test_exact_root_desktop_and_client_needed(self):
        self.assertEqual(visual.classify_disabled_positive("valid_bracket_only:last=black",
            [BLACK,BLACK],WORKER),"retained_black")
        for detail in ("not_sampled:last=unavailable","unavailable_only:last=unavailable",
                       "mixed_availability:last=black","valid_bracket_only:last=other"):
            self.assertEqual(visual.classify_disabled_positive(detail,[BLACK,BLACK],WORKER),
                             "stage4_pixels_unverified")
        for samples in ([],[BLACK],[BLACK,"focus_unverified"],[BLACK,"root_unstable"],[BLACK,
                "drawable_divergence:root=black:desktop=black:client=next_color"]):
            self.assertEqual(visual.classify_disabled_positive("valid_bracket_only:last=black",samples,WORKER),
                             "stage4_pixels_unverified")
        self.assertEqual(visual.classify_disabled_positive("valid_bracket_only:last=black",
            [BLACK,BLACK],"no_positive_queue"),"stage4_worker_unverified")

    def test_pair_keeps_profile_sides_distinct(self):
        for pos,nos,expected in (
                ("retained_black","next_color","REPRODUCED_DISABLED"),
                ("retained_black","not_observed","NOT_COMPARABLE"),
                ("retained_black","retained_black","NOT_COMPARABLE"),
                ("next_color","next_color","NOT_COMPARABLE"),
                ("stage4_pixels_unverified","next_color","NOT_COMPARABLE")):
            with self.subTest(pos=pos,nos=nos):
                actual, label=bridge.paired({"positive":pos,"nosync":nos}.__getitem__)
                self.assertEqual(actual,{"positive":pos,"nosync":nos})
                self.assertEqual(label,expected)

    def test_wrong_loaded_module_refusal_comes_before_any_visual(self):
        with tempfile.TemporaryDirectory() as folder, observe.input_trace(Path(folder),"generated") as receipt:
            os.pwrite(receipt.fd,b"blocked:custom_module_identity\n",0)

            def role(name):
                return visual.fixture_receipt(receipt,0) if name=="positive" else "next_color"

            rows,label=bridge.paired(role)
            self.assertEqual(rows,{"positive":"wrong_module","nosync":"next_color"})
            self.assertEqual(label,"NOT_COMPARABLE")

    def test_known_hwnd_cannot_borrow_another_trace_window(self):
        trace = visual.DirectDrawTrace()
        trace.feed(b"1.000:00ab:00cc:trace:x11drv:map_window win 00010003/80002.\n"
                   b"1.001:00ab:00cc:trace:ddraw:ddraw7_SetCooperativeLevel iface 1, window 00010003, flags 0x11.\n")

        def role(name):
            return visual.route_proof(trace,0x80002,0x10002) if name=="positive" else "next_color"

        rows,label=bridge.paired(role)
        self.assertEqual(rows,{"positive":"wrong_window","nosync":"next_color"})
        self.assertEqual(label,"NOT_COMPARABLE")

    def test_manifest_rejects_missing_duplicate_and_wrong_module(self):
        spec = "".join("a"*64 + "  " + name + "\n" for name in sorted(bridge.FILES)).encode()
        self.assertEqual(set(bridge.parse_manifest(spec)),bridge.FILES)
        for candidate in (spec[:-1],spec.replace(bridge.MODULE.encode(),b"tmp/stock.dll"),
                          spec+b"a"*64+b"  "+bridge.MODULE.encode()+b"\n",
                          spec.split(b"\n",1)[1]):
            with self.assertRaisesRegex(ValueError,"manifest"):
                bridge.parse_manifest(candidate)

    def test_package_file_rejects_symlink_and_wrong_mode(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/"module"
            path.write_bytes(b"generated")
            path.chmod(0o444)
            self.assertEqual(bridge.checked_file(path,uid=os.geteuid(),mode=0o444),b"generated")
            link=Path(folder)/"wrong"
            link.symlink_to(path)
            with self.assertRaises(OSError):
                bridge.checked_file(link,uid=os.geteuid(),mode=0o444)
            path.chmod(0o666)
            with self.assertRaisesRegex(ValueError,"file_custody"):
                bridge.checked_file(path,uid=os.geteuid(),mode=0o444)

    def test_entrypoint_does_not_credit_cold_marker_no_visuals(self):
        out=io.StringIO()
        with (patch.dict(os.environ,{},clear=True),contextlib.redirect_stdout(out),
              patch.object(bridge,"Runtime") as runtime,patch.object(visual,"collect") as collect):
            self.assertEqual(bridge.main([]),1)
        runtime.assert_not_called()
        collect.assert_not_called()
        self.assertEqual(out.getvalue().splitlines(),[
            "SYNTH_CUSTOM_DDRAW=baseline:positive:not_observed",
            "SYNTH_CUSTOM_DDRAW=baseline:nosync:not_observed",
            "SYNTH_CUSTOM_DDRAW_BASELINE=baseline:NOT_COMPARABLE"])


if __name__ == "__main__":
    unittest.main()
