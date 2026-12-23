"""Explore asset-free Entis choices through actual owned Godot input."""
from contextlib import contextmanager
from functools import partial
from pathlib import Path
import io
import os
import subprocess
import tempfile
import unittest

from compare import Refused, explore, load_profile, read_trace
from generated_explorer_pipe import GENERATED_GODOT
from owned_explorer_pipe import OWNED_CONTINUATION_ACTIONS, OwnedPort, _check, start_owned_port
from title_channel import (ENTIS_LOCAL_CHOICE_ADAPTER, ENTIS_LOCAL_CHOICE_EVENTS, PROJECT, _stream, accepted_action,
                           start_entis_local_choice_port)

# Engine-local codes for this one generated profile. The shared transport,
# production profiles and other fixture registries do not change.
_CODES = {"choose_0": b"A", "choose_1": b"B"}
_SITE = "fixture_roundtrip_gate"
_FLAG = "--generated-entis-choice-v1"
_PREFIX = b"ENTIS_GENERATED_CHOICE_V1 "
_SCRIPT = "tests/test_entis_owned_choice.gd"
_VARIANTS = {"normal", "disabled", "foreign_row", "foreign_item", "wrong_result", "wrong_paint", "foreign_write"}


def _ready(fields):
    return {"event": "scene.ready", "t_us": 0, "fields": fields}


def _project(state):
    _check(type(state) is dict and set(state) == {"scene", "site", "count", "result", "paint"}
           and state["site"] == _SITE and type(state["count"]) is int and state["count"] == 2
           and type(state["result"]) is int)
    if state["scene"] == "choice":
        _check(state["result"] == 0 and state["paint"] == "idle")
    else:
        _check(state["scene"] == "branch" and state["result"] in (1, 2)
               and state["paint"] in ("teal", "purple"))
    return _ready(state)


class _Port(OwnedPort):
    def observe(self):
        view = super().observe()
        # The explicitly sealed synthetic branch function has no next
        # choice. This is a local leaf, not a complete engine action catalog.
        if view["state"]["fields"]["scene"] == "branch":
            _check(not view["enabled"])
            view["terminal"] = True
        return view


@contextmanager
def _port(profile, layout, variant, sessions):
    _check(type(layout) is int and layout in (0, 1) and variant in _VARIANTS)
    header = {"schema": 1, **profile["right"], "status": "ready"}
    with start_owned_port(Path(GENERATED_GODOT).resolve(strict=True), PROJECT, _SCRIPT, _FLAG,
                          (str(layout), variant), header, _PREFIX, _CODES, _project,
                          action_limit=1, session_factory=_Port) as session:
        sessions.append((session.enabled, session.history))
        yield session


class _Reference:
    def __init__(self, profile):
        self.header = {"schema": 1, **profile["left"], "status": "ready"}
        self.fields = {"scene": "choice", "site": _SITE, "count": 2, "result": 0, "paint": "idle"}
        # Independent fixture contract, not a read of the port's CSX script
        # or an inference from the port's right-side action/result packet.
        self.actions = {"choose_0": partial(self.act, "choose_0", 1, "teal"),
                        "choose_1": partial(self.act, "choose_1", 2, "purple")}

    def observe(self):
        branch = self.fields["scene"] == "branch"
        return {"state": _ready(self.fields), "enabled": [] if branch else list(self.actions),
                "terminal": branch, "catalog_complete": True}

    @contextmanager
    def act(self, name, result, paint):
        assert name in self.observe()["enabled"]
        self.fields = {**self.fields, "scene": "branch", "result": result, "paint": paint}
        yield _stream(self.header, accepted_action(name), _ready(self.fields), {"end": True})


@contextmanager
def _reference(profile):
    yield _Reference(profile)


