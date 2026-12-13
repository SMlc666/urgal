"""Source-safe static roster and synthetic advisory graph matching checks."""
import copy
import hashlib
import io
import json
from contextlib import redirect_stdout
from pathlib import Path
import unittest
from unittest.mock import patch

import sr_native_census_coverage as coverage


def seed():
    return json.loads(Path(__file__).with_name("NATIVE_CENSUS_ROSTER.json").read_bytes())


def h(s):
    return hashlib.sha256(s.encode()).hexdigest()


def make_pair(roster, *, kind="synthetic", port_noop=False, foreign_original=False):
    context=["fps30","effects-on"]
    graph=dict(version=1,kind=kind,profiles=[])
    cases=dict(schema=coverage.PINS,census_sha256=coverage.digest(roster),cases=[])
    record=dict(profile_id="option-return-30fps",fixture_sha256=h("fixture"),
                preconditions=context.copy(),
                settings={"fps":30,"effects_enabled":True,"condition_contract":coverage.CONDITION_CONTRACT},
                runs={})
    claim=dict(family_id="title.config_return",variant_id="fps30",profile_id=record["profile_id"],
               fixture_sha256=record["fixture_sha256"],condition_tags=context.copy(),role_pins={})
    for role in ("original","port"):
        row=dict(source_id="config",control_id="return",gesture="left-release",
                 status="OBSERVED",destination_id="title",evidence_sha256=h(role+" transcript"),
                 event_sha256=h(role+" event journal"))
        if role=="port" and port_noop:
            row.update(destination_id="config",same_state_effect=False)
        binary = (roster["corpus"]["native_image_sha256"]
                  if role == "original" and not foreign_original else h(role+" binary"))
        run=dict(run_id=role+"-pinned-run",binary_sha256=binary,
                 source_asset_sha256=h(role+" asset"),calibration_sha256=h(role+" calibration"),
                 seed="config",sources={
                     "config":{"controls":[{"control_id":"return","gestures":["left-release"],
                                             "origin":"fixture","rect":[574,425,40,20]}]},
                     "title":{"controls":[]}},observations=[row])
        pins={k:run[k] for k in coverage.ROLE_KEYS}
        pins.update((k,row[k]) for k in coverage.ARTIFACT_KEYS)
        record["runs"][role]=run
        claim["role_pins"][role]=pins
    graph["profiles"].append(record)
    cases["cases"].append(claim)
    declare_settings(graph,cases)
    return graph,cases


def declare_settings(traces, pins):
    # Synthetic producer fixture: independently declare what this case
    # recorded. Production callers without a reviewed typed normalizer must
    # omit it; the resulting case remains unresolved.
    p, case = traces["profiles"][0], pins["cases"][0]
    case["condition_profile"] = dict(schema=coverage.CONDITION_CONTRACT,graph_kind=traces["kind"],
                                     settings_sha256=coverage.declared_settings_digest(p,traces["kind"]))


def make_load_pair(roster, variant, tags):
    traces,pins=make_pair(roster)
    record,case=traces["profiles"][0],pins["cases"][0]
    record.update(preconditions=tags.copy(),settings={})
    case.update(family_id="title.load_open",variant_id=variant,condition_tags=tags.copy())
    case.pop("condition_profile")
    for run in record["runs"].values():
        run.update(seed="title",sources={
            "title":{"controls":[{"control_id":"load","gestures":["left-release"],"origin":"fixture"}]},
            "title-load":{"controls":[]}})
        run["observations"][0].update(source_id="title",control_id="load",destination_id="title-load")
    return traces,pins


def option(report):
    return report["families"]["title.config_return"]["variants"]["fps30"]


