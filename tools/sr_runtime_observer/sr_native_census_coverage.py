"""Reconcile the static native route inventory with advisory #51 graph records."""
import argparse
from collections import Counter
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import re

import sr_route_discovery as graph

ROSTER = "sr-native-census-roster-v1"
PINS = "sr-native-census-case-pins-v1"
CANONICAL_CENSUS_SHA256 = "d9807e12a5cf76abc2cc480a14dfd40b132a82aba82beab1fddc66dba8d42cbf"
CANONICAL_NATIVE_SHA256 = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
CONDITION_CONTRACT = "sr-census-declared-option-settings-v1"
CONDITION_FIELDS = {"condition_contract", "fps", "effects_enabled"}
CONFIG_TAGS = {"fps30", "effects-on"}
EXCLUSIVE_TAGS = (
    {"side-bypass", "side-choice"},
    {"empty-slots", "valid-slot-seeded"},
    {"album-page-one", "album-page-two"},
    {"performance-aborted", "performance-finished"},
)
MAX_ROSTER_BYTES = 524288
MAX_GRAPH_BYTES = 2000000
MAX_PINS_BYTES = 524288
NAMES = {"kernel", "ui-supervisor", "scene-stage"}
PHASE_KEYS = ("source_id", "control_id", "gesture")
ROLE_KEYS = ("binary_sha256", "source_asset_sha256", "calibration_sha256")
ARTIFACT_KEYS = ("evidence_sha256", "event_sha256")
STATIC = {"declared-local", "declared-conditional", "partial-static",
          "hidden-on-initial-profile", "declared-native-port-gap", "network-blocked"}
ACTION = {"left-release", "press", "complex-input", "startup", "script", "script-and-input",
          "session-handoff", "hidden", "network"}
UNMAPPABLE = {"hidden-on-initial-profile", "network-blocked"}
COMMON_CONTEXT = {"clean-profile", "disposable-save", "locale-ja", "software-window"}
SLUG = re.compile(r"[a-z0-9][a-z0-9_.-]{0,79}\Z")
SHA = re.compile(r"[a-f0-9]{64}\Z")


def need(ok, why):
    if not ok:
        raise ValueError(why)


def exact(x, fields, reason):
    need(type(x) is dict and set(x) == set(fields), reason)
    return x


def canonical(x):
    return json.dumps(x, ensure_ascii=True, sort_keys=True, separators=(",", ":")).encode("ascii")


def digest(body):
    return hashlib.sha256(canonical(body)).hexdigest()


def word(v):
    need(type(v) is str and SLUG.fullmatch(v), "invalid_inventory_identifier")
    return v


def sha(v):
    need(type(v) is str and SHA.fullmatch(v), "invalid_evidence_digest")
    return v


def size(v, lo, hi):
    return type(v) is int and lo <= v <= hi


def words(v, *, max_count, minimum=0):
    need(type(v) is list and minimum <= len(v) <= max_count, "invalid_inventory_list")
    result = tuple(word(x) for x in v)
    need(len(set(result)) == len(result), "duplicate_inventory_identifier")
    return result


def condition_tags(values):
    tags = words(values, max_count=32)
    need(not any(len(group.intersection(tags)) > 1 for group in EXCLUSIVE_TAGS),
         "mutually_exclusive_case_conditions")
    return tags


def declared_settings_digest(profile, kind):
    # An exact declaration for a case pin, not an attestation of collector or
    # pre-state. Bind the kind too; re-labeling synthetic as recorded is not
    # an eligible join even if the same assertion bytes are supplied.
    return digest(dict(schema=CONDITION_CONTRACT, graph_kind=kind,
                       profile_id=profile["profile_id"],
                       fixture_sha256=profile["fixture_sha256"],
                       condition_tags=sorted(condition_tags(profile["preconditions"])),
                       settings=profile["settings"]))