@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class EntisOwnedChoiceExplorerTests(unittest.TestCase):
    def explore(self, layout, variant, check_catalogs=False):
        path = Path(__file__).with_name("profiles") / "entis_choice_generated_v1.json"
        with path.open("rb") as stream:
            profile = load_profile(stream)
        sessions = []
        report = explore(profile, partial(_reference, profile), partial(_port, profile, layout, variant, sessions),
                         max_edges=2, max_depth=1, report_extra_actions=check_catalogs)
        return report, sessions

    def test_both_arms_from_independent_site_with_changed_geometry_and_duplicate_labels(self):
        for layout in (0, 1):
            with self.subTest(layout=layout):
                report, sessions = self.explore(layout, "normal")
                self.assertEqual(report["status"], "pass", report)
                self.assertEqual([r["path"] for r in report["results"]],
                                 [(), ("choose_0",), ("choose_1",)])
                self.assertEqual({tuple(history) for _, history in sessions}, {(), ("choose_0",), ("choose_1",)})
                self.assertTrue(all(enabled == ("choose_0", "choose_1") for enabled, _ in sessions))

    def test_actual_result_and_pixel_disagreement_is_not_normalized_to_requested_ordinal(self):
        for variant, fields in (("wrong_result", ["paint", "result"]), ("wrong_paint", ["paint"])):
            with self.subTest(variant=variant):
                report, _ = self.explore(1, variant)
                self.assertEqual(report["status"], "diff", report)
                for edge in report["results"][1:]:
                    self.assertEqual((edge["first"]["kind"], edge["first"]["event"], edge["first"]["fields"]),
                                     ("wrong_payload", "scene.ready", fields), report)

    def test_unbound_disabled_and_foreign_result_stay_unverified(self):
        for variant in ("disabled", "foreign_item", "foreign_row", "foreign_write"):
            with self.subTest(variant=variant):
                report, sessions = self.explore(0, variant, check_catalogs=True)
                self.assertEqual(report["status"], "not_run", report)
                edges = {r["path"]: r for r in report["results"] if r["path"]}
                if variant == "disabled":
                    self.assertEqual(edges[("choose_0",)]["action_window_status"], "pass", report)
                    self.assertEqual(edges[("choose_1",)]["first"],
                                     {"kind": "action_catalog_incomplete", "side": "right"})
                    self.assertFalse(any("choose_1" in history for _, history in sessions))
                elif variant.startswith("foreign_") and variant != "foreign_write":
                    self.assertTrue(all(not offered and not history for offered, history in sessions), report)
                else:
                    self.assertTrue(all(e["status"] == "not_run" for e in edges.values()), report)


_STORY_SELECT = {"select_0": b"0", "select_1": b"1"}
_STORY_CODES = {"new_game": b"N", "advance": b"A", **_STORY_SELECT}
_STORY_VARIANTS = {"normal", "disabled", "foreign_item", "residue", "wrong_result", "wrong_paint"}


def _story_profile():
    return load_profile(_stream({
        "schema": 1, "id": "entis_generated_story_choices",
        "left": {"adapter": "entis_story_choice_reference", "fingerprint": "entis-csx-layout-a"},
        "right": {"adapter": "entis_story_choice_candidate", "fingerprint": "entis-csx-layout-b"},
        "events": {
            "scene.ready": {"fields": {"scene": "str", "site": "str", "count": "int", "result": "int", "paint": "str"}},
            "action.accepted": {"fields": {"name": "str"}},
        },
        "route": [{"expect": "scene.ready"}],
    }))


def _story_ready(state):
    _check(type(state) is dict and state.keys() == {"scene", "site", "count", "result", "paint"}
           and type(state["count"]) is int and type(state["result"]) is int)
    scene, site, count, result, paint = (state[k] for k in ("scene", "site", "count", "result", "paint"))
    if scene == "choice_menu":
        _check(site in ("outer", "stairs") and count == 2 and 0 <= result <= 32 and paint == "idle")
    elif scene == "choice_branch":
        _check(site == "none" and count == 0 and 0 < result <= 32 and paint in ("teal", "purple"))
    else:
        _check(scene in ("title", "story_wait") and site == "none" and count == result == 0 and paint == "idle")
    return _ready(dict(state))


class _StoryChoicePort(OwnedPort):
    _first_choice = None
    stale_refused = False

    def _ready_reply(self, action=None):
        super()._ready_reply(action)
        fields = self.state["fields"]
        self._bind_local_choices(_STORY_SELECT, fields["scene"] == "choice_menu")
        if self._first_choice is None and "select_0" in self.enabled:
            self._first_choice = (fields["site"], len(self.history), self.actions["select_0"])

    def check_revisited_lease(self):
        if self.broken or self._first_choice is None:
            return
        site, step, retired = self._first_choice
        if self.state["fields"]["site"] == site and len(self.history) > step:
            # The same canonical site supports cross-session comparison, not
            # reuse of a callback from a retired occurrence of that site.
            before, history = self.observe(), tuple(self.history)
            with unittest.TestCase().assertRaisesRegex(Refused, "^explore_action_receipt$"), retired():
                raise AssertionError("a stale choice callback dispatched")
            _check(self.observe() == before and tuple(self.history) == history)
            self.stale_refused = True

    def observe(self):
        view = super().observe()
        if view["state"]["fields"]["scene"] == "choice_branch":
            _check(not view["enabled"])
            view["terminal"] = True  # The generated branch leaf only.
        return view


