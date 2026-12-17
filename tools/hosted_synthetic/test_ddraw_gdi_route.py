"""Generated numeric fixtures for the phase-scoped Wine GDI proof only."""
from pathlib import Path
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import patch

from check_wine_ddraw import DirectDrawTrace, fixture_receipt, module_base
from observe import input_trace
from ddraw_gdi_route import Bridge, configure

PFX = b"1.000:00ab:00cc:"
QUEUE = PFX + b"trace:d3d:wined3d_swapchain_present swapchain 1, src_rect (null), dst_rect (null), dst_window_override 0, swap_interval 1, flags 0."
COPY = PFX + b"trace:d3d:swapchain_gdi_frontbuffer_updated Copying surface 00000012 to screen."
RETURN = PFX + "trace:frametime:wined3d_cs_exec_present Frame duration 12 μs.".encode()
BIND = PFX + b"trace:x11drv:X11DRV_ExtEscape SET_DRAWABLE hdc 0000DC01 drawable 80002 dc_rect (0,0)-(640,480)"
GETDC = PFX + b"trace:win:NtUserGetDCEx (00010002,(nil),0x12): returning 0000DC01"
CALL = PFX + b"Call gdi32.BitBlt(0000dc01,00000000,00000000,00000280,000001e0,0000dc02,00000000,00000000,00cc0020) ret=100dc47f"
RET = PFX + b"Ret  gdi32.BitBlt() retval=00000001 ret=100dc47f"


