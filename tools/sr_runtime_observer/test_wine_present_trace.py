import contextlib
from threading import Thread
import os
import unittest
from unittest.mock import Mock, patch

import native_opening_calibration as native
import wine_present_trace as trace


def log(tick, channel, function, body, *, pid="0024", cls="trace"):
    return (f"{tick//1000:3}.{tick%1000:03}:{pid}:0038:{cls}:{channel}:{function} {body}\n").encode()


def setup(pid="0024", hwnd="00020034", xid="400001"):
    return (log(100, "x11drv", "map_window", f"win {hwnd}/{xid}", pid=pid)
            + log(100, "ddraw", "ddraw1_SetCooperativeLevel",
                  f"iface 12345678, window {hwnd}, flags 0x11.", pid=pid))


def front(t, read="0", *, interval="0", **kw):
    return log(t, "ddraw", "ddraw_surface_update_frontbuffer",
               f"surface 1234abcd, rect (0,0)-(640,480), read {read}, swap_interval {interval}.", **kw)


def clear(t, flags=1, rgb0="0.00000000e+00"):
    return log(t, "d3d", "wined3d_device_context_clear_rendertarget_view",
               f"context 1234aaaa, view 1234bbbb, rect (0,0)-(640,480), flags {flags:#x}, "
               f"color {{{rgb0}, 0.00000000e+00, -0.00000000e+00, 1.00000000e+00}}, "
               "depth 0.00000000e+00, stencil 0.")


GDI = lambda t: log(t, "d3d", "swapchain_gdi_frontbuffer_updated", "Copying surface 1337 to screen.")
FLIP = lambda t, ver=1: log(t, "ddraw", f"ddraw_surface{ver}_Flip", "iface 1234, src (nil), flags 0.")


