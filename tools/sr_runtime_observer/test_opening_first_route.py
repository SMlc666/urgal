"""Existing private-opening detectors exercised with generated RGB only."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from PIL import Image

import native_opening_calibration as native
import opening_first_route as first
import option_pair
import wine_virtual_desktop as vd
import opening_pair as pair
from test_opening_pair import Host, TITLE, PAUSE, VALID, REFS, RAIN, LETTER
from test_opening_preroll import fixtures


class StartRoute(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.out = self.root / "opening"
        self.out.mkdir()
        self.refs = self.root / "refs"
        self.refs.mkdir()
        self.project = self.root / "port-project"
        self.project.mkdir()
        (self.project / "project.godot").touch()
        cp932 = self.project / "assets/codepages"
        cp932.mkdir(parents=True)
        (cp932 / "cp932.tbl").write_bytes(b"generated fixture")
        _, self.wait, self.black, _ = fixtures()
        atlas = Image.new("RGBA", (240, 352))
        atlas.paste(self.wait.crop((384, 392, 624, 464)), (0, 0))
        for name, image in (("title", TITLE), ("pause", PAUSE), ("wait", self.wait), ("wait_atlas", atlas)):
            image.save(self.refs / (name + ".png"))

    def record(self, role, cut=None, replay=False):
        first_blend = .20 if role == "original" or replay else .17
        enter = [Image.blend(TITLE, self.wait, k) for k in (first_blend, .34, .47, .60, .70)]
        exit_ = [Image.blend(self.wait, self.black, x) for x in (.26, .36, .46, .56, .66)]
        intro = enter + ([self.black] * 9 if cut == "loading" else [self.wait] * 4 + exit_)
        tail = (VALID[len(RAIN):] if cut == "rain" else
                RAIN + [PAUSE] * 8 if cut == "letter" else
                [RAIN[0]] * 8 + VALID[8:] if cut == "rain.static" else VALID)
        frames = intro + tail
        frames.extend([PAUSE] * (pair.SAMPLES - len(frames)))
        host = Host(frames)
        times = [0, 1, 2] + [v for i in range(pair.SAMPLES)
                             for v in (i * pair.STEP_NS + 2, i * pair.STEP_NS + 3)]
        with patch.object(pair.port_preflight, "check",
                          return_value={"cp932": pair.port_preflight.CP932, "fontconfig_ja": True}), \
                patch.object(pair.time, "sleep"), patch.object(pair.time, "monotonic_ns", side_effect=times):
            pair.capture(host, role, REFS, self.out / role, project=self.project)
        self.assertEqual(host.clicks, [(80, 48)])

    def cli(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = first.main(["compare"], {"SR_PRIVATE_PAIR_ROOT": str(self.root)})
        self.assertNotIn(str(self.root), out.getvalue())
        return code, json.loads(out.getvalue())

    @patch.object(pair, "SAMPLES", 46)
    def test_actual_combined_synthetic_visual_witness(self):
        self.record("original")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["side"]), (2, "NOT_RUN", "port"))
        self.record("port")
        self.assertEqual(first.compare(self.root, virtual_pair=True)["first"], "bad_run")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["vm_wait"], result["audio"]),
                         (0, "OBSERVED_VISUAL_PASS", "NOT_RUN", "NOT_RUN"))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_missing_loading_is_red(self):
        self.record("original")
        self.record("port", cut="loading")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]), (2, "NOT_RUN", "preroll.wait_missing"))
        # Existing opening-only comparator passes the exact same capture.
        self.assertEqual(pair.compare(self.out, REFS)["status"], "PASS")

    @patch.object(pair, "SAMPLES", 46)
    def test_sensitivity_replay_freezes_rain_tiles_without_editing_receipt(self):
        self.record("original")
        self.record("port")
        manifest = self.out / "port" / "manifest.json"
        before = manifest.read_bytes()
        result = first.compare(self.root, rain_control=True)
        self.assertEqual(result["status"], "OBSERVED_VISUAL_PASS")
        self.assertEqual(result["rain_control"],
                         {"status": "DETECTED", "first": "rain.static", "rain_onset_bounds_ms": [1300, 1400]})
        self.assertEqual(manifest.read_bytes(), before)
        self.assertNotIn("rain_control", first.compare(self.root))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_missing_rain_is_red(self):
        self.record("original")
        self.record("port", cut="rain")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "preroll.rain_missing"))

    @patch.object(pair, "SAMPLES", 46)
    def test_bad_original_cannot_observe_a_port_difference(self):
        self.record("original", cut="letter")
        self.record("port", cut="rain.static")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["side"], result["first"]),
                         (2, "ENVIRONMENT_BLOCKED", "original", "letter.missing"))

    @patch.object(pair, "SAMPLES", 46)
    def test_manifest_and_references_must_be_present(self):
        self.record("original")
        self.record("port")
        (self.refs / "wait_atlas.png").unlink()
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "NOT_RUN", "missing_wait_references"))
        (self.out / "port" / "manifest.json").unlink()
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["side"], result["first"]),
                         (2, "NOT_RUN", "port", "missing_capture"))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_missing_letter_is_red(self):
        self.record("original")
        self.record("port", cut="letter")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]), (2, "NOT_RUN", "letter.missing"))

    @patch.object(pair, "SAMPLES", 46)
    def test_same_endpoints_observed_static_rain_is_difference(self):
        self.record("original")
        self.record("port", cut="rain.static")
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (1, "OBSERVED_VISUAL_DIFFERENCE", "rain.static"))

    @patch.object(pair, "SAMPLES", 46)
    def test_raw_prefix_replay_is_not_an_independent_pair(self):
        self.record("original")
        self.record("port", replay=True)
        code, result = self.cli()
        self.assertEqual((code, result["status"], result["first"]),
                         (2, "ENVIRONMENT_BLOCKED", "replayed_opening"))

    @patch.object(pair, "SAMPLES", 46)
    def test_first_wait_must_settle_on_both_sides_and_full_tail_is_authenticated(self):
        self.record("original")
        self.record("port")
        code, result = self.cli()
        self.assertEqual((code, result["status"]), (0, "OBSERVED_VISUAL_PASS"))
        for role in ("original", "port"):
            with self.subTest(role=role):
                folder = self.out / role
                manifest = folder / "manifest.json"
                doc = json.loads(manifest.read_text())
                rows = doc["events"]
                first_pause = next(i for i, row in enumerate(rows[2:], 2)
                    if REFS.observe(pair.read_image(folder / (row["sha256"] + ".png")))[0] == "pause")
                early = rows[first_pause + 1]["sha256"]
                tail = rows[-1]["sha256"]
                title = rows[0]["sha256"]
                manifest.chmod(0o600)
                # A valid title frame before 500 ms of support cannot turn
                # a flash into an accepted first wait.
                rows[first_pause + 1]["sha256"] = title
                manifest.write_text(json.dumps(doc))
                code, result = self.cli()
                self.assertEqual((code, result["status"], result["first"]),
                                 (2, "ENVIRONMENT_BLOCKED", f"compare.{role}.pause_lost"))
                rows[first_pause + 1]["sha256"] = early
                # The same genuine frame well after the settled wait belongs
                # to the unscored tail, not to the Start -> first wait route.
                rows[-1]["sha256"] = title
                manifest.write_text(json.dumps(doc))
                code, result = self.cli()
                self.assertEqual((code, result["status"]), (0, "OBSERVED_VISUAL_PASS"))
                self.assertEqual(pair.compare(self.out, REFS)["first"], "pause.lost")
                # A corrupted tail still fails integrity, even though its
                # visual classification is out of scope.
                rows[-1]["sha256"] = "0" * 64
                manifest.write_text(json.dumps(doc))
                code, result = self.cli()
                self.assertEqual((code, result["status"], result["first"]),
                                 (2, "ENVIRONMENT_BLOCKED", f"compare.{role}.invalid_image_file"))
                rows[-1]["sha256"] = tail
                manifest.write_text(json.dumps(doc))

    def test_disabled_capture_cannot_touch_the_window(self):
        factory, capture = Mock(), Mock()
        result = first.capture(self.root, "original", {}, window_factory=factory, capture_fn=capture)
        self.assertEqual(result["status"], "NOT_RUN")
        factory.assert_not_called()
        capture.assert_not_called()

    def test_capture_driver_requires_bound_virtual_original_and_keeps_defaults(self):
        auth = self.root / "owned-auth"
        auth.touch(mode=0o600)
        env = {"SR_PRIVATE_OPENING_APPROVED": "1", "XAUTHORITY": str(auth), "DISPLAY": ":97",
               "SR_OPENING_OWNER_PID": "112", "SR_OPENING_WINDOW": "0xa1",
               "SR_OPENING_PORT_PROJECT": str(self.project)}
        direct, virtual, paired_port, capture = Mock(), Mock(), Mock(), Mock()
        kwargs = dict(window_factory=direct, virtual_factory=virtual,
                      paired_port_factory=paired_port, capture_fn=capture)
        first.capture(self.root, "original", env, **kwargs)
        direct.assert_called_once_with(":97", 161, 16, "original", 112)
        virtual.assert_not_called()
        paired_port.assert_not_called()
        for role, extra in (("original", {"SR_OPENING_VIRTUAL_PAIR": "1"}),
                            ("port", {"SR_OPENING_VIRTUAL_PAIR": "1", "SR_OPENING_VIRTUAL_ROOT": "200"}),
                            ("original", {"SR_OPENING_VIRTUAL_ROOT": "200", "SR_OPENING_VIRTUAL_PARENT": "201"})):
            with self.subTest(role=role, extra=extra):
                capture.reset_mock()
                with self.assertRaisesRegex(ValueError, "^" + vd.NO_CHILD + "$"):
                    first.capture(self.root, role, dict(env, **extra), **kwargs)
                capture.assert_not_called()
        paired = dict(env, SR_OPENING_VIRTUAL_PAIR="1")
        with patch.object(first, "prepare_port_title") as ready:
            first.capture(self.root, "port", paired, **kwargs)
        paired_port.assert_called_once_with(":97", 161, 24, "port", 112)
        self.assertIs(ready.call_args.args[0], paired_port.return_value)
        self.assertNotIn("title_guard", capture.call_args.kwargs)
        self.assertIs(capture.call_args.kwargs["prepare_press"], paired_port.return_value.prepare_press)
        first.capture(self.root, "original",
                      dict(paired, SR_OPENING_VIRTUAL_ROOT="200", SR_OPENING_VIRTUAL_PARENT="201"),
                      **kwargs)
        virtual.assert_called_once_with(":97", 161, 16, "original", 112, desktop_binding=(200, 201))
        virtual.return_value.prepare_start.assert_called_once_with()
        self.assertEqual(capture.call_args.kwargs["seal_guard"], virtual.return_value.verify_input_boundary)
        self.assertEqual(capture.call_args.kwargs["title_guard"], virtual.return_value.require_neutral_title)
        self.assertIs(capture.call_args.kwargs["acquire_title"], virtual.return_value.acquire_fresh_title)
        self.assertIs(capture.call_args.kwargs["prepare_press"], virtual.return_value.prepare_press)
        original = dict(paired, SR_OPENING_VIRTUAL_ROOT="200", SR_OPENING_VIRTUAL_PARENT="201")
        virtual.return_value.prepare_start.side_effect = native.CalibrationError("native_title_unverified")
        capture.reset_mock()
        with self.assertRaisesRegex(ValueError, r"^original\.title_readiness_unverified$"):
            first.capture(self.root, "original", original, **kwargs)
        capture.assert_not_called()
        virtual.return_value.prepare_start.side_effect = None

        capture.side_effect = ValueError("not_title")
        with patch.object(first, "prepare_port_title"):
            for role, route, expected in (
                ("original", original, r"^original\.title_reference_mismatch$"),
                ("port", paired, r"^port\.not_title$"),
            ):
                with self.subTest(role=role), self.assertRaisesRegex(ValueError, expected):
                    first.capture(self.root, role, route, **kwargs)
        capture.side_effect = ValueError(first.ORIGINAL_TITLE_NEUTRAL)
        with self.assertRaisesRegex(ValueError, r"^original\.title_seal_not_neutral$"):
            first.capture(self.root, "original", original, **kwargs)
        capture.side_effect = ValueError("not_title")
        with self.assertRaisesRegex(ValueError, "^not_title$"):
            first.capture(self.root, "original", env, **kwargs)

    def test_paired_port_readiness_drains_startup_but_returns_no_frame(self):
        blank = Image.new("RGB", TITLE.size)
        window = Mock()
        window.grab.side_effect = [TITLE, blank, TITLE, TITLE]
        tick = [0]
        def sleep(seconds):
            tick[0] += seconds

        result = first.prepare_port_title(window, REFS, now=lambda: tick[0], sleep=sleep)
        self.assertIsNone(result)
        window.command.assert_called_once_with("mousemove", "639", "479")
        self.assertEqual(window.grab.call_count, 4)
        window.reset_mock()
        window.grab.side_effect = None
        window.grab.return_value = blank
        with self.assertRaisesRegex(ValueError, r"^port\.not_title$"):
            first.prepare_port_title(window, REFS, now=lambda: tick[0], sleep=sleep)
        self.assertLessEqual(window.grab.call_count, 81)
        window.command.assert_called_once_with("mousemove", "639", "479")

    def test_original_snapshot_is_fresh_neutral_and_hover_happens_afterward(self):
        # The calibrated grid permits this tiny change, so only the original's
        # strict art witness distinguishes the authored neutral/hover fixture.
        hover = TITLE.copy()
        hover.putpixel(pair.START, (255, 2, 1))
        REFS.check_title(hover)
        def classify(image):
            state = "hover" if image.getpixel(pair.START) == (255, 2, 1) else "neutral"
            return state, None

        real_press = native.press_verified_start
        for stale in (False, True):
            with self.subTest(stale=stale):
                window = object.__new__(first.VirtualOpeningWindow)
                window.xid, window.env, window.role = 123, {}, "original"
                window.desktop_binding = (200, 201)
                window._prepared, window._release_pending, window._check_after_release = False, False, False
                events = []
                reads = iter([TITLE, TITLE, hover if stale else TITLE, hover, PAUSE])

                def grab():
                    im = next(reads)
                    events.append(("frame", "pause" if im is PAUSE else classify(im)[0]))
                    return im

                def command(*args):
                    events.append(args)
                    return ""

                window.grab = grab
                target = self.out/("stale" if stale else "fresh")
                with patch.object(first.OwnedOpeningWindow, "check", return_value=False), patch.object(
                    first.Window, "command", side_effect=command
                ), patch.object(vd, "verify_parent", return_value=201), patch.object(
                    native.sr_accept, "classify", side_effect=classify
                ), patch.object(native, "observe_title", wraps=native.observe_title) as ready, \
                        patch.object(native, "press_verified_start",
                                     side_effect=lambda w: real_press(w, sleep=lambda _: None)), \
                        patch.object(pair, "SAMPLES", 1):
                    window.prepare_start()
                    ready.assert_called_once()
                    kwargs = dict(title_guard=window.require_neutral_title, prepare_press=window.prepare_press)
                    if stale:
                        with self.assertRaisesRegex(ValueError, r"^original\.title_seal_not_neutral$"):
                            pair.capture(window, "original", REFS, target, **kwargs)
                    else:
                        pair.capture(window, "original", REFS, target, **kwargs)
                expected = [("mousemove", "639", "479"), ("frame", "neutral"), ("frame", "neutral")]
                if stale:
                    self.assertEqual(events, expected + [("frame", "hover")])
                else:
                    self.assertEqual(events, expected + [("frame", "neutral"), ("mousemove", "80", "48"),
                        ("frame", "hover"), ("mousedown", "1"), ("mouseup", "1"), ("frame", "pause")])
                manifest = json.loads((target/"manifest.json").read_text())
                self.assertEqual(manifest["complete"], not stale)
                if not stale:
                    self.assertEqual(manifest["events"][0]["sha256"], REFS.ids[0])

    def test_fresh_title_search_requires_both_witnesses_without_resetting_budget(self):
        off = Image.new("RGB", TITLE.size)
        partial = TITLE.copy()
        partial.putpixel(pair.START, (255, 2, 1))
        # The reference allows the one-pixel change; the native witness does not.
        REFS.check_title(partial)
        self.assertRaises(ValueError, REFS.check_title, off)

        exact_bad_grid = Image.new("RGB", TITLE.size, "red")
        for scenario, samples, expected in (
            ("settles", [off, partial] * 3 + [TITLE, PAUSE], None),
            ("both_fail", [off] * 10, first.ORIGINAL_TITLE_REFERENCE),
            ("exact_but_grid_fails", [exact_bad_grid] + [off] * 9, first.ORIGINAL_TITLE_EXACT_REF),
        ):
            with self.subTest(scenario=scenario):
                w = object.__new__(first.VirtualOpeningWindow)
                w._prepared, w._title_deadline, w.driver = True, .65, "x11"
                t = [0.]
                seen = []
                def now():
                    return t[0]
                def stamp():
                    return 1_000_000_000 + round(t[0] * 1e9)
                def sleep(delay):
                    t[0] += delay
                def classify(im):
                    neutral = im.tobytes() in (TITLE.tobytes(), exact_bad_grid.tobytes())
                    return ("neutral" if neutral else "unknown"), None
                def arm(clock):
                    seen.append("arm")
                    t[0] += .001
                    return TITLE, clock()
                def press(_):
                    seen.append("press")
                    t[0] += .001
                w.prepare_press = arm
                w.grab = Mock(side_effect=samples)
                w.click = Mock(side_effect=press)
                w.check = Mock()
                target = self.out / scenario
                kw = dict(title_guard=w.require_neutral_title, prepare_press=w.prepare_press,
                          acquire_title=lambda read, ref: w.acquire_fresh_title(read, ref, now=now, sleep=sleep))
                with patch.object(native.sr_accept, "classify", side_effect=classify), \
                        patch.object(pair.time, "monotonic_ns", side_effect=stamp), \
                        patch.object(pair.time, "sleep"), patch.object(pair, "SAMPLES", 1):
                    if expected:
                        with self.assertRaises(ValueError) as exc:
                            pair.capture(w, "original", REFS, target, **kw)
                        self.assertEqual(str(exc.exception), "not_title" if expected == first.ORIGINAL_TITLE_REFERENCE else expected)
                    else:
                        pair.capture(w, "original", REFS, target, **kw)
                doc = json.loads((target / "manifest.json").read_text())
                if expected:
                    self.assertEqual(seen, [])
                    self.assertEqual(doc["events"], [])
                    self.assertFalse(doc["complete"])
                    self.assertAlmostEqual(t[0], .65)
                else:
                    self.assertEqual(seen, ["arm", "press"])
                    self.assertEqual(doc["events"][0], dict(ns=0, sha256=REFS.ids[0]))
                    self.assertEqual(doc["pre_press"]["ns"], 1_000_000)
                    self.assertEqual(doc["events"][1]["ns"], 2_000_000)
                    self.assertEqual(w.grab.call_count, 8)
                    self.assertNotIn(pair.digest(off.tobytes()), [row.get("sha256") for row in doc["events"]])
                    self.assertTrue(doc["complete"])

    def test_missing_verified_hover_after_neutral_never_presses(self):
        window = object.__new__(first.VirtualOpeningWindow)
        window._prepared = True
        window.grab = Mock(return_value=TITLE)
        window.check = Mock()
        window.command = Mock()
        tick = [0]
        observe = native.observe_start_hover

        def sleep(seconds):
            tick[0] += seconds

        with patch.object(native.sr_accept, "classify", return_value=("neutral", None)), \
                patch.object(native, "observe_start_hover", side_effect=lambda w, check, **kwargs:
                    observe(w, check, now=lambda: tick[0], sleep=sleep, **kwargs)):
            with self.assertRaisesRegex(ValueError, r"^original\.start_hover_unverified$"):
                window.prepare_press(lambda: round(tick[0] * 1e9))
        self.assertGreaterEqual(tick[0], 4)
        self.assertLess(tick[0], 4.2)
        window.command.assert_called_once_with("mousemove", "80", "48")

    def test_virtual_ancestry_change_after_press_releases_then_aborts_before_frame(self):
        window = object.__new__(first.VirtualOpeningWindow)
        window.xid, window.env, window.role = 123, {}, "original"
        window.desktop_binding = (200, 201)
        window._prepared, window._release_pending, window._check_after_release = True, False, False
        window.grab = Mock(return_value=TITLE)
        real_press = native.press_verified_start
        with patch.object(first.OwnedOpeningWindow, "check", return_value=False), patch.object(
            first.Window, "command", return_value=""
        ) as xdo, patch.object(vd, "verify_parent", side_effect=[201, 201, 202]), patch.object(
            native.sr_accept, "classify", return_value=("hover", None)
        ), patch.object(native, "press_verified_start", side_effect=lambda w: real_press(w, sleep=lambda _: None)), \
                patch.object(pair, "SAMPLES", 1):
            with self.assertRaisesRegex(ValueError, "^" + vd.NO_CHILD + "$"):
                pair.capture(window, "original", REFS, self.out/"original",
                             seal_guard=window.verify_input_boundary, prepare_press=window.prepare_press)
        self.assertEqual([call.args for call in xdo.call_args_list],
                         [("mousemove", "80", "48"), ("mousedown", "1"), ("mouseup", "1")])
        self.assertEqual(window.grab.call_count, 2)  # The title frame and reverified hover only.
        manifest = json.loads((self.out/"original"/"manifest.json").read_text())
        self.assertFalse(manifest["complete"])
        self.assertEqual(len(manifest["events"]), 2)

    def test_explicit_pair_adapters_keep_same_hold_and_release_clock(self):
        real_press, real_observe = native.press_verified_start, native.observe_start_hover
        hover = TITLE.copy()
        hover.putpixel(pair.START, (255, 2, 1))
        for role, cls in (("original", first.VirtualOpeningWindow), ("port", first.PairedPortOpeningWindow)):
            with self.subTest(role=role):
                tick = [0]
                presses, releases = [], []
                window = object.__new__(cls)
                window.xid, window.env, window.role = 123, {}, role
                window.desktop_binding = (200, 201)
                window._prepared, window._release_pending, window._check_after_release = True, False, False

                def clock():
                    return tick[0]

                def sleep(seconds):
                    tick[0] += round(seconds * 1_000_000_000)

                def grab():
                    tick[0] += 1
                    return hover if tick[0] > 600_000_000 and not releases else TITLE

                def command(name, *_args):
                    if name == "mousedown":
                        presses.append(clock())
                    elif name == "mouseup":
                        releases.append(clock())
                    return ""

                def classify(frame):
                    return ("hover" if frame.getpixel(pair.START) == (255, 2, 1)
                            else "neutral"), None

                def observe(w, check, **kwargs):
                    return real_observe(w, check, now=lambda: clock()/1e9, sleep=sleep, **kwargs)

                window.grab = grab
                target = self.out/role
                with patch.object(first.OwnedOpeningWindow, "check", return_value=False), patch.object(
                    first.Window, "command", side_effect=command
                ), patch.object(vd, "verify_parent", return_value=201), patch.object(
                    native.sr_accept, "classify", side_effect=classify
                ), patch.object(native, "press_verified_start", side_effect=lambda w: real_press(w, sleep=sleep)), \
                        patch.object(native, "observe_start_hover", side_effect=observe), \
                        patch.object(pair.time, "sleep", side_effect=sleep), \
                        patch.object(pair.time, "monotonic_ns", side_effect=clock), patch.object(pair, "SAMPLES", 1), \
                        patch.object(pair.port_preflight, "check",
                                     return_value={"cp932": pair.port_preflight.CP932, "fontconfig_ja": True}):
                    pair.capture(window, role, REFS, target, project=self.project, prepare_press=window.prepare_press)
                    self.assertEqual(len(presses), 1)
                    self.assertEqual(releases[0] - presses[0], 350_000_000)
                    path = target/"manifest.json"
                    manifest = json.loads(path.read_text())
                    self.assertEqual(manifest["version"], 2)
                    self.assertEqual(manifest["events"][1]["ns"], releases[0])
                    self.assertEqual(manifest["events"][2]["ns"] - manifest["events"][1]["ns"], 1)
                    self.assertEqual(presses[0], manifest["pre_press"]["ns"])
                    if role == "original":
                        self.assertGreater(manifest["pre_press"]["ns"] - manifest["events"][0]["ns"], 500_000_000)
                        self.assertNotEqual(manifest["pre_press"]["sha256"], manifest["events"][0]["sha256"])
                    def inspect(**kwargs):
                        return pair.inspect(target, role, REFS,
                                            analyze=lambda frames, _: [ns for ns, _ in frames], **kwargs)
                    self.assertEqual(inspect(manifest_version=2)[1], [1])
                    with self.assertRaisesRegex(ValueError, "^bad_run$"):
                        inspect()  # Legacy v1 cannot replay a v2 artifact.
                    path.chmod(0o600)
                    pre = manifest["pre_press"]
                    for field, value, code in (
                        ("ns", manifest["events"][0]["ns"], "prepare_press_clock"),
                        ("ns", manifest["events"][1]["ns"], "clock_gap"),
                        ("ns", manifest["events"][1]["ns"] - 500_000_001,
                         "clock_gap" if role == "original" else "prepare_press_clock"),
                        ("ns", manifest["events"][0]["ns"] + pair.PREPARE_MAX_NS + 1, "prepare_press_clock"),
                        ("sha256", "not-a-digest", "bad_frame"),
                    ):
                        with self.subTest(tamper=field, code=code):
                            path.write_text(json.dumps(dict(manifest, pre_press=dict(pre, **{field: value}))))
                            with self.assertRaisesRegex(ValueError, "^" + code + "$"):
                                inspect(manifest_version=2)
                    if role == "original":
                        # The replacement PNG is authentic neutral art and has
                        # a valid manifest digest; it cannot pass as Start hover.
                        path.write_text(json.dumps(dict(manifest, pre_press=dict(pre, sha256=REFS.ids[0]))))
                        with self.assertRaisesRegex(ValueError, r"^original\.start_hover_unverified$"):
                            inspect(manifest_version=2)

    def test_bound_existing_owner_rejected_before_any_click(self):
        auth = self.root / "owned-auth"
        auth.touch(mode=0o600)
        env = {"SR_PRIVATE_OPENING_APPROVED": "1", "XAUTHORITY": str(auth), "DISPLAY": ":97",
               "SR_OPENING_OWNER_PID": "112", "SR_OPENING_WINDOW": "0xa1"}
        capture = Mock()

        def constructor(display, xid, depth, role, pid):
            self.assertEqual((display, xid, depth, role, pid), (":97", 161, 16, "original", 112))
            fake = object.__new__(first.OwnedOpeningWindow)
            fake.expected_pid, fake.xid = pid, xid
            fake.exact_focus = False
            fake.command = Mock(return_value="113")
            with patch.object(first.Window, "check"):
                fake.check()

        with self.assertRaisesRegex(ValueError, "wrong_window_owner"):
            first.capture(self.root, "original", env, window_factory=constructor, capture_fn=capture)
        capture.assert_not_called()

    def test_exact_focus_rejects_root_fallback_before_owner_or_input(self):
        fake = object.__new__(first.OwnedOpeningWindow)
        fake.expected_pid, fake.xid, fake.exact_focus = 112, 161, True
        fake.command = Mock(return_value="112")
        with patch.object(first.Window, "check", return_value=True):
            with self.assertRaisesRegex(ValueError, "^wrong_focus$"):
                fake.check()
        fake.command.assert_not_called()
        with patch.object(first.Window, "check", return_value=False):
            self.assertIs(fake.check(), False)
        fake.command.assert_called_once_with("getwindowpid", "161")


if __name__ == "__main__":
    unittest.main()