@contextmanager
def _story_port(profile, side, variant, sessions):
    _check(side in ("left", "right") and variant in _STORY_VARIANTS)
    # Both produce independent real production views; the layout is chosen
    # here, not by the other session or by a recording.
    layout = "0" if side == "left" else "1"
    header = {"schema": 1, **profile[side], "status": "ready"}
    with start_owned_port(Path(GENERATED_GODOT).resolve(strict=True), PROJECT, _SCRIPT, _FLAG,
                          (layout, "story_" + variant), header, _PREFIX, _STORY_CODES, _story_ready,
                          action_limit=OWNED_CONTINUATION_ACTIONS, timeout=24, session_factory=_StoryChoicePort) as port:
        sessions[side].append(port)
        yield port
        port.check_revisited_lease()
    _check(port._closed)


@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class EntisStoryChoiceExplorerTests(unittest.TestCase):
    prefix = ("new_game", "advance")

    def walk(self, variant="normal", *, depth=4, edges=6, continuous=True):
        profile = _story_profile()
        sessions = {"left": [], "right": []}
        report = explore(profile, partial(_story_port, profile, "left", "normal", sessions),
                         partial(_story_port, profile, "right", variant, sessions),
                         continuous=continuous, max_depth=depth, max_edges=edges, report_extra_actions=True)
        return report, {row["path"]: row for row in report["results"]}, sessions

    def test_independent_actual_title_dialogue_two_choices_and_loop(self):
        report, rows, sessions = self.walk()
        outer, terminal, stairs = self.prefix, self.prefix + ("select_0",), self.prefix + ("select_1",)
        loop = stairs + ("select_0",)
        for path in [("new_game",), outer, terminal, stairs, loop]:
            self.assertEqual(rows[path]["action_window_status"], "pass", report)
        self.assertEqual(report["status"], "not_run", report)  # No whole-catalog claim.
        for side in sessions.values():
            self.assertTrue(all(child._closed for child in side))
            landed = [child for child in side if tuple(child.history) == loop]
            self.assertTrue(landed, report)
            self.assertTrue(all(p.state["fields"]["site"] == "outer" and p.enabled == ("select_0", "select_1")
                                and p.stale_refused for p in landed), report)
            self.assertTrue(all(tuple(p.history) != stairs + ("select_1",) for p in side), report)

    def test_actual_result_and_branch_pixels_can_differ_after_the_same_ordinal(self):
        for variant, field in (("wrong_result", "result"), ("wrong_paint", "paint")):
            with self.subTest(variant=variant):
                report, rows, _ = self.walk(variant, depth=3, edges=4)
                self.assertEqual(rows[self.prefix + ("select_0",)]["first"], {
                    "kind": "wrong_payload", "step": 1, "event": "scene.ready", "fields": [field]}, report)
                self.assertEqual(rows[self.prefix + ("select_1",)]["action_window_status"], "pass", report)

    def test_disabled_first_scope_does_not_emit_a_click_or_missing_claim(self):
        report, rows, sessions = self.walk("disabled", depth=3, edges=4)
        self.assertEqual(rows[self.prefix + ("select_0",)]["action_window_status"], "pass", report)
        choice = rows[self.prefix + ("select_1",)]
        self.assertEqual((choice["status"], choice["first"]),
                         ("not_run", {"kind": "action_catalog_incomplete", "side": "right"}), report)
        self.assertFalse(any("select_1" in p.history for ports in sessions.values() for p in ports), report)

    def test_foreign_array_first_visit_is_unknown_and_never_offers_ordinals(self):
        report, rows, sessions = self.walk("foreign_item", depth=3, edges=4, continuous=False)
        self.assertEqual(rows[self.prefix]["status"], "not_run", report)
        self.assertFalse(any(len(path) > 2 for path in rows), report)
        self.assertFalse(any(any(a.startswith("select_") for a in p.history) for p in sessions["right"]), report)

    def test_duplicate_old_attachments_block_the_nested_scope_only(self):
        report, rows, sessions = self.walk("residue")
        self.assertEqual(rows[self.prefix + ("select_0",)]["action_window_status"], "pass", report)
        stairs = self.prefix + ("select_1",)
        self.assertEqual(rows[stairs]["status"], "not_run", report)
        self.assertFalse(any(path[:3] == stairs and len(path) > 3 for path in rows), report)
        self.assertFalse(any(len(p.history) > 3 for p in sessions["right"]), report)


