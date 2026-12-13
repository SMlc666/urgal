#!/usr/bin/env python3
"""Advisory two-role sampled visual transition comparator; not a matrix gate."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import stat

from PIL import Image, ImageChops

KEYS = ("profile_id", "source_id", "control_id", "gesture", "destination_id")
MAX_PNG = 2_000_000
LIMIT = 240
HEX = re.compile(r"[a-f0-9]+")
SLUG = re.compile(r"[a-zA-Z0-9_.:-]{1,80}")


def need(ok, why):
    if not ok:
        raise ValueError(why)


def slug(val):
    return type(val) is str and SLUG.fullmatch(val) is not None


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def hexid(val, lengths):
    return type(val) is str and len(val) in lengths and HEX.fullmatch(val) is not None


def milliseconds(v):
    return type(v) in (int, float) and -10000 <= v <= 10000


def unique(pairs):
    d = {}
    for k, v in pairs:
        need(k not in d, "duplicate_json_key")
        d[k] = v
    return d


def loads(raw):
    return json.loads(raw, object_pairs_hook=unique)


def integer(v, lo, hi):
    return type(v) is int and lo <= v <= hi


class Profile:
    """Independent route contract: small declared ROIs and RGB coverage predicates."""
    def __init__(self, doc):
        required = {
            "kind", "identity", "evidence", "builds", "size", "gap_ms", "regions",
            "phase_regions", "interior_required", "source", "destination", "transients",
        }
        need(type(doc) is dict and required <= set(doc) <= required | {"mode", "spatial", "order", "binding", "sample_schedule_ms"}
             and doc["kind"] == "sr-transition-profile-v1", "invalid_profile")
        self.identity = doc["identity"]
        need(type(self.identity) is dict and set(self.identity) == set(KEYS)
             and all(map(slug, self.identity.values())), "invalid_identity")
        self.evidence = doc["evidence"]
        need(self.evidence in ("synthetic", "sampled-window"), "invalid_evidence_kind")
        self.builds = doc["builds"]
        need(type(self.builds) is dict and set(self.builds) == {"original", "port"}
             and all(hexid(v, (40, 64)) for v in self.builds.values())
             and self.builds["original"] != self.builds["port"], "missing_independent_role_build")
        self.size = doc["size"]
        need(type(self.size) is list and len(self.size) == 2
             and all(integer(v, 1, 1920) for v in self.size)
             and self.size[0] * self.size[1] <= 1_000_000, "invalid_frame_geometry")
        self.size = tuple(self.size)
        self.gap = doc["gap_ms"]
        need(integer(self.gap, 5, 150), "invalid_gap_budget")
        self.regions = doc["regions"]
        need(type(self.regions) is dict and 1 <= len(self.regions) <= 20, "invalid_regions")
        for key, q in self.regions.items():
            need(slug(key) and type(q) is list and len(q) == 4
                 and all(type(v) is int for v in q)
                 and 0 <= q[0] < q[2] <= self.size[0]
                 and 0 <= q[1] < q[3] <= self.size[1], "invalid_roi")
        self.phase = doc["phase_regions"]
        need(type(self.phase) is list and 1 <= len(self.phase) <= len(self.regions)
             and all(type(k) is str and k in self.regions for k in self.phase)
             and len(set(self.phase)) == len(self.phase), "invalid_phase_roi")
        self.source = self.rules(doc["source"])
        self.destination = self.rules(doc["destination"])
        checks = doc["transients"]
        need(type(checks) is dict and len(checks) <= 12
             and all(map(slug, checks)), "invalid_transient_checks")
        self.checks = {name: self.rules(rules) for name, rules in checks.items()}
        self.mode = doc.get("mode", "transition")
        need(self.mode in ("transition", "excursion"), "invalid_phase_mode")
        if self.mode == "excursion":
            need(self.identity["source_id"] == self.identity["destination_id"]
                 and self.source == self.destination and doc["interior_required"] is True
                 and "excursion" not in self.checks, "excursion_requires_shared_baseline")
            self.checks = {"excursion": [], **self.checks}
        self.spatial = self.spatial_rules(doc.get("spatial", {}))
        self.order = doc.get("order", [])
        need(type(self.order) is list and len(self.order) <= 12
             and all(type(q) is list and len(q) == 2 and all(type(k) is str and k in self.checks for k in q)
                     and q[0] != q[1] for q in self.order), "invalid_feature_order")
        need(len({tuple(q) for q in self.order}) == len(self.order), "duplicate_feature_order")
        rule_sets = [self.source, self.destination, *self.checks.values()]
        self.reviewed = sorted(set(self.phase) | {r[0] for rules in rule_sets for r in rules}
                               | {r["roi"] for r in self.spatial.values()})
        self.binding = doc.get("binding")
        if self.binding is not None:
            need(type(self.binding) is dict and set(self.binding) == {"fixture_sha256", "source_assets"}
                 and hexid(self.binding["fixture_sha256"], (64,))
                 and type(self.binding["source_assets"]) is dict
                 and set(self.binding["source_assets"]) == {"original", "port"}
                 and all(hexid(v, (64,)) for v in self.binding["source_assets"].values()),
                 "invalid_route_binding")
        self.schedule = self.sampling_schedule(doc["sample_schedule_ms"]) if "sample_schedule_ms" in doc else None
        self.requires_interior = doc["interior_required"]
        need(type(self.requires_interior) is bool and (self.requires_interior or not self.checks),
             "invalid_interior_contract")

    def sampling_schedule(self, doc):
        # A predetermined plan for generated test inputs, not live attestation.
        need(self.evidence == "synthetic" and type(doc) is dict
             and set(doc) == {"original", "port"}, "invalid_synthetic_sample_schedule")
        result = {}
        for role, intervals in doc.items():
            need(type(intervals) is list and 4 <= len(intervals) <= LIMIT, "invalid_synthetic_sample_schedule")
            previous = -10001
            for interval in intervals:
                need(type(interval) is list and len(interval) == 2 and all(map(milliseconds, interval)),
                     "invalid_synthetic_sample_schedule")
                start, stop = interval
                need(previous <= start < stop and stop - start <= self.gap, "invalid_synthetic_sample_schedule")
                previous = stop
            result[role] = {tuple(i) for i in intervals}
        return result

    def rules(self, items):
        need(type(items) is list and 1 <= len(items) <= 8, "invalid_roi_rules")
        result = []
        for rule in items:
            need(type(rule) is list and len(rule) == 5, "invalid_roi_atom")
            roi, rgb, tol, minimum, maximum = rule
            need(type(roi) is str and roi in self.regions
                 and type(rgb) is list and len(rgb) == 3 and all(integer(v, 0, 255) for v in rgb)
                 and integer(tol, 0, 32) and integer(minimum, 0, 1000)
                 and integer(maximum, minimum, 1000), "invalid_roi_threshold")
            result.append((roi, tuple(rgb), tol, minimum, maximum))
        return result

    def spatial_rules(self, doc):
        need(type(doc) is dict and set(doc) <= self.checks.keys(), "invalid_spatial_checks")
        fields = {"roi", "colors", "tolerance", "tiles", "min_per_color_permille",
                  "min_neighbor_changes_permille"}
        for key, rule in doc.items():
            need(key != "excursion" and type(rule) is dict and set(rule) == fields
                 and type(rule["roi"]) is str and rule["roi"] in self.regions,
                 "invalid_spatial_check")
            colors, tolerance, tiles = (rule[k] for k in ("colors", "tolerance", "tiles"))
            need(type(colors) is list and len(colors) == 2
                 and all(type(c) is list and len(c) == 3 and all(integer(v, 0, 255) for v in c) for c in colors)
                 and integer(tolerance, 0, 32) and max(abs(a - b) for a, b in zip(*colors)) > 2 * tolerance
                 and type(tiles) is list and len(tiles) == 2 and all(integer(v, 1, 8) for v in tiles)
                 and tiles != [1, 1] and integer(rule["min_per_color_permille"], 1, 500)
                 and integer(rule["min_neighbor_changes_permille"], 1, 1000),
                 "invalid_spatial_threshold")
            x0, y0, x1, y1 = self.regions[rule["roi"]]
            need(x1 - x0 >= 2 * tiles[0] and y1 - y0 >= 2 * tiles[1], "undersized_spatial_region")
        return doc

    @staticmethod
    def distributed(part, rule):
        # Local occupancy at a coarser scale and directly adjoining opposing
        # colors at a finer scale. Unclassified colors are not opposing pairs.
        w, h = part.size
        tol = rule["tolerance"]
        masks = []
        for rgb in rule["colors"]:
            r, g, b = ImageChops.difference(part, Image.new("RGB", part.size, tuple(rgb))).split()
            masks.append(ImageChops.lighter(ImageChops.lighter(r, g), b).point(
                [255 if i <= tol else 0 for i in range(256)]))
        cols, rows = rule["tiles"]
        for y in range(rows):
            for x in range(cols):
                box = x * w // cols, y * h // rows, (x + 1) * w // cols, (y + 1) * h // rows
                area = (box[2] - box[0]) * (box[3] - box[1])
                if any(1000 * m.crop(box).histogram()[255] < rule["min_per_color_permille"] * area
                       for m in masks):
                    return False
        changes = 0
        for a, b in (masks, masks[::-1]):
            for left, right in [((0, 0, w - 1, h), (1, 0, w, h)),
                                ((0, 0, w, h - 1), (0, 1, w, h))]:
                changes += ImageChops.multiply(a.crop(left), b.crop(right)).histogram()[255]
        return changes * 1000 >= rule["min_neighbor_changes_permille"] * (2 * w * h - w - h)

    def inspect(self, image):
        parts = {k: image.crop(box) for k, box in self.regions.items()}
        counts = {}

        def matches(rules):
            for k, rgb, tol, lower, upper in rules:
                key = k, rgb, tol
                part = parts[k]
                area = part.width * part.height
                if key not in counts:
                    r, g, b = ImageChops.difference(part, Image.new("RGB", part.size, rgb)).split()
                    histogram = ImageChops.lighter(ImageChops.lighter(r, g), b).histogram()
                    counts[key] = 1000 * sum(histogram[:tol + 1])
                if not lower * area <= counts[key] <= upper * area:
                    return False
            return True

        src, dst = matches(self.source), matches(self.destination)
        need(self.mode == "excursion" or not (src and dst), "overlapping_endpoints")
        status = "SOURCE" if src else "DESTINATION" if dst else "INTERIOR"
        token = digest(b"".join(parts[k].tobytes() for k in self.phase))
        signature = digest(b"".join(parts[k].tobytes() for k in self.reviewed))
        hits = frozenset(k for k, r in self.checks.items() if matches(r) and
                         (k not in self.spatial or self.distributed(parts[self.spatial[k]["roi"]], self.spatial[k])))
        return status, token, signature, hits


class Shot:
    def __init__(self, start, stop, image, profile):
        self.start, self.stop = start, stop
        self.phase, self.visual, self.signature, self.hits = profile.inspect(image)


def parse_run(doc, profile, role):
    required = {"kind", "role", "identity", "build", "evidence", "run_id", "producer",
                "gesture_observed", "command_bracket_ms", "frames"}
    if profile.binding is not None:
        required.update(("source_asset_sha256", "event_sha256"))
    need(type(doc) is dict and set(doc) == required and doc["kind"] == "sr-transition-run-v1" and doc["role"] == role
         and doc["identity"] == profile.identity and doc["build"] == profile.builds[role]
         and doc["evidence"] == profile.evidence and hexid(doc["run_id"], (32,))
         and slug(doc["producer"]) and doc["gesture_observed"] is True, "unverified_run_identity")
    declared_producer = "synthetic-fixture" if profile.evidence == "synthetic" else "unattested-window-replay"
    need(doc["producer"] == declared_producer, "producer_evidence_mismatch")
    if profile.binding is not None:
        need(doc["source_asset_sha256"] == profile.binding["source_assets"][role], "source_asset_mismatch")
    bracket = doc["command_bracket_ms"]
    need(type(bracket) is list and len(bracket) == 2 and all(map(milliseconds, bracket))
         and bracket[0] == 0 and 0 < bracket[1] <= profile.gap, "invalid_command_bracket")
    frames = doc["frames"]
    need(type(frames) is list and 4 <= len(frames) <= LIMIT, "invalid_capture_count")
    previous, files = -10001, set()
    for row in frames:
        need(type(row) is dict and set(row) == {"file", "start_ms", "stop_ms", "sha256"},
             "invalid_frame_record")
        name, start, stop = row["file"], row["start_ms"], row["stop_ms"]
        need(type(name) is str and re.fullmatch(r"[A-Za-z0-9_-]{1,80}\.png", name)
             and name not in files and hexid(row["sha256"], (64,)), "invalid_or_reused_frame_path")
        need(milliseconds(start) and milliseconds(stop) and previous <= start < stop
             and stop - start <= profile.gap
             and (stop <= 0 or start >= bracket[1]), "invalid_frame_interval")
        files.add(name)
        previous = stop
    return bracket[1], frames


def decode(raw, sha, size):
    need(0 < len(raw) <= MAX_PNG and digest(raw) == sha, "frame_digest_or_size_mismatch")
    with Image.open(io.BytesIO(raw)) as image:
        need(image.format == "PNG" and image.mode in ("RGB", "RGBA") and image.size == size
             and not getattr(image, "is_animated", False), "invalid_capture_image")
        if image.mode == "RGBA":
            need(image.getextrema()[3] == (255, 255), "capture_not_opaque")
        return image.convert("RGB")


def run(doc, profile, role, reader):
    release_end, frames = parse_run(doc, profile, role)
    shots = [Shot(r["start_ms"], r["stop_ms"],
                  decode(reader(r["file"]), r["sha256"], profile.size), profile) for r in frames]
    previous = [s for s in shots if s.stop <= 0]
    after = [s for s in shots if s.start >= release_end]
    need(len(previous) >= 2 and all(s.phase == "SOURCE" for s in previous[-2:]),
         "source_not_observed")
    floor = "SOURCE" if profile.mode == "excursion" else "DESTINATION"
    need(len(after) >= 2 and all(s.phase == floor for s in after[-2:]), "destination_not_observed")
    if profile.mode == "excursion":
        deviations = [i for i, s in enumerate(after) if s.phase == "INTERIOR"]
        if deviations:
            first, last = deviations[0], deviations[-1]
            need(deviations == list(range(first, last + 1)), "phase_order_unresolved")
            need(all(s.visual not in {p.visual for p in (*previous[-2:], *after[-2:])}
                     for s in after[first:last + 1]), "excursion_not_witnessed_in_phase_roi")
            first = last + 1
        else:
            first = len(after) - 2
    else:
        levels = {"SOURCE": 0, "INTERIOR": 1, "DESTINATION": 2}
        ranks = [levels[s.phase] for s in after]
        need(ranks == sorted(ranks), "phase_order_unresolved")
        first = next(i for i, s in enumerate(after) if s.phase == "DESTINATION")
    # A stable return proves a completed excursion only if we saw a deviation.
    # If no deviation was observed, keep the whole sampled exposure window.
    relevant = [previous[-2], previous[-1], *after[:first + 2]]
    possible_hole = max(y.stop - x.start for x, y in zip(relevant, relevant[1:]))
    need(possible_hole <= profile.gap, "insufficient_capture_cadence")
    interior = [s for s in after if s.phase == "INTERIOR"]
    if profile.mode == "transition" and profile.requires_interior:
        need(len({s.visual for s in interior}) >= 2, "insufficient_interior_evidence")
    coverage = {"status": "UNDECLARED", "observed": len(shots)}
    if profile.schedule is not None:
        expected = profile.schedule[role]
        actual = {(s.start, s.stop) for s in shots}
        missing, unexpected = sorted(expected - actual), sorted(actual - expected)
        coverage = {"status": "INCOMPLETE" if missing or unexpected else "COMPLETE",
                    "expected": len(expected), "observed": len(actual),
                    "missing_intervals_ms": missing, "unexpected_intervals_ms": unexpected}
    return {"run_id": doc["run_id"], "interior": interior, "possible_hole_ms": possible_hole,
            "sampling_schedule": coverage,
            "samples": relevant, "interior_samples": len(interior),
            "observed_until_ms": relevant[-1].stop,
            "destination_start_interval_ms": [relevant[-3].start, after[first].stop]}


def feature_spans(info, name):
    """Bounds from neighboring samples, not receipt/scanout timestamps."""
    shots = info["samples"]
    intervals = []
    i = 1 # The first two pre-command samples are verified baselines.
    while i < len(shots) - 1:
        if shots[i].phase != "INTERIOR" or name not in shots[i].hits:
            i += 1
            continue
        start = i
        while i + 1 < len(shots) - 1 and shots[i + 1].phase == "INTERIOR" and name in shots[i + 1].hits:
            i += 1
        # Positive captures can straddle a dropped/unknown presentation.
        # Keep the uncertainty local to this candidate run of the feature.
        local_hole = max((b.stop - a.start for a, b in zip(
            shots[start:i], shots[start + 1:i + 1])), default=0)
        intervals.append((max(0, shots[i].start - shots[start].stop),
                          shots[i + 1].stop - shots[start - 1].start,
                          (shots[start - 1].start, shots[start].stop),
                          local_hole))
        i += 1
    return intervals


def check_span(name, native, port, excursion):
    reference, candidate = feature_spans(native, name), feature_spans(port, name)
    reference_sample_span = max((lo for lo, _, _, _ in reference), default=0)
    candidate_sample_span = max((lo for lo, _, _, _ in candidate), default=0)
    ref_support = [(i, q) for i, q in enumerate(reference) if 0 < q[3] < q[0]]
    ref_choice = max(ref_support, key=lambda item: item[1][0], default=None)
    span = ref_choice[1][0] if ref_choice else 0
    port_support = [(i, q) for i, q in enumerate(candidate) if span and q[0] >= span and 0 < q[3] < span]
    port_choice = max(port_support, key=lambda item: item[1][0], default=None)
    low = port_choice[1][0] if port_choice else 0
    high = max([port["possible_hole_ms"], *(hi for _, hi, _, _ in candidate)])
    onset = "UNOBSERVED" if not reference or not candidate else "UNRESOLVED_EPISODE"
    supported_episodes = None
    supported_onset = "UNRESOLVED_EPISODE"
    if ref_choice and port_choice:
        ai, (_, _, (a0, a1), _) = ref_choice
        bi, (_, _, (b0, b1), _) = port_choice
        supported_episodes = {"original": ai + 1, "port": bi + 1}
        supported_onset = ("PORT_LATER" if a1 < b0 else "PORT_EARLIER" if b1 < a0 else "OVERLAPPING_BOUNDS")
        # Do not use an earlier sparse episode to date a later supported one.
        if ai == bi == 0:
            onset = supported_onset
    describe = {"presence": "OBSERVED_IN_BOTH" if reference and candidate else
                "ORIGINAL_ONLY_SAMPLE" if reference else "NOT_BOUND",
                "span_kind": "POSITIVE_SAMPLE_BRACKET",
                "original_min_span_ms": span, "port_min_span_ms": low,
                "original_positive_bracket_ms": reference_sample_span,
                "port_positive_bracket_ms": candidate_sample_span,
                "port_max_sampled_or_hidden_span_ms": high,
                "first_sampled_onset": onset, "supporting_sampled_episodes": supported_episodes,
                "supporting_sampled_onset": supported_onset,
                "onset_time_basis": "RELATIVE_TO_COMMAND_BRACKET_START",
                "continuity_credit": "NONE", "timing_credit": "NONE"}
    if reference_sample_span <= 0:
        return dict(describe, status="ENVIRONMENT_BLOCKED", reason="original_feature_not_bound")
    if span <= 0:
        reason = ("too_sparse_for_original_feature" if not candidate and high >= reference_sample_span
                  else "original_feature_capture_gap")
        return dict(describe, status="ENVIRONMENT_BLOCKED", reason=reason)
    if port_choice:
        return dict(describe, status="OBSERVED_IN_BOTH")
    if excursion and port["observed_until_ms"] < native["observed_until_ms"]:
        return dict(describe, status="ENVIRONMENT_BLOCKED", reason="port_excursion_exposure_too_short")
    if high < span:
        reason = "original_feature_not_sampled_on_port" if not candidate else "port_feature_only_flashed"
        return dict(describe, status="FAIL", reason=reason)
    if candidate_sample_span >= span:
        return dict(describe, status="ENVIRONMENT_BLOCKED", reason="port_feature_capture_gap")
    reason = "too_sparse_for_original_feature" if not candidate else "presence_only_span_unresolved"
    return dict(describe, status="ENVIRONMENT_BLOCKED", reason=reason)


def onset_order(info, first, second):
    a, b = feature_spans(info, first), feature_spans(info, second)
    if not a or not b or any(not 0 < spans[0][3] < spans[0][0] for spans in (a, b)):
        return "UNRESOLVED"
    (a0, a1), (b0, b1) = a[0][2], b[0][2]
    return "FORWARD" if a1 < b0 else "REVERSED" if b1 < a0 else "UNRESOLVED"


def result(status, **data):
    # V1 does not attest live capture; never trust a self-declared label for credits.
    return dict(status=status, verdict_basis="SAMPLED_EVIDENCE_ONLY", matrix="NOT_RUN",
                coverage_credit="NONE", continuity_credit="NONE", timing_credit="NONE",
                provenance="UNATTESTED", **data)


def bind_route(profile, documents, bundle):
    """Bind reviewed metadata and raw manifests; does not authenticate a producer."""
    from sr_route_discovery import MAX_OBSERVATIONS, report
    capture, manifests = bundle
    graph = report(capture, max_probes=MAX_OBSERVATIONS)
    need(graph["kind"] == ("synthetic" if profile.evidence == "synthetic" else "recorded"),
         "route_evidence_schema_mismatch")
    rows = [p for p in graph["profiles"] if p["profile_id"] == profile.identity["profile_id"]]
    need(len(rows) == 1 and rows[0]["fixture_sha256"] == profile.binding["fixture_sha256"],
         "route_fixture_mismatch")
    selected = rows[0]
    edges = [edge for edge in selected["edges"]
             if all(edge[k] == profile.identity[k] for k in KEYS if k != "destination_id")]
    need(len(edges) == 1, "route_outcome_not_paired")
    edge = edges[0]
    outcomes = edge["outcomes"]
    # Only an explicit observed same-state no-op can qualify a native-only
    # excursion for sampling. A missing observation never enters this branch.
    port_noop = (profile.mode == "excursion"
                 and edge["classification"] == "NATIVE_ONLY"
                 and outcomes["original"].get("effect") is True
                 and outcomes["port"].get("effect") is False)
    need(edge["classification"] == "MATCHED_STRUCTURE" or port_noop, "route_outcome_not_paired")
    events = set()
    for role, document in zip(("original", "port"), documents):
        outcome = outcomes[role]
        run = selected["roles"][role]["run"]
        need(outcome["status"] == "OBSERVED" and all(outcome[k] == profile.identity[k] for k in KEYS),
             "route_identity_mismatch")
        if profile.mode == "excursion":
            expected_effect = not (role == "port" and port_noop)
            need(outcome.get("effect") is expected_effect, "route_excursion_not_corroborated")
        need(run["binary_sha256"] == profile.builds[role]
             and run["source_asset_sha256"] == profile.binding["source_assets"][role],
             "route_build_or_source_mismatch")
        event = document.get("event_sha256")
        need(hexid(event, (64,)) and event == outcome.get("event_sha256") and event not in events,
             "route_event_mismatch_or_alias")
        events.add(event)
        raw = manifests[role]
        need(loads(raw) == document and digest(raw) == outcome["evidence_sha256"], "route_manifest_mismatch")
    return port_noop


def compare(profile, original_doc, port_doc, original_reader, port_reader, *, route_binding=None):
    try:
        port_noop = False
        if profile.evidence == "sampled-window" or profile.binding is not None or route_binding is not None:
            need(profile.binding is not None and route_binding is not None, "unattested_route_bundle")
            port_noop = bind_route(profile, (original_doc, port_doc), route_binding)
        native = run(original_doc, profile, "original", original_reader)
        port = run(port_doc, profile, "port", port_reader)
        need(not port_noop or not port["interior"], "route_noop_conflicts_with_pixels")
        need(native["run_id"] != port["run_id"], "reused_run_identity")
        # Endpoint equality is legitimate. A matching set of reviewed pixels in
        # the interstitial interval cannot establish independent evidence here.
        need(not ({s.signature for s in native["interior"]} & {s.signature for s in port["interior"]}),
             "reused_or_indistinguishable_interior_pixels")
        checks = {name: check_span(name, native, port, profile.mode == "excursion") for name in profile.checks}
        order = []
        for first, second in profile.order:
            a, b = (onset_order(info, first, second) for info in (native, port))
            status = ("ENVIRONMENT_BLOCKED" if a != "FORWARD" or b == "UNRESOLVED" else
                      "FAIL" if b == "REVERSED" else "OBSERVED_IN_BOTH")
            order.append(dict(first=first, second=second, status=status, original=a, port=b))
        sample_gap = any(info["sampling_schedule"]["status"] == "INCOMPLETE" for info in (native, port))
        if sample_gap:
            for q in [*checks.values(), *order]:
                q.update(status="ENVIRONMENT_BLOCKED", reason="declared_sample_schedule_incomplete")
        states = {q["status"] for q in [*checks.values(), *order]}
        status = ("FAIL" if "FAIL" in states else "ENVIRONMENT_BLOCKED" if sample_gap or "ENVIRONMENT_BLOCKED" in states
                  else "PASS")
        summary = {role: {k: value for k, value in info.items() if k not in ("interior", "run_id", "samples")}
                   for role, info in (("original", native), ("port", port))}
        return result(status, evidence="synthetic" if profile.evidence == "synthetic" else "unattested",
                      scope="sampled_features" if checks else "endpoints_and_phase_only",
                      checks=checks, order=order, identity=profile.identity, regions=profile.reviewed,
                      sampled=summary)
    except (OSError, ValueError, KeyError, TypeError, SyntaxError, RecursionError, Image.DecompressionBombError) as exc:
        message = str(exc)
        return result("ENVIRONMENT_BLOCKED",
                      reason=message if slug(message) and isinstance(exc, ValueError) else "invalid_private_input")


def limited(path, maximum, seen):
    need(not path.is_symlink(), "aliased_private_evidence")
    info = path.stat()
    inode = info.st_dev, info.st_ino
    need(stat.S_ISREG(info.st_mode) and inode not in seen and 0 < info.st_size <= maximum,
         "invalid_or_aliased_private_evidence")
    seen.add(inode)
    with path.open("rb") as file:
        data = file.read(maximum + 1)
    need(0 < len(data) <= maximum, "private_evidence_size")
    return data


def main(argv=None):
    from option_pair import private
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", required=True, type=Path)
    parser.add_argument("--profile-sha256", required=True)
    parser.add_argument("--original", required=True, type=Path)
    parser.add_argument("--port", required=True, type=Path)
    parser.add_argument("--route-capture", type=Path)
    parser.add_argument("--route-capture-sha256")
    args = parser.parse_args(argv)
    seen = set()
    try:
        for path in (args.profile, args.original, args.port):
            need(not path.is_symlink(), "aliased_private_evidence")
        profile_raw = limited(private(args.profile), 16_384, seen)
        need(digest(profile_raw) == args.profile_sha256, "profile_digest_mismatch")
        profile = Profile(loads(profile_raw))
        paths = [private(x) for x in (args.original, args.port)]
        need(paths[0].parent != paths[1].parent, "need_separate_role_capture_directories")
        raw = [limited(x, 100_000, seen) for x in paths]
        documents = [loads(data) for data in raw]
        binding = None
        if args.route_capture is not None or args.route_capture_sha256 is not None:
            need(args.route_capture is not None and not args.route_capture.is_symlink()
                 and hexid(args.route_capture_sha256, (64,)), "unverified_route_capture")
            capture = limited(private(args.route_capture), 2_000_000, seen)
            need(digest(capture) == args.route_capture_sha256, "route_capture_digest_mismatch")
            binding = (loads(capture), dict(zip(("original", "port"), raw)))
        readers = [lambda name, directory=x.parent: limited(directory / name, MAX_PNG, seen) for x in paths]
        verdict = compare(profile, *documents, *readers, route_binding=binding)
    except (OSError, ValueError, KeyError, TypeError, SyntaxError, RecursionError, Image.DecompressionBombError) as exc:
        message = str(exc)
        verdict = result("ENVIRONMENT_BLOCKED",
                         reason=message if slug(message) and isinstance(exc, ValueError) else "invalid_private_input")
    print(json.dumps(verdict, allow_nan=False, sort_keys=True))
    return {"PASS": 0, "FAIL": 1, "ENVIRONMENT_BLOCKED": 2}[verdict["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
