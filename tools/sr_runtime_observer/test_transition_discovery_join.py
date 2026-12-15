"""Route census and PNG handoff contract; no runtime or acceptance credit."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

import sr_route_discovery as discovery
import transition_pair as comparison
from test_sr_route_discovery import capture, control, edges, sample, source
from test_transition_pair import Fixture, SOURCE, doc_profile


class DiscoveryTransitionContract(unittest.TestCase):
    def test_new_native_led_route_exposes_missing_sampled_transition(self):
        inventory = sample()
        raw_profile = inventory["profiles"][0]
        runs = raw_profile["runs"]
        gesture = ("album", "detail", "left-release")
        unseen = ("detail-screen", "close", "escape")
        # Only the synthetic original advertises the new control. After
        # independently resolving the gesture both observed the same destination.
        runs["original"]["sources"]["album"]["controls"].append(
            control("detail", "left-release", origin="observed"))
        captures = {}
        for role, run in runs.items():
            run["sources"]["detail-screen"] = source(control("close", "escape"))
            captures[role] = capture(role, *gesture, "detail-screen")
            run["observations"].append(captures[role])

        graph = discovery.report(inventory)
        role_profile = graph["profiles"][0]
        census = edges(role_profile)
        found = census[gesture]
        self.assertEqual(set(found["catalog"]), {"original"})
        self.assertEqual(found["classification"], "MATCHED_STRUCTURE")
        self.assertEqual(census[unseen]["classification"], "NOT_RUN")
        self.assertEqual(graph["kind"], "synthetic")
        self.assertEqual(graph["scope"], "reachable_catalog_within_budget")
        self.assertEqual(graph["visual_parity"], "NOT_RUN")

        # Only structurally matched, independently observed identities can
        # select this phase contract. Do not guess a destination from the census.
        keys = ("profile_id", "source_id", "control_id", "gesture", "destination_id")
        identities = []
        for role in discovery.ROLES:
            outcome = found["outcomes"][role]
            self.assertEqual(outcome["status"], "OBSERVED")
            identities.append({k: outcome[k] for k in keys})
        self.assertEqual(identities[0], identities[1])
        profile = doc_profile()
        profile["identity"] = identities[0]
        profile["builds"] = {r: role_profile["roles"][r]["run"]["binary_sha256"]
                             for r in discovery.ROLES}

        profile["binding"] = {"fixture_sha256": role_profile["fixture_sha256"],
                              "source_assets": {r: comparison.digest(("role-asset-" + r).encode())
                                                for r in discovery.ROLES}}
        for role in discovery.ROLES:
            runs[role]["source_asset_sha256"] = profile["binding"]["source_assets"][role]

        with tempfile.TemporaryDirectory(prefix="sr-transition-contract-") as temp:
            root = Path(temp)
            profile_raw = json.dumps(profile).encode()
            profile_path = root / "profile.json"
            profile_path.write_bytes(profile_raw)
            opts = ["--profile", str(profile_path),
                    "--profile-sha256", comparison.digest(profile_raw)]
            for role, marker, omit, interval in (("original", 11, (), 6),
                                                ("port", 33, ("loading",), 9)):
                run = Fixture(profile, role, marker=marker, omit=omit, interval=interval)
                role_dir = root / role
                role_dir.mkdir()
                for name, png in run.frames.items():
                    (role_dir / name).write_bytes(png)
                manifest = role_dir / "manifest.json"
                run.doc["source_asset_sha256"] = runs[role]["source_asset_sha256"]
                captures[role]["event_sha256"] = run.doc["event_sha256"] = comparison.digest(
                    (role + "-generated-input-event-bracket").encode())
                manifest_raw = json.dumps(run.doc).encode()
                manifest.write_bytes(manifest_raw)
                # Assert this test's inventory pins these exact synthetic
                # manifests. The two v1 tools don't attest a live producer.
                captures[role]["evidence_sha256"] = comparison.digest(manifest_raw)
                opts.extend(("--" + role, str(manifest)))

            bound = edges(discovery.report(inventory)["profiles"][0])
            for role in discovery.ROLES:
                manifest_raw = (root / role / "manifest.json").read_bytes()
                self.assertEqual(bound[gesture]["outcomes"][role]["evidence_sha256"],
                                 comparison.digest(manifest_raw))
            self.assertEqual(bound[unseen]["classification"], "NOT_RUN")
            route_file = root / "route.json"

            def launch(expected, reason=None):
                route_file.write_bytes(json.dumps(inventory).encode())
                args = [*opts, "--route-capture", str(route_file), "--route-capture-sha256",
                        comparison.digest(route_file.read_bytes())]
                with contextlib.redirect_stdout(io.StringIO()) as output:
                    self.assertEqual(comparison.main(args), expected)
                out = json.loads(output.getvalue())
                if reason is not None:
                    self.assertEqual(out["reason"], reason)
                self.assertEqual(out["coverage_credit"], "NONE")
                return out

            result = launch(1)
            prev = captures["port"]["evidence_sha256"]
            captures["port"]["evidence_sha256"] = "f" * 64
            launch(2, "route_manifest_mismatch")
            captures["port"]["evidence_sha256"] = prev
            prev = captures["port"]["event_sha256"]
            captures["port"]["event_sha256"] = captures["original"]["event_sha256"]
            launch(2, "route_event_mismatch_or_alias")
            captures["port"]["event_sha256"] = prev
            prev = runs["port"]["source_asset_sha256"]
            runs["port"]["source_asset_sha256"] = "f" * 64
            launch(2, "route_build_or_source_mismatch")
            runs["port"]["source_asset_sha256"] = prev
            prev = runs["port"]["binary_sha256"]
            runs["port"]["binary_sha256"] = "f" * 64
            launch(2, "route_build_or_source_mismatch")
            runs["port"]["binary_sha256"] = prev
            captures["port"]["destination_id"] = "title"
            launch(2, "route_outcome_not_paired")
            captures["port"]["destination_id"] = "detail-screen"

            # A complete synthetic pair can be repackaged as "recorded"; even
            # with matching bytes and labels this cannot mint live credits.
            inventory["kind"] = "recorded"
            profile["evidence"] = "sampled-window"
            sampled_raw = json.dumps(profile).encode()
            profile_path.write_bytes(sampled_raw)
            opts[3] = comparison.digest(sampled_raw)
            for role in discovery.ROLES:
                manifest = root / role / "manifest.json"
                doc = json.loads(manifest.read_bytes())
                doc["evidence"] = "sampled-window"
                manifest.write_bytes(json.dumps(doc).encode())
                captures[role]["evidence_sha256"] = comparison.digest(manifest.read_bytes())
            launch(2, "producer_evidence_mismatch")
            for role in discovery.ROLES:
                manifest = root / role / "manifest.json"
                doc = json.loads(manifest.read_bytes())
                doc["producer"] = "unattested-window-replay"
                manifest.write_bytes(json.dumps(doc).encode())
                captures[role]["evidence_sha256"] = comparison.digest(manifest.read_bytes())
            self.assertEqual(launch(1)["evidence"], "unattested")
        self.assertEqual(result["identity"], profile["identity"])
        self.assertEqual(result["status"], "FAIL")
        self.assertEqual(result["checks"]["loading"]["status"], "FAIL")
        self.assertEqual(result["checks"]["loading"]["reason"],
                         "original_feature_not_sampled_on_port")
        self.assertEqual({r["status"] for k, r in result["checks"].items() if k != "loading"},
                         {"OBSERVED_IN_BOTH"})
        self.assertNotEqual(result["sampled"]["original"]["destination_start_interval_ms"],
                            result["sampled"]["port"]["destination_start_interval_ms"])
        self.assertEqual(result["evidence"], "synthetic")
        self.assertEqual(result["matrix"], "NOT_RUN")


    def test_bound_same_state_observed_noop_can_report_missing_excursion(self):
        inventory = sample()
        inventory["kind"] = "recorded"  # Still entirely synthetic, NO credit.
        raw_profile = inventory["profiles"][0]
        route = ("album", "card", "hover")
        contract = doc_profile()
        contract.update(evidence="sampled-window", mode="excursion", destination=contract["source"])
        contract["identity"] = dict(zip(comparison.KEYS, ("clean", *route, "album")))
        contract["binding"] = dict(fixture_sha256=raw_profile["fixture_sha256"], source_assets={})
        observed = {}
        with tempfile.TemporaryDirectory(prefix="sr-excursion-contract-") as temp:
            root = Path(temp)
            manifests = {}
            for role in discovery.ROLES:
                run = raw_profile["runs"][role]
                contract["builds"][role] = run["binary_sha256"]
                run["source_asset_sha256"] = contract["binding"]["source_assets"][role] = comparison.digest(
                    (role + "-fixture-source").encode())
                observed[role] = next(row for row in run["observations"] if
                                      tuple(row[key] for key in ("source_id", "control_id", "gesture")) == route)
                observed[role]["event_sha256"] = comparison.digest((role + "-gesture").encode())

            for role, marker in (("original", 11), ("port", 33)):
                fixture = Fixture(contract, role, marker=marker)
                fixture.doc.update(producer="unattested-window-replay",
                                   source_asset_sha256=contract["binding"]["source_assets"][role],
                                   event_sha256=observed[role]["event_sha256"])
                role_dir = root / role
                role_dir.mkdir()
                for index, row in enumerate(fixture.doc["frames"]):
                    name = row["file"]
                    raw = fixture.frames[name]
                    if role == "port":
                        raw = next(iter(fixture.frames.values()))
                        row["sha256"] = comparison.digest(raw)
                    elif index >= 10:
                        image = Image.open(io.BytesIO(raw)).convert("RGB")
                        image.paste(SOURCE, contract["regions"]["scene"])
                        stream = io.BytesIO()
                        image.save(stream, format="PNG")
                        raw = stream.getvalue()
                        row["sha256"] = comparison.digest(raw)
                    (role_dir / name).write_bytes(raw)
                manifests[role] = role_dir / "manifest.json"
                raw = json.dumps(fixture.doc).encode()
                manifests[role].write_bytes(raw)
                observed[role]["evidence_sha256"] = comparison.digest(raw)

            route_path = root / "route.json"
            profile_path = root / "profile.json"
            contract_raw = json.dumps(contract).encode()
            profile_path.write_bytes(contract_raw)

            def launch():
                raw = json.dumps(inventory).encode()
                route_path.write_bytes(raw)
                with contextlib.redirect_stdout(io.StringIO()) as output:
                    code = comparison.main(["--profile", str(profile_path), "--profile-sha256",
                                            comparison.digest(contract_raw), "--original",
                                            str(manifests["original"]), "--port", str(manifests["port"]),
                                            "--route-capture", str(route_path), "--route-capture-sha256",
                                            comparison.digest(raw)])
                out = json.loads(output.getvalue())
                self.assertEqual(out["coverage_credit"], "NONE")
                self.assertEqual(out["matrix"], "NOT_RUN")
                return code, out

            found = edges(discovery.report(inventory)["profiles"][0])[route]
            self.assertEqual(found["classification"], "NATIVE_ONLY")
            code, omitted = launch()
            self.assertEqual(code, 1)
            self.assertEqual(omitted["checks"]["excursion"]["reason"], "original_feature_not_sampled_on_port")
            # An explicit observed no-op is not the same as a missing capture.
            port_obs = raw_profile["runs"]["port"]["observations"]
            port_obs.remove(observed["port"])
            code, missing = launch()
            self.assertEqual(code, 2)
            self.assertEqual(missing["reason"], "route_outcome_not_paired")
            port_obs.append(observed["port"])
            observed["original"]["same_state_effect"] = False
            code, unbound = launch()
            self.assertEqual(code, 2)
            self.assertEqual(unbound["reason"], "route_excursion_not_corroborated")

            # A "no-op" declaration is not allowed to override a measured
            # deviation, even if the changed manifest is rehashed and rebound.
            observed["original"]["same_state_effect"] = True
            port_manifest = manifests["port"]
            port_doc = json.loads(port_manifest.read_bytes())
            for row in port_doc["frames"][2:10]:
                raw = fixture.frames[row["file"]]
                (port_manifest.parent / row["file"]).write_bytes(raw)
                row["sha256"] = comparison.digest(raw)
            manifest_raw = json.dumps(port_doc).encode()
            port_manifest.write_bytes(manifest_raw)
            observed["port"]["evidence_sha256"] = comparison.digest(manifest_raw)
            code, conflict = launch()
            self.assertEqual(code, 2)
            self.assertEqual(conflict["reason"], "route_noop_conflicts_with_pixels")

    def test_deep_manifest_is_structured_block_not_process_failure(self):
        profile = doc_profile()
        with tempfile.TemporaryDirectory(prefix="sr-bad-json-") as temp:
            path = Path(temp)
            p = path / "profile.json"
            original, port = path / "original" / "manifest.json", path / "port" / "manifest.json"
            raw = json.dumps(profile).encode()
            p.write_bytes(raw)
            original.parent.mkdir()
            original.write_bytes(b"[" * 10_000 + b"0" + b"]" * 10_000)
            port.parent.mkdir()
            port.write_bytes(b"{}")
            with contextlib.redirect_stdout(io.StringIO()) as output:
                code = comparison.main(["--profile", str(p), "--profile-sha256", comparison.digest(raw),
                                        "--original", str(original), "--port", str(port)])
            self.assertEqual(code, 2)
            out = json.loads(output.getvalue())
            self.assertEqual(out["status"], "ENVIRONMENT_BLOCKED")
            self.assertEqual(out["coverage_credit"], "NONE")


if __name__ == "__main__":
    unittest.main()