def configuration_status(v, case, profile, kind):
    tags = set(case["condition_tags"])
    settings = profile["settings"]
    if "fps30" in tags:
        if "fps" not in settings:
            return "NOT_RUN", "fps_condition_unverified"
        if type(settings["fps"]) is not int or settings["fps"] != 30:
            return "BLOCKED", "fps_condition_contradicts_settings"
    if "effects-on" in tags:
        # Require a normalized explicit declaration on both sides of the
        # join, not an ambient setting, defaults, or a tag by itself.
        if "effects_enabled" not in settings:
            return "NOT_RUN", "effects_condition_unverified"
        if settings["effects_enabled"] is not True:
            return "BLOCKED", "effects_condition_contradicts_settings"
        seal = case.get("condition_profile")
        if seal is None or "condition_contract" not in settings:
            return "NOT_RUN", "condition_contract_missing"
        if settings["condition_contract"] != CONDITION_CONTRACT or set(settings) != CONDITION_FIELDS:
            return "BLOCKED", "invalid_normalized_option_settings"
        if seal["graph_kind"] != kind or seal["settings_sha256"] != declared_settings_digest(profile, kind):
            return "BLOCKED", "foreign_declared_settings_profile"
    # Case context/state tags are useful labels, not evidence of a save,
    # selection, page, modal owner, actual authorize state or fixture fact.
    if not set(v.conditions) <= CONFIG_TAGS or tags - CONFIG_TAGS:
        return "NOT_RUN", "unverified_fixture_or_state_condition"
    return None


def validate_graph_conditions_and_artifacts(traces):
    # Run only after graph.report has validated the bounded v1 graph shape.
    # A copied digest in an unpaired profile is still an alias; don't let a
    # surviving eligible pair conceal it.
    # The planner projects a subset. Do not let a shadow condition or
    # role annotation disappear when joining the two profile declarations.
    need(set(traces) <= {"version", "kind", "profiles"}, "ambiguous_graph_fields")
    seen, run_ids = set(), []
    for profile in traces["profiles"]:
        need(set(profile) <= {"profile_id", "fixture_sha256", "preconditions", "settings", "runs"},
             "ambiguous_graph_fields")
        condition_tags(profile["preconditions"])
        for run in profile["runs"].values():
            need(set(run) <= {"run_id", "binary_sha256", "source_asset_sha256", "calibration_sha256",
                              "seed", "sources", "observations"}, "ambiguous_graph_fields")
            run_ids.append(run["run_id"])
            for source in run["sources"].values():
                need(set(source) == {"controls"}, "ambiguous_graph_fields")
                for control in source["controls"]:
                    need(set(control) <= {"control_id", "gestures", "origin", "rect"},
                         "ambiguous_graph_fields")
            for row in run["observations"]:
                allowed = ({"destination_id", "same_state_effect", *ARTIFACT_KEYS}
                           if row["status"] == "OBSERVED" else {"reason"})
                need(set(row) <= {"status", *PHASE_KEYS, *allowed}, "ambiguous_graph_fields")
                if row["status"] == "OBSERVED":
                    for key in ARTIFACT_KEYS:
                        value = row.get(key)
                        if value is not None:
                            need(value not in seen, "duplicate_graph_artifact")
                            seen.add(value)
    need(len(run_ids) == len(set(run_ids)), "duplicate_graph_run")


@dataclass(frozen=True)
class Variant:
    family_id: str
    identifier: str
    source: str
    control: str
    gesture: str
    destination: str
    conditions: tuple[str, ...]
    behavior: str

    def action(self):
        return self.source, self.control, self.gesture


@dataclass(frozen=True)
class Family:
    identifier: str
    classification: str
    action_class: str
    declared_sources: tuple[str, ...]
    declared_destinations: tuple[str, ...]
    conditions: tuple[str, ...]
    conditions_open: bool
    effects: tuple[tuple[str, int], ...]
    variants: tuple[Variant, ...]


