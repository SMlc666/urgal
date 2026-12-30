"""Select scheduling hints from a completed owner-run public paired scalar.

No prior state, verdict, action binding or checkpoint becomes evidence in a
fresh explore(). The only output is a bounded list of semantic path names.
"""
import argparse
from collections import Counter
from contextlib import contextmanager
import os
import re
import subprocess
import sys

from compare import (NAME, MAX_ENABLED, MAX_EXPLORE_DEPTH, MAX_EXPLORE_EDGES,
                     MAX_EVENT_COUNT_DIFFS, Refused, _json, _require)

REPO = "SMlc666/urgal"
OWNER = "SMlc666"
WORKFLOW = ".github/workflows/native-runtime-profile.yml"
WORKFLOW_NAME = "Native runtime profile"
MAX_HINTS = 16
MAX_LOG = 16 * 1024 * 1024
# Each profile admits only its own exact historical or current producer
# scope/media combination. In particular, natural judgment does not silently
# upgrade an old semantic/audio-only source or a motion-only audio label.
PROFILE_SCOPES = {
    "hy_live_control_identity_exploration": ("semantic_state_only", ("not_run",)),
    "hy_live_control_identity_audio_start_exploration": ("semantic_and_audio_starts", ("audio_starts_only",)),
    "hy_live_control_drag_exploration": ("semantic_state_and_nine_config_track_values_only", ("not_run",)),
    "hy_live_control_drag_and_audio_starts": ("semantic_state_nine_config_tracks_and_audio_starts", ("audio_starts_only",)),
    "hy_live_control_identity_motion": ("semantic_state_and_logical_motion",
        ("clock_roi_change_only", "clock_roi_and_natural_judgment_only")),
    "hy_live_control_drag_audio_motion": ("semantic_state_nine_config_tracks_audio_starts_and_logical_motion",
        ("audio_starts_and_clock_roi_change_only", "audio_starts_clock_roi_and_natural_judgment_only")),
    "hy_live_control_drag_audio_motion_roles": ("semantic_state_nine_config_tracks_audio_starts_and_logical_motion",
        ("audio_starts_clock_roi_and_natural_judgment_only",)),
    "hy_live_control_audio_motion": ("semantic_state_audio_starts_and_logical_motion",
        ("audio_starts_and_clock_roi_change_only", "audio_starts_clock_roi_and_natural_judgment_only")),
    "hy_live_control_drag_motion": ("semantic_state_and_nine_config_tracks_and_logical_motion",
        ("clock_roi_change_only", "clock_roi_and_natural_judgment_only")),
}
# New optional menu-slot evidence never upgrades historical hints. The
# prior report must attest that exact opt-in producer as well.
PROFILE_SCOPES["hy_live_control_drag_audio_motion_roles_bgm_slot"] = PROFILE_SCOPES["hy_live_control_drag_audio_motion_roles"]
RESULT_STATUSES = frozenset({"pass", "diff", "not_run"})
TIMESTAMP = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+Z ")
SOURCE_ID = re.compile(r"[1-9][0-9]{0,15}\Z")


class SourceUnverified(Refused):
    """A finite failure location, never upstream response text."""

    def __init__(self, phase, reason):
        super().__init__("frontier_source_unverified")
        self.phase = phase
        self.reason = reason


@contextmanager
def source_phase(phase):
    try:
        yield
    except SourceUnverified:
        raise
    except subprocess.TimeoutExpired as exc:
        raise SourceUnverified(phase, "timeout") from exc
    except subprocess.CalledProcessError as exc:
        # gh appends this status suffix to REST errors. Do not expose its
        # message, redirect target, command argv, response body or stderr.
        stderr = exc.stderr if type(exc.stderr) is bytes else b""
        match = re.search(rb"\(HTTP ([1-5][0-9]{2})\)\s*\Z", stderr[-4096:])
        reason = "gh_reported_http_" + match[1].decode("ascii") if match else "command_failed"
        raise SourceUnverified(phase, reason) from exc
    except OSError as exc:
        raise SourceUnverified(phase, "os_error") from exc
    except UnicodeError as exc:
        raise SourceUnverified(phase, "encoding") from exc
    except (Refused, ValueError, subprocess.SubprocessError) as exc:
        raise SourceUnverified(phase, "unverified") from exc


def need(ok):
    _require(ok, "frontier_source_unverified")


def _path(value, *, extended=False):
    need(type(value) is list and len(value) <= MAX_EXPLORE_DEPTH + int(extended)
         and all(type(name) is str and NAME.fullmatch(name) for name in value))
    return tuple(value)


