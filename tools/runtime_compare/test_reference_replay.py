"""Asset-free recording import through the regular explorer and owned wire validator."""
from contextlib import contextmanager
from copy import deepcopy
from hashlib import sha256
from io import BytesIO
import json
from queue import Queue
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from compare import load_profile
from owned_explorer_pipe import OwnedPort
from reference_replay import MAX_RECORDING_BYTES, replay_owned_semantic_reference, replay_recorded_reference
from title_channel import _stream, accepted_action

_PROFILE = load_profile(_stream({
    "schema": 1, "id": "offline_recording_fixture",
    "left": {"adapter": "provided_fixture", "fingerprint": "layout-v1"},
    "right": {"adapter": "owned_fixture", "fingerprint": "implementation-v1"},
    "events": {"scene.ready": {"fields": {"scene": "str"}},
               "action.accepted": {"fields": {"name": "str"}}},
    "route": [{"expect": "scene.ready", "then": "not_a_replayed_action"}],
}))
_HEADER = {"schema": 1, **_PROFILE["left"], "status": "ready"}
_CODES = {"choose_a": b"A", "choose_b": b"B", "dismiss": b"D"}
_PREFIX, _NONCE = b"OWNED_FIXTURE ", "a" * 32


def _ready(scene, t_us=0):
    return {"event": "scene.ready", "t_us": t_us, "fields": {"scene": scene}}


def _view(scene, *offers, terminal=False):
    return {"state": _ready(scene), "enabled": list(offers),
            "terminal": terminal, "catalog_complete": terminal}


def _recording(choice, *, wrong=False, terminal=False):
    # The same profile accepts independent choices; there is no route list
    # in the comparator specifying which branch is actually recorded.
    next_scene = {"choose_a": "pane_a", "choose_b": "pane_b"}[choice]
    end = "landing" if choice == "choose_a" else "confirmation"
    if wrong:
        end = "unexpected"
    return {"schema": 1, "header": _HEADER.copy(), "end": True,
            "initial": _view("front", "choose_a", "choose_b"),
            "steps": [
                {"action": choice, "ready": _view(next_scene, "dismiss"),
                 "window": [_HEADER.copy(), accepted_action(choice), _ready(next_scene, 31), {"end": True}]},
                {"action": "dismiss", "ready": _view(end, terminal=terminal),
                 "window": [_HEADER.copy(), accepted_action("dismiss"), _ready(end, 9), {"end": True}]},
            ]}


class _OwnedFixture:
    # Independent, deterministic generated right behavior on a virtual wire.
    # Only reply/close packets, never trace input, select its next state.
    def __init__(self, only=None):
        self.only = only
        self.scene, self.actions, self.out = "front", [], Queue()
        self.closed, self.exited = False, False
        self.packet("offer", state=self.scene, enabled=self.offers())
        self.stdout = SimpleNamespace(readline=lambda _: self.out.get(timeout=2))
        self.stdin = SimpleNamespace(write=self.send, flush=lambda: None, close=self.finish)

    def offers(self):
        if self.scene == "front":
            return [self.only] if self.only else ["choose_a", "choose_b"]
        return ["dismiss"] if self.scene in ("pane_a", "pane_b") else []

    def packet(self, kind, **data):
        row = {"kind": kind, "nonce": _NONCE, "step": len(self.actions), **data}
        self.out.put(_PREFIX + json.dumps(row).encode("ascii") + b"\n")

    def send(self, data):
        prefix = f"{_NONCE}:{len(self.actions)}:".encode("ascii")
        assert data.startswith(prefix), "unexpected request sequence"
        code = data[len(prefix):]
        if code == b"X":
            self.closed = True
        else:
            before = self.scene
            action, = [name for name in self.offers() if _CODES[name] == code]
            self.scene = {"choose_a": "pane_a", "choose_b": "pane_b"}.get(action)
            if action == "dismiss":
                self.scene = "landing" if before == "pane_a" else "confirmation"
            self.actions.append(action)
            self.packet("action", accepted=action, state=self.scene, enabled=self.offers())
        return len(data)

    def finish(self):
        assert self.closed, "unrequested close"
        self.packet("closed")
        self.out.put(b"")
        self.exited = True

    def poll(self):
        return 0 if self.exited else None

    def wait(self, *, timeout):
        assert self.exited
        return 0