class Census:
    def __init__(self, data):
        exact(data, ("schema", "corpus", "namespaces", "families"), "invalid_census_header")
        need(data["schema"] == ROSTER, "wrong_corpus_version")
        c = exact(data["corpus"], ("id", "version", "native_image_sha256", "scope",
                                   "primary_binding_inventory", "all_binding_inventory"),
                  "invalid_corpus_identity")
        word(c["id"])
        sha(c["native_image_sha256"])
        need(c["scope"] == "grouped-local-menu-static" and size(c["version"],1,1000)
             and size(c["primary_binding_inventory"],1,1000000)
             and size(c["all_binding_inventory"],c["primary_binding_inventory"],1000000),
             "invalid_corpus_count_or_scope")
        self.corpus, self.content_sha256 = c.copy(), digest(data)
        self.namespaces = {}
        spaces = data["namespaces"]
        need(type(spaces) is list and 1 <= len(spaces) <= len(NAMES), "invalid_effect_namespaces")
        for q in spaces:
            exact(q, ("id","selectors"), "invalid_effect_namespace")
            namespace = word(q["id"])
            need(namespace in NAMES and namespace not in self.namespaces, "foreign_or_duplicate_namespace")
            selectors = q["selectors"]
            need(type(selectors) is list and 1 <= len(selectors) <= 512 and
                 all(size(i,0,4096) for i in selectors) and len(set(selectors))==len(selectors),
                 "duplicate_or_invalid_namespaced_effect")
            self.namespaces[namespace] = tuple(sorted(selectors))
        self.families, self.variants = {}, {}
        families = data["families"]
        need(type(families) is list and 1 <= len(families) <= 256, "invalid_family_count")
        for row in families:
            family = self.read_family(row)
            need(family.identifier not in self.families, "duplicate_route_family")
            self.families[family.identifier] = family
            for v in family.variants:
                self.variants[family.identifier,v.identifier] = v
        # A different locally provided roster is not a new canonical v1
        # census. Never give it official counts, or let it re-pin the PE.
        need(self.corpus["native_image_sha256"] == CANONICAL_NATIVE_SHA256,
             "foreign_census_native_image")
        need(self.content_sha256 == CANONICAL_CENSUS_SHA256, "noncanonical_census_roster")

    def read_family(self, row):
        exact(row, ("id","classification","action_class","declared_sources","declared_destinations",
                    "conditions","conditions_open","effect_refs","variants"), "invalid_family_fields")
        name = word(row["id"])
        sr = words(row["declared_sources"],max_count=16,minimum=1)
        dst = words(row["declared_destinations"],max_count=16)
        tags = words(row["conditions"],max_count=64)
        kind, action = word(row["classification"]), word(row["action_class"])
        need(kind in STATIC and action in ACTION and type(row["conditions_open"]) is bool,
             "invalid_family_class")
        refs = row["effect_refs"]
        need(type(refs) is list and len(refs)<=128, "invalid_family_effect_references")
        rs = []
        for x in refs:
            exact(x, ("namespace","selector"), "effect_requires_namespace")
            namespace = word(x["namespace"])
            need(size(x["selector"],0,4096) and x["selector"] in self.namespaces.get(namespace,()),
                 "unregistered_effect_reference")
            rs.append((namespace,x["selector"]))
        need(len(set(rs))==len(rs),"duplicate_effect_reference")
        vs = row["variants"]
        need(type(vs) is list and len(vs)<=128 and (kind not in UNMAPPABLE or not vs),
             "blocked_family_cannot_seed_action")
        cases, ids = [], set()
        for item in vs:
            exact(item, ("id","source_id","control_id","gesture","destination_id","conditions","behavior"),
                  "invalid_variant_fields")
            vid = word(item["id"])
            gesture = word(item["gesture"])
            condition = words(item["conditions"],max_count=24)
            behavior = word(item["behavior"])
            v = Variant(name,vid,word(item["source_id"]),word(item["control_id"]),gesture,
                        word(item["destination_id"]),condition,behavior)
            need(vid not in ids and gesture in graph.GESTURES and set(condition)<=set(tags) and
                 behavior in ("transition","same-state-effect") and
                 ((behavior=="transition")==(v.source!=v.destination)),
                 "invalid_or_duplicate_seeded_variant")
            ids.add(vid)
            cases.append(v)
        # More than one fixture may share an action. Within a family an exact
        # duplicate declaration carries no extra denominator.
        keys = {(*v.action(),v.destination,tuple(sorted(v.conditions))) for v in cases}
        need(len(keys)==len(cases),"aliased_seeded_variants")
        return Family(name,kind,action,sr,dst,tags,row["conditions_open"],tuple(rs),tuple(cases))


def case_pins(census, raw):
    if raw is None:
        return {}
    exact(raw, ("schema","census_sha256","cases"), "invalid_pin_header")
    need(raw["schema"]==PINS and sha(raw["census_sha256"])==census.content_sha256,
         "foreign_corpus_pins")
    table = raw["cases"]
    need(type(table) is list and len(table)<=256,"too_many_case_pins")
    out, artifacts = {},set()
    for case in table:
        required = ("family_id","variant_id","profile_id","fixture_sha256","condition_tags","role_pins")
        need(type(case) is dict, "invalid_case_pin_fields")
        exact(case, (*required, "condition_profile") if "condition_profile" in case else required,
              "invalid_case_pin_fields")
        key = word(case["family_id"]),word(case["variant_id"])
        need(key in census.variants, "unknown_seeded_variant")
        need(key not in out,"duplicate_seeded_variant_binding")
        word(case["profile_id"])
        sha(case["fixture_sha256"])
        condition_tags(case["condition_tags"])
        if "condition_profile" in case:
            spec = exact(case["condition_profile"], ("schema","graph_kind","settings_sha256"),
                         "invalid_condition_profile_fields")
            need(spec["schema"] == CONDITION_CONTRACT and spec["graph_kind"] in ("synthetic","recorded"),
                 "invalid_condition_profile_contract")
            sha(spec["settings_sha256"])
        roles = exact(case["role_pins"],graph.ROLES,"both_role_reference_pins_required")
        for role in graph.ROLES:
            role_pin = exact(roles[role],(*ROLE_KEYS,*ARTIFACT_KEYS),"invalid_role_pin_fields")
            for key_name in ROLE_KEYS:
                sha(role_pin[key_name])
            for key_name in ARTIFACT_KEYS:
                fingerprint = sha(role_pin[key_name])
                need(fingerprint not in artifacts,"duplicate_case_artifact_pin")
                artifacts.add(fingerprint)
        # v1 graph reports one legacy binary SHA per role. For original it
        # must represent the pinned native image, not a candidate build or
        # an unrelated build-manifest hash. A future separate image field
        # needs a versioned binding rather than weakening this check.
        need(roles["original"]["binary_sha256"] == census.corpus["native_image_sha256"],
             "foreign_original_image_pin")
        need(roles["original"]["binary_sha256"] != roles["port"]["binary_sha256"],
             "same_role_build_pin")
        out[key]=case
    return out


