"""Asset-free tests of the native Entis adapter and common explorer integration."""
from contextlib import contextmanager
from copy import deepcopy
import json
from pathlib import Path
import shutil
import subprocess
from threading import Event
import unittest
from unittest.mock import Mock, patch
from types import SimpleNamespace
import sys
import os
import importlib.util

from compare import Refused, _stream, accepted_action
from adapters.entis_port import (ENTIS_NAMED_MODAL_ADAPTER, _entis_named_modal_state, entis_glyph_rows,
    EntisNamedModalPort, entis_modal_command_event)
from compare_entis_owned import (_native_control_explore, _native_controls_allowed,
                                 _NATIVE_CONTROL_SCOPE, _NATIVE_CONTROL_OFF)
from native.windows_entis_controls import NativeControls, IDENTITY, _snapshot, start_entis_original_controls

HERE = Path(__file__).resolve().parent
TITLE = {"scene": "title", "modal_depth": 0, "modal_kind": "none"}
CONFIG = {"scene": "front_modal", "modal_depth": 1, "modal_kind": "config"}


class RPC:
    def __init__(self, *, deny=None, accepted_progress="released"):
        self.gen, self.state, self.phase, self.deny = 1, TITLE, "idle", deny
        self.accepted_progress = accepted_progress
        self.enabled = ["config"]
        self.requests = []

    def controlssnapshot(self):
        if self.deny == "snapshot_timeout":
            return None
        return {"generation": self.gen, "hwnd": 7, "state": deepcopy(self.state),
                "offers": [{"name": name, "x": 137, "y": 249} for name in self.enabled],
                "coverage": {"unmapped_buttons": 3, "unverified_subtrees": 1, "other_leaves": 2}}

    def controlsbegin(self, gen, name, hwnd):
        self.requests.append((gen, name, hwnd))
        self.phase = "moving"
        return self.deny != "begin"

    def controlsresult(self, gen):
        if self.deny == "receipt" and self.phase == "accepted":
            return "refused"
        return self.phase

    def controlspermit(self, gen, phase):
        return self.deny != phase and self.phase == phase


def native(rpc, *, foreground=7, owns=True, progress=lambda _: None, glyph_domain=False):
    t = [0.]

    def tap(pid, *, before_press, before_release, **kwargs):
        assert pid == 12 and kwargs == {"size": (800, 600), "point": (137, 249),
                                      "expected_window": 7, "recheck": True,
                                      "uncoalesced_move": True}
        if rpc.deny != "hover_timeout":
            rpc.phase = "hover"
        if not before_press():
            return "no-hover"
        rpc.phase = "press_allowed" if rpc.deny == "held_timeout" else "held"
        if not before_release():
            return "no-down"
        if rpc.deny == "accepted_timeout":
            rpc.phase = rpc.accepted_progress
        else:
            rpc.phase = "accepted"
            rpc.gen += 1
            rpc.state, rpc.enabled = CONFIG, []
        return None

    def pause(dt):
        t[0] += 1 if getattr(rpc, 'deny', '') in ('snapshot_timeout', 'hover_timeout', 'held_timeout', 'accepted_timeout') else dt

    return NativeControls(12, rpc, Event(),
                          foreground=foreground if callable(foreground) else lambda _: foreground,
                          owns=lambda pid, hwnd: owns and pid == 12 and hwnd == 7,
                          tap=tap, clock=lambda: t[0], pause=pause, progress=progress, glyph_domain=glyph_domain)


class EntisNativeControlsTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_production_hooks_and_negative_controls(self):
        subprocess.run([shutil.which("node"), str(HERE / "test_entis_native_controls.js")],
                       check=True, timeout=15, capture_output=True)

    def test_private_original_led_scope_refuses_wrong_source_or_mixed_flags(self):
        good = {**_NATIVE_CONTROL_SCOPE, **dict.fromkeys(_NATIVE_CONTROL_OFF, "false")}
        for expanded in (False, True):
            env = good | {"OWNED_EXTENDED_CONTINUATION": "true" if expanded else "false"}
            self.assertTrue(_native_controls_allowed(env, "nt", expanded=expanded))
            self.assertFalse(_native_controls_allowed(env, "posix", expanded=expanded))
            self.assertFalse(_native_controls_allowed(env, "nt", expanded=not expanded))
            self.assertFalse(_native_controls_allowed(env, "nt", expanded="true"))
            for key in _NATIVE_CONTROL_SCOPE:
                with self.subTest(key=key, expanded=expanded):
                    self.assertFalse(_native_controls_allowed(env | {key: "unverified"}, "nt", expanded=expanded))
            for key in _NATIVE_CONTROL_OFF:
                if key == "OWNED_EXTENDED_CONTINUATION":
                    continue
                with self.subTest(key=key, expanded=expanded):
                    self.assertFalse(_native_controls_allowed(env | {key: "true"}, "nt", expanded=expanded))
            for key in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID",
                        "HY_ALTERNATE_DRIVE_ID", "SR_OPENING_EVIDENCE_PASSPHRASE",
                        "URGAL_PRIVATE_ASSETS_TOKEN", "URGAL_PRIVATE_ASSETS_PASSWORD"):
                with self.subTest(key=key, expanded=expanded):
                    self.assertFalse(_native_controls_allowed(env | {key: "fixture"}, "nt", expanded=expanded))

    def test_original_led_expansion_only_uses_common_fair_bounded_explorer(self):
        from compare import MAX_EXPLORE_EDGES, MAX_EXPLORE_DEPTH
        for expanded, budget in ((False, {"max_edges": 7, "max_depth": 3}),
                (True, {"max_edges": MAX_EXPLORE_EDGES, "max_depth": MAX_EXPLORE_DEPTH,
                        "fair_branches": True, "time_budget_seconds": 1200})):
            with self.subTest(expanded=expanded), \
                 patch("compare_entis_owned._import_owned_port", return_value=None), \
                 patch("compare_entis_owned.explore", return_value={"status": "not_run"}) as walk:
                result, code = _native_control_explore(None, None, None, "1" * 40, expanded=expanded)
                self.assertEqual(code, 3)
                self.assertFalse(result["left_catalog"]["catalog_complete"])
                options = walk.call_args.kwargs
                self.assertTrue(options.pop("prepare_right_first"))
                self.assertTrue(options.pop("report_extra_actions"))
                self.assertIn("entis.glyph_coverage", options.pop("optional_event_domains"))
                self.assertEqual(options, budget)
        with patch("compare_entis_owned._import_owned_port") as boot:
            result, code = _native_control_explore(None, None, None, "1" * 40, expanded=1)
            self.assertEqual(code, 2)
            self.assertEqual(result["first"]["kind"], "native_control_scope_unverified")
            boot.assert_not_called()

    def test_glyph_receipt_domain_is_bounded_and_never_equates_unknown_to_absent(self):
        story = {"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"}
        row = RPC().controlssnapshot() | {"state": story, "offers": []}
        state = _entis_named_modal_state(story)
        for name, present in (("present", True), ("absent", False)):
            self.assertEqual(_snapshot(row | {"glyph_presence": name})[2], state)
            event, coverage = entis_glyph_rows(state, name)
            self.assertEqual(event["fields"], {"present": present})
            self.assertEqual(coverage["fields"], {"status": "observed"})
        self.assertEqual(entis_glyph_rows(state, "unverified")[0]["fields"], {"status": "unverified"})
        self.assertEqual(entis_glyph_rows(state), entis_glyph_rows(state, "unverified"))
        for bad in (None, True, "", "unknown", [], {"present": False}):
            with self.assertRaises(Refused):
                _snapshot(row | {"glyph_presence": bad})
        with self.assertRaises(Refused):
            _snapshot(RPC().controlssnapshot() | {"glyph_presence": "absent"})

    def test_snapshot_schema_never_exports_pid_hwnd_or_coordinates(self):
        rpc = RPC()
        session = native(rpc)
        # Independently bounded new action and successor state. A Story
        # wait itself does not authorize legacy/unverified advance input.
        start = rpc.controlssnapshot() | {"offers": [{"name": "new_game", "x": 137, "y": 249}]}
        self.assertEqual(_snapshot(start)[3], {"new_game": (137,249)})
        story = {"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"}
        self.assertEqual(_snapshot(start | {"state": story, "offers": []})[2], _entis_named_modal_state(story))
        for bad in (start | {"state": story}, start | {"state": story | {"modal_kind": "config"}, "offers": []}):
            with self.assertRaises(Refused):
                _snapshot(bad)
        self.assertEqual(session.observe(),
                         {"state": _entis_named_modal_state(TITLE), "enabled": ["config"],
                          "terminal": False, "catalog_complete": False})
        for updates in ({"generation": True}, {"hwnd": 0}, {"offers": [
                {"name": "config", "x": 0, "y": 249}]}, {"offers": [
                {"name": "foreign", "x": 137, "y": 249}]},
                {"offers": [{"name": "config", "x": 137, "y": 249}] * 2},
                {"state": CONFIG}, {"extra": 1}):
            with self.subTest(updates=updates):
                with self.assertRaises(Refused):
                    _snapshot(rpc.controlssnapshot() | updates)
        with self.assertRaises(Refused):
            native(rpc, owns=False).observe()
        background = native(rpc, foreground=8)
        self.assertEqual(background.observe()["enabled"], ["config"])
        with self.assertRaises(Refused):
            with background.actions["config"]():
                self.fail("background observation must not authorize input")
        self.assertEqual(rpc.requests, [])

    def test_modal_filter_ordinary_escape_is_leased_and_requires_closed_successor(self):
        for failure in (None, "permit", "receipt", "stale", "foreground"):
            class ModalRPC(RPC):
                def __init__(self):
                    super().__init__();self.state,self.enabled=CONFIG,["cancel_request"]
                def controlssnapshot(self):
                    row=super().controlssnapshot()
                    if self.state==CONFIG:row["offers"]=[{"name":"cancel_request","key":"escape"}]
                    return row
                def controlskeypermit(self, gen):
                    return gen==self.gen and failure!="permit"
            rpc=ModalRPC();requests=[]
            def escape(pid, *, window, before_press, check_unheld):
                self.assertEqual((pid,window,check_unheld),(12,7,True))
                requests.append("escape")
                if not before_press():return "key_refused"
                rpc.phase="refused" if failure=="receipt" else "accepted"
                rpc.gen+=1;rpc.state,rpc.enabled=TITLE,["config"]
                return None
            session=native(rpc,foreground=8 if failure=="foreground" else 7)
            session.escape=escape
            session.tap=lambda *args,**kwargs: self.fail("keyboard offer used coordinate pointer")
            view=session.observe();self.assertEqual(view["enabled"],["cancel_request"])
            action=session.actions["cancel_request"]
            if failure=="stale":rpc.gen+=1
            if failure:
                with self.assertRaises(Refused), action():self.fail("unqualified key produced accepted trace")
                self.assertEqual(requests,[] if failure in ("stale","foreground") else ["escape"])
            else:
                with action() as wire:
                    self.assertEqual([json.loads(line) for line in wire][1:3],
                                     [accepted_action("cancel_request"),_entis_named_modal_state(TITLE)])
                self.assertEqual(requests,["escape"])
        row=RPC().controlssnapshot()
        for bad in ({"name":"cancel_request","key":"vk_12"},{"name":"cancel_request","x":1,"y":1},
                    {"name":"config","key":"escape"}):
            with self.assertRaises(Refused):_snapshot(row|{"state":CONFIG,"offers":[bad]})
        with self.assertRaises(Refused):_snapshot(row|{"offers":[{"name":"cancel_request","key":"escape"}]})


    def test_story_key_lease_accepts_only_bound_ordinary_input_and_fresh_wait(self):
        story = {"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"}
        for key in ("enter", "space"):
            for failure in (None, "wrong_generation", "unqualified"):
                class StoryRPC(RPC):
                    def __init__(self):
                        super().__init__()
                        self.state, self.enabled = story, ["advance"]

                    def controlssnapshot(self):
                        return super().controlssnapshot() | {"offers": [{"name": "advance", "key": key}]}

                    def controlskeypermit(self, gen):
                        return gen == self.gen

                rpc = StoryRPC()
                sent = []

                def ordinary(_pid, *, window, key, before_press):
                    self.assertEqual(window, 7)
                    self.assertTrue(before_press())
                    sent.append(key)
                    rpc.phase = "refused" if failure == "unqualified" else "accepted"
                    if failure != "wrong_generation":
                        rpc.gen += 1
                    return None

                session = native(rpc)
                session.story_key = ordinary
                session.tap = lambda *args, **kwargs: self.fail("keyboard offer used coordinate input")
                session.escape = lambda *args, **kwargs: self.fail("advance used unqualified Escape")
                self.assertEqual(session.observe()["enabled"], ["advance"])
                if failure:
                    with self.assertRaises(Refused), session.actions["advance"]():
                        self.fail("unqualified Story successor")
                else:
                    with session.actions["advance"]() as wire:
                        self.assertEqual([json.loads(line) for line in wire][1:3],
                                         [accepted_action("advance"), _entis_named_modal_state(story)])
                self.assertEqual(sent, [key])
        row = RPC().controlssnapshot()
        for state, offer in ((TITLE, {"name": "advance", "key": "enter"}),
                             (CONFIG, {"name": "advance", "key": "space"}),
                             (story, {"name": "advance", "key": "vk_1b"}),
                             (story, {"name": "advance", "x": 20, "y": 20})):
            with self.assertRaises(Refused):
                _snapshot(row | {"state": state, "offers": [offer]})

    def test_dynamic_navigation_key_is_local_and_remains_a_generation_lease(self):
        story = {"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"}
        for state, name, key, successor in (
            (CONFIG, "cancel_request", "vk_51", TITLE),
            (story, "advance", "vk_5a", story),
            (story, "advance", "vk_28", story),
        ):
            for failure in (None, "stale", "permit", "native_refusal", "successor"):
                with self.subTest(name=name, key=key, failure=failure):
                    class DynamicRPC(RPC):
                        def __init__(self):
                            super().__init__()
                            self.state, self.enabled = state, [name]

                        def controlssnapshot(self):
                            row = super().controlssnapshot()
                            if self.state == state:
                                row["offers"] = [{"name": name, "key": key}]
                            return row

                        def controlskeypermit(self, gen):
                            return self.gen == gen and failure != "permit"

                    rpc = DynamicRPC()
                    sent = []

                    def ordinary(pid, *, window, key, before_press):
                        self.assertEqual((pid, window), (12, 7))
                        if not before_press():
                            return "refused"
                        sent.append(key)
                        rpc.phase = "refused" if failure == "native_refusal" else "accepted"
                        if failure != "successor":
                            rpc.gen += 1
                            rpc.state = successor
                            if successor != state:
                                rpc.enabled = ["config"]
                        return None

                    session = native(rpc)
                    session.navigation_key = ordinary
                    session.story_key = session.escape = session.tap = lambda *a, **k: self.fail("wrong physical route")
                    self.assertEqual(session.observe()["enabled"], [name])
                    action = session.actions[name]
                    if failure == "stale":
                        rpc.gen += 1
                    if failure:
                        with self.assertRaises(Refused), action():
                            self.fail("unqualified dynamic input")
                    else:
                        with action() as wire:
                            self.assertEqual([json.loads(line) for line in wire][1:3],
                                             [accepted_action(name), _entis_named_modal_state(successor)])
                    self.assertEqual(sent, [] if failure in ("stale", "permit") else [key])
        row = RPC().controlssnapshot()
        for token in ("vk_10", "vk_11", "vk_12", "vk_5b", "vk_1b", "vk_20", "vk_0d",
                      "vk_5A", "vk_001", "vk_-1", "vk_+1", "q", 0x51, None):
            with self.subTest(token=token), self.assertRaises(Refused):
                _snapshot(row | {"state": CONFIG, "offers": [{"name": "cancel_request", "key": token}]})

    def test_dynamic_modal_button_requires_current_name_and_consumed_command_fields(self):
        from hashlib import sha256
        digest = sha256("ID_GENERATED_TOGGLE".encode("utf-16le")).hexdigest()
        action = "b." + digest[:62]
        fields = {"id_sha256": digest, "full_id_sha256": "a" * 64,
                  "notification": 3, "parameter": -7}
        row = RPC().controlssnapshot() | {"state": CONFIG,
            "offers": [{"name": action, "x": 137, "y": 249}]}
        self.assertEqual(_snapshot(row)[3], {action: (137, 249)})
        for state in (TITLE, {"scene": "story_wait", "modal_depth": 0, "modal_kind": "none"}):
            with self.assertRaises(Refused):
                _snapshot(row | {"state": state})
        for change in ({"name": "b." + "f" * 63}, {"name": "b." + "Z" * 62},
                       {"name": action, "x": 0}, {"name": "unknown"}):
            with self.assertRaises(Refused):
                _snapshot(row | {"offers": [row["offers"][0] | change]})
        with self.assertRaises(Refused):
            _snapshot(row | {"offers": row["offers"] * 2})
        independent = object.__new__(EntisNamedModalPort)
        self.assertEqual(independent._admit_codes(_entis_named_modal_state(CONFIG), [action]),
                         {action: b"@00"})
        self.assertEqual(independent._admit_codes(_entis_named_modal_state(CONFIG), [action, "cancel_request"]),
                         {action: b"@00", "cancel_request": b"@01"})
        combined = row | {"offers": row["offers"] + [{"name": "cancel_request", "key": "vk_51"}]}
        self.assertEqual(_snapshot(combined)[3], {action: (137, 249), "cancel_request": "vk_51"})
        for enabled in ([action, action], ["unknown"], ["cancel_request", action]):
            with self.assertRaises(Refused):
                independent._admit_codes(_entis_named_modal_state(CONFIG), enabled)
        self.assertEqual(entis_modal_command_event(fields, action)["fields"], fields)
        for change in ({"id_sha256": "0" * 64}, {"full_id_sha256": "raw ID"},
                       {"notification": True}, {"parameter": 2**31}):
            with self.assertRaises(Refused):
                entis_modal_command_event(fields | change, action)

        for fault in (None, "wrong_command", "no_command"):
            class ModalRPC(RPC):
                def __init__(self):
                    super().__init__()
                    self.state, self.enabled = CONFIG, [action]

                def controlssnapshot(self):
                    if self.enabled:
                        return super().controlssnapshot() | {"offers": row["offers"]}
                    return super().controlssnapshot()

                def controlscommand(self, gen, next_gen):
                    if gen != 1 or next_gen != 2 or fault == "no_command":
                        return None
                    return fields | {"id_sha256": "f" * 64} if fault == "wrong_command" else fields

            rpc = ModalRPC()
            session = native(rpc)
            self.assertEqual(session.observe()["enabled"], [action])
            if fault:
                with self.assertRaises(Refused), session.actions[action]():
                    self.fail("unqualified native dynamic command")
            else:
                with session.actions[action]() as wire:
                    self.assertEqual([json.loads(line) for line in wire][1:4],
                                     [accepted_action(action), entis_modal_command_event(fields, action),
                                      _entis_named_modal_state(CONFIG)])
            self.assertEqual(rpc.requests, [(1, action, 7)])

    def test_full_path_identity_is_independent_of_actual_command_leaf_and_full(self):
        from hashlib import sha256
        digest = lambda value: sha256(value.encode("utf-16le")).hexdigest()
        path = digest("MODAL\\PARENT_A\\ID_GENERATED_SLOT\\ID_GENERATED_SLOT")
        leaf = digest("ID_GENERATED_SLOT")
        action = "b." + path[:62]
        fields = {"id_sha256": leaf, "full_id_sha256": "a" * 64,
                  "control_sha256": path, "notification": 3, "parameter": -7}
        self.assertEqual(entis_modal_command_event(fields, action, path_identity=True)["fields"], fields)
        # An actual command field difference does not invalidate an already
        # independently proven attached source; the shared compare sees it.
        other = fields | {"id_sha256": "b" * 64, "full_id_sha256": "c" * 64}
        self.assertEqual(entis_modal_command_event(other, action, path_identity=True)["fields"], other)
        for change in ({"control_sha256": "f" * 64}, {"control_sha256": 1},
                       {"control_sha256": path[:-1]}, {"full_id_sha256": ""}):
            with self.subTest(change=change), self.assertRaises(Refused):
                entis_modal_command_event(fields | change, action, path_identity=True)
        with self.assertRaises(Refused):
            entis_modal_command_event(fields, action) # old recording schema cannot silently reinterpret it
        with self.assertRaises(Refused):
            entis_modal_command_event({k: v for k, v in fields.items() if k != "control_sha256"},
                                      action, path_identity=True)

    def test_old_callback_cannot_click_new_generation(self):
        rpc = RPC()
        session = native(rpc)
        session.observe()
        action = session.actions["config"]
        rpc.gen += 1
        with self.assertRaises(Refused):
            with action():
                self.fail("stale acceptance")
        self.assertEqual(rpc.requests, [])

    def test_no_trace_for_failed_hover_down_or_consumption(self):
        for phase in ("begin", "hover", "held", "receipt"):
            with self.subTest(phase=phase):
                rpc = RPC(deny=phase)
                session = native(rpc)
                session.observe()
                with self.assertRaises(Refused):
                    with session.actions["config"]():
                        self.fail("rejected native action produced a trace")

    def test_each_existing_wait_refuses_with_its_own_fixed_timeout_phase(self):
        phases=[]
        with self.assertRaises(Refused):
            native(RPC(deny="snapshot_timeout"), progress=phases.append).observe()
        self.assertEqual(phases, ["native_wait_snapshot_timeout"])
        for gate in ("hover", "held", "accepted"):
            with self.subTest(gate=gate):
                phases=[]
                session=native(RPC(deny=gate+"_timeout"), progress=phases.append)
                session.observe()
                with self.assertRaises(Refused):
                    with session.actions["config"]():
                        self.fail("timeout is never an accepted action trace")
                self.assertEqual(phases, ["native_wait_"+gate+"_timeout"])

    def test_accepted_wait_uses_only_existing_finite_native_receipt_progress(self):
        for value, expected in (
            ("release_allowed", "release_entry"), ("release_open", "release_close"),
            ("release_closed", "command_produce"), ("produced", "command_consume"),
            ("consumed", "successor"),
            ("successor_owner_retired", "successor_owner_retired"),
            ("successor_title_poll", "successor_title_poll"),
            ("successor_poll_only", "successor_locked_view"),
            ("successor_queue_busy", "successor_queue_busy"),
            ("successor_callback_unverified", "successor_callback_unverified"),
            ("successor_lineage_unverified", "successor_lineage_unverified"),
            ("successor_modal_poll_unverified", "successor_modal_poll_unverified"),
            ("successor_modal_frame_unverified", "successor_modal_frame_unverified"),
            ("successor_owner_unverified", "successor_owner_unverified"),
            ("successor_story_unready", "successor_story_unready"),
            ("successor_story_empty_latch", "successor_story_empty_latch"),
            ("successor_story_empty_input", "successor_story_empty_input"),
            ("successor_story_empty_input_present", "successor_story_empty_input_present"),
            ("successor_story_empty_after_output", "successor_story_empty_after_output"),
            ("successor_story_empty_font_layout", "successor_story_empty_font_layout"),
            ("successor_story_font_input_empty", "successor_story_font_input_empty"),
            ("successor_story_font_geometry_limit", "successor_story_font_geometry_limit"),
            ("successor_story_font_gdi_dc_unavailable", "successor_story_font_gdi_dc_unavailable"),
            ("successor_story_font_gdi_select_failed", "successor_story_font_gdi_select_failed"),
            ("successor_story_font_gdi_metrics_failed", "successor_story_font_gdi_metrics_failed"),
            ("successor_story_font_bitmap_gdi_error", "successor_story_font_bitmap_gdi_error"),
            ("successor_story_font_bitmap_not_inserted", "successor_story_font_bitmap_not_inserted"),
            ("successor_story_font_query_nonpositive", "successor_story_font_query_nonpositive"),
            ("successor_story_empty_after_font_glyphs", "successor_story_empty_after_font_glyphs"),
            ("successor_story_ready_unwitnessed", "successor_story_ready_unwitnessed"),
            ("successor_story_glyph_visibility_unverified", "successor_story_glyph_visibility_unverified"),
            ("successor_story_output_observer_unavailable", "successor_story_output_observer_unavailable"),
            ("PRIVATE PROVIDER VALUE", "accepted"),
            ({"private": "value"}, "accepted"),
        ):
            with self.subTest(expected=expected):
                phases=[]
                session=native(RPC(deny="accepted_timeout", accepted_progress=value), progress=phases.append)
                session.observe()
                with self.assertRaises(Refused):
                    with session.actions["config"]():
                        self.fail("progress cannot substitute for acceptance")
                self.assertEqual(phases, ["native_wait_"+expected+"_timeout"])

    def test_hung_rpc_retires_session_without_another_call(self):
        from time import monotonic
        entered, release = Event(), Event()
        class Hung:
            calls = 0
            def controlssnapshot(self):
                self.calls += 1
                entered.set()
                release.wait(2)
                return None
        rpc = Hung()
        session = native(rpc)
        started = monotonic()
        try:
            with self.assertRaises(Refused):
                session._rpc("controlssnapshot", seconds=.03)
            self.assertTrue(entered.is_set())
            self.assertLess(monotonic()-started, .5)
            with self.assertRaises(Refused):
                session._rpc("controlssnapshot")
            self.assertEqual(rpc.calls, 1)
        finally:
            release.set()
            self.assertTrue(session.waiter.reap_after_close())

    def test_initialize_waits_for_owned_foreground_without_forcing(self):
        states = iter([8, 8, 7, 99])
        session = native(RPC(), foreground=lambda _: next(states))
        session.initialize()
        self.assertEqual(session.observe()["enabled"], ["config"])
        with self.assertRaises(Refused):
            with session.actions["config"]():
                self.fail("no input without foreground after initial readiness")

    def test_cleanup_does_not_kill_already_terminated_pid(self):
        class Gone(Exception):
            pass
        for reason, should_kill in (("process-terminated", False), ("application-requested", True)):
            with self.subTest(reason=reason):
                device, attached, script = Mock(), Mock(), Mock()
                device.spawn.return_value = 123
                device.attach.return_value = attached
                attached.create_script.return_value = script
                attached.is_detached = False
                script.exports_sync.controlsinstall.return_value = "ready"
                frida = SimpleNamespace(__version__="17.25.2", get_local_device=lambda: device,
                                        ProcessNotFoundError=Gone)
                original = Mock(catalog={})
                with patch.dict(sys.modules, {"frida": frida}), \
                     patch("native.windows_entis_controls.os", SimpleNamespace(name="nt")), \
                     patch("native.windows_entis_controls._verify", return_value=(HERE, HERE/"fixture.exe")), \
                     patch("native.windows_entis_controls.NativeControls", return_value=original):
                    with start_entis_original_controls({"left": IDENTITY}, HERE):
                        detached = attached.on.call_args.args[1]
                        detached(reason)
                        attached.is_detached = True
                if should_kill:
                    device.kill.assert_called_once_with(123)
                else:
                    device.kill.assert_not_called()
                attached.detach.assert_not_called()

    def test_install_preserves_independent_glyph_and_path_schema_flags(self):
        from adapters.entis_port import (_ENTIS_NAMED_MODAL_EVENTS, _ENTIS_NAMED_GLYPH_EVENTS,
            _ENTIS_NAMED_PATH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS)
        class Gone(Exception):
            pass
        cases = ((_ENTIS_NAMED_MODAL_EVENTS, (), False, False),
                 (_ENTIS_NAMED_GLYPH_EVENTS, (True,), True, False),
                 (_ENTIS_NAMED_PATH_EVENTS, (False, True), False, True),
                 (_ENTIS_NAMED_PATH_GLYPH_EVENTS, (True, True), True, True))
        for events, options, glyph, paths in cases:
            with self.subTest(glyph=glyph, paths=paths):
                device, attached, script = Mock(), Mock(), Mock()
                device.spawn.return_value = 123
                device.attach.return_value = attached
                attached.create_script.return_value = script
                attached.is_detached = False
                script.exports_sync.controlsinstall.return_value = "ready"
                frida = SimpleNamespace(__version__="17.25.2", get_local_device=lambda: device,
                                        ProcessNotFoundError=Gone)
                original = Mock(catalog={})
                exe = HERE / "fixture.exe"
                with patch.dict(sys.modules, {"frida": frida}), \
                     patch("native.windows_entis_controls.os", SimpleNamespace(name="nt")), \
                     patch("native.windows_entis_controls._verify", return_value=(HERE, exe)), \
                     patch("native.windows_entis_controls.NativeControls", return_value=original) as factory:
                    with start_entis_original_controls({"left": IDENTITY, "events": events}, HERE):
                        script.exports_sync.controlsinstall.assert_called_once_with(str(exe), *options)
                        self.assertEqual(factory.call_args.kwargs["glyph_domain"], glyph)
                        self.assertEqual(factory.call_args.kwargs["path_identity"], paths)
                    device.kill.assert_called_once_with(123)

    @unittest.skipUnless(os.name == "nt" and importlib.util.find_spec("frida") is not None,
                         "existing Windows Frida provider required")
    def test_real_frida_exports_on_owned_generated_process(self):
        # This uses an ordinary generated empty process, never an original
        # game. The real x64 image must reach the installer export and fail
        # its exact x86 module gate, not be attached as an admitted game.
        import frida
        from native.hy_sr_title_pointer import ClosedOfferWaiter
        from native.windows_yosuga_inline import FRIDA_VERSION, SCRIPT
        from native.windows_entis_controls import CONTROL_SCRIPT
        self.assertEqual(frida.__version__, FRIDA_VERSION)
        device = frida.get_local_device()
        waiter = ClosedOfferWaiter()
        pid, session = None, None
        try:
            pid = device.spawn([sys.executable, "-c", "pass"], stdio="pipe")
            session = device.attach(pid)
            script = session.create_script(SCRIPT.read_text(encoding="utf-8") + "\n" +
                                           CONTROL_SCRIPT.read_text(encoding="utf-8"))
            errors = []
            script.on("message", lambda _message, _data: errors.append(True))
            script.load()
            self.assertEqual(waiter.request_call(script.exports_sync.controlsinstall, sys.executable,
                                                 seconds=10), "refused:module")
            self.assertFalse(errors)
        finally:
            try:
                if pid is not None:
                    try:
                        device.kill(pid)
                    except frida.ProcessNotFoundError:
                        pass
            finally:
                if session is not None and not session.is_detached:
                    session.detach()
                self.assertTrue(waiter.reap_after_close())

    def test_fixed_install_phase_report_refuses_before_resume_and_cleans_owned_child(self):
        class Gone(Exception):
            pass
        for receipt, expected in (("refused:wait_return", "native_install_wait_return"),
                                  ("refused:PRIVATE RAW MESSAGE", "native_install_receipt_unverified")):
            device, attached, script = Mock(), Mock(), Mock()
            device.spawn.return_value = 123
            device.attach.return_value = attached
            attached.create_script.return_value = script
            attached.is_detached = False
            script.exports_sync.controlsinstall.return_value = receipt
            frida = SimpleNamespace(__version__="17.25.2", get_local_device=lambda: device,
                                    ProcessNotFoundError=Gone)
            phases=[]
            with patch.dict(sys.modules, {"frida": frida}), \
                 patch("native.windows_entis_controls.os", SimpleNamespace(name="nt")), \
                 patch("native.windows_entis_controls._verify", return_value=(HERE, HERE/"fixture.exe")):
                with self.assertRaises(Refused):
                    with start_entis_original_controls({"left": IDENTITY}, HERE, progress=phases.append):
                        self.fail("refused installer must never grant ready")
            self.assertIn(expected, phases)
            self.assertNotIn("native_install_ready", phases)
            self.assertNotIn("native_resumed", phases)
            self.assertEqual(phases[-1], "native_cleanup_done")
            device.resume.assert_not_called()
            device.kill.assert_called_once_with(123)
            attached.detach.assert_called_once()

    def test_common_explorer_chooses_original_offer_and_closes_real_adapter(self):
        starts = []
        focus = [7]
        @contextmanager
        def left(profile, _game, *, report_catalog, progress):
            self.assertEqual(profile["left"], IDENTITY)
            rpc = RPC()
            focus[0] = 7
            session = native(rpc, foreground=lambda _: focus[0], glyph_domain=True)
            starts.append(rpc)
            progress("native_control_ready")
            progress("not_a_fixed_phase")
            yield session
            progress("native_cleanup_done")
            report_catalog(list(session.catalog.values()))

        @contextmanager
        def right(_godot, profile, _game, *, port_tree, named_modal):
            self.assertTrue(named_modal)
            self.assertEqual(profile["right"], {"adapter": ENTIS_NAMED_MODAL_ADAPTER,
                                                "fingerprint": port_tree})
            class Port:
                header = {"schema": 1, **profile["right"], "status": "ready"}
                state = TITLE
                def observe(self):
                    return {"state": _entis_named_modal_state(self.state),
                            "enabled": ["config", "continue"] if self.state == TITLE else ["cancel_request"],
                            "terminal": False, "catalog_complete": False}

                @contextmanager
                def act(self):
                    self.state = CONFIG
                    # The right child now gets foreground; original read-only
                    # observations must still corroborate its own HWND/tree.
                    focus[0] = 99
                    yield _stream(self.header, accepted_action("config"),
                                  *entis_glyph_rows(_entis_named_modal_state(self.state)),
                                  _entis_named_modal_state(self.state), {"end": True})

                @contextmanager
                def forbidden(self):
                    raise AssertionError("port-only offer must never be selected")
                    yield

            port = Port()
            port.actions = {"config": port.act, "continue": port.forbidden,
                            "cancel_request": port.forbidden}
            yield port

        with patch("compare_entis_owned._import_owned_port", return_value=None), \
             patch("native.windows_entis_controls.start_entis_original_controls", left), \
             patch("compare_entis_owned.start_entis_authored_input_port", right):
            result, code = _native_control_explore(None, None, None, "1" * 40)
        self.assertEqual(code, 3)  # partial, not a false parity verdict
        self.assertTrue(result["left_lifecycle"])
        self.assertTrue(all(phases == ["native_control_ready", "native_cleanup_done"]
                            for phases in result["left_lifecycle"]))
        self.assertEqual(result["left_catalog"]["samples"][0], {"scene": "title", "known_offers": 1,
                         "unmapped_buttons": 3, "unverified_subtrees": 1, "other_leaves": 2})
        action = next(r for r in result["results"] if r["path"] == ("config",))
        self.assertEqual(action["action_window_status"], "pass")
        self.assertTrue(any(rpc.requests == [(1, "config", 7)] for rpc in starts))


    def test_common_explorer_discovers_qualified_modal_return_from_left(self):
        starts = []
        class ModalRPC(RPC):
            def controlssnapshot(self):
                row = super().controlssnapshot()
                if self.state == CONFIG:
                    row["offers"] = [{"name": "cancel_request", "key": "escape"}]
                return row
            def controlskeypermit(self, gen):
                return gen == self.gen

        @contextmanager
        def left(profile, _game, *, report_catalog, progress):
            rpc = ModalRPC()
            session = native(rpc, glyph_domain=True)
            starts.append(rpc)
            def escape(_pid, *, window, before_press, check_unheld):
                self.assertEqual((window, check_unheld), (7, True))
                self.assertTrue(before_press())
                rpc.phase = "accepted"
                rpc.gen += 1
                rpc.state, rpc.enabled = TITLE, ["config"]
                return None
            session.escape = escape
            yield session
            report_catalog(list(session.catalog.values()))

        @contextmanager
        def right(_godot, profile, _game, *, port_tree, named_modal):
            class Port:
                header = {"schema": 1, **profile["right"], "status": "ready"}
                state = TITLE

                def observe(self):
                    self.actions = {"config": self.config} if self.state == TITLE else {"cancel_request": self.cancel}
                    return {"state": _entis_named_modal_state(self.state), "enabled": list(self.actions),
                            "terminal": False, "catalog_complete": False}

                @contextmanager
                def config(self):
                    self.state = CONFIG
                    yield _stream(self.header, accepted_action("config"),
                                  *entis_glyph_rows(_entis_named_modal_state(self.state)),
                                  _entis_named_modal_state(self.state), {"end": True})

                @contextmanager
                def cancel(self):
                    self.state = TITLE
                    yield _stream(self.header, accepted_action("cancel_request"),
                                  *entis_glyph_rows(_entis_named_modal_state(self.state)),
                                  _entis_named_modal_state(self.state), {"end": True})

            port = Port()
            port.observe()
            yield port

        with patch("compare_entis_owned._import_owned_port", return_value=None), \
             patch("native.windows_entis_controls.start_entis_original_controls", left), \
             patch("compare_entis_owned.start_entis_authored_input_port", right):
            result, code = _native_control_explore(None, None, None, "1" * 40)
        self.assertEqual(code, 3)
        self.assertEqual(next(row for row in result["results"] if row["path"] == ("config", "cancel_request"))["action_window_status"], "pass")
        self.assertTrue(any(rpc.requests == [(1, "config", 7), (2, "cancel_request", 7)] for rpc in starts))
        self.assertTrue(any(row["scene"] == "config" and row["known_offers"] == 1
                            for row in result["left_catalog"]["samples"]))


if __name__ == "__main__":
    unittest.main()