class _CompleteFixturePort(OwnedPort):
    def observe(self):
        view = super().observe()
        return {**view, "catalog_complete": True, "terminal": not view["enabled"]}


@contextmanager
def _right(sessions, *, cleanup_failure=False, only=None):
    wire = _OwnedFixture(only)
    sessions.append(wire.actions)
    factory = _CompleteFixturePort if only else OwnedPort
    port = factory(wire, {"schema": 1, **_PROFILE["right"], "status": "ready"},
                     _NONCE, _PREFIX, _CODES, _ready, timeout=1)
    try:
        port._ready_reply()
        yield port
        port.close()
        if cleanup_failure and wire.actions:
            raise OSError("private path")
    finally:
        wire.out.put(b"")
        port.receiver.join(timeout=2)
        assert not port.receiver.is_alive()


def _admit_fixture_state(row):
    return row["fields"]["scene"] in {"front", "pane_a", "pane_b", "landing", "confirmation", "unexpected"}


def _run(document, start_right, *, profile=_PROFILE, pin=None, source="generated_fixture",
         admit_state=_admit_fixture_state, **options):
    raw = document if type(document) is bytes else json.dumps(document).encode("ascii")
    return replay_recorded_reference(profile, BytesIO(raw), start_right,
                                     expected_sha256=pin if pin is not None else sha256(raw).hexdigest(),
                                     source=source, admit_state=admit_state, **options)


def _audio_recording():
    profile = deepcopy(_PROFILE)
    profile["events"]["scene.ready"]["fields"]["selection"] = "str"
    profile["events"]["audio.cue"] = {"fields": {"cue": "str", "layer": "str"}}
    doc = _recording("choose_a")
    for view in (doc["initial"], *(edge["ready"] for edge in doc["steps"])):
        view["state"]["fields"]["selection"] = "none"
    for edge in doc["steps"]:
        edge["window"][-2]["fields"]["selection"] = "none"
        edge["window"][-2]["t_us"] = 0
        edge["media"] = None
    doc["steps"][0]["media"] = {"status": "observed", "cue": True}
    doc["steps"][0]["window"].insert(2, {"event": "audio.cue", "t_us": 0,
        "fields": {"cue": "activation", "layer": "godot_software_stereo_bus_mix"}})
    return profile, doc


class RecordedMediaAdmissionTests(unittest.TestCase):
    def test_uncovered_and_tampered_recordings_refused_before_right(self):
        def bind(before, action, target, rows, packet):
            return ("audio", "godot_software_stereo_bus_mix", "activation") if action == "choose_a" else ()
        def first(doc):
            return doc["steps"][0]
        mutations = {
            "unobserved": lambda d: first(d).update(media={"status": "incomplete", "reason": "capture_gap"}),
            "missing": lambda d: first(d).pop("media"),
            "bad bit": lambda d: first(d)["media"].update(cue=1),
            "raw media": lambda d: first(d)["media"].update(pcm=[]),
            "quiet contradiction": lambda d: first(d)["media"].update(cue=False),
            "observed missing row": lambda d: first(d)["window"].pop(2),
            "wrong layer": lambda d: first(d)["window"][2]["fields"].update(layer="other"),
            "wrong cue": lambda d: first(d)["window"][2]["fields"].update(cue="other"),
            "uncovered tail": lambda d: d["steps"][1].update(media={"status": "observed", "cue": False}),
        }
        launch = Mock()
        for name, mutate in mutations.items():
            with self.subTest(name=name):
                profile, doc = _audio_recording()
                mutate(doc)
                report = _run(doc, launch, profile=profile, mode="audio", admit_media=bind)
                self.assertEqual((report["status"], report["first"]["side"]), ("not_run", "left"), report)
                self.assertEqual(report["results"], [])
        for options in ({"admit_media": None}, {"source": "provided_reference"}, {"mode": "mixed"}):
            with self.subTest(options=options):
                profile, doc = _audio_recording()
                result = _run(doc, launch, profile=profile, **{"mode": "audio", "admit_media": bind, **options})
                self.assertEqual((result["status"], result["first"]["kind"]), ("not_run", "recording_scope"))
        launch.assert_not_called()

    def test_right_without_matching_coverage_never_gets_action(self):
        profile, doc = _audio_recording()
        # A right fixture with matching initial semantics and the wrong
        # audio tap; no input callback may be called by replay.
        for binding in (None, ("audio", "other", "activation"), ()):
            called = Mock()
            fixture = SimpleNamespace(header={"schema": 1, **profile["right"], "status": "ready"},
                observe=lambda: deepcopy(doc["initial"]), actions={"choose_a": called, "choose_b": called})
            if binding is not None:
                fixture.media_binding = lambda _action: binding
            @contextmanager
            def start():
                yield fixture
            report = _run(doc, start, profile=profile, mode="audio", admit_media=lambda *a:
                ("audio", "godot_software_stereo_bus_mix", "activation") if a[1] == "choose_a" else ())
            self.assertEqual(report["status"], "not_run", report)
            self.assertEqual(report["results"][-1]["first"], {"kind": "explore_media_coverage", "side": "right"})
            called.assert_not_called()