def parse_hints(text):
    """Unambiguous argv/env transport; not paths on disk or code."""
    need(type(text) is str and len(text) <= MAX_HINTS * MAX_EXPLORE_DEPTH * 65)
    paths = tuple(tuple(part.split("/")) for part in text.split(",")) if text else ()
    need(len(paths) <= MAX_HINTS and len(set(paths)) == len(paths)
         and all(0 < len(path) <= MAX_EXPLORE_DEPTH and
                 all(NAME.fullmatch(name) for name in path) for path in paths))
    return paths


def encode_hints(paths):
    value = ",".join("/".join(path) for path in paths)
    need(parse_hints(value) == paths)
    return value


def _profile_scope_matches(profile, native):
    scope, media = PROFILE_SCOPES[profile]
    if profile.endswith("_bgm_slot"):
        if native.get("bgm_current_comparison") != "pre_action_current_menu_slot_playing_only":
            return False
        profile = profile.removesuffix("_bgm_slot")
    elif "bgm_current_comparison" in native:
        return False
    if profile == "hy_live_control_drag_audio_motion_roles":
        # Only the existing owner-expanded role producer has this scope.
        # Its logical audio starts supply priorities, not fresh role evidence.
        if native.get("role_media_comparison") != "role_starts_only_source_identity_unverified":
            return False
    elif "role_media_comparison" in native:
        return False
    return native.get("scope") == scope and native.get("media_comparison") in media


def _closed_media_gap(row):
    """Validate finite prior coverage markers; they are not action evidence."""
    found = False
    if "domain_coverage" in row:
        domain = row["domain_coverage"]
        need(type(domain) is dict and set(domain) == {"status", "entries"}
             and domain["status"] == "partial" and type(domain["entries"]) is list
             and 0 < len(domain["entries"]) <= MAX_EVENT_COUNT_DIFFS)
        events = set()
        for e in domain["entries"]:
            need(type(e) is dict and set(e) == {"event", "left", "right"}
                 and type(e["event"]) is str and NAME.fullmatch(e["event"])
                 and e["event"] not in events and e["left"] in ("observed", "unverified")
                 and e["right"] in ("observed", "unverified")
                 and "unverified" in (e["left"], e["right"]))
            events.add(e["event"])
        found = True
    if "payload_coverage" in row:
        payload = row["payload_coverage"]
        need(type(payload) is dict)
        if payload.get("status") == "not_run":
            need(payload == {"status": "not_run", "reason": "unaligned_occurrences"})
        else:
            need(set(payload) == {"status", "entries", "omitted_occurrences"}
                 and payload["status"] == "partial" and type(payload["entries"]) is list
                 and 0 < len(payload["entries"]) <= MAX_EVENT_COUNT_DIFFS
                 and type(payload["omitted_occurrences"]) is int and payload["omitted_occurrences"] >= 0)
            for e in payload["entries"]:
                need(type(e) is dict and set(e) == {"step", "event", "left", "right"}
                     and type(e["step"]) is int and e["step"] > 0
                     and type(e["event"]) is str and NAME.fullmatch(e["event"])
                     and all(type(e[side]) is list and all(type(v) is str and 0 < len(v) <= 64
                             for v in e[side]) for side in ("left", "right"))
                     and bool(e["left"] or e["right"]))
        found = True
    return found


