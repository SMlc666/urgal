#!/usr/bin/env python3
"""Walk a bounded native/port screen graph from observations; never sends input."""
import argparse
from collections import Counter, deque
from dataclasses import dataclass, field
import json
from pathlib import Path
import re
import sys

ROLES = ("original", "port")
GESTURES = ("hover", "move-away", "left-down", "left-release", "right-release", "escape")
SLUG = re.compile(r"[a-z0-9][a-z0-9_.-]{0,79}\Z")
SHA = re.compile(r"[0-9a-f]{64}\Z")
MAX_INPUT = 2_000_000
MAX_PROFILES = 12
MAX_STATES = 256
MAX_CONTROLS = 128
MAX_OBSERVATIONS = 8192
MAX_REPORTED_EDGES = 512


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def slug(v):
    require(isinstance(v, str) and SLUG.fullmatch(v), "invalid_id")
    return v


def checksum(v):
    require(isinstance(v, str) and SHA.fullmatch(v), "invalid_digest")
    return v


@dataclass(frozen=True, order=True)
class Action:
    source_id: str
    control_id: str
    gesture: str

    def identity(self, profile_id, destination_id=None):
        return dict(profile_id=profile_id, source_id=self.source_id,
                    control_id=self.control_id, gesture=self.gesture,
                    destination_id=destination_id)


@dataclass(frozen=True)
class Observation:
    status: str
    destination_id: str | None = None
    effect: bool | None = None
    evidence_sha256: str | None = None
    event_sha256: str | None = None
    reason: str | None = None

    def is_missing(self):
        return self.status in ("NOT_RUN", "UNVISITED")


NOT_RUN = Observation("NOT_RUN", reason="action_not_captured")
UNREACHED = Observation("NOT_RUN", reason="source_not_reached")
CUT = Observation("UNVISITED", reason="exploration_budget")
UNCALIBRATED = Observation("ENVIRONMENT_BLOCKED", reason="calibration_missing")


@dataclass
class Source:
    actions: tuple[Action, ...]
    # Rectangles are data supplied by each role's own calibrated catalog.
    # Do not map a native pointer position onto the port blindly.
    rects: dict
    catalog: dict


@dataclass
class TableRun:
    role: str
    run_id: str
    binary_sha256: str
    calibration_sha256: str | None
    seed: str
    sources: dict[str, Source]
    observations: dict[Action, Observation]
    source_asset_sha256: str | None = None

    def probe(self, action, _path):
        """A recorded reader; a real adapter must restore and verify _path."""
        if self.calibration_sha256 is None:
            return UNCALIBRATED
        return self.observations.get(action, NOT_RUN)

    def info(self):
        return dict(run_id=self.run_id, binary_sha256=self.binary_sha256,
                    calibration_sha256=self.calibration_sha256, seed=self.seed,
                    source_asset_sha256=self.source_asset_sha256)


def read_source(source_id, data):
    slug(source_id)
    require(isinstance(data, dict), "invalid_source")
    controls = data.get("controls")
    require(isinstance(controls, list) and len(controls) <= MAX_CONTROLS, "invalid_controls")
    actions, rects, catalog = [], {}, {}
    for item in controls:
        require(isinstance(item, dict), "invalid_control")
        control_id = slug(item.get("control_id"))
        require(control_id not in rects, "duplicate_control")
        rect = item.get("rect")
        if rect is not None:
            require(isinstance(rect, list) and len(rect) == 4 and
                    all(type(n) is int for n in rect), "invalid_rect")
            x, y, w, h = rect
            require(0 <= x < 640 and 0 <= y < 480 and w > 0 and h > 0 and
                    x + w <= 640 and y + h <= 480, "rect_outside_logical_client")
        origin = item.get("origin")
        require(origin in ("dfm", "observed", "fixture"), "invalid_control_origin")
        gestures = item.get("gestures")
        require(isinstance(gestures, list) and 0 < len(gestures) <= len(GESTURES), "invalid_gestures")
        require(all(isinstance(g, str) and g in GESTURES for g in gestures)
                and len(set(gestures)) == len(gestures), "invalid_gesture")
        rects[control_id] = rect
        catalog[control_id] = origin
        actions.extend(Action(source_id, control_id, g) for g in gestures)
    return Source(tuple(sorted(actions)), rects, catalog)


