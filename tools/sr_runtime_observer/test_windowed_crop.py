import copy
import io
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from contextlib import nullcontext, redirect_stdout
import subprocess
from unittest.mock import Mock, patch

import hosted_opening as hosted
import hosted_windowed_large as job
import windowed_crop as crop
import wine_virtual_desktop as vd


def row(fn, channel, body, pid="0024"):
    return f"100.001:{pid}:0038:trace:{channel}:{fn} {body}\n".encode()


def creation(outer="(60,40)-(732,570)", client="(72,70)-(712,550)", xid="400001",
             function="X11DRV_create_win_data"):
    return row(function, "x11drv",
               f"win 00011abc/{xid} window {outer} whole {outer} client {client}")


def changed(outer, client, pid="0024", *, old_outer="(0,0)-(10,10)", old_client="(0,0)-(1,1)"):
    return row("calc_ncsize", "win",
               f"hwnd 00011abc old win {old_outer} old client {old_client} new win {outer} new client {client}",
               pid=pid)


class Connection:
    def __init__(self, layout):
        self.boxes = {1: crop.SCREEN, 2: crop.SCREEN, 3: layout.outer}
        self.parents = {1: 0, 2: 1, 3: 2}
        self.children = {1: (2,), 2: (3,), 3: ()}
        self.flags = {}
        if layout.child:
            self.boxes[layout.child] = layout.client
            self.parents[layout.child] = 3
            self.children[3] = (layout.child,)
            self.children[layout.child] = ()

    def add_sibling(self, box, *, parent=2, above=True, state=2, cls=1):
        self.boxes[7], self.parents[7], self.children[7] = box, parent, ()
        if above:
            self.children[parent] += (7,)
        else:
            self.children[parent] = (7,) + self.children[parent]
        self.flags[7] = state, cls

    def attrs(self, xid):
        state, cls = self.flags.get(xid, (2, 1))
        return SimpleNamespace(root=1, width=self.boxes[xid].size[0], height=self.boxes[xid].size[1],
                               depth=16, window_class=cls, map_state=state, border_width=0)

    def origin(self, xid, root):
        return self.boxes[xid].x, self.boxes[xid].y

    def tree(self, xid):
        return 1, self.parents[xid], self.children[xid]


OUT = crop.Box(60, 40, 732, 570)
CLI = crop.Box(72, 70, 712, 550)
LAYOUT = crop.Layout(0x11abc, OUT, CLI, (0, 0, 0, 0))


def crop_shape(*, resized=False):
    return {
        "live_outer": [672, 530],
        "created": {"outer": [672, 530], "client": [640, 479],
                    "outer_on_desktop": True, "client_inside_outer": True},
        "resize_before": {"outer": [10, 10], "client": [1, 1],
                          "outer_on_desktop": True, "client_inside_outer": True} if resized else None,
        "resize_after": {"outer": [672, 530], "client": [640, 480],
                         "outer_on_desktop": True, "client_inside_outer": False} if resized else None,
    }


def geometry_result(argv, *, stdout=None, window="4194305", width=672, height=530):
    if argv[1] == "getwindowgeometry":
        detail = f"WINDOW={window}\nX=55\nY=22\nWIDTH={width}\nHEIGHT={height}\nSCREEN=0\n"
        return subprocess.CompletedProcess(argv, 0, detail, "")
    assert argv[1] == "search"  # Diagnostic must never focus/input a rejected candidate.
    return subprocess.CompletedProcess(argv, 0, stdout or "4194305\n", "")