def select_hints(report):
    """Prefer fresh ending identities and diverse contexts, never discard a path.

    Only a small priority hint list crosses runs. Unselected paths remain
    unknown and may be rediscovered normally by the shared explorer.
    """
    need(type(report) is dict and set(report) == {"comparison", "native"})
    comparison, native = report["comparison"], report["native"]
    need(type(comparison) is dict and set(comparison) == {"profile", "status", "results", "frontier"}
         and type(comparison["profile"]) is str and comparison["profile"] in PROFILE_SCOPES
         and type(comparison["status"]) is str and comparison["status"] in RESULT_STATUSES
         and type(native) is dict and native.get("admission") == "live_control_identity"
         and type(native.get("catalog_complete")) is bool
         and _profile_scope_matches(comparison["profile"], native)
         and native.get("physical_host_attribution") == "not_run"
         and type(native.get("exploration_budget")) is dict)
    budget = native["exploration_budget"]
    need(budget.get("fair_branches") is True and budget.get("max_depth") == MAX_EXPLORE_DEPTH
         and budget.get("max_edges") == MAX_EXPLORE_EDGES and budget.get("time_budget_seconds") == 1200)
    rows, frontier = comparison["results"], comparison["frontier"]
    need(type(rows) is list and 1 <= len(rows) <= MAX_EXPLORE_EDGES + 1
         and type(frontier) is list and len(frontier) <= (MAX_EXPLORE_EDGES + 1) * (MAX_ENABLED + 2))
    attempted, covered = {}, set()
    for row in rows:
        need(type(row) is dict and type(row.get("status")) is str and row["status"] in RESULT_STATUSES
             and "path" in row and type(row.get("action_window_status", "not_run")) is str
             and row.get("action_window_status", "not_run") in RESULT_STATUSES)
        path = _path(row["path"])
        need(path not in attempted)
        attempted[path] = row
        need("first" in row and (row["first"] is None if row["status"] == "pass" else
                                  type(row["first"]) is dict and type(row["first"].get("kind")) is str
                                  and NAME.fullmatch(row["first"]["kind"])))
        if path and (row["status"] == "pass" or row.get("action_window_status") == "pass"):
            need("domain_coverage" not in row and "payload_coverage" not in row)
            covered.add(path[-1])
    need(rows[0]["path"] == [])
    candidates, queued, blocked, unsupported, unbound = [], set(), set(), set(), set()
    for row in frontier:
        need(type(row) is dict)
        kind = row.get("kind")
        if kind in ("edge_limit", "time_limit", "depth_limit"):
            need(set(row) == {"path", "kind"})
            path = _path(row["path"], extended=kind == "depth_limit")
            need(path and path[:-1] in attempted and path not in queued and path not in attempted
                 and (kind != "depth_limit" or len(path) == MAX_EXPLORE_DEPTH + 1))
            queued.add(path)
            if path and len(path) <= MAX_EXPLORE_DEPTH:
                candidates.append(path)
        elif kind == "blocked_branch":
            need(set(row) == {"at", "kind"})
            path = _path(row["at"])
            need(path in attempted and path not in blocked and attempted[path]["status"] != "pass"
                 and "action_window_status" not in attempted[path])
            blocked.add(path)
            # Already attempted/refused paths remain explicit unknowns, not
            # continuation hints. The normal fresh queue may still retry them.
        else:
            need(kind == "unsupported_action")
            if set(row) == {"at", "kind", "count"}:
                source = _path(row["at"])
                need(source in attempted and source not in unsupported and type(row["count"]) is int
                     and 0 < row["count"] <= MAX_ENABLED)
                unsupported.add(source)
            else:
                need(set(row) == {"path", "kind", "side"} and row["side"] == "right")
                path = _path(row["path"], extended=True)
                need(path and path[:-1] in attempted and path not in unbound and path not in attempted)
                unbound.add(path)
    need(candidates and not queued.intersection(unbound) and comparison["status"] != "pass"
         and all(path[:-1] not in blocked for path in queued | unbound)
         and not unsupported.intersection(blocked))
    # Full pass remains full pass; an independently closed action
    # window can nevertheless leave an optional media domain unresolved.
    # Its endpoint identity was semantically visited, but no media proof
    # (or other context's behavior) follows from that closure.
    semantic_seen = set(covered)
    partial_media = set()
    for path, row in attempted.items():
        has_media_gap = "domain_coverage" in row or "payload_coverage" in row
        # The shared explorer attaches either marker only to a successfully
        # closed, nonempty action window. A failed retained close has none.
        if not path or path in blocked:
            need(not has_media_gap)
            continue
        # A complete action catalog has no separate action_window_status;
        # its validated media marker is the existing witness of closure.
        # Never infer the visit from an otherwise unknown row alone.
        if "action_window_status" not in row and not has_media_gap:
            continue
        semantic_seen.add(path[-1])
        if row.get("action_window_status", row["status"]) not in ("not_run", "diff"):
            continue
        if _closed_media_gap(row):
            partial_media.add(path[-1])
    # Preserve the historical full-pass priority, but do not let a
    # separate complete context erase an unresolved optional domain.
    novel = [path for path in candidates if path[-1] not in covered or path[-1] in partial_media]
    candidates = novel or candidates
    hints = []
    ends, roots, parents = Counter(), Counter(), Counter()
    while candidates and len(hints) < MAX_HINTS:
        choices = range(len(candidates))
        if partial_media:
            # One first hint for each semantically unseen ending, with
            # every fourth slot available to retry a closed partial one.
            # Once new endings are exhausted, rotate the unresolved
            # contexts. These are priorities only, not reused proofs.
            fresh = [i for i in choices if candidates[i][-1] not in semantic_seen
                     and not ends[candidates[i][-1]]]
            retry = [i for i in choices if candidates[i][-1] in partial_media]
            if retry and (len(hints) % 4 == 3 or not fresh):
                choices = retry
            elif fresh:
                choices = fresh
        # Endpoint novelty is a scheduling hint only, not state equality.
        # Rotate root and parent contexts and prefer short replays after that.
        index = min(choices, key=lambda i: (
            ends[candidates[i][-1]],
            roots[candidates[i][0]], parents[candidates[i][:-1]],
            len(candidates[i])))
        path = candidates.pop(index)
        hints.append(path)
        ends[path[-1]] += 1
        roots[path[0]] += 1
        parents[path[:-1]] += 1
    return tuple(hints)