class TraceTests(unittest.TestCase):
    def test_x11_attempt_requires_live_surface_bound_to_sampled_window(self):
        tr = trace.Trace(armed=False)
        create = lambda at, xid="400001", **kw: log(
            at, "x11drv", "create_surface",
            f"created 1234 for {xid} (0,0)-(640,480) bits 440000-4d6000 image 440000", **kw)
        flush = lambda at, bits="440000", **kw: log(
            at, "x11drv", "x11drv_surface_flush",
            f"flushing 1234 640x480 bounds (0,10)-(640,470) bits {bits}", **kw)
        dead = lambda at: log(at, "x11drv", "x11drv_surface_destroy", "freeing 1234 bits 440000")
        tr.feed(setup() + create(101) + flush(104))
        tr.arm()
        tr.feed(flush(107) + flush(108, "441000") + flush(109, pid="0077")
                + dead(110) + flush(111) + create(112, "400002") + flush(115)
                + create(116) + flush(117) + dead(118) + create(119) + flush(121) + front(140))
        report = tr.summarize(0x400001, (trace.Sample(100, 102, False), trace.Sample(130, 131, True)))
        self.assertEqual(report["event_counts"], {"x11_surface_flush_attempt":2, "front_write":1})
        self.assertEqual(report["black_onset_associations"], {"x11_surface_flush_attempt":1})
        self.assertEqual(report["renderer"], "execution_unobserved")
        self.assertEqual(report["x11_surface"], "owned_attempt")
        self.assertNotIn("440000", str(report))
        with patch.object(trace, "BIND_LIMIT", 1):
            tr.feed(log(143, "x11drv", "create_surface",
                        "created 5678 for 400001 (0,0)-(640,480) bits 450000-4e6000 image 450000"))
        optional = tr.summarize(0x400001, ())
        self.assertEqual(optional["event_counts"], {"front_write":1})
        self.assertEqual(optional["x11_surface"], "budget")

    def test_present_tail_and_worker_return_do_not_prove_the_backend(self):
        t = trace.Trace(armed=False)
        t.feed(setup() + log(105, "frametime", "wined3d_cs_exec_present", "Frame duration 33298 μs."))
        t.arm()
        t.feed(log(113, "d3d", "swapchain_gl_present", "SwapBuffers called, Starting new frame")
               + log(116, "frametime", "wined3d_cs_exec_present", "Frame duration 33331 μs.")
               + log(117, "frametime", "wined3d_cs_exec_present", "Frame duration 33331 μs.",
                     pid="0025")
               + log(118, "frametime", "wined3d_cs_exec_present", "Frame duration 4294967296 μs.")
               + log(119, "frametime", "wined3d_cs_exec_present", "Frame duration 1 μs. extra")
               + front(140))
        report = t.summarize(0x400001, (trace.Sample(100, 110, False),
                                         trace.Sample(120, 122, True)))
        self.assertIn("+frametime", trace.DEBUG_CORE.split(","))
        self.assertEqual(report["renderer"], "execution_unobserved")
        self.assertEqual(report["event_counts"],
                         {"gl_present_tail": 1, "present_worker_return": 1, "front_write": 1})
        self.assertEqual(report["black_onset_associations"],
                         {"gl_present_tail": 1, "present_worker_return": 1})

    def test_gl_worker_early_return_and_fallback_are_disjoint_receipts(self):
        ready = "Presenting DC 1234."
        invalid = "Invalid context, skipping present."
        fallback = "swapchain 1357, context 2468, src_rect (0,0)-(640,480), dst_rect (0,0)-(640,480)."
        source = "Created source DC 1234, bitmap 1235 for backbuffer 1236."
        t = trace.Trace(armed=False)
        t.feed(setup() + log(105, "d3d", "swapchain_gl_present", invalid, cls="warn"))
        t.arm()
        t.feed(log(106, "d3d", "swapchain_gl_present", invalid, cls="warn", pid="0050")
               + log(107, "d3d", "swapchain_gl_present", invalid + " extra", cls="warn")
               + log(110, "d3d", "swapchain_gl_present", invalid, cls="warn")
               + log(111, "d3d", "swapchain_gl_present", invalid)
               + log(127, "d3d", "swapchain_gl_present", ready)
               + log(128, "d3d", "swapchain_blit_gdi", fallback)
               + log(129, "d3d", "swapchain_blit_gdi", source)
               + log(130, "d3d", "swapchain_blit_gdi", source.replace("1235", "0"))
               + front(144))
        r = t.summarize(0x400001, (trace.Sample(100,101,False), trace.Sample(120,121,True),
                                  trace.Sample(139,140,False)))
        self.assertEqual(r["black_onset_associations"], {"gl_present_invalid_context":1})
        self.assertEqual(r["colored_recovery_associations"], {
            "gl_present_context_ready":1, "gl_gdi_fallback_entry":1, "gl_gdi_fallback_source_dc":1})
        self.assertEqual(r["event_counts"], {"front_write":1, **r["black_onset_associations"],
                                              **r["colored_recovery_associations"]})
        self.assertEqual(r["renderer"], "execution_unobserved")
        self.assertNotIn("1234", str(r))

    def test_warning_profile_keeps_only_exact_typed_failure_evidence(self):
        live = trace.LiveTrace(warnings=True)
        flags = live.debug.split(",")
        self.assertIn("warn+d3d",flags)
        self.assertIn("err+d3d",flags)
        self.assertNotIn("+d3d",flags)
        with self.assertRaises(ValueError):
            trace.LiveTrace(core=True,warnings=True)
        t = trace.Trace(armed=False)
        t.feed(setup())
        t.arm()
        fail = lambda at, msg, cls="warn", **k: log(at, "d3d", "swapchain_blit_gdi", msg, cls=cls, **k)
        t.feed(fail(107, "Cannot create a DC for format WINED3DFMT_R5G6B5.")
               + fail(108, "Failed to create DC, status 0xc000000d.")
               + fail(109, "Failed to get destination DC.", "err")
               + fail(110, "Failed to blit.", "err")
               + fail(111, "Failed to blit.", "warn")
               + fail(112, "Failed to blit. path=private", "err")
               + fail(113, "Failed to blit.", "err", pid="0025")
               + fail(114, "Failed to create DC, status 0.")
               + front(140))
        r = t.summarize(0x400001,(trace.Sample(100,101,False),trace.Sample(120,121,True)))
        self.assertEqual(r["black_onset_associations"], {
            "gl_gdi_format_unsupported":1, "gl_gdi_source_create_failed":1,
            "gl_gdi_destination_dc_failed":1, "gl_gdi_blit_failed":1})
        self.assertEqual(r["renderer"],"execution_unobserved")
        self.assertNotIn("c000000d",str(r))
        self.assertNotIn("WINED3DFMT",str(r))

    def test_front_intervals_partition_events_and_qualified_gaps(self):
        t = trace.Trace(armed=False)
        t.feed(setup() + front(95, interval="0"))
        t.arm()
        data = (front(104, interval="0") + front(110, interval="0")
                + front(114, interval="0") + front(116, interval="2")
                + front(119, interval="4") + front(121, interval="2")
                + front(123, "0x1", interval="0") + front(125, interval="0", pid="0036")
                + front(135, interval="0") + front(140, interval="2")
                + front(142, interval="99") + front(145, interval="000")
                + front(146, interval="malformed") + front(150, interval="1"))
        for start in range(0, len(data), 43):
            t.feed(data[start:start+43])
        samples = (trace.Sample(100, 104, False), trace.Sample(116, 118, True),
                   trace.Sample(130, 132, False), trace.Sample(144, 146, True))
        report = t.summarize(0x400001, samples)
        self.assertEqual(report["renderer"], "execution_unobserved")
        self.assertEqual(report["event_counts"], {"front_write": 11, "front_read": 1})
        self.assertEqual(report["black_onset_associations"], {"front_write": 2})
        self.assertEqual(report["colored_recovery_associations"], {"front_write": 1})
        self.assertEqual(report["front_write_intervals"], {
            "events": {"zero": 4, "positive": 5, "unknown": 2},
            "black_onset": {"zero": 1, "unknown": 1},
            "colored_recovery": {"positive": 1},
        })
        empty = trace.Trace()
        empty.feed(setup() + front(104, read="1", interval="0"))
        self.assertNotIn("front_write_intervals", empty.summarize(0x400001, ()))

    def test_front_interval_canonical_tokens_and_mixed_gap(self):
        for token, category in ((b"0", "zero"), (b"1", "positive"), (b"2", "positive"),
                                (b"3", "positive"), (b"4", "positive"),
                                (b"5", "unknown"), (b"00", "unknown"), (b"01", "unknown")):
            with self.subTest(token=token):
                self.assertEqual(trace.front_interval(token), category)
        t = trace.Trace()
        t.feed(setup() + front(110, interval="0") + front(115, interval="1") + GDI(150))
        samples = (trace.Sample(100, 102, False), trace.Sample(120, 122, True))
        self.assertEqual(t.summarize(0x400001, samples)["front_write_intervals"], {
            "events": {"zero": 1, "positive": 1}, "black_onset": {"unknown": 1},
            "colored_recovery": {},
        })

    def test_owned_wgl_driver_entry_is_a_request_not_backend_completion(self):
        t = trace.Trace(armed=False)
        wgl = lambda tick, body="(0000abcd)", **kw: log(
            tick, "wgl", "glxdrv_wglSwapBuffers", body, **kw)
        t.feed(setup() + wgl(105))
        t.arm()
        t.feed(wgl(113) + wgl(114, pid="0025") + wgl(115, "(00000000)")
               + wgl(116, "((nil))") + wgl(117, "(abcd) extra")
               + log(118, "wgl", "wglSwapBuffers", "(abcd)") + front(140))
        result = t.summarize(0x400001, (trace.Sample(100, 110, False),
                                        trace.Sample(120, 122, True)))
        self.assertIn("+wgl", trace.DEBUG_CORE.split(","))
        self.assertEqual(result["renderer"], "execution_unobserved")
        self.assertEqual(result["event_counts"], {"gl_driver_request": 1, "front_write": 1})
        self.assertEqual(result["black_onset_associations"], {"gl_driver_request": 1})

    def test_owned_mixed_split_lines_and_strict_asymmetric_association(self):
        data = setup() + front(100) + FLIP(111) + FLIP(111, 7) + front(112) + clear(115)
        data += clear(116, flags=2) + clear(117, rgb0="1.00000000e+00")
        data += front(120) + front(125, "0x1") + GDI(130) + GDI(145) + front(149, pid="0036")
        data += log(90, "winediag", "init", "Disabling 3D support.", cls="err")
        data += front(180) + b"other software stderr with untrusted values\n"
        t = trace.Trace()
        for i in range(0, len(data), 9):
            t.feed(data[i:i+9])
        report = t.summarize(0x400001, (trace.Sample(100, 110, False),
                             trace.Sample(120, 123, True), trace.Sample(150, 152, False)))
        self.assertEqual(report["renderer"], "gdi_copy_observed")
        self.assertEqual(report["black_onset_associations"], {"flip": 1, "front_write": 1, "clear_zero_rgb": 1})
        self.assertEqual(report["colored_recovery_associations"], {"gdi_copy": 1})
        self.assertEqual(report["transitions"], {"black_onset": 1, "colored_recovery": 1})
        self.assertEqual(report["event_counts"]["flip"], 1)
        self.assertNotIn("1234", repr(report))
        self.assertTrue(report["cooperative_fullscreen_requested"])

    def test_foreign_ambiguity_coop_required_and_declared_gdi_not_execution(self):
        t = trace.Trace()
        t.feed(setup() + setup(pid="0025") + GDI(140))
        self.assertEqual(t.summarize(0x400001, ()), {"status": "owner_unverified"})
        t = trace.Trace()
        t.feed(setup().splitlines(keepends=True)[0] + GDI(140))
        self.assertEqual(t.summarize(0x400001, ()), {"status": "cooperative_path_unverified"})
        t.feed(setup() + log(150, "winediag", "init", "Disabling 3D support.", cls="err"))
        t = trace.Trace()
        t.feed(setup() + log(150, "winediag", "init", "Disabling 3D support.", cls="err"))
        self.assertEqual(t.summarize(0x400001, ())["renderer"], "execution_unobserved")

    def test_wrap_endpoint_ambiguity_invalid_samples_and_missing_trace_tail(self):
        t = trace.Trace()
        t.feed(setup() + front(trace.MASK - 1) + front(0) + GDI(2))
        rows = (trace.Sample(trace.MASK - 20, trace.MASK - 2, False), trace.Sample(0, 1, True))
        report = t.summarize(0x400001, rows)
        self.assertEqual(report["black_onset_associations"], {"front_write": 1})
        self.assertEqual(trace.delta(0, trace.MASK), 1)
        self.assertEqual(t.summarize(0x400001, (trace.Sample(1, 54, True),)), {"status":"clock_unverified"})
        self.assertEqual(t.summarize(0x400001, (trace.Sample(2, 3, True),)), {"status":"trace_tail_unobserved"})

    def test_line_map_event_and_total_budgets_fail_closed(self):
        for cap, size, blob in (
            ("LINE_LIMIT", 128, b"Z" * 129),
            ("EVENT_LIMIT", 1, setup()+front(110)+front(140)),
            ("BIND_LIMIT", 1, setup()+setup(pid="0025", xid="400002")),
            ("BYTE_LIMIT", 128, b"Z" * 129),
        ):
            with self.subTest(cap=cap), patch.object(trace, cap, size):
                t = trace.Trace()
                t.feed(blob)
                t.feed(setup()+GDI(140))
                expected = {"LINE_LIMIT": "trace_line_limit", "EVENT_LIMIT": "trace_event_limit",
                            "BIND_LIMIT": "trace_binding_limit", "BYTE_LIMIT": "trace_byte_limit"}
                self.assertEqual(t.summarize(0x400001, ()), {"status": expected[cap]})
                self.assertEqual(t.tail, b"")

    def test_actual_nonblocking_pipe_and_reader_cleanup(self):
        rfd, wfd = os.pipe()
        stream = os.fdopen(rfd, "rb")
        live = trace.LiveTrace()
        live.arm()
        import time
        with live.reading(stream):
            os.write(wfd, setup() + GDI(130))
            os.close(wfd)
            end = time.monotonic() + .5
            for _ in range(100):
                report = live.summarize(0x400001, ())
                if report.get("renderer") == "gdi_copy_observed" or time.monotonic() >= end:
                    break
                time.sleep(.005)
        self.assertTrue(stream.closed)
        self.assertEqual(report["renderer"], "gdi_copy_observed")

    def test_wine9_tick_read_fixed_size_little_endian(self):
        read = Mock(return_value=b"\x78\x56\x34\x12")
        self.assertEqual(native.OwnedVmReader(read).wine9_tick_ms(), 0x12345678)
        read.assert_called_once_with(0x7ffe0320, 4)
        read.return_value = b"\x00\x01\x02"
        with self.assertRaisesRegex(OSError, "short Wine 9 clock"):
            native.OwnedVmReader(read).wine9_tick_ms()

    def test_startup_spam_does_not_consume_event_or_sample_budget(self):
        t = trace.Trace(armed=False)
        boot = setup()+front(90)*7
        with patch.object(trace, "BYTE_LIMIT", len(front(110))*2):
            t.feed(boot)
            self.assertFalse(t.events)
            self.assertFalse(t.incomplete)
            t.arm()
            t.feed(front(110)+front(111))
            self.assertEqual(t.summarize(0x400001, ())["event_counts"], {"front_write": 2})
            t.feed(front(112))
            self.assertEqual(t.summarize(0x400001, ()), {"status": "trace_byte_limit"})
        limited = trace.Trace(armed=False)
        with patch.object(trace, "BOOT_BYTE_LIMIT", 4):
            limited.feed(b"12345")
        limited.arm()
        self.assertEqual(limited.summarize(0x400001, ()), {"status": "trace_boot_byte_limit"})