def match_variant(v, family, case, observed, kind):
    if case is None:
        return "NOT_TRIED", "no_bound_role_pair"
    tags = set(case["condition_tags"])
    if not set(v.conditions) <= tags or tags - (set(family.conditions) | COMMON_CONTEXT):
        return "NOT_RUN", "unknown_or_missing_case_condition"
    if observed is None:
        return "NOT_RUN", "graph_capture_missing"
    p = observed.get(case["profile_id"])
    if p is None:
        return "NOT_RUN", "bound_profile_not_replayed"
    if case["fixture_sha256"] != p["fixture_sha256"] or tags != set(p["preconditions"]):
        return "BLOCKED", "foreign_fixture_or_conditions"
    for role in graph.ROLES:
        run = p["roles"][role]
        if run["blocked"]:
            return "NOT_RUN", run["blocked"]
        if any(case["role_pins"][role][name] != run["run"].get(name) for name in ROLE_KEYS):
            return "BLOCKED", "foreign_build_asset_or_calibration"
    found = [row for row in p["edges"] if tuple(row[k] for k in PHASE_KEYS)==v.action()]
    if len(found)!=1:
        return "NOT_RUN", "action_not_reached_or_budget" if p["budget"]["exhausted"] else "action_not_reached"
    e=found[0]
    if any(e["outcomes"][role]["status"]!="OBSERVED" for role in graph.ROLES):
        return "NOT_RUN", "required_role_action_not_observed"
    for role in graph.ROLES:
        if any(case["role_pins"][role][name] != e["outcomes"][role].get(name) for name in ARTIFACT_KEYS):
            return "BLOCKED", "foreign_or_missing_raw_evidence_identity"
    conditions = configuration_status(v, case, p, kind)
    if conditions is not None:
        return conditions
    source=e["outcomes"]["original"]
    port=e["outcomes"]["port"]
    if source["destination_id"]!=v.destination or (
            v.behavior=="same-state-effect" and source.get("effect") is not True):
        return "ADVISORY", "native_target_or_effect_differs_from_declaration"
    differs = e["classification"]!="MATCHED_STRUCTURE" or port["destination_id"]!=v.destination or (
        v.behavior=="same-state-effect" and port.get("effect") is not True)
    if kind == "synthetic":
        return "SYNTHETIC_BOUND", ("synthetic_role_difference" if differs else "structural_pair_matches")
    # Caller-provided labels and matching declarations do not authenticate
    # any archived acquisition. Keep the kind as a claim, never as credit.
    return ("DECLARED_RECORDED_UNVERIFIED",
            "declared_record_role_difference" if differs else "declared_record_structure_matches")