class RecordedVisualTimingAdmissionTests(unittest.TestCase):
    @staticmethod
    def fixture():
        from generated_explorer_pipe import NATIVE_WINDOW_TIMING_BINDING

        profile, doc = deepcopy(_PROFILE), _recording("choose_a")
        profile["events"] = {
            "window.ready": {"fields": {"page": "str"}},
            "action.accepted": {"fields": {"name": "str"}},
            "visual.transition": {"fields": {"phase": "str", "layer": "str"}, "max_delta_us": 15},
        }
        profile["route"] = [{"expect": "window.ready"}]
        for view in (doc["initial"], *(step["ready"] for step in doc["steps"])):
            row = view["state"]
            view["state"] = {"event": "window.ready", "t_us": 0, "fields": {"page": row["fields"]["scene"]}}
        for step in doc["steps"]:
            step["window"][-2] = {**step["ready"]["state"], "t_us": step["window"][-2]["t_us"]}
            step["media"] = None
        first = doc["steps"][0]
        first["media"] = {"status": "observed", "settled_us": 31, "mixed_us": 12,
                          "clock": NATIVE_WINDOW_TIMING_BINDING[3]}
        first["window"].insert(2, {"event": "visual.transition", "t_us": 12,
            "fields": {"phase": "mixed", "layer": NATIVE_WINDOW_TIMING_BINDING[1]}})
        return profile, doc, NATIVE_WINDOW_TIMING_BINDING

    @staticmethod
    def run_timed(profile, doc, binding, launch):
        return _run(doc, launch, profile=profile, source="provided_reference", mode="visual_timing",
                    admit_state=lambda row: row["fields"]["page"] in ("front", "pane_a", "landing"),
                    admit_media=lambda _a, action, *_b: binding if action == "choose_a" else ())

    def test_recorded_basis_and_real_intermediate_event_required_before_launch(self):
        def omit_mixed(doc):
            first = doc["steps"][0]
            first["media"]["mixed_us"] = None
            first["window"].pop(2)

        for fault in ("basis", "gap", "omit_mixed", "all_semantic", "zero", "at_ready", "after_ready",
                      "ready_only_tolerance", "row_clock"):
            with self.subTest(fault=fault):
                profile, doc, binding = self.fixture()
                first = doc["steps"][0]
                if fault == "basis":
                    first["media"]["clock"] = "different_clock"
                elif fault == "gap":
                    first["media"] = {"status": "incomplete", "reason": "capture_gap"}
                elif fault == "omit_mixed":
                    omit_mixed(doc)
                elif fault == "all_semantic":
                    first["media"] = None
                    first["window"].pop(2)
                    binding = ()  # Each edge is individually legal, but no timed coverage exists.
                elif fault in ("zero", "at_ready", "after_ready"):
                    stamp = {"zero": 0, "at_ready": 31, "after_ready": 32}[fault]
                    first["media"]["mixed_us"] = first["window"][2]["t_us"] = stamp
                elif fault == "ready_only_tolerance":
                    limit = profile["events"]["visual.transition"].pop("max_delta_us")
                    profile["events"]["window.ready"]["max_delta_us"] = limit
                else:
                    first["window"][2]["t_us"] = 13
                launch = Mock()
                report = self.run_timed(profile, doc, binding, launch)
                expected = {"ready_only_tolerance": "recording_scope", "after_ready": "trace_clock"}.get(
                    fault, "recording_media_coverage")
                self.assertEqual(report["first"], {"kind": expected, "side": "left"}, report)
                self.assertEqual(report["results"], [])
                self.assertNotIn("recorded_path_status", report)
                launch.assert_not_called()

    def test_same_event_boundary_but_missing_or_wrong_right_basis_refuses_before_input(self):
        profile, doc, binding = self.fixture()
        for clock in (None, "different_clock"):
            with self.subTest(clock=clock):
                action = Mock()
                fixture = SimpleNamespace(header={"schema": 1, **profile["right"], "status": "ready"},
                    observe=lambda: deepcopy(doc["initial"]), actions={"choose_a": action, "choose_b": action},
                    media_binding=lambda _name: binding[:3])
                if clock is not None:
                    fixture.media_timing_basis = lambda _name: clock

                @contextmanager
                def start():
                    yield fixture

                report = self.run_timed(profile, doc, binding, start)
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual(report["results"][-1]["first"], {"kind": "explore_media_coverage", "side": "right"})
                self.assertNotIn("recorded_path_status", report)
                action.assert_not_called()