@unittest.skipUnless(GENERATED_GODOT, "requires the imported project and Godot")
class EntisLocalChoicePortTests(unittest.TestCase):
    tree = "c" * 40
    profile = {"id": "entis_local_owned_choice", "events": ENTIS_LOCAL_CHOICE_EVENTS,
               "right": {"adapter": ENTIS_LOCAL_CHOICE_ADAPTER, "fingerprint": tree}}

    @contextmanager
    def stage(self, variant):
        godot = Path(GENERATED_GODOT).resolve(strict=True)
        with tempfile.TemporaryDirectory(prefix="urgal-entis-generated-local-site-") as workspace:
            folder = Path(workspace).resolve()
            argv = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(PROJECT),
                    "--script", "res://" + _SCRIPT, "--", "--stage-entis-local-choices", str(folder), variant]
            prepare = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     timeout=20, env={key: value for key, value in os.environ.items()
                                                      if key not in ("YOSUGA_GAME_DIR", "URGAL_ENTIS_DIR")})
            self.assertEqual(prepare.returncode, 0)
            self.assertEqual(prepare.stdout.splitlines().count(b"ENTIS_LOCAL_CHOICE_FIXTURE=READY"), 1)
            self.assertNotIn(b"SCRIPT ERROR:", prepare.stdout)
            yield partial(start_entis_local_choice_port, godot, self.profile, folder / "game",
                          port_tree=self.tree, project=PROJECT)

    def act(self, port, action, scene, names):
        with port.actions[action]() as stream:
            rows = read_trace(self.profile, "right", stream)
        view = port.observe()
        self.assertEqual(rows, [accepted_action(action), view["state"]])
        self.assertEqual(view["enabled"], names)
        self.assertFalse(view["catalog_complete"])
        self.assertFalse(view["terminal"])
        self.assertEqual(view["state"]["event"], "entis.local_ready")
        fields = view["state"]["fields"]
        self.assertEqual(fields["scene"], scene)
        if scene == "choice_menu":
            self.assertRegex(fields["site"], r"^ec_[0-9a-f]{24}_(?:0[1-9]|1[0-6])$")
            self.assertGreaterEqual(fields["modal_depth"], 1)
        else:
            self.assertEqual(fields["site"], "none")
        return fields["site"]

    def test_file_backed_title_discovers_two_menus_loops_and_never_spends_retired_slots(self):
        with self.stage("normal") as start:
            with start() as port:
                self.assertEqual(port.observe()["state"]["fields"]["scene"], "title")
                self.act(port, "new_game", "story_wait", ["advance"])
                first = self.act(port, "advance", "choice_menu", ["select_0", "select_1"])
                stale_common, stale_disabled = port.actions["select_0"], port.actions["select_1"]
                nested = self.act(port, "select_1", "choice_menu", ["select_0"])
                self.assertNotEqual(first, nested)
                for refused in (stale_common, stale_disabled, port.actions["select_1"]):
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), refused():
                        self.fail("retired capabilities and disabled ordinal are inert")
                self.assertEqual(port.history, ["new_game", "advance", "select_1"])
                revisit = self.act(port, "select_0", "choice_menu", ["select_0", "select_1"])
                self.assertNotIn(revisit, (first, nested))
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), stale_common():
                    self.fail("a later occurrence is not the old choice")
                self.act(port, "select_0", "choice_branch", [])
            with start() as port:
                self.act(port, "new_game", "story_wait", ["advance"])
                fresh = self.act(port, "advance", "choice_menu", ["select_0", "select_1"])
                self.assertNotEqual(fresh, first)

        from reference_replay import replay_recorded_reference
        outcome = replay_recorded_reference(
            self.profile, io.BytesIO(b""), lambda: self.fail("must not compare local Entis tokens with a reference"),
            source="generated_fixture", expected_sha256="0" * 64, admit_state=lambda _: True)
        self.assertEqual(outcome["first"], {"kind": "recording_scope", "side": "left"})

    def test_undetached_children_block_second_menu_without_fabricating_an_ordinal(self):
        # The only script difference is omitting the authored DetachAllSprite
        # before reusing each displayed row object. The first menu is valid,
        # but creating the next one leaves duplicate ID_SELECT descendants.
        with self.stage("residue") as start, start() as port:
            self.act(port, "new_game", "choice_menu", ["select_0", "select_1"])
            self.act(port, "select_1", "choice_unverified", [])
            self.assertEqual(port.history, ["new_game", "select_1"])

    def test_unbound_row_and_equal_valued_foreign_array_stay_unverified(self):
        for variant in ("foreign_row", "foreign_item"):
            with self.subTest(variant=variant), self.stage(variant) as start, start() as port:
                self.act(port, "new_game", "choice_unverified", [])
                for name in ("select_0", "select_1"):
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"), port.actions[name]():
                        self.fail("unverified live menu dispatched an ordinal")
                self.assertEqual(port.history, ["new_game"])


class EntisChoiceProjectionTests(unittest.TestCase):
    def test_port_rejects_a_different_site_or_missing_facts(self):
        fields = {"scene": "branch", "site": _SITE, "count": 2, "result": 1, "paint": "teal"}
        self.assertEqual(_project(fields), _ready(fields))
        for fields_ in ({**fields, "site": "an_unrelated_gate"}, {**fields, "count": 1},
                        {**fields, "result": True}, {**fields, "paint": "unproven"}):
            with self.subTest(fields=fields_), self.assertRaises(Refused):
                _project(fields_)
