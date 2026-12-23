"""One real asset-free Entis choice site, explored from an independent model."""
from contextlib import contextmanager
from functools import partial
from pathlib import Path
import unittest

from compare import Refused, explore, load_profile
from generated_explorer_pipe import GENERATED_GODOT
from owned_explorer_pipe import OwnedPort, _check, start_owned_port
from title_channel import PROJECT, _stream, accepted_action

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


class EntisChoiceProjectionTests(unittest.TestCase):
    def test_port_rejects_a_different_site_or_missing_facts(self):
        fields = {"scene": "branch", "site": _SITE, "count": 2, "result": 1, "paint": "teal"}
        self.assertEqual(_project(fields), _ready(fields))
        for fields_ in ({**fields, "site": "an_unrelated_gate"}, {**fields, "count": 1},
                        {**fields, "result": True}, {**fields, "paint": "unproven"}):
            with self.subTest(fields=fields_), self.assertRaises(Refused):
                _project(fields_)