def read_run(role, data):
    require(isinstance(data, dict), "invalid_run")
    run_id = slug(data.get("run_id"))
    binary = checksum(data.get("binary_sha256"))
    calibration = data.get("calibration_sha256")
    if calibration is not None:
        checksum(calibration)
    seed = slug(data.get("seed"))
    raw_sources = data.get("sources")
    require(isinstance(raw_sources, dict) and 0 < len(raw_sources) <= MAX_STATES, "invalid_sources")
    sources = {k: read_source(k, v) for k, v in raw_sources.items()}
    require(seed in sources, "seed_source_missing")
    observations, evidence = {}, set()
    rows = data.get("observations")
    require(isinstance(rows, list) and len(rows) <= MAX_OBSERVATIONS, "invalid_observations")
    for row in rows:
        require(isinstance(row, dict), "invalid_observation")
        a = Action(slug(row.get("source_id")), slug(row.get("control_id")), row.get("gesture"))
        require(a.source_id in sources and a.gesture in GESTURES, "invalid_observation_action")
        require(a not in observations, "duplicate_observation")
        status = row.get("status")
        if status == "OBSERVED":
            dest = slug(row.get("destination_id"))
            require(dest in sources, "destination_source_missing")
            effect = row.get("same_state_effect")
            if dest == a.source_id:
                require(type(effect) is bool, "same_state_observation_requires_effect")
            else:
                require(effect is None, "same_state_effect_on_transition")
            digest = checksum(row.get("evidence_sha256"))
            # Evidence IDs name distinct gesture-capture manifests, not one PNG.
            require(digest not in evidence, "duplicate_evidence")
            evidence.add(digest)
            event = row.get("event_sha256")
            if event is not None:
                event = checksum(event)
            observations[a] = Observation(status, dest, effect, digest, event)
        else:
            require(status in ("NOT_RUN", "ENVIRONMENT_BLOCKED"), "unknown_observation_status")
            require(not (row.keys() & {"destination_id", "same_state_effect", "evidence_sha256", "event_sha256"}),
                    "non_observation_has_outcome")
            observations[a] = Observation(status, reason=slug(row.get("reason")))
    asset = data.get("source_asset_sha256")
    if asset is not None:
        checksum(asset)
    return TableRun(role, run_id, binary, calibration, seed, sources, observations, asset)


def observed_change(action, obs):
    return obs.destination_id != action.source_id or obs.effect is True


def disposition(action, original, port):
    if "ENVIRONMENT_BLOCKED" in (original.status, port.status):
        return "ENVIRONMENT_BLOCKED"
    if original.is_missing() or port.is_missing():
        return "NOT_RUN"
    require(original.status == port.status == "OBSERVED", "invalid_pair")
    a, b = observed_change(action, original), observed_change(action, port)
    if a and not b:
        return "NATIVE_ONLY"
    if b and not a:
        return "PORT_ONLY"
    if original.destination_id != port.destination_id:
        return "DESTINATION_MISMATCH"
    return "MATCHED_STRUCTURE"


@dataclass
class Frontier:
    runs: dict[str, TableRun]
    # Each role has its own shortest observed path to re-establish the source.
    paths: dict = field(default_factory=lambda: {r: {} for r in ROLES})
    actions: dict = field(default_factory=dict)
    queued: set = field(default_factory=set)
    queue: deque = field(default_factory=deque)
    outcomes: dict = field(default_factory=dict)
    admitted: set = field(default_factory=set)
    omitted: set = field(default_factory=set)

    def enqueue(self, role, action):
        key = role, action
        if action.source_id in self.paths[role] and key not in self.queued:
            self.queued.add(key)
            self.queue.append(key)

    def reach(self, role, source_id, path):
        if source_id in self.paths[role]:
            return
        self.paths[role][source_id] = path
        here = self.actions.setdefault(source_id, set())
        source = self.runs[role].sources[source_id]
        fresh = set()
        for action in source.actions:
            if action in here:
                continue
            if len(self.admitted) == MAX_REPORTED_EDGES:
                self.omitted.add(action)
                continue
            fresh.add(action)
            self.admitted.add(action)
        here.update(fresh)
        for a in sorted(here):
            self.enqueue(role, a)
        for a in sorted(fresh):
            for peer in ROLES:
                self.enqueue(peer, a)

    def explore(self, max_probes):
        for role in ROLES:
            run = self.runs.get(role)
            if run and run.calibration_sha256 is not None:
                self.reach(role, run.seed, ())
        # If both sides lack calibration, disclose that no probe could be scheduled.
        while self.queue and len(self.outcomes) < max_probes:
            role, action = self.queue.popleft()
            path = self.paths[role][action.source_id]
            result = self.runs[role].probe(action, path)
            self.outcomes[role, action] = result
            if result.status == "OBSERVED":
                self.reach(role, result.destination_id, (*path, (action, result.destination_id)))

    def result(self, role, action):
        run = self.runs.get(role)
        if run is None:
            return Observation("NOT_RUN", reason="role_capture_missing")
        if run.calibration_sha256 is None:
            return UNCALIBRATED
        result = self.outcomes.get((role, action))
        if result is not None:
            return result
        return CUT if (role, action) in self.queued else UNREACHED