class RecordedReferenceTests(unittest.TestCase):
    def test_admits_two_paths_without_inventing_an_unrecorded_branch(self):
        for choice in ("choose_a", "choose_b"):
            with self.subTest(choice=choice):
                sessions = []
                report = _run(_recording(choice), lambda: _right(sessions))
                self.assertEqual(report["status"], "not_run", report)
                self.assertEqual(report["reference_source"], "generated_fixture")
                self.assertFalse(report["original_live"])
                self.assertEqual(report["recorded_path_status"], "pass")
                self.assertEqual(report["comparison_scope"], "recorded_semantic_path")
                self.assertEqual(sessions, [[], [choice], [choice, "dismiss"]])
                self.assertEqual([r.get("action_window_status") for r in report["results"]],
                                 [None, "pass", "pass"])
                self.assertIn({"at": (), "kind": "recorded_offer_without_window", "count": 1},
                              report["frontier"])

    def test_ends_without_asserting_catalog_or_parity_even_for_a_terminal_recording(self):
        sessions = []
        report = _run(_recording("choose_a", terminal=True), lambda: _right(sessions))
        last = report["results"][-1]
        self.assertEqual(last["action_window_status"], "pass", report)
        self.assertEqual(last["status"], "not_run")
        self.assertEqual(last["first"], {"kind": "action_catalog_incomplete", "side": "right"})

    def test_full_catalog_and_matched_terminal_only_pass_the_recorded_path(self):
        doc = _recording("choose_a", terminal=True)
        doc["initial"].update(enabled=["choose_a"], catalog_complete=True)
        doc["steps"][0]["ready"].update(catalog_complete=True)
        report = _run(doc, lambda: _right([], only="choose_a"))
        self.assertEqual(report["status"], "not_run", report)
        self.assertEqual(report["recorded_path_status"], "pass")
        self.assertEqual(report["first"], {"kind": "only_recorded_path"})
        self.assertEqual(report["frontier"], [])

    def test_valid_types_and_matching_ready_rows_do_not_prove_scope(self):
        launch = Mock()
        doc = _recording("choose_a")
        last = doc["steps"][-1]
        last["ready"]["state"] = _ready("outside_profile")
        last["window"][2] = _ready("outside_profile")
        report = _run(doc, launch)
        self.assertEqual(report["first"], {"kind": "recording_scope", "side": "left"})
        valid = _recording("choose_a")
        broken = Mock(side_effect=RuntimeError("raw validator exception"))
        report = _run(valid, launch, admit_state=broken)
        self.assertEqual(report["first"], {"kind": "recording_scope", "side": "left"})
        self.assertNotIn("raw validator exception", str(report))
        launch.assert_not_called()

    def test_actual_wrong_ready_payload_is_a_diff_even_with_partial_frontier(self):
        sessions = []
        report = _run(_recording("choose_b", wrong=True), lambda: _right(sessions))
        self.assertEqual(report["status"], "diff")
        self.assertEqual(report["results"][-1]["first"]["kind"], "wrong_payload")
        self.assertEqual(sessions[-1], ["choose_b", "dismiss"])

    def test_unregistered_right_action_never_consumed(self):
        doc = _recording("choose_a")
        doc["initial"]["enabled"].append("unsupported")
        doc["steps"][0]["action"] = "unsupported"
        doc["steps"][0]["window"][1] = accepted_action("unsupported")
        sessions = []
        report = _run(doc, lambda: _right(sessions))
        self.assertEqual(report["results"][-1]["first"], {"kind": "unsupported_action", "side": "right"})
        self.assertEqual(sessions, [[], []])

    def test_owned_close_failure_never_reports_the_observed_path(self):
        sessions = []
        report = _run(_recording("choose_a"), lambda: _right(sessions, cleanup_failure=True))
        self.assertEqual(report["status"], "not_run")
        self.assertNotIn("action_window_status", report["results"][-1])
        self.assertNotIn("recorded_path_status", report)
        self.assertNotIn("private path", str(report))
        self.assertEqual(sessions, [[], ["choose_a"]])

    def test_continuous_recording_opt_in_stays_generated_and_requires_late_close(self):
        launch = Mock()
        doc = _recording("choose_a")
        report = _run(doc, launch, source="provided_reference", continuous=True)
        self.assertEqual(report["first"], {"kind": "recording_scope", "side": "left"})
        launch.assert_not_called()

        sessions = []
        report = _run(doc, lambda: _right(sessions, cleanup_failure=True), continuous=True)
        self.assertEqual(sessions, [["choose_a", "dismiss"]])
        self.assertEqual(report["status"], "not_run")
        self.assertEqual(report["results"], [{"path": (), "status": "not_run", "first": {"kind": "adapter_error"}}])
        self.assertNotIn("recorded_path_status", report)

    def test_preflights_whole_recording_before_any_right_launch(self):
        mutations = {
            "truncation": lambda doc: doc.pop("end"),
            "unknown_field": lambda doc: doc.update(executable="hidden"),
            "ready_only": lambda doc: doc.update(steps=[]),
            "identity": lambda doc: doc["header"].update(fingerprint="unadmitted"),
            "duplicates": lambda doc: doc["initial"]["enabled"].append("choose_a"),
            "no_offer": lambda doc: doc["initial"]["enabled"].remove("choose_a"),
            "invented_terminal": lambda doc: doc["steps"][-1]["ready"].update(terminal=True),
            "wrong_independent_state": lambda doc: doc["steps"][-1]["ready"].update(state=_ready("other")),
            "no_accepted_receipt": lambda doc: doc["steps"][-1]["window"].__setitem__(1, _ready("front")),
            "wrong_accepted_action": lambda doc: doc["steps"][-1]["window"].__setitem__(1, accepted_action("choose_a")),
            "no_terminal_record": lambda doc: doc["steps"][-1]["window"].pop(),
            "window_after_end": lambda doc: doc["steps"][-1]["window"].append(None),
            "media": lambda doc: doc["steps"][-1]["window"].__setitem__(
                2, {"event": "audio.cue", "t_us": 2, "fields": {"cue": "unobserved"}}),
        }
        launch = Mock()
        for name, change in mutations.items():
            with self.subTest(name=name):
                doc = _recording("choose_a")
                change(doc)
                report = _run(doc, launch)
                self.assertEqual((report["status"], report["first"]["side"]), ("not_run", "left"))
                self.assertFalse(report["results"])
        launch.assert_not_called()

    def test_refuses_unadmitted_origin_pin_size_and_media_or_time_profile(self):
        launch = Mock()
        doc = _recording("choose_a")
        media, time = deepcopy(_PROFILE), deepcopy(_PROFILE)
        media["events"]["audio.cue"] = {"fields": {"cue": "str"}}
        time["events"]["scene.ready"]["max_delta_us"] = 0
        for data, options, expected in (
            (doc, {"source": "forged"}, "recording_origin"),
            (doc, {"pin": "0" * 64}, "recording_pin"),
            (b"x" * (MAX_RECORDING_BYTES + 1), {}, "recording_size"),
            (b'{"end":true,"end":true}', {}, "duplicate_keys"),
            (doc, {"profile": media}, "recording_scope"),
            (doc, {"profile": time}, "recording_scope"),
            (doc, {"admit_state": None}, "recording_scope"),
        ):
            with self.subTest(expected=expected):
                report = _run(data, launch, **options)
                self.assertEqual(report["first"], {"kind": expected, "side": "left"}, report)
        launch.assert_not_called()