class GeneratedBitBlt(TestCase):
    def replay(self, middle, *, before=(), after=(RETURN,), body=(QUEUE,COPY), partial=False, base=0x10000000):
        trace = DirectDrawTrace(detail=True,bridge=True)
        trace.arm()
        trace.feed(b"".join(row+b"\n" for row in before))
        trace.bridge.begin(0xab,0x10002,0x80002,base,partial=partial)
        trace.feed(b"".join(row+b"\n" for row in (*body,*middle,*after)))
        return trace.bridge.receipt()

    def test_fresh_true_cpu_copy_is_not_source_or_scanout(self):
        self.assertEqual(self.replay((BIND,GETDC+b" (updated)",CALL,RET)),
                         "bool=true:rect=full_origin_srccopy:target=exact_fresh:source=unverified")

    def test_cached_false_has_explicit_bool_and_current_getdc(self):
        self.assertEqual(self.replay((GETDC,CALL,RET.replace(b"retval=00000001",b"retval=00000000")),
                                     before=(BIND,GETDC+b" (updated)")),
                         "bool=false:rect=full_origin_srccopy:target=exact_cache_return:source=unverified")
        self.assertIn("target=unbound",self.replay((GETDC+b" (updated)",CALL,RET),before=(BIND,GETDC)))
        self.assertIn("target=unbound",self.replay((CALL,RET),before=(BIND,GETDC)))
        self.assertIn("target=unbound",self.replay((CALL,RET),body=(QUEUE,BIND,GETDC,COPY)))

    def test_geometry_hwnd_and_alternate_drawable_are_separate(self):
        partial = CALL.replace(b"00000280",b"00000140")
        self.assertIn("rect=other:target=exact_fresh",self.replay((BIND,GETDC,partial,RET)))
        empty = CALL.replace(b"00000280",b"00000000")
        self.assertIn("rect=empty_extent",self.replay((BIND,GETDC,empty,RET)))
        self.assertIn("target=wrong_hwnd",self.replay((BIND,GETDC.replace(b"00010002",b"00010003"),CALL,RET)))
        self.assertIn("target=other_drawable",self.replay((BIND.replace(b"80002",b"80003"),GETDC,CALL,RET)))

    def test_failed_receipts_never_forge_a_copy(self):
        self.assertEqual(self.replay(()),"call_or_return_unobserved")
        self.assertEqual(self.replay((BIND,GETDC,CALL)),"call_or_return_unobserved")
        self.assertEqual(self.replay((BIND,GETDC,CALL,RET),after=()),"call_or_return_unobserved")
        self.assertEqual(self.replay((BIND,GETDC,CALL,RET),partial=True),"not_joined")
        self.assertEqual(self.replay((BIND,GETDC,CALL,RET),base=0),"not_joined")
        self.assertEqual(self.replay((BIND,GETDC,CALL,RET),base=0x11000000),"not_joined")
        moved = self.replay((BIND,GETDC,CALL.replace(b"100dc47f",b"110dc47f"),
                             RET.replace(b"100dc47f",b"110dc47f")),base=0x11000000)
        self.assertIn("bool=true",moved)
        self.assertEqual(self.replay((BIND,GETDC,CALL.replace(b"100dc47f",b"100634ad"),
                                     RET.replace(b"100dc47f",b"100634ad"))),"not_joined")
        for pair in ((CALL,CALL,RET),(CALL,RET.replace(b"100dc47f",b"100dc480")),
                     (CALL,RET.replace(b"00cc:",b"00cd:")),(CALL,RET,RET),
                     (CALL,BIND.replace(b"80002",b"80003"),RET)):
            with self.subTest(pair=pair):
                self.assertEqual(self.replay((BIND,GETDC,*pair)),"not_joined")
        self.assertEqual(self.replay((BIND,GETDC,CALL,RET),body=(QUEUE,)),"not_joined")
        self.assertEqual(self.replay((BIND,GETDC,CALL,RET),after=(RETURN.replace(b"00cc:",b"00cd:"),)),
                         "not_joined")

    def test_binding_capacity_refuses_without_relaxing_or_replacing_evidence(self):
        bridge = Bridge()
        for candidate in range(1,66):
            bridge.feed(BIND.replace(b"0000DC01",f"{candidate:08x}".encode()),None)
        self.assertEqual(bridge.receipt(),"not_joined")


    def test_registry_requires_both_exact_filters_inside_its_generated_prefix(self):
        run = Path("/tmp/example-generated")
        good = [SimpleNamespace(stdout=""),SimpleNamespace(stdout=""),
                SimpleNamespace(stdout="    RelayInclude    REG_SZ    gdi32.BitBlt\n"),
                SimpleNamespace(stdout="    RelayFromInclude    REG_SZ    wined3d.dll\n")]
        with patch("ddraw_gdi_route.subprocess.run",side_effect=good) as call:
            self.assertTrue(configure(run,{"WINEPREFIX":str(run/"wine16")}))
            self.assertEqual(call.call_count,4)
            self.assertEqual(call.call_args_list[0].args[0][-2:],["gdi32.BitBlt","/f"])
            self.assertEqual(call.call_args_list[1].args[0][-2:],["wined3d.dll","/f"])
        with patch("ddraw_gdi_route.subprocess.run") as call:
            self.assertFalse(configure(run,{"WINEPREFIX":"/tmp/unrelated-prefix"}))
            call.assert_not_called()
        with patch("ddraw_gdi_route.subprocess.run",side_effect=good[:3]+[SimpleNamespace(stdout="other module")]):
            self.assertFalse(configure(run,{"WINEPREFIX":str(run/"wine16")}))

    def test_private_module_receipt_is_opt_in_and_not_a_partial_or_public_value(self):
        import os
        from tempfile import TemporaryDirectory
        from check_wine_gdi import StageError
        with TemporaryDirectory() as scratch, input_trace(Path(scratch),"gdi-module") as record:
            os.pwrite(record.fd,b"ready:00010002:11000000",0)
            self.assertEqual(module_base(record),0)
            os.pwrite(record.fd,b"\n",len(b"ready:00010002:11000000"))
            self.assertEqual(module_base(record),0x11000000)
            self.assertEqual(fixture_receipt(record,0,module=True),(0x10002,True))
            with self.assertRaises(StageError):
                fixture_receipt(record,0)