def report_profile(profile, max_probes):
    require(isinstance(profile, dict), "invalid_profile")
    profile_id = slug(profile.get("profile_id"))
    fixture = checksum(profile.get("fixture_sha256"))
    preconditions = profile.get("preconditions")
    settings = profile.get("settings")
    require(isinstance(preconditions, list) and preconditions and len(preconditions) <= 32,
            "profile_preconditions_required")
    for item in preconditions:
        slug(item)
    require(isinstance(settings, dict) and len(settings) <= 32, "invalid_profile_settings")
    for k, v in settings.items():
        slug(k)
        require(type(v) in (str, bool, int) and (type(v) is not str or len(v) <= 80),
                "invalid_profile_setting")
    raw = profile.get("runs")
    require(isinstance(raw, dict) and "original" in raw and raw.keys() <= set(ROLES),
            "original_snapshot_required")
    runs = {r: read_run(r, raw[r]) for r in ROLES if r in raw}
    if all(r in runs for r in ROLES):
        a, b = (runs[r] for r in ROLES)
        require(a.run_id != b.run_id, "same_role_run")
        require(a.binary_sha256 != b.binary_sha256, "same_role_binary")
        left = {v.evidence_sha256 for v in a.observations.values() if v.status == "OBSERVED"}
        right = {v.evidence_sha256 for v in b.observations.values() if v.status == "OBSERVED"}
        require(not (left & right), "cross_role_evidence_alias")
    f = Frontier(runs)
    f.explore(max_probes)
    edges = []
    for source_id in sorted(f.actions):
        for act in sorted(f.actions[source_id]):
            outcomes = {r: f.result(r, act) for r in ROLES}
            edge = act.identity(profile_id)
            edge["outcomes"] = {r: {**act.identity(profile_id, o.destination_id),
                                   **{k: v for k, v in vars(o).items() if v is not None}}
                                for r, o in outcomes.items()}
            edge["catalog"] = {}
            edge["plan"] = {}
            for r in ROLES:
                known = runs.get(r)
                source = known.sources.get(source_id) if known else None
                if source and act in source.actions:
                    edge["catalog"][r] = dict(origin=source.catalog[act.control_id],
                                              rect=source.rects[act.control_id])
                if outcomes[r].is_missing() and source_id in f.paths[r]:
                    edge["plan"][r] = [x.identity(profile_id, dest) for x, dest in f.paths[r][source_id]]
            edge["classification"] = disposition(act, *(outcomes[r] for r in ROLES))
            edges.append(edge)
    counts = Counter(edge["classification"] for edge in edges)
    missing = {r: ("role_capture_missing" if r not in runs else
                   "calibration_missing" if runs[r].calibration_sha256 is None else "")
               for r in ROLES}
    return dict(profile_id=profile_id, fixture_sha256=fixture, preconditions=preconditions,
                settings=settings, edges=edges, classifications=dict(counts),
                roles={r: dict(run=(runs[r].info() if r in runs else None),
                               blocked=missing[r] or None, observed_sources=sorted(f.paths[r]),
                               known_unvisited_sources=sorted(set(runs[r].sources) - set(f.paths[r]))
                               if r in runs else []) for r in ROLES},
                budget=dict(probe_limit=max_probes, probes=len(f.outcomes),
                            unvisited_probes=len(f.queue), edge_limit=MAX_REPORTED_EDGES,
                            known_omitted_edges=len(f.omitted), exhausted=bool(f.queue or f.omitted)))


def report(data, max_probes=256):
    require(isinstance(data, dict) and type(data.get("version")) is int and data["version"] == 1,
            "invalid_version")
    require(data.get("kind") in ("synthetic", "recorded"), "invalid_capture_kind")
    require(type(max_probes) is int and 1 <= max_probes <= MAX_OBSERVATIONS, "invalid_probe_budget")
    profiles = data.get("profiles")
    require(isinstance(profiles, list) and 0 < len(profiles) <= MAX_PROFILES, "invalid_profiles")
    items = [report_profile(p, max_probes) for p in profiles]
    ids = [item["profile_id"] for item in items]
    require(len(ids) == len(set(ids)), "duplicate_profile")
    return dict(version=1, kind=data["kind"], verdict="COVERAGE_ONLY",
                visual_parity="NOT_RUN", scope="reachable_catalog_within_budget",
                provenance="UNATTESTED", coverage_credit="NONE",
                profiles=sorted(items, key=lambda v: v["profile_id"]))


def unique_object(pairs):
    out = {}
    for key, value in pairs:
        require(key not in out, "duplicate_json_key")
        out[key] = value
    return out


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("capture", type=Path)
    p.add_argument("--max-probes", type=int, default=256, help="per fixture/profile")
    args = p.parse_args(argv)
    try:
        require(not args.capture.is_symlink() and args.capture.is_file(), "invalid_capture_file")
        with args.capture.open("rb") as stream:
            data = stream.read(MAX_INPUT + 1)
        require(len(data) <= MAX_INPUT, "capture_too_large")
        payload = report(json.loads(data, object_pairs_hook=unique_object), args.max_probes)
    except (OSError, ValueError, TypeError, RecursionError) as exc:
        error = str(exc)
        print(json.dumps(dict(verdict="ENVIRONMENT_BLOCKED",
                              reason=error if SLUG.fullmatch(error) else "bad_capture")))
        return 2
    print(json.dumps(payload, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