def overview(data, traces=None, bindings=None, max_probes=256):
    census = Census(data)
    pins = case_pins(census,bindings)
    g = graph.report(traces,max_probes=max_probes) if traces is not None else None
    if traces is not None:
        validate_graph_conditions_and_artifacts(traces)
    profiles = {p["profile_id"]:p for p in g["profiles"]} if g else None
    families, stats, links = {},Counter(),Counter()
    synthetic = Counter()
    for identifier, entry in sorted(census.families.items()):
        attempts={}
        for v in entry.variants:
            status, why = match_variant(v,entry,pins.get((identifier,v.identifier)),profiles,g["kind"] if g else None)
            stats[status]+=1
            if status == "SYNTHETIC_BOUND":
                synthetic[why] += 1
            attempts[v.identifier]=dict(status=status,reason=why,conditions=list(v.conditions),
                                        effect_coverage="NOT_RUN",native_reachability="NOT_ATTESTED")
        for key in entry.effects:
            links[key]+=1
        families[identifier]=dict(classification=entry.classification,action_class=entry.action_class,
                                  declared_sources=entry.declared_sources,
                                  declared_destinations=entry.declared_destinations,
                                  known_condition_tags=list(entry.conditions),
                                  conditions_open=entry.conditions_open,
                                  seeded_variant_count=len(entry.variants),variants=attempts,
                                  effect_refs=[dict(namespace=k,selector=i) for k,i in entry.effects],
                                  family_state="INCOMPLETE" if entry.variants else "UNEXPANDED",
                                  covered_native_variants=0,live_reachability="NOT_RUN")
    namespaces={}
    for ns,numbers in sorted(census.namespaces.items()):
        namespaces[ns]=dict(static_selectors_total=len(numbers),
                            linked_static_selectors=sum((ns,n) in links for n in numbers),
                            selectors={str(n):dict(linked_family_refs=links[ns,n],live="NOT_RUN")
                                       for n in numbers},tested_native=0)
    conditional = [e for e in census.families.values() if e.conditions]
    return dict(schema="sr-native-census-reconciled-v1",corpus=census.corpus,census_sha256=census.content_sha256,
                verdict="CENSUS_ONLY",provenance="UNATTESTED",coverage_credit="NONE",
                matrix="NOT_RUN", native_live=0, live_effects=0, denominator_complete=False,
                # Orthogonal axes over the same seeded variants. No v1 input
                # authenticates acquisition, including a "recorded" graph.
                evidence_ledger=dict(
                    static=dict(families=len(families), seeded_variants=len(census.variants)),
                    condition_bound_declarations=sum(stats[s] for s in
                        ("SYNTHETIC_BOUND", "DECLARED_RECORDED_UNVERIFIED", "ADVISORY")),
                    synthetic_structure=dict(matched=synthetic["structural_pair_matches"],
                                             different=synthetic["synthetic_role_difference"]),
                    recorded_unverified=stats["DECLARED_RECORDED_UNVERIFIED"],
                    native=dict(observed=0, compared=0, matched=0, different=0,
                                not_run=len(census.variants))),
                counts=dict(grouped_families=len(families),
                            family_classes=dict(Counter(x.classification for x in census.families.values())),
                            unexpanded_families=sum(not x.variants for x in census.families.values()),
                            families_with_known_condition_tags=len(conditional),
                            unresolved_family_condition_sets=sum(x.conditions_open for x in census.families.values()),
                            declared_family_condition_slots=sum(len(x.conditions) for x in conditional),
                            seeded_action_variants=len(census.variants),case_outcomes=dict(stats),
                            unpaired_or_unverified_actions=sum(stats[x] for x in
                                ("NOT_TRIED","NOT_RUN","BLOCKED","ADVISORY",
                                 "DECLARED_RECORDED_UNVERIFIED")),
                            native_unverified_actions=len(census.variants),
                            archive_confirmed_pairs=0,
                            static_inspection_only=True),
                graph_kind=g["kind"] if g else None,
                graph_budget_exhausted_profiles=sorted(p["profile_id"] for p in g["profiles"]
                                                       if p["budget"]["exhausted"]) if g else [],
                effect_namespaces=namespaces,families=families)


def read_json(path, cap):
    need(path.is_file() and not path.is_symlink(), "invalid_input_file")
    with path.open("rb") as f:
        raw=f.read(cap+1)
    need(0<len(raw)<=cap,"census_input_size")
    return json.loads(raw,object_pairs_hook=graph.unique_object)


def main(argv=None):
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("roster",type=Path)
    p.add_argument("--graph",type=Path)
    p.add_argument("--pins",type=Path)
    p.add_argument("--max-probes",type=int,default=256)
    a=p.parse_args(argv)
    try:
        report=overview(read_json(a.roster,MAX_ROSTER_BYTES),
                        read_json(a.graph,MAX_GRAPH_BYTES) if a.graph else None,
                        read_json(a.pins,MAX_PINS_BYTES) if a.pins else None,a.max_probes)
    except (OSError,ValueError,TypeError,KeyError,RecursionError) as exc:
        reason=str(exc)
        print(json.dumps(dict(verdict="ENVIRONMENT_BLOCKED",coverage_credit="NONE",
                              reason=reason if SLUG.fullmatch(reason) else "invalid_reconciler_input")))
        return 2
    print(json.dumps(report,sort_keys=True))
    return 0


if __name__=="__main__":
    raise SystemExit(main())