def from_log(raw):
    with source_phase("log_decode"):
        need(type(raw) is bytes and 0 < len(raw) <= MAX_LOG)
        lines = raw.decode("utf-8-sig").splitlines()
    with source_phase("scalar_record"):
        reports = []
        for line in lines:
            value = TIMESTAMP.sub("", line, count=1)
            # GitHub's decoded job log has one timestamped Python JSON line. A
            # displayed shell command, arbitrary diagnostic, or another lane
            # cannot serve as the actual prior paired frontier.
            if value != line and value.startswith('{"comparison":'):
                reports.append(_json(value.encode("utf-8")))
        need(len(reports) == 1)
    with source_phase("scalar_contract"):
        return select_hints(reports[0])


def _owner(value):
    return type(value) is dict and value.get("login") == OWNER


def _same_repo(value):
    return type(value) is dict and value.get("full_name") == REPO


def gh_get(path):
    command = ["gh", "api", "--method", "GET", path]
    # GitHub job logs contain ordinary ANSI colour escapes. In gh 2.107.0
    # its non-JSON display guard refuses them even when stdout is a pipe.
    # Only the exact job-log endpoint may yield raw bytes into this private
    # pipe: from_log validates the scalar and never displays the raw log.
    if re.fullmatch(rf"repos/{re.escape(REPO)}/actions/jobs/[1-9][0-9]{{0,15}}/logs", path):
        command.append("--allow-escape-sequences")
    response = subprocess.run(command,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=45, check=True,
                              env={**os.environ, "GH_PROMPT_DISABLED": "1", "GH_PAGER": "cat"})
    need(0 < len(response.stdout) <= MAX_LOG)
    return response.stdout


def fetch_hints(run_id, get=gh_get):
    with source_phase("source_id"):
        need(type(run_id) is str and SOURCE_ID.fullmatch(run_id) is not None)
    prefix = f"repos/{REPO}/actions"
    with source_phase("run_request"):
        raw_run = get(f"{prefix}/runs/{run_id}")
    with source_phase("run_json"):
        run = _json(raw_run)
    with source_phase("run_contract"):
        need(type(run) is dict and run.get("id") == int(run_id)
             and run.get("name") == WORKFLOW_NAME and run.get("path") == WORKFLOW
             and run.get("event") == "workflow_dispatch" and run.get("head_branch") == "main"
             and run.get("status") == "completed" and run.get("conclusion") in ("success", "failure")
             and type(run.get("run_attempt")) is int and run["run_attempt"] > 0
             and _owner(run.get("actor")) and _owner(run.get("triggering_actor"))
             and _same_repo(run.get("repository")) and _same_repo(run.get("head_repository"))
             and type(run.get("head_sha")) is str and re.fullmatch("[0-9a-f]{40}", run["head_sha"]))
    with source_phase("jobs_request"):
        raw_jobs = get(f"{prefix}/runs/{run_id}/jobs?per_page=100")
    with source_phase("jobs_json"):
        listing = _json(raw_jobs)
    with source_phase("jobs_contract"):
        need(type(listing) is dict and type(listing.get("jobs")) is list
             and listing.get("total_count") == len(listing["jobs"]) <= 100)
        matches = [job for job in listing["jobs"] if type(job) is dict and job.get("name") == "capture"]
        need(len(matches) == 1)
        job = matches[0]
        need(type(job.get("id")) is int and 0 < job["id"] < 10**16
             and job.get("run_id") == int(run_id) and job.get("head_sha") == run["head_sha"]
             and job.get("run_attempt") == run["run_attempt"]
             and job.get("status") == "completed" and job.get("conclusion") in ("success", "failure"))
    with source_phase("log_request"):
        raw_log = get(f"{prefix}/jobs/{job['id']}/logs")
    return from_log(raw_log)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_id")
    args = parser.parse_args(argv)
    try:
        hints = fetch_hints(args.run_id)
        with source_phase("hint_output"):
            print(encode_hints(hints))
        return 0
    except SourceUnverified as exc:
        print(f"HY_FRONTIER_HINTS=SOURCE_UNVERIFIED phase={exc.phase} reason={exc.reason}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