class NativeCensusCoverageTest(unittest.TestCase):
    def setUp(self):
        self.roster=seed()

    def test_ledger_separates_structure_from_observed_native_evidence(self):
        for kind in ("synthetic", "recorded"):
            for noop in (False, True):
                for mode in ("normal", "budget", "missing", "unknown", "fps60", "occupied"):
                    with self.subTest(kind=kind, noop=noop, mode=mode):
                        traces, pins = make_pair(self.roster, kind=kind, port_noop=noop)
                        profile = traces["profiles"][0]
                        if mode == "occupied":
                            traces, pins = make_load_pair(self.roster, "empty", ["valid-slot-seeded"])
                            traces["kind"] = kind
                        elif mode == "missing":
                            del profile["runs"]["port"]
                        elif mode == "unknown":
                            profile["runs"]["port"]["observations"] = [dict(source_id="config",
                                control_id="return", gesture="left-release", status="NOT_RUN", reason="unknown")]
                        elif mode == "fps60":
                            profile["settings"]["fps"] = 60
                            declare_settings(traces, pins)
                        r = coverage.overview(self.roster, traces, pins, 1 if mode == "budget" else 256)
                        ledger = r["evidence_ledger"]
                        self.assertEqual(ledger["static"], dict(families=52, seeded_variants=15))
                        self.assertEqual(ledger["native"], dict(observed=0, compared=0, matched=0,
                                                               different=0, not_run=15))
                        self.assertEqual(ledger["condition_bound_declarations"], int(mode=="normal"))
                        self.assertEqual(ledger["recorded_unverified"], int(kind=="recorded" and mode=="normal"))
                        count = int(kind=="synthetic" and mode=="normal")
                        self.assertEqual(ledger["synthetic_structure"],
                                         dict(matched=count * (not noop), different=count * noop))
                        self.assertEqual(sum(r["counts"]["case_outcomes"].values()), 15)
        self.assertEqual(coverage.overview(self.roster)["evidence_ledger"]["native"]["not_run"], 15)

    def test_shadow_role_conditions_cannot_override_profile(self):
        for kind in ("synthetic", "recorded"):
            for role in ("original", "port"):
                for level in ("run", "row", "source", "control"):
                    for field, value in (("settings", {"fps":60}), ("role", "port" if role=="original" else "original"),
                                         ("preconditions", ["valid-slot-seeded"])):
                        with self.subTest(kind=kind, role=role, level=level, field=field):
                            if field == "preconditions":
                                traces, pins = make_load_pair(self.roster, "empty", ["empty-slots"])
                                traces["kind"] = kind
                            else:
                                traces, pins = make_pair(self.roster, kind=kind)
                            run = traces["profiles"][0]["runs"][role]
                            source = run["sources"][run["seed"]]
                            targets = dict(run=run, row=run["observations"][0],
                                           source=source, control=source["controls"][0])
                            targets[level][field] = value
                            with self.assertRaisesRegex(ValueError, "ambiguous_graph_fields"):
                                coverage.overview(self.roster, traces, pins)

    def test_one_run_cannot_be_rebound_as_another_profile(self):
        traces, pins = make_pair(self.roster)
        other = copy.deepcopy(traces["profiles"][0])
        other["profile_id"] = "another-profile"
        for role, run in other["runs"].items():
            for key in coverage.ARTIFACT_KEYS:
                run["observations"][0][key] = h(role + key + " other")
        traces["profiles"].append(other)
        with self.assertRaisesRegex(ValueError, "duplicate_graph_run"):
            coverage.overview(self.roster, traces, pins)

    def test_full_static_roster_accounts_only_known_declared_domains(self):
        r=coverage.overview(self.roster)
        count=r["counts"]
        self.assertEqual(count["grouped_families"],52)
        self.assertEqual(count["family_classes"],
            {"declared-local":32,"declared-conditional":10,"partial-static":5,
             "hidden-on-initial-profile":1,"declared-native-port-gap":3,"network-blocked":1})
        self.assertEqual((r["corpus"]["primary_binding_inventory"],r["corpus"]["all_binding_inventory"]),
                         (234,897))
        self.assertEqual(count["seeded_action_variants"],15)
        self.assertEqual(count["unexpanded_families"],40)
        self.assertEqual(count["unresolved_family_condition_sets"],52)
        self.assertEqual(count["case_outcomes"],{"NOT_TRIED":15})
        self.assertEqual(r["native_live"],0)
        self.assertFalse(r["denominator_complete"])
        self.assertEqual(r["matrix"],"NOT_RUN")
        self.assertEqual(r["coverage_credit"],"NONE")
        self.assertEqual(r["families"]["rank.internet_graph"]["family_state"],"UNEXPANDED")

    def test_effect_namespaces_keep_overlapping_numerals_independent(self):
        r=coverage.overview(self.roster)["effect_namespaces"]
        self.assertEqual({k:v["static_selectors_total"] for k,v in r.items()},
                         {"kernel":15,"ui-supervisor":30,"scene-stage":29})
        self.assertGreater(r["ui-supervisor"]["selectors"]["20"]["linked_family_refs"],0)
        self.assertEqual(r["scene-stage"]["selectors"]["20"]["linked_family_refs"],0)
        self.assertEqual(r["scene-stage"]["selectors"]["20"]["live"],"NOT_RUN")
        bad=copy.deepcopy(self.roster)
        bad["families"][0]["effect_refs"].append({"namespace":"scene-stage","selector":29})
        with self.assertRaisesRegex(ValueError,"unregistered_effect_reference"):
            coverage.overview(bad)

    def test_matching_pinned_native_is_only_synthetic_and_relabel_does_not_grant_archive_credit(self):
        traces,pins=make_pair(self.roster)
        answer=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(answer)["status"],"SYNTHETIC_BOUND")
        self.assertEqual(option(answer)["reason"],"structural_pair_matches")
        self.assertEqual(answer["counts"]["archive_confirmed_pairs"],0)
        traces["kind"]="recorded"
        replay=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(replay)["status"],"BLOCKED")
        self.assertEqual(option(replay)["reason"],"foreign_declared_settings_profile")
        traces,pins=make_pair(self.roster,kind="recorded")
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["status"],"DECLARED_RECORDED_UNVERIFIED")
        self.assertEqual(option(r)["native_reachability"],"NOT_ATTESTED")
        self.assertEqual(option(r)["effect_coverage"],"NOT_RUN")
        self.assertEqual(r["counts"]["archive_confirmed_pairs"],0)
        self.assertEqual(r["counts"]["unpaired_or_unverified_actions"],15)
        self.assertNotIn("archived_metadata_pairs",r["counts"])
        self.assertEqual((r["live_effects"],r["native_live"]),(0,0))

    def test_declared_or_same_fixture_condition_missing_does_not_count(self):
        traces,pins=make_pair(self.roster)
        self.assertEqual(option(coverage.overview(self.roster,traces))["status"],"NOT_TRIED")
        traces["profiles"][0]["preconditions"].remove("effects-on")
        pins["cases"][0]["condition_tags"].remove("effects-on")
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["reason"],"unknown_or_missing_case_condition")
        traces["profiles"][0]["preconditions"]=["fps30","effects-on","mystery-state"]
        pins["cases"][0]["condition_tags"]=["fps30","effects-on","mystery-state"]
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["reason"],"unknown_or_missing_case_condition")
        self.assertEqual(r["counts"]["archive_confirmed_pairs"],0)

    def test_confirmed_port_noop_is_a_scoped_difference_not_phase_parity(self):
        traces,pins=make_pair(self.roster,kind="recorded",port_noop=True)
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["status"],"DECLARED_RECORDED_UNVERIFIED")
        self.assertEqual(option(r)["reason"],"declared_record_role_difference")
        self.assertEqual(r["families"]["title.config_return"]["covered_native_variants"],0)

    def test_agreeing_foreign_original_image_is_rejected_under_both_labels(self):
        for kind in ("synthetic","recorded"):
            traces,pins=make_pair(self.roster,kind=kind,foreign_original=True)
            wrong=pins["cases"][0]["role_pins"]["original"]["binary_sha256"]
            self.assertEqual(wrong,traces["profiles"][0]["runs"]["original"]["binary_sha256"])
            self.assertNotEqual(wrong,self.roster["corpus"]["native_image_sha256"])
            with self.assertRaisesRegex(ValueError,"foreign_original_image_pin"):
                coverage.overview(self.roster,traces,pins)

    def test_graph_alone_cannot_override_native_image_bound_in_case(self):
        traces,pins=make_pair(self.roster,kind="recorded")
        traces["profiles"][0]["runs"]["original"]["binary_sha256"]=h("foreign graph native")
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["status"],"BLOCKED")
        self.assertEqual(option(r)["reason"],"foreign_build_asset_or_calibration")
        self.assertEqual(r["counts"]["archive_confirmed_pairs"],0)

    def test_wrong_or_missing_role_calibration_not_an_archived_pair(self):
        traces,pins=make_pair(self.roster,kind="recorded")
        traces["profiles"][0]["runs"]["port"]["calibration_sha256"]=h("foreign color setup")
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["status"],"BLOCKED")
        self.assertEqual(option(r)["reason"],"foreign_build_asset_or_calibration")
        traces["profiles"][0]["runs"]["port"]["calibration_sha256"]=None
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["status"],"NOT_RUN")
        self.assertEqual(option(r)["reason"],"calibration_missing")

    def test_unknown_variant_duplicate_binding_and_cross_case_event_alias_rejected(self):
        traces,pins=make_pair(self.roster)
        missing=copy.deepcopy(pins)
        missing["cases"][0]["family_id"]="unknown-route"
        with self.assertRaisesRegex(ValueError,"unknown_seeded_variant"):
            coverage.overview(self.roster,traces,missing)
        same=copy.deepcopy(pins)
        same["cases"].append(copy.deepcopy(same["cases"][0]))
        with self.assertRaisesRegex(ValueError,"duplicate_seeded_variant_binding"):
            coverage.overview(self.roster,traces,same)
        swap=copy.deepcopy(pins)
        swap["cases"].append({**copy.deepcopy(swap["cases"][0]),"family_id":"title.config_open"})
        with self.assertRaisesRegex(ValueError,"duplicate_case_artifact_pin"):
            coverage.overview(self.roster,traces,swap)

    def test_foreign_corpus_and_mismatched_raw_event_pin_boost_nothing(self):
        traces,pins=make_pair(self.roster)
        other=copy.deepcopy(self.roster)
        wrong_pins=copy.deepcopy(pins)
        wrong_pins["census_sha256"]=h("different census")
        with self.assertRaisesRegex(ValueError,"foreign_corpus_pins"):
            coverage.overview(other,traces,wrong_pins)
        other["corpus"]["version"]=2
        with self.assertRaisesRegex(ValueError,"noncanonical_census_roster"):
            coverage.overview(other,traces,pins)
        traces["profiles"][0]["runs"]["original"]["observations"][0]["event_sha256"]=h("not pinned event")
        r=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(r)["reason"],"foreign_or_missing_raw_evidence_identity")
        self.assertEqual(r["counts"]["archive_confirmed_pairs"],0)

    def test_budget_exhaustion_never_fills_other_role_or_family(self):
        traces,pins=make_pair(self.roster,kind="recorded")
        r=coverage.overview(self.roster,traces,pins,max_probes=1)
        self.assertEqual(r["graph_budget_exhausted_profiles"],["option-return-30fps"])
        self.assertEqual(option(r)["status"],"NOT_RUN")
        self.assertEqual(r["families"]["title.config_return"]["family_state"],"INCOMPLETE")
        self.assertEqual(r["counts"]["archive_confirmed_pairs"],0)

    def test_declared_native_destination_not_assumed_from_runtime_other_target(self):
        traces,pins=make_pair(self.roster)
        r=traces["profiles"][0]["runs"]["original"]
        r["sources"]["new-modal"]={"controls":[]}
        r["observations"][0]["destination_id"]="new-modal"
        report=coverage.overview(self.roster,traces,pins)
        self.assertEqual(option(report)["status"],"ADVISORY")
        self.assertEqual(option(report)["reason"],"native_target_or_effect_differs_from_declaration")
        self.assertFalse(report["denominator_complete"])


    def test_fps_preset_requires_exact_integer_not_claimed_label(self):
        for kind in ("synthetic","recorded"):
            for value in (60,False,True,"30",2):
                cases,pins=make_pair(self.roster,kind=kind)
                cases["profiles"][0]["settings"]["fps"]=value
                declare_settings(cases,pins)
                r=coverage.overview(self.roster,cases,pins)
                self.assertEqual(option(r)["status"],"BLOCKED")
                self.assertEqual(option(r)["reason"],"fps_condition_contradicts_settings")
                self.assertEqual(r["native_live"],0)
            cases,pins=make_pair(self.roster,kind=kind)
            del cases["profiles"][0]["settings"]["fps"]
            declare_settings(cases,pins)
            self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                             "fps_condition_unverified")

    def test_normalized_effect_field_and_declared_contract_required(self):
        for value in (False,1,"true","OFF",0):
            cases,pins=make_pair(self.roster)
            cases["profiles"][0]["settings"]["effects_enabled"]=value
            declare_settings(cases,pins)
            self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                             "effects_condition_contradicts_settings")
        cases,pins=make_pair(self.roster)
        del cases["profiles"][0]["settings"]["effects_enabled"]
        self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                         "effects_condition_unverified")
        cases,pins=make_pair(self.roster)
        del pins["cases"][0]["condition_profile"]
        self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                         "condition_contract_missing")
        cases,pins=make_pair(self.roster)
        del cases["profiles"][0]["settings"]["condition_contract"]
        self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                         "condition_contract_missing")
        cases,pins=make_pair(self.roster)
        cases["profiles"][0]["settings"]["effect_mode"]=1
        declare_settings(cases,pins)
        self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                         "invalid_normalized_option_settings")
        cases,pins=make_pair(self.roster)
        pins["cases"][0]["condition_profile"]["settings_sha256"]=h("old settings pin")
        self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                         "foreign_declared_settings_profile")

    def test_native_state_and_fixture_tags_are_not_configuration_evidence(self):
        for variant,tag in (("empty","empty-slots"),("seeded","valid-slot-seeded")):
            cases,pins=make_load_pair(self.roster,variant,[tag])
            cases["profiles"][0]["settings"]["initial-save-slot-count"]=0
            report=coverage.overview(self.roster,cases,pins)
            entry=report["families"]["title.load_open"]["variants"][variant]
            self.assertEqual((entry["status"],entry["reason"]),
                             ("NOT_RUN","unverified_fixture_or_state_condition"))
            self.assertEqual(report["counts"]["native_unverified_actions"],15)
        cases,pins=make_pair(self.roster)
        cases["profiles"][0]["preconditions"].append("clean-profile")
        pins["cases"][0]["condition_tags"].append("clean-profile")
        declare_settings(cases,pins)
        self.assertEqual(option(coverage.overview(self.roster,cases,pins))["reason"],
                         "unverified_fixture_or_state_condition")

    def test_conflicting_and_duplicate_state_labels_rejected_separately(self):
        for tags in (["empty-slots","valid-slot-seeded"],
                     ["side-bypass","side-choice"],["album-page-one","album-page-two"],
                     ["performance-aborted","performance-finished"],["empty-slots","empty-slots"]):
            reason=("duplicate_inventory_identifier" if tags[0]==tags[1]
                    else "mutually_exclusive_case_conditions")
            cases,pins=make_load_pair(self.roster,"empty",tags)
            with self.assertRaisesRegex(ValueError,reason):
                coverage.overview(self.roster,cases,pins)
            # A conflicting graph must fail even without any case pins.
            with self.assertRaisesRegex(ValueError,reason):
                coverage.overview(self.roster,cases)

    def test_coordinated_modified_inventory_has_no_canonical_output(self):
        other=copy.deepcopy(self.roster)
        other["corpus"]["native_image_sha256"]=h("coordinated other binary")
        traces,pins=make_pair(other,kind="recorded")
        with self.assertRaisesRegex(ValueError,"foreign_census_native_image"):
            coverage.overview(other,traces,pins)
        other=copy.deepcopy(self.roster)
        duplicate=copy.deepcopy(next(f for f in other["families"] if f["id"]=="title.config_return"))
        duplicate["id"]="title.config_return_alias"
        other["families"].append(duplicate)
        with self.assertRaisesRegex(ValueError,"noncanonical_census_roster"):
            coverage.overview(other)

    def test_cli_canonical_counts_and_alternate_roster_fail_closed(self):
        out=io.StringIO()
        with patch.object(coverage,"read_json",return_value=self.roster), redirect_stdout(out):
            self.assertEqual(coverage.main(["roster.json"]),0)
        answer=json.loads(out.getvalue())
        self.assertEqual(answer["counts"]["grouped_families"],52)
        self.assertEqual(answer["counts"]["native_unverified_actions"],15)
        self.assertEqual((answer["matrix"],answer["coverage_credit"]),("NOT_RUN","NONE"))

        other=copy.deepcopy(self.roster)
        other["corpus"]["version"]=2
        out=io.StringIO()
        with patch.object(coverage,"read_json",return_value=other), redirect_stdout(out):
            self.assertEqual(coverage.main(["other.json"]),2)
        self.assertEqual(json.loads(out.getvalue()),{
            "verdict":"ENVIRONMENT_BLOCKED","coverage_credit":"NONE","reason":"noncanonical_census_roster"})

    def test_graph_alias_outside_bound_run_cannot_preserve_one_match(self):
        cases,pins=make_pair(self.roster)
        duplicate=copy.deepcopy(cases["profiles"][0])
        duplicate["profile_id"]="different-claimed-fixture"
        cases["profiles"].append(duplicate)
        with self.assertRaisesRegex(ValueError,"duplicate_graph_artifact"):
            coverage.overview(self.roster,cases,pins)
        for role,run in duplicate["runs"].items():
            run["observations"][0]["evidence_sha256"]=h(role+" duplicate profile capture")
        # Copying only the event digest is also not allowed.
        with self.assertRaisesRegex(ValueError,"duplicate_graph_artifact"):
            coverage.overview(self.roster,cases,pins)


    def test_unproven_condition_cannot_turn_native_target_mismatch_into_advisory(self):
        scenarios = (
            ("verified", "ADVISORY", "native_target_or_effect_differs_from_declaration"),
            ("fps60", "BLOCKED", "fps_condition_contradicts_settings"),
            ("fps-missing", "NOT_RUN", "fps_condition_unverified"),
            ("unproved-state", "NOT_RUN", "unverified_fixture_or_state_condition"),
            ("seal-missing", "NOT_RUN", "condition_contract_missing"),
            ("seal-stale", "BLOCKED", "foreign_declared_settings_profile"),
        )
        for kind in ("synthetic", "recorded"):
            for scenario, status, reason in scenarios:
                with self.subTest(kind=kind, scenario=scenario):
                    traces,pins=make_pair(self.roster,kind=kind)
                    p=traces["profiles"][0]
                    source=p["runs"]["original"]
                    source["sources"]["other"]={"controls":[]}
                    source["observations"][0]["destination_id"]="other"
                    if scenario=="fps60":
                        p["settings"]["fps"]=60
                        declare_settings(traces,pins)
                    elif scenario=="fps-missing":
                        del p["settings"]["fps"]
                        declare_settings(traces,pins)
                    elif scenario=="unproved-state":
                        p["preconditions"].append("clean-profile")
                        pins["cases"][0]["condition_tags"].append("clean-profile")
                        declare_settings(traces,pins)
                    elif scenario=="seal-missing":
                        del pins["cases"][0]["condition_profile"]
                    elif scenario=="seal-stale":
                        pins["cases"][0]["condition_profile"]["settings_sha256"]=h("stale")
                    r=coverage.overview(self.roster,traces,pins)
                    self.assertEqual((option(r)["status"],option(r)["reason"]),(status,reason))
                    self.assertEqual((r["native_live"],r["live_effects"],r["counts"]["archive_confirmed_pairs"]),
                                     (0,0,0))
                    self.assertEqual((r["matrix"],r["coverage_credit"]),("NOT_RUN","NONE"))


if __name__ == "__main__":
    unittest.main()
