"""Asset-free behavioral records for native-led graph exploration."""
import copy
import hashlib
import io
import json
from pathlib import Path
from contextlib import redirect_stdout
import unittest
from unittest.mock import patch

import sr_route_discovery as routes


def sha(label):
    return hashlib.sha256(label.encode()).hexdigest()


def control(control_id, *gestures, origin="dfm", rect=None):
    return dict(control_id=control_id, gestures=list(gestures),
                origin=origin, rect=rect)


def source(*controls):
    return dict(controls=list(controls))


def capture(role, src, ctl, gesture, dest, effect=None):
    item = dict(source_id=src, control_id=ctl, gesture=gesture,
                destination_id=dest, status="OBSERVED",
                evidence_sha256=sha("/".join((role, src, ctl, gesture))))
    if effect is not None:
        item["same_state_effect"] = effect
    return item


def make_runs():
    title = source(control("album", "left-release", rect=[31, 110, 90, 24]),
                   control("load", "left-release", rect=[33, 67, 80, 20]))
    load = source(control("dismiss", "escape"))
    port_album = source(control("exit", "left-release", rect=[455, 428, 58, 17]),
                        control("extra-tab", "left-release", origin="observed"))
    original_album = source(*port_album["controls"][:1],
                            control("card", "hover", "move-away", origin="observed",
                                    rect=[25, 50, 65, 33]),
                            control("page3", "left-release", origin="observed"))
    obs = {
        "original": [
            ("title", "album", "left-release", "album"),
            ("title", "load", "left-release", "load"),
            ("album", "card", "hover", "album", True),
            ("album", "page3", "left-release", "native-new"),
            # The native adapter actually observed no response to calibrated equivalent region.
            ("album", "extra-tab", "left-release", "album", False),
            ("native-new", "close", "escape", "title"),
            ("album", "exit", "left-release", "title"),
        ],
        "port": [
            ("title", "album", "left-release", "album"),
            ("title", "load", "left-release", "load"),
            ("album", "card", "hover", "album", False),
            ("album", "page3", "left-release", "album", False),
            ("album", "extra-tab", "left-release", "port-new"),
            ("album", "exit", "left-release", "title"),
        ],
    }
    result = {}
    for role in routes.ROLES:
        sources = dict(title=copy.deepcopy(title), load=copy.deepcopy(load),
                       album=copy.deepcopy(original_album if role == "original" else port_album))
        sources.update({"native-new": source(control("close", "escape"))}
                       if role == "original" else {"port-new": source(control("close", "escape"))})
        result[role] = dict(run_id=role + "-example", binary_sha256=sha(role),
                            calibration_sha256=sha(role + "-map"), seed="title",
                            sources=sources,
                            observations=[capture(role, *step) for step in obs[role]])
    return result


def sample():
    return dict(version=1, kind="synthetic",
                profiles=[dict(profile_id="clean", fixture_sha256=sha("no-saves"),
                               preconditions=["fresh", "no-saves"], settings={"fps": 30},
                               runs=make_runs())])


def edges(p):
    return {(e["source_id"], e["control_id"], e["gesture"]): e for e in p["edges"]}