class WideTests(unittest.TestCase):
    def test_wine_9_function_tag_is_exact(self):
        # Wine 9.0 winex11.drv/window.c logs from X11DRV_create_win_data.
        # The debug formatter prints the function identifier, not an alias.
        t = crop.GeometryTrace()
        t.feed(creation(function="create_win_data"))
        self.assertIsNone(t.summarize(0x400001, ()))
        t.feed(creation())
        self.assertEqual(t.summarize(0x400001, ()), LAYOUT)

    def test_exact_crop_resists_wrong_pid_duplicate_and_resize_history(self):
        t = crop.GeometryTrace()
        data = creation()
        for j in range(0, len(data), 11):
            t.feed(data[j:j+11])
        self.assertEqual(t.summarize(0x400001, ()), LAYOUT)
        t.feed(changed("(65,41)-(737,571)", "(77,71)-(717,551)", "0007"))
        self.assertEqual(t.summarize(0x400001, ()), LAYOUT)
        t.feed(changed("(65,41)-(737,571)", "(77,71)-(717,551)"))
        moved = t.summarize(0x400001, ())
        self.assertEqual(moved.client, crop.Box(77, 71, 717, 551))
        with self.assertRaisesRegex(crop.Invalid, "geometry"):
            crop.verify_layout(Connection(LAYOUT), 1, 2, 3, moved)
        t.feed(row("create_client_window", "x11drv", "00011abc xwin 400001/400002"))
        self.assertEqual(t.summarize(0x400001, ()).child, 0x400002)
        t.feed(creation())
        self.assertIsNone(t.summarize(0x400001, ()))

    def test_geometry_crop_and_cover_fail_closed(self):
        self.assertEqual(crop.verify_layout(Connection(LAYOUT), 1, 2, 3, LAYOUT), (3, 12, 30))
        child = crop.Layout(LAYOUT.hwnd, OUT, CLI, LAYOUT.outer_to_win, 4)
        self.assertEqual(crop.verify_layout(Connection(child), 1, 2, 3, child), (4, 0, 0))
        fc = Connection(child)
        fc.boxes[4] = crop.Box(72, 70, 713, 550)
        with self.assertRaisesRegex(crop.Invalid, "geometry"):
            crop.verify_layout(fc, 1, 2, 3, child)
        for parent, box in ((1, CLI), (2, CLI), (3, CLI), (2, crop.Box(711, 549, 800, 600))):
            fc = Connection(LAYOUT)
            fc.add_sibling(box, parent=parent)
            with self.assertRaisesRegex(crop.Invalid, "cover"):
                crop.verify_layout(fc, 1, 2, 3, LAYOUT)
        for kwargs in ({"above": False}, {"state": 0}, {"cls": 2}):
            fc = Connection(LAYOUT)
            fc.add_sibling(CLI, **kwargs)
            self.assertEqual(crop.verify_layout(fc, 1, 2, 3, LAYOUT), (3, 12, 30))
        self.assertFalse(crop.check_crop(OUT, crop.Box(0, 0, 640, 480)))
        self.assertFalse(crop.check_crop(OUT, crop.Box(72, 70, 711, 550)))
        self.assertFalse(crop.check_crop(crop.Box(60, 40, 801, 570), CLI))

    def test_atomic_root_app_root_with_crop_offsets_and_mismatch_cleanup(self):
        from PIL import Image

        api, display = Mock(), 101
        def focus(_d, win, _revert):
            win._obj.value = 3
            return 1
        api.XGetInputFocus.side_effect = focus
        good, wrong = Image.new("RGB", crop.CLIENT, "white"), Image.new("RGB", crop.CLIENT)
        connection = Connection(LAYOUT)
        with patch.object(crop, "Display", return_value=connection), \
                patch.object(crop, "_grab565", side_effect=(good, good, good, good, wrong, good)) as grab:
            read = crop.atomic_reader(api, display, [])
            self.assertIs(read(1, 2, 3, LAYOUT, None), good)
            self.assertEqual([c.args[2:] for c in grab.call_args_list],
                             [(1, 72, 70, 640, 480), (3, 12, 30, 640, 480),
                              (1, 72, 70, 640, 480)])
            with self.assertRaisesRegex(crop.Invalid, "drawable disagreement"):
                read(1, 2, 3, LAYOUT, None)
        self.assertEqual(api.XGrabServer.call_count, 2)
        self.assertEqual(api.XUngrabServer.call_count, 2)

    def test_view_translation_only_for_approved_points_and_release_cleanup(self):
        reader = Mock()
        reader.return_value=(152, 118)
        geometry = Mock()
        geometry.layout.return_value = LAYOUT
        command = Mock()
        check_owner = Mock(return_value=321)
        view = crop.View(reader, geometry, 321, 3, 1, 2, LAYOUT, command, check_owner)
        view.command("mousemove", "80", "48")
        command.assert_called_once_with("mousemove", "152", "118")
        with self.assertRaisesRegex(crop.Invalid, "out-of-scope"):
            view.command("mousemove", "0", "0")
        view.command("mousedown", "1")
        check_owner.return_value = 322
        view.command("mouseup", "1")   # Cleanup should still work if focus/owner check fails.
        command.assert_called_with("mouseup", "1")
        with self.assertRaisesRegex(crop.Invalid, "sealed receiver"):
            view.command("mousedown", "1")

    def test_wide_receiver_distinguishes_observed_startup_blockers(self):
        process = SimpleNamespace(pid=700)
        obs = Mock()
        obs.leader_running.return_value = True
        obs.receiver.return_value = process.pid

        def run(geometry, stdout="", stderr="", rc=0):
            obs.command.return_value = subprocess.CompletedProcess([], rc, stdout, stderr)
            with patch.object(crop.time, "monotonic", side_effect=(0, 1, 23)), \
                    patch.object(crop.time, "sleep"):
                return crop.discover(obs, process, geometry)

        empty = crop.LiveGeometry()
        mismatch = crop.LiveGeometry()
        mismatch._trace.feed(creation(client="(72,70)-(711,550)"))
        invalid = crop.LiveGeometry()
        invalid._trace.invalidate()
        rejected = crop.LiveGeometry()
        rejected._trace.feed(creation() * 2)
        for geo, stdout, stderr, rc, reason in (
            (empty, "", "", 1, "visible_candidate_missing"),
            (empty, "4194305", "", 0, "geometry_trace_missing"),
            (invalid, "", "", 1, "geometry_trace_invalid"),
            (rejected, "4194305", "", 0, "geometry_trace_invalid"),
            (mismatch, "4194305", "", 0, "crop_geometry_mismatch"),
            (empty, "", "<private X error>", 1, "startup_io"),
        ):
            with self.subTest(reason=reason), self.assertRaisesRegex(crop.WideStartupError, "^"+reason+"$"):
                run(geo, stdout, stderr, rc)
        # At most the rejected mismatch is probed for identity, never focused.
        obs.receiver.assert_called_once_with(process, "4194305", require_focus=False)
        self.assertFalse(any(c.args[0][1] == "windowfocus" for c in obs.command.call_args_list))

        obs.leader_running.return_value = False
        with self.assertRaisesRegex(crop.WideStartupError, "^process_exited$"):
            run(empty)
        obs.leader_running.return_value = True

        valid = crop.LiveGeometry()
        valid._trace.feed(creation())
        self.assertEqual(run(valid, "4194305"), "4194305")
        obs.receiver.return_value = 999
        with self.assertRaisesRegex(crop.WideStartupError, "^receiver_owner_unverified$"):
            run(valid, "4194305")
        obs.receiver.return_value = process.pid
        obs.receiver.side_effect = [process.pid, RuntimeError("<private focus>"), process.pid]
        with self.assertRaisesRegex(crop.WideStartupError, "^receiver_focus_unverified$"):
            run(valid, "4194305")
        obs.receiver.side_effect = None
        valid._trace.feed(creation(xid="400002").replace(b"11abc", b"11def"))
        with self.assertRaisesRegex(crop.WideStartupError, "^receiver_ambiguous$"):
            run(valid, "4194305 4194306")

    def test_crop_shape_retains_earliest_verified_splash_after_it_disappears(self):
        process = SimpleNamespace(pid=700)
        obs, geo = Mock(), crop.LiveGeometry()
        obs.leader_running.return_value = True
        obs.receiver.return_value = process.pid
        geo._trace.feed(creation(outer="(40,30)-(380,300)", client="(50,50)-(370,290)"))
        splash = iter((True, True, False, False))

        def x_command(argv):
            if argv[1] == "search" and not next(splash):
                return subprocess.CompletedProcess(argv, 1, "", "")
            return geometry_result(argv, width=340, height=270)

        obs.command.side_effect = x_command
        with patch.object(crop.time, "monotonic", side_effect=(0, 1, 2, 3, 4, 23)), \
                patch.object(crop.time, "sleep"):
            with self.assertRaises(crop.WideStartupError) as exc:
                crop.discover(obs, process, geo)
        self.assertEqual(exc.exception.reason, "crop_geometry_mismatch")
        self.assertIsNone(exc.exception.crop_unretained)
        self.assertEqual(exc.exception.crop_shape["live_outer"], [340, 270])
        self.assertEqual(exc.exception.crop_shape["created"]["client"], [320, 240])
        self.assertEqual(obs.receiver.call_count, 2)
        self.assertTrue(all(c.kwargs == {"require_focus": False} for c in obs.receiver.call_args_list))
        self.assertEqual([i.args[0][1] for i in obs.command.call_args_list],
                         ["search", "getwindowgeometry", "search", "getwindowgeometry", "search", "search"])

    def test_crop_shape_retains_valid_resize_evidence_not_later_shapes(self):
        process = SimpleNamespace(pid=700)
        obs, geo = Mock(), crop.LiveGeometry()
        obs.receiver.return_value = process.pid
        obs.command.side_effect = geometry_result
        geo._trace.feed(creation(client="(72,70)-(712,549)"))
        geo._trace.feed(changed("(60,40)-(732,570)", "(72,92)-(712,572)"))
        history = crop.RejectedCropHistory()
        for _ in range(2):
            history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
        self.assertEqual(history.shape, crop_shape(resized=True))
        # A later different shape is not used to replace the first receipt.
        geo._trace.feed(changed("(60,40)-(732,570)", "(72,91)-(713,572)"))
        for _ in range(crop.MAX_MISMATCH_POLLS + 1):
            history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
        self.assertEqual(history.shape, crop_shape(resized=True))
        self.assertEqual(obs.receiver.call_count, 2)

    def test_crop_shape_withholds_mismatched_owners_unstable_and_ambiguous_windows(self):
        process = SimpleNamespace(pid=700)
        obs, geo = Mock(), crop.LiveGeometry()
        obs.receiver.return_value = process.pid
        geo._trace.feed(creation(client="(72,70)-(712,549)"))
        obs.command.side_effect = geometry_result
        obs.receiver.side_effect = [process.pid, 999]
        history = crop.RejectedCropHistory()
        history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
        history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
        history.observe(obs, process, geo, set(), "visible_candidate_missing")
        self.assertIsNone(history.shape)
        self.assertEqual(history.unretained, "owner_unverified")
        obs.receiver.side_effect = None

        for second, why in ((lambda argv: geometry_result(argv, width=673), "live_size_changed"),
                            (lambda argv: geometry_result(argv, window="9"), "live_size_unverified"),
                            (lambda argv: geometry_result(argv, width=2049), "live_size_unverified"),
                            (lambda argv: subprocess.CompletedProcess(
                                argv, 0, geometry_result(argv).stdout, "<private X source>"),
                             "live_size_unverified")):
            history = crop.RejectedCropHistory()
            obs.command.side_effect = geometry_result
            history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
            obs.command.side_effect = second
            history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
            self.assertIsNone(history.shape)
            self.assertEqual(history.unretained, why)
        geo._trace.feed(creation(client="(72,70)-(712,549)", xid="400002").replace(b"11abc", b"11def"))
        history = crop.RejectedCropHistory()
        history.observe(obs, process, geo, {4194305, 4194306}, "crop_geometry_mismatch")
        self.assertIsNone(history.shape)
        self.assertEqual(history.unretained, "trace_ambiguous")

    def test_crop_shape_does_not_delay_exact_receiver_after_unlatched_rejection(self):
        process = SimpleNamespace(pid=700)
        obs, geo = Mock(), crop.LiveGeometry()
        obs.leader_running.return_value = True
        obs.receiver.return_value = process.pid
        geo._trace.feed(creation(client="(72,70)-(712,549)"))

        def x_command(argv):
            if argv[1] == "windowfocus":
                return subprocess.CompletedProcess(argv, 0, "", "")
            if argv[1] == "search" and obs.command.call_count > 1:
                geo._trace.feed(changed("(60,40)-(732,570)", "(72,70)-(712,550)"))
            return geometry_result(argv)

        obs.command.side_effect = x_command
        with patch.object(crop.time, "monotonic", side_effect=(0, 1, 2)), \
                patch.object(crop.time, "sleep"):
            self.assertEqual(crop.discover(obs, process, geo), "4194305")
        self.assertEqual([i.args[0][1] for i in obs.command.call_args_list],
                         ["search", "getwindowgeometry", "search", "windowfocus"])

    def test_missing_bracket_and_probe_budget_keep_bounded_fixed_reason(self):
        obs, geo = Mock(), crop.LiveGeometry()
        process = SimpleNamespace(pid=700)
        obs.receiver.return_value = process.pid
        obs.command.side_effect = geometry_result
        geo._trace.feed(creation(client="(72,70)-(712,549)"))
        history = crop.RejectedCropHistory()
        history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
        history.observe(obs, process, geo, set(), "visible_candidate_missing")
        self.assertIsNone(history.shape)
        self.assertEqual(history.unretained, "candidate_lost")
        for _ in range(20):
            history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
            history.observe(obs, process, geo, set(), "visible_candidate_missing")
        self.assertIsNone(history.shape)
        self.assertEqual(obs.receiver.call_count, crop.MAX_MISMATCH_POLLS)

    def test_optional_timeout_is_not_retried_while_discovery_continues(self):
        obs, geo = Mock(), crop.LiveGeometry()
        process = SimpleNamespace(pid=700)
        obs.leader_running.return_value = True
        obs.receiver.return_value = process.pid
        geo._trace.feed(creation(client="(72,70)-(712,549)"))
        searches = iter(("mismatch", "mismatch", "exact"))

        def x_command(argv):
            if argv[1] == "getwindowgeometry":
                raise subprocess.TimeoutExpired(argv, 4)
            if argv[1] == "windowfocus":
                return subprocess.CompletedProcess(argv, 0, "", "")
            self.assertEqual(argv[1], "search")
            if next(searches) == "exact":
                geo._trace.feed(changed("(60,40)-(732,570)", "(72,70)-(712,550)"))
            return geometry_result(argv)

        obs.command.side_effect = x_command
        with patch.object(crop.time, "monotonic", side_effect=(0, 1, 6, 7)), \
                patch.object(crop.time, "sleep"):
            self.assertEqual(crop.discover(obs, process, geo), "4194305")
        self.assertEqual([i.args[0][1] for i in obs.command.call_args_list],
                         ["search", "getwindowgeometry", "search", "search", "windowfocus"])

    def test_trace_change_during_live_read_and_worker_reason_round_trip(self):
        obs, geo = Mock(), crop.LiveGeometry()
        process = SimpleNamespace(pid=700)
        obs.receiver.return_value = process.pid
        geo._trace.feed(creation(client="(72,70)-(712,549)"))
        history = crop.RejectedCropHistory()

        def change_trace(argv):
            geo._trace.feed(changed("(60,40)-(732,570)", "(72,70)-(712,548)"))
            return geometry_result(argv)

        obs.command.side_effect = change_trace
        history.observe(obs, process, geo, {4194305}, "crop_geometry_mismatch")
        self.assertIsNone(history.shape)
        self.assertEqual(history.unretained, "trace_changed")
        error = crop.WideStartupError("crop_geometry_mismatch", crop_unretained=history.unretained)
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            report = base/"report.json"
            with patch.object(job, "verify_wine9", return_value=True), report.open("xb") as stream:
                self.assertEqual(job.diagnose(Mock(side_effect=error), Mock(), obs, base,
                                              None, base/"game", {}, stream), 2)
            self.assertEqual(job.published(2, report, hosted.read_report),
                             ("windowed_large_window_setting_applied",
                              "exact=0 black=0 stable=0 startup=crop_geometry_mismatch "
                              "crop_unretained=trace_changed"))

    def test_crop_shape_report_rejects_extra_fields_outliers_and_false_positive(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"report.json"
            shape = crop_shape(resized=True)
            row = {"status": "NOT_RUN", "phase": "window_setting_applied", "exact": 0, "black": 0,
                   "stable": False, "startup": "crop_geometry_mismatch", "crop_shape": shape}

            def publish(value):
                path.write_text(json.dumps(value))
                return job.published(2, path, hosted.read_report)

            self.assertEqual(json.loads(publish(row)[1].split(" crop_shape=")[1]), shape)
            self.assertIsNone(publish(dict(row, startup="receiver_owner_unverified")))
            for key, value in (("live_outer", [True, 530]), ("live_outer", [2049, 530]),
                               ("resize_before", None), ("decoded", "<coords, path or XID>")):
                self.assertIsNone(publish(dict(row, crop_shape=dict(shape, **{key: value}))))
            for key, value in (("client_inside_outer", True), ("origin", [0, 0]),
                               ("outer", [-1, 530]), ("outer", [801, 530])):
                edited = copy.deepcopy(shape)
                edited["resize_after"][key] = value
                self.assertIsNone(publish(dict(row, crop_shape=edited)))

    def test_wide_role_preserves_config_failure_without_other_role_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            run = Path(tmp)
            obs = Mock()
            obs.isolated_display.return_value = nullcontext()
            with patch.dict(os.environ, {}, clear=True), \
                    patch.object(hosted, "native_null_sink", return_value=nullcontext()), \
                    patch.object(vd, "configure", side_effect=OSError("<private path>")) as configure:
                with self.assertRaisesRegex(crop.WideStartupError, "^desktop_config_failed$"):
                    with hosted.owned_role(obs, run, "windowed-large-diagnostic", "original", None, run, {},
                                           virtual=True, windowed_geometry=crop.LiveGeometry()):
                        self.fail("unverified receiver")
                configure.assert_called_once_with(run/"windowed-large-diagnostic", obs, large=True)
                with self.assertRaisesRegex(hosted.RoleStartupError, "^"+vd.UNAVAILABLE+"$"):
                    with hosted.owned_role(obs, run, "calibration", "original", None, run, {}, virtual=True):
                        self.fail("unverified receiver")

    def test_wide_role_does_not_collapse_receiver_code(self):
        with tempfile.TemporaryDirectory() as tmp:
            run = Path(tmp)
            obs, geometry, process = Mock(), crop.LiveGeometry(), Mock()
            obs.isolated_display.return_value = nullcontext()
            with patch.dict(os.environ, {}, clear=True), \
                    patch.object(hosted, "native_null_sink", return_value=nullcontext()), \
                    patch.object(vd, "configure"), \
                    patch.object(geometry, "reading", return_value=nullcontext()), \
                    patch.object(hosted.subprocess, "Popen", return_value=process), \
                    patch.object(crop, "discover", side_effect=crop.WideStartupError("geometry_trace_invalid")):
                with self.assertRaisesRegex(crop.WideStartupError, "^geometry_trace_invalid$"):
                    with hosted.owned_role(obs, run, "windowed-large-diagnostic", "original", None, run, {},
                                           virtual=True, windowed_geometry=geometry):
                        self.fail("unverified receiver")
            obs.terminate.assert_called_once_with(process)

    def test_large_registry_and_report_do_not_accept_wrong_profile_or_unbound_positives(self):
        base = b'[Software\\\\Wine\\\\Explorer]\n"Desktop"="UrgalOpeningWide"\n'
        settings = b'[Software\\\\Wine\\\\Explorer\\\\Desktops]\n"UrgalOpeningWide"="800x600"\n'
        self.assertTrue(vd._matches_user_reg(base+settings, large=True))
        self.assertFalse(vd._matches_user_reg(base+settings))
        self.assertFalse(vd._matches_user_reg(base+settings.replace(b"800x600", b"640x480"), large=True))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"report.json"
            row = {"status": "NOT_RUN", "phase": "observed", "exact": 11, "black": 2, "stable": True, "startup": None, "crop_shape": None}
            def publish(value, rc=2):
                path.write_text(json.dumps(value))
                return job.published(rc, path, hosted.read_report)
            self.assertEqual(publish(row), ("windowed_large_observed", "exact=11 black=2 stable=1"))
            self.assertIsNone(publish(row, rc=0))
            for k,v in (("phase","receiver_bound"), ("black",True), ("black",8), ("exact",49),
                        ("raw","private"), ("status","PASS"), ("startup","process_exited")):
                self.assertIsNone(publish(dict(row, **{k:v})))

            before_bound = dict(row, phase="window_setting_applied", exact=0, black=0, stable=False)
            for reason in crop.STARTUP_REASONS - {"crop_geometry_mismatch"}:
                self.assertEqual(publish(dict(before_bound, startup=reason)),
                                 ("windowed_large_window_setting_applied",
                                  f"exact=0 black=0 stable=0 startup={reason}"))
            mismatch = dict(before_bound, startup="crop_geometry_mismatch")
            self.assertIsNone(publish(mismatch))
            for reason in crop.CROP_UNRETAINED_REASONS:
                self.assertEqual(publish(dict(mismatch, crop_unretained=reason)),
                                 ("windowed_large_window_setting_applied",
                                  "exact=0 black=0 stable=0 startup=crop_geometry_mismatch "
                                  f"crop_unretained={reason}"))
            for unsafe in ("raw log", "owner_unverified\n22", None, []):
                self.assertIsNone(publish(dict(mismatch, crop_unretained=unsafe)))
            for invalid in (None, {}, "secret", "startup_io\nraw"):
                self.assertIsNone(publish(dict(before_bound, startup=invalid)))

    def test_parent_wide_failure_does_not_use_port_or_publish_media(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            binary = base/"urgal-gdown"/"bin"/"python"
            binary.parent.mkdir(parents=True)
            binary.touch(mode=0o700)
            env = {"RUNNER_TEMP": tmp, "SR_OPENING_DRIVE_FILE_ID": "mock-asset-locator",
                   "SR_OPENING_EVIDENCE_PASSPHRASE": "mock-secret-not-forwarded"}
            out = io.StringIO()
            def run(argv, *, env, **kw):
                target = Path(argv[-2])
                self.assertEqual(env["SR_OPENING_NATIVE_WINDOWED_LARGE"], "1")
                self.assertNotIn("SR_OPENING_REAL_VIRTUAL", env)
                self.assertNotIn("SR_OPENING_NATIVE_PRESENT_TRACE", env)
                self.assertNotIn("SR_OPENING_EVIDENCE_PASSPHRASE", env)
                self.assertEqual(argv[-1], "")
                self.assertFalse((target/".seal-enabled").exists())
                role = Mock(side_effect=crop.WideStartupError(
                    "crop_geometry_mismatch", crop_shape=crop_shape(resized=True)))
                with patch.object(job, "verify_wine9", return_value=True), \
                        (target/"report.json").open("xb") as report:
                    self.assertEqual(job.diagnose(role, Mock(), Mock(), target, None, target/"game",
                                                  env, report), 2)
                return SimpleNamespace(returncode=2)
            mode = "surface-virtual-windowed-large"
            old = os.umask(0o077)
            try:
                with patch.dict(os.environ, env, clear=True), patch.object(sys, "argv", ["script", mode]), \
                        patch.object(hosted, "pins", return_value={"reference_mode":"native-calibration", "original_zip_sha256":"0"*64}), \
                        patch.object(hosted, "fetch"), patch.object(hosted, "unpack"), \
                        patch.object(hosted.subprocess, "run", side_effect=run), \
                        patch("opening_evidence.publish") as published, redirect_stdout(out):
                    self.assertEqual(hosted.main(), 2)
                    published.assert_not_called()
            finally:
                os.umask(old)
            self.assertIn("OPENING_WINDOWED_LARGE=exact=0 black=0 stable=0 startup=crop_geometry_mismatch",
                          out.getvalue())
            self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=windowed_large_window_setting_applied", out.getvalue())
            self.assertIn('"client":[640,479]', out.getvalue())
            self.assertIn('"client_inside_outer":false', out.getvalue())
            self.assertNotIn("4194305", out.getvalue())
            self.assertNotIn(tmp, out.getvalue())