class OwnedSemanticReplayAdmissionTests(unittest.TestCase):
    def test_named_entis_modal_scope_rejects_unmapped_or_incompatible_recording(self):
        from title_channel import _entis_named_modal_state

        valid = {"scene": "front_modal", "modal_depth": 1, "modal_kind": "config"}
        self.assertEqual(_entis_named_modal_state(valid)["fields"], valid)
        with patch("title_channel.start_entis_authored_input_port") as launch:
            for kind, depth in (("none", 1), ("save", 1), ("unknown", 1), (True, 1),
                                ("config", True), ("load", 0), ("load", 65)):
                with self.subTest(kind=kind, depth=depth):
                    doc = _recording("choose_a")
                    doc["initial"]["state"]["fields"] = {"scene": "title", "modal_depth": 0, "modal_kind": "none"}
                    del doc["steps"][1:]
                    edge = doc["steps"][0]
                    edge["ready"]["state"]["fields"] = {**valid, "modal_kind": kind, "modal_depth": depth}
                    edge["window"][2] = edge["ready"]["state"]
                    raw = json.dumps(doc).encode("ascii")
                    result = replay_owned_semantic_reference(
                        "entis", BytesIO(raw), reference_identity=_PROFILE["left"], source="generated_fixture",
                        expected_sha256=sha256(raw).hexdigest(), godot=None, game=None, project=None,
                        port_tree="c" * 40, entis_named_modal=True)
                    self.assertEqual(result["status"], "not_run", result)
                    self.assertEqual(result["results"], [], result)
                    self.assertNotIn("recorded_path_status", result)
            launch.assert_not_called()

    def test_hy_rhythm_state_stays_out_of_default_and_malformed_recordings(self):
        doc = _recording("choose_a")
        doc["initial"]["state"]["fields"] = {"scene": "title", "selection": "none"}
        del doc["steps"][1:]
        edge = doc["steps"][0]
        edge["action"] = "play"
        doc["initial"]["enabled"] = ["play"]
        edge["window"][1] = accepted_action("play")
        edge["ready"]["enabled"] = []
        for enabled, selection in ((False, "SR01"), (True, "SR21")):
            with self.subTest(enabled=enabled, selection=selection):
                edge["ready"]["state"]["fields"] = {"scene": "rhythm_ready", "selection": selection}
                edge["window"][2] = edge["ready"]["state"]
                raw = json.dumps(doc).encode("ascii")
                with patch("title_channel.start_hy_authored_pointer_port") as launch:
                    report = replay_owned_semantic_reference(
                        "hy", BytesIO(raw), reference_identity=_PROFILE["left"], source="generated_fixture",
                        expected_sha256=sha256(raw).hexdigest(), godot=None, game=None, project=None,
                        port_tree="c" * 40, hy_rhythm_entry=enabled)
                    self.assertEqual(report["first"], {"kind": "recording_scope", "side": "left"}, report)
                    self.assertEqual(report["results"], [])
                    launch.assert_not_called()

    def test_preflight_never_launches_wrong_scope_or_unpinned_stream(self):
        for engine, factory, invalid, non_title in (
            ("hy", "start_hy_authored_pointer_port", {"scene": "title", "selection": "SR01"},
             {"scene": "song_select", "selection": "SR01"}),
            ("entis", "start_entis_authored_input_port", {"scene": "front_modal", "modal_depth": 65},
             {"scene": "front_modal", "modal_depth": 1}),
        ):
            with self.subTest(engine=engine), patch(f"title_channel.{factory}") as launch:
                doc = _recording("choose_a")
                for state, pinned, reason in ((invalid, True, "recording_scope"),
                                               (invalid, False, "recording_pin"),
                                               (non_title, True, "recording_initial")):
                    doc["initial"]["state"]["fields"] = state
                    raw = json.dumps(doc).encode("ascii")
                    report = replay_owned_semantic_reference(
                        engine, BytesIO(raw), reference_identity=_PROFILE["left"], source="provided_reference",
                        expected_sha256=sha256(raw).hexdigest() if pinned else "0" * 64,
                        godot=None, game=None, project=None, port_tree="c" * 40)
                    self.assertEqual(report["first"], {"kind": reason, "side": "left"}, report)
                    self.assertEqual(report["results"], [])
                launch.assert_not_called()


if __name__ == "__main__":
    unittest.main()