class RouteDiscoveryTest(unittest.TestCase):
    def one(self, data=None, limit=256):
        return routes.report(sample() if data is None else data, limit)["profiles"][0]

    def test_unannounced_native_action_is_discovered_after_reaching_new_source(self):
        p = self.one()
        e = edges(p)
        self.assertIn("native-new", p["roles"]["original"]["observed_sources"])
        self.assertNotIn("native-new", p["roles"]["port"]["observed_sources"])
        card = e["album", "card", "hover"]
        self.assertEqual(card["classification"], "NATIVE_ONLY")
        self.assertEqual(set(card["catalog"]), {"original"})
        page = e["album", "page3", "left-release"]
        self.assertEqual(page["classification"], "NATIVE_ONLY")
        self.assertEqual(page["outcomes"]["original"]["destination_id"], "native-new")
        self.assertEqual(e["native-new", "close", "escape"]["classification"], "NOT_RUN")
        self.assertEqual(e["native-new", "close", "escape"]["outcomes"]["port"]["reason"],
                         "source_not_reached")

    def test_affordances_are_symmetric_only_when_both_observed(self):
        p = self.one()
        e = edges(p)
        self.assertEqual(e["album", "extra-tab", "left-release"]["classification"], "PORT_ONLY")
        self.assertEqual(e["title", "load", "left-release"]["classification"], "MATCHED_STRUCTURE")
        self.assertEqual(e["load", "dismiss", "escape"]["classification"], "NOT_RUN")
        self.assertEqual(e["album", "card", "move-away"]["plan"]["original"],
                         [dict(profile_id="clean", source_id="title", control_id="album",
                               gesture="left-release", destination_id="album")])

    def test_missing_port_capture_is_not_a_confirmed_native_only_difference(self):
        data = sample()
        run = data["profiles"][0]["runs"]["port"]
        run["observations"] = [x for x in run["observations"] if x["control_id"] != "card"]
        card = edges(self.one(data))["album", "card", "hover"]
        self.assertEqual(card["classification"], "NOT_RUN")
        self.assertEqual(card["outcomes"]["port"]["reason"], "action_not_captured")

    def test_missing_calibration_blocks_and_does_not_assume_port_source(self):
        data = sample()
        data["profiles"][0]["runs"]["port"]["calibration_sha256"] = None
        p = self.one(data)
        self.assertFalse(p["roles"]["port"]["observed_sources"])
        self.assertEqual(edges(p)["album", "exit", "left-release"]["classification"],
                         "ENVIRONMENT_BLOCKED")
        self.assertNotIn("MATCHED_STRUCTURE", p["classifications"])
        self.assertEqual(routes.report(data)["visual_parity"], "NOT_RUN")

    def test_probed_destination_is_not_replaced_with_expected_route(self):
        data = sample()
        r = data["profiles"][0]["runs"]["port"]
        r["sources"]["wrong"] = source()
        r["observations"][0]["destination_id"] = "wrong"
        p = self.one(data)
        self.assertEqual(edges(p)["title", "album", "left-release"]["classification"],
                         "DESTINATION_MISMATCH")
        self.assertEqual(p["roles"]["port"]["known_unvisited_sources"],
                         ["album", "port-new"])

    def test_budget_reports_unvisited_and_is_deterministic(self):
        p = self.one(limit=1)
        self.assertEqual(p, self.one(limit=1))
        self.assertTrue(p["budget"]["exhausted"])
        self.assertEqual(p["budget"]["probes"], 1)
        self.assertTrue(any(o["status"] == "UNVISITED"
                            for e in p["edges"] for o in e["outcomes"].values()))
        self.assertNotIn("NATIVE_ONLY", p["classifications"])

    def test_seeded_and_clean_cases_do_not_share_graph_or_results(self):
        data = sample()
        second = copy.deepcopy(data["profiles"][0])
        second.update(profile_id="seeded", fixture_sha256=sha("seed-1"),
                      preconditions=["slot-one"], settings={"fps": 60})
        second["runs"]["original"]["seed"] = "load"
        del second["runs"]["port"]
        data["profiles"].append(second)
        clean, seeded = routes.report(data)["profiles"]
        self.assertIn("native-new", clean["roles"]["original"]["observed_sources"])
        self.assertEqual(seeded["roles"]["original"]["observed_sources"], ["load"])
        self.assertEqual(seeded["roles"]["port"]["blocked"], "role_capture_missing")
        self.assertEqual(edges(seeded)["load", "dismiss", "escape"]["classification"], "NOT_RUN")

    def test_forged_alias_and_ambiguous_noop_fail_closed(self):
        data = sample()
        a, b = (data["profiles"][0]["runs"][x] for x in routes.ROLES)
        b["observations"][0]["evidence_sha256"] = a["observations"][0]["evidence_sha256"]
        with self.assertRaisesRegex(ValueError, "cross_role_evidence_alias"):
            self.one(data)
        b["observations"][0]["evidence_sha256"] = sha("independent")
        del b["observations"][2]["same_state_effect"]
        with self.assertRaisesRegex(ValueError, "same_state_observation_requires_effect"):
            self.one(data)

    def test_catalog_budget_discloses_omitted_controls(self):
        with patch.object(routes, "MAX_REPORTED_EDGES", 2):
            p = self.one()
        self.assertEqual(len(p["edges"]), 2)
        self.assertTrue(p["budget"]["exhausted"])
        self.assertGreater(p["budget"]["known_omitted_edges"], 0)

    def test_cli_renders_coverage_and_rejects_ambiguous_json(self):
        good = json.dumps(sample()).encode()
        bad = good.replace(b'"version": 1', b'"version": 1, "version": 1', 1)
        for raw, expected in ((good, 0), (bad, 2)):
            with (patch.object(Path, 'is_symlink', return_value=False),
                  patch.object(Path, 'is_file', return_value=True),
                  patch.object(Path, 'open', return_value=io.BytesIO(raw)),
                  redirect_stdout(io.StringIO()) as output):
                self.assertEqual(routes.main(["capture.json"]), expected)
            result = json.loads(output.getvalue())
            if expected == 0:
                self.assertEqual(result["verdict"], "COVERAGE_ONLY")
                self.assertEqual(result["visual_parity"], "NOT_RUN")
            else:
                self.assertEqual(result["reason"], "duplicate_json_key")

    def test_adapter_receives_shortest_established_semantic_path(self):
        data = sample()
        seen = []
        lookup = routes.TableRun.probe

        def probe(self, action, path):
            seen.append((self.role, action.source_id, tuple(x.control_id for x, _dest in path)))
            return lookup(self, action, path)

        with patch.object(routes.TableRun, "probe", probe):
            self.one(data)
        self.assertIn(("original", "native-new", ("album", "page3")), seen)
        self.assertIn(("port", "port-new", ("album", "extra-tab")), seen)


if __name__ == "__main__":
    unittest.main()
